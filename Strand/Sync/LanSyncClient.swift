#if os(iOS)
import Foundation
import Network
import UIKit

/// iPhone-side sync client. Discovers the Mac's `LanSyncServer` via Bonjour on the local
/// network, exports a `.noopbak` snapshot of the phone's database, and uploads it via HTTP POST.
/// The Mac auto-restores the snapshot, so the user's phone data appears on the Mac after a
/// relaunch.
@MainActor
final class LanSyncClient: ObservableObject {

    @Published private(set) var isScanning = false
    @Published private(set) var discoveredHost: String?
    @Published private(set) var discoveredPort: UInt16?
    @Published private(set) var isUploading = false
    @Published private(set) var lastSyncDate: Date?
    @Published private(set) var lastSyncMessage: String?

    private var browser: NWBrowser?
    private var serviceResolver: NetServiceResolver?

    /// The checkpoint closure — passed in from the AppModel so the client can flush the WAL
    /// before exporting the snapshot.
    private let checkpoint: () async -> Bool

    init(checkpoint: @escaping () async -> Bool) {
        self.checkpoint = checkpoint
    }

    // MARK: - Discovery

    func startScanning() {
        guard !isScanning else { return }
        isScanning = true
        discoveredHost = nil
        discoveredPort = nil

        let descriptor = NWBrowser.Descriptor.bonjour(type: lanSyncServiceType, domain: nil)
        let browser = NWBrowser(for: descriptor, using: .tcp)
        browser.browseResultsChangedHandler = { [weak self] results, _ in
            for result in results {
                if case let .service(name, _, _, _) = result.endpoint {
                    Task { @MainActor [weak self] in
                        self?.resolveService(name: name)
                    }
                }
            }
        }
        browser.stateUpdateHandler = { [weak self] state in
            Task { @MainActor in
                if case .failed = state { self?.isScanning = false }
            }
        }
        browser.start(queue: .global(qos: .utility))
        self.browser = browser
    }

    func stopScanning() {
        browser?.cancel()
        browser = nil
        serviceResolver = nil
        isScanning = false
    }

    /// Resolve a discovered Bonjour name to an IP address + port using NetService.
    private func resolveService(name: String) {
        let resolver = NetServiceResolver(name: name, type: lanSyncServiceType) { [weak self] host, port in
            Task { @MainActor in
                self?.discoveredHost = host
                self?.discoveredPort = port
                self?.isScanning = false
            }
        }
        resolver.resolve()
        serviceResolver = resolver
    }

    // MARK: - Sync

    /// Export a `.noopbak` snapshot and upload it to the discovered Mac.
    func syncNow() async {
        guard let host = discoveredHost, let port = discoveredPort else {
            lastSyncMessage = "No Mac found. Make sure NOOP on your Mac is running and sync is enabled."
            return
        }
        isUploading = true
        defer { isUploading = false }

        // Export the snapshot to a temp file (no save panel — the existing writeBackup path).
        let tmp = FileManager.default.temporaryDirectory
            .appendingPathComponent("noop-lansync-\(Int(Date().timeIntervalSince1970)).noopbak")
        let result = await DataBackup.writeBackup(checkpoint: checkpoint, to: tmp)
        guard case .exported = result else {
            lastSyncMessage = "Couldn't export your data. Try again."
            return
        }

        // Upload via HTTP POST to http://<host>:<port>/sync
        let url = URL(string: "http://\(host):\(port)/sync")!
        do {
            let data = try Data(contentsOf: tmp)
            try? FileManager.default.removeItem(at: tmp)
            var request = URLRequest(url: url)
            request.httpMethod = "POST"
            request.setValue("\(data.count)", forHTTPHeaderField: "Content-Length")
            request.setValue("application/octet-stream", forHTTPHeaderField: "Content-Type")
            let (_, response) = try await URLSession.shared.data(for: request)
            if let http = response as? HTTPURLResponse, http.statusCode == 200 {
                lastSyncDate = Date()
                lastSyncMessage = "Synced to Mac! Relaunch NOOP on your Mac to see the data."
            } else {
                lastSyncMessage = "Mac received the file but couldn't restore it."
            }
        } catch {
            lastSyncMessage = "Couldn't reach the Mac: \(error.localizedDescription)"
            try? FileManager.default.removeItem(at: tmp)
        }
    }
}

/// Wraps NetService resolution so LanSyncClient doesn't need to inherit from NSObject.
/// Calls back with the host name and port when resolved, or nil on failure/timeout.
private final class NetServiceResolver: NSObject, NetServiceDelegate {
    private let name: String
    private let type: String
    private let completion: (String, UInt16) -> Void
    private var service: NetService?

    init(name: String, type: String, completion: @escaping (String, UInt16) -> Void) {
        self.name = name
        self.type = type
        self.completion = completion
    }

    func resolve() {
        let service = NetService(domain: "", type: type, name: name)
        service.delegate = self
        self.service = service
        service.resolve(withTimeout: 5.0)
    }

    func netServiceDidResolveAddress(_ sender: NetService) {
        let host = sender.hostName ?? ""
        let port = UInt16(sender.port)
        completion(host, port)
    }

    func netService(_ sender: NetService, didNotResolve errorDict: [String: NSNumber]) {
        // Leave discovery as-is; the browser will keep scanning
    }
}
#endif
