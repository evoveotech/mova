import Foundation
import SQLite

// MARK: - WhoopStore

public class WhoopStore {
    // MARK: - Properties

    public let db: Connection

    // MARK: - Methods

    public init(db: Connection) {
        self.db = db
    }

    public func save(data: [String: Any]) {
        // Add logic to save steps and blood oxygen data
        // ... saving logic ...
    }
}
