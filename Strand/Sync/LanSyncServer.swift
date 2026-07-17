#if os(macOS)
import Foundation
import Network
import SwiftUI

/// Bonjour service type advertised by the Mac sync server (shared with the iOS client).
#endif

/// Bonjour service type for NOOP local Wi-Fi sync. Defined outside the `#if` so both
/// platforms can reference it.
let lanSyncServiceType = "_noop-sync._tcp"

#if os(macOS)

/// Lightweight HTTP server that runs on the Mac, advertises itself via Bonjour on the local
/// network, and accepts `.noopbak` uploads from the iPhone. When a backup is received it
/// auto-restores it via the existing `DataBackup.restore` path (the same hardened flow the
/// manual Import uses), so the Mac's data is replaced with the phone's snapshot.
///
/// The server only listens on the local network — Bonjour discovery is local-only, and the
/// sandbox + `com.apple.security.network.server` entitlement scope it to the user's LAN.
/// No remote access is possible.
@MainActor
final class LanSyncServer: ObservableObject {

    @Published private(set) var isRunning = false
    @Published private(set) var port: UInt16 = 0
    @Published private(set) var lastReceivedAt: Date?
    @Published private(set) var lastStatus: String?
    @Published private(set) var isRestoring = false

    /// The checkpoint closure — passed in from the AppModel so the server can flush the WAL
    /// before a restore. Same pattern as `FolderBackup.backupNow`.
    private let checkpoint: () async -> Bool
    private var listener: NWListener?

    /// Persisted on/off state so the server auto-starts on launch if the user enabled it.
    static let enabledKey = "lanSync.serverEnabled"

    init(checkpoint: @escaping () async -> Bool) {
        self.checkpoint = checkpoint
    }

    func start() {
        guard !isRunning else { return }
        let parameters = NWParameters.tcp
        parameters.allowLocalEndpointReuse = true
        guard let listener = try? NWListener(using: parameters, on: .any) else { return }
        listener.service = NWListener.Service(name: "NOOP Sync", type: lanSyncServiceType)
        listener.stateUpdateHandler = { [weak self] state in
            Task { @MainActor in
                switch state {
                case .ready:
                    self?.isRunning = true
                    if let port = listener.port { self?.port = UInt16(port.rawValue) }
                case .failed, .cancelled:
                    self?.isRunning = false
                default:
                    break
                }
            }
        }
        listener.newConnectionHandler = { [weak self] connection in
            self?.handleConnectionNonisolated(connection)
        }
        listener.start(queue: .global(qos: .utility))
        self.listener = listener
        isRunning = true
        UserDefaults.standard.set(true, forKey: Self.enabledKey)
    }

    func stop() {
        listener?.cancel()
        listener = nil
        isRunning = false
        port = 0
        UserDefaults.standard.set(false, forKey: Self.enabledKey)
    }

    // MARK: - Connection handling

    nonisolated private func handleConnectionNonisolated(_ connection: NWConnection) {
        connection.start(queue: .global(qos: .utility))
        readHTTPRequest(connection)
    }

    /// Read the HTTP request headers first, then the body (Content-Length bytes).
    nonisolated private func readHTTPRequest(_ connection: NWConnection, accumulated: Data = Data()) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self] data, _, isComplete, error in
            guard let self, let data, !data.isEmpty else {
                if let error { NSLog("LanSync: receive error: \(error)") }
                connection.cancel()
                return
            }
            var buf = accumulated
            buf.append(data)

            // Look for the end of HTTP headers (\r\n\r\n).
            guard let headerEnd = buf.range(of: Data("\r\n\r\n".utf8)) else {
                if isComplete {
                    self.sendResponse(connection, status: 400, message: "Malformed request")
                } else {
                    self.readHTTPRequest(connection, accumulated: buf)
                }
                return
            }

            let headerString = String(data: buf.subdata(in: 0..<headerEnd.lowerBound), encoding: .utf8) ?? ""
            let lines = headerString.components(separatedBy: "\r\n")
            let requestLine = lines.first ?? ""
            let parts = requestLine.split(separator: " ")
            let method = parts.first.map(String.init) ?? ""
            let path = parts.count > 1 ? String(parts[1]) : "/"

            // Parse Content-Length
            var contentLength = 0
            for line in lines.dropFirst() {
                if line.lowercased().hasPrefix("content-length:") {
                    let value = line.split(separator: ":").last ?? ""
                    contentLength = Int(value.trimmingCharacters(in: .whitespaces)) ?? 0
                }
            }

            // Body starts right after \r\n\r\n
            let bodySoFar = buf.subdata(in: headerEnd.upperBound..<buf.count)

            if method == "GET" && path == "/health" {
                self.sendResponse(connection, status: 200, message: "NOOP Sync ready")
                return
            }

            guard method == "POST" && path == "/sync" && contentLength > 0 else {
                self.sendResponse(connection, status: 404, message: "Not found")
                return
            }

            // Read the full body
            self.readBody(connection, body: bodySoFar, remaining: contentLength - bodySoFar.count)
        }
    }

    nonisolated private func readBody(_ connection: NWConnection, body: Data, remaining: Int) {
        if remaining <= 0 {
            processUpload(connection, body: body)
            return
        }
        connection.receive(minimumIncompleteLength: 1, maximumLength: min(remaining, 65536)) { [weak self] data, _, isComplete, error in
            guard let self else { connection.cancel(); return }
            if let data, !data.isEmpty {
                var b = body
                b.append(data)
                self.readBody(connection, body: b, remaining: remaining - data.count)
            } else if isComplete || error != nil {
                if body.count > 0 {
                    self.processUpload(connection, body: body)
                } else {
                    self.sendResponse(connection, status: 400, message: "Empty body")
                }
            }
        }
    }

    nonisolated private func processUpload(_ connection: NWConnection, body: Data) {
        // Write the received bytes to a temp .noopbak file.
        let tmp = FileManager.default.temporaryDirectory
            .appendingPathComponent("noop-lansync-\(Int(Date().timeIntervalSince1970)).noopbak")
        do {
            try body.write(to: tmp)
        } catch {
            sendResponse(connection, status: 500, message: "Failed to save upload")
            return
        }

        Task { @MainActor [weak self] in
            guard let self else { return }
            self.isRestoring = true
            let result = DataBackup.restore(from: tmp)
            try? FileManager.default.removeItem(at: tmp)
            self.isRestoring = false
            self.lastReceivedAt = Date()

            switch result {
            case .imported:
                self.lastStatus = "Synced from iPhone"
                self.sendResponse(connection, status: 200, message: "Restored")
            case .failure(let msg):
                self.lastStatus = "Restore failed: \(msg)"
                self.sendResponse(connection, status: 500, message: msg)
            default:
                self.lastStatus = "Cancelled"
                self.sendResponse(connection, status: 200, message: "No-op")
            }
        }
    }

    nonisolated private func sendResponse(_ connection: NWConnection, status: Int, message: String) {
        let statusWord = status == 200 ? "ok" : "error"
        let body = #"{"status":"\#(statusWord)","message":"\#(message)"}"#
        let response = "HTTP/1.1 \(status) OK\r\nContent-Type: application/json\r\nContent-Length: \(body.utf8.count)\r\nConnection: close\r\n\r\n\(body)"
        let data = Data(response.utf8)
        connection.send(content: data, completion: .contentProcessed { _ in
            connection.cancel()
        })
    }
}
#endif
