import Foundation

/// Name translation between the server's snake_case table/column names
/// (`hr_sample`, `device_id`, `start_ts`) and the on-device camelCase schema
/// (`hrSample`, `deviceId`, `startTs`). Mirrored byte-for-byte in Android's
/// `SyncNameMap` — keep the two in sync.
enum SyncNameMap {

    /// camelCase mobile table name ↔ snake_case wire name. Generic
    /// `camelToSnake` covers every stream we sync, so this is just the
    /// converter — kept as an explicit function for readability at call sites.
    static func wireTable(_ mobileTable: String) -> String { camelToSnake(mobileTable) }
    static func mobileTable(_ wireTable: String) -> String { snakeToCamel(wireTable) }

    /// "deviceId" → "device_id", "rrMs" → "rr_ms", "ts" → "ts".
    /// Handles the digit runs Apple's schema uses (e.g. "v18AuxSample" →
    /// "v18_aux_sample", "aux1Raw" → "aux1_raw") and collapses repeats.
    static func camelToSnake(_ name: String) -> String {
        var out = ""
        out.reserveCapacity(name.count + 4)
        let chars = Array(name)
        for i in chars.indices {
            let c = chars[i]
            if c.isUppercase {
                // Insert '_' before an uppercase run except at the start, and
                // also before the LAST char of an acronym run followed by a
                // lowercase letter ("URLValue" → "url_value").
                let prevIsLowerOrDigit = i > 0 && (chars[i - 1].isLowercase || chars[i - 1].isNumber)
                let acronymTail = i > 0 && chars[i - 1].isUppercase
                    && i + 1 < chars.count && chars[i + 1].isLowercase
                if prevIsLowerOrDigit || acronymTail { out.append("_") }
                out.append(Character(c.lowercased()))
            } else {
                out.append(c)
            }
        }
        return out
    }

    /// "device_id" → "deviceId", "v18_aux_sample" → "v18AuxSample", "ts" → "ts".
    static func snakeToCamel(_ name: String) -> String {
        var out = ""
        out.reserveCapacity(name.count)
        var capitalizeNext = false
        for c in name {
            if c == "_" {
                capitalizeNext = true
            } else if capitalizeNext {
                out.append(Character(c.uppercased()))
                capitalizeNext = false
            } else {
                out.append(c)
            }
        }
        return out
    }

    /// Server-managed columns the client must never try to write or expect on
    /// pull: identity comes from the JWT, `server_updated_at` drives the pull
    /// highwater and `synced` is a server bookkeeping flag (absent on-device).
    static let serverManagedColumns: Set<String> = ["user_id", "server_updated_at"]

    /// Converts a local row (camelCase keys) into the wire shape (snake_case
    /// keys), dropping server-managed columns.
    static func toWireRow(_ row: [String: Any?]) -> [String: Any?] {
        var out: [String: Any?] = [:]
        for (key, value) in row {
            let wire = camelToSnake(key)
            guard !serverManagedColumns.contains(wire) else { continue }
            out[wire] = value
        }
        return out
    }

    /// Converts a pulled row (snake_case keys) into local shape (camelCase
    /// keys), dropping server-managed columns.
    static func toLocalRow(_ row: [String: Any?]) -> [String: Any?] {
        var out: [String: Any?] = [:]
        for (key, value) in row {
            guard !serverManagedColumns.contains(key) else { continue }
            out[snakeToCamel(key)] = value
        }
        return out
    }
}
