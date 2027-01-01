import Foundation

/// Spec 037 — guided device migration / reinstall restore.
///
/// A deep pass drains the account's server copy regardless of WHO drives it —
/// sign-in fires it, the scheduler fires it, a manual "Sync now" fires it. The
/// per-instance `restoring` meter on `HostedSyncStore` only sees passes that
/// instance ran, so the onboarding restore stage (which owns a fresh store)
/// would be blind to a drain the scheduler already started. This file adds a
/// shared snapshot in UserDefaults — the cursor store's precedent: timestamps
/// and row counts are not sensitive — that EVERY deep pass writes, plus the
/// pure classifier that turns it into the phases the UI renders.
///
/// Mirrored on Android by `android/…/sync/RestoreProgress.kt` (SharedPreferences
/// backend — the controller is a singleton there, but SyncWorker drains bypass
/// it too, so the shared snapshot is needed on both sides).

/// Point-in-time drain state as persisted. `active`/`pulled`/`expected`/
/// `updatedAt` describe the in-flight pass; `finishedAt`/`lastPulled`/
/// `lastErrorCount`/`lastError` describe the most recent completed one.
struct RestoreSnapshot: Equatable {
    var active: Bool = false
    var pulled: Int = 0
    var expected: Int = 0
    var updatedAt: TimeInterval = 0
    var finishedAt: TimeInterval = 0
    var lastPulled: Int = 0
    var lastErrorCount: Int = 0
    var lastError: String? = nil

    static let empty = RestoreSnapshot()
}

/// UserDefaults-backed snapshot writer/reader. All writes run under a lock —
/// deep pulls fan out across `pullLanes` task-group lanes, so `advance` is a
/// locked read-modify-write, not a lost-update race.
final class RestoreProgressStore {
    static let shared = RestoreProgressStore()

    private let defaults: UserDefaults
    private let lock = NSLock()

    init(defaults: UserDefaults = .standard) { self.defaults = defaults }

    private enum K {
        static let active = "mova_restore_active"
        static let pulled = "mova_restore_pulled"
        static let expected = "mova_restore_expected"
        static let updatedAt = "mova_restore_updated_at"
        static let finishedAt = "mova_restore_finished_at"
        static let lastPulled = "mova_restore_last_pulled"
        static let lastErrorCount = "mova_restore_last_errors"
        static let lastError = "mova_restore_last_error"
    }

    /// Deep pass start. `expected` is the server's reported total row count —
    /// 0 means the status fetch didn't happen or failed and the meter renders
    /// indeterminate.
    func begin(expected: Int) {
        lock.lock()
        defaults.set(true, forKey: K.active)
        defaults.set(0, forKey: K.pulled)
        defaults.set(expected, forKey: K.expected)
        defaults.set(Date().timeIntervalSince1970, forKey: K.updatedAt)
        lock.unlock()
    }

    /// One pulled page applied.
    func advance(_ rows: Int) {
        lock.lock()
        defaults.set(defaults.integer(forKey: K.pulled) + rows, forKey: K.pulled)
        defaults.set(Date().timeIntervalSince1970, forKey: K.updatedAt)
        lock.unlock()
    }

    /// Pass end — keeps `pulled`/`expected` untouched so a UI reading the
    /// snapshot between drain end and observation can still show the final
    /// count; `active` alone flips.
    func finish(pulled: Int, errorCount: Int, firstError: String?) {
        lock.lock()
        defaults.set(false, forKey: K.active)
        defaults.set(Date().timeIntervalSince1970, forKey: K.finishedAt)
        defaults.set(pulled, forKey: K.lastPulled)
        defaults.set(errorCount, forKey: K.lastErrorCount)
        defaults.set(firstError, forKey: K.lastError)
        lock.unlock()
    }

    func snapshot() -> RestoreSnapshot {
        lock.lock()
        defer { lock.unlock() }
        return RestoreSnapshot(
            active: defaults.bool(forKey: K.active),
            pulled: defaults.integer(forKey: K.pulled),
            expected: defaults.integer(forKey: K.expected),
            updatedAt: defaults.double(forKey: K.updatedAt),
            finishedAt: defaults.double(forKey: K.finishedAt),
            lastPulled: defaults.integer(forKey: K.lastPulled),
            lastErrorCount: defaults.integer(forKey: K.lastErrorCount),
            lastError: defaults.string(forKey: K.lastError)
        )
    }

    func clear() {
        lock.lock()
        for key in [K.active, K.pulled, K.expected, K.updatedAt, K.finishedAt,
                    K.lastPulled, K.lastErrorCount, K.lastError] {
            defaults.removeObject(forKey: key)
        }
        lock.unlock()
    }
}

/// What a restore surface renders. `expected == 0` under `.running` means the
/// meter is indeterminate; `.done(pulled: 0)` is the "account held nothing"
/// branch, not a failure.
enum RestorePhase: Equatable {
    case idle
    case running(pulled: Int, expected: Int)
    case done(pulled: Int, errorCount: Int)
    case failed(message: String)
}

/// Snapshot → phase. Pure: identical inputs must classify identically on both
/// platforms (mirrored unit tests pin the case table). `since` scopes the
/// "done" branch to passes that finished after the surface appeared — a stale
/// completion from an earlier session must not masquerade as this restore.
enum RestoreProgressClassifier {
    /// Drain pages land every few seconds; no `updatedAt` write for this long
    /// means the owning pass died (app killed, worker cancelled) — a stale
    /// `active` flag must not pin the UI on "running" forever.
    static let staleAfterSeconds: TimeInterval = 120

    static func classify(snapshot s: RestoreSnapshot,
                         now: TimeInterval,
                         since: TimeInterval) -> RestorePhase {
        if s.active && now - s.updatedAt < staleAfterSeconds {
            return .running(pulled: s.pulled, expected: s.expected)
        }
        guard s.finishedAt > 0, s.finishedAt >= since else { return .idle }
        if s.lastPulled == 0 && s.lastErrorCount > 0 {
            return .failed(message: s.lastError ?? "")
        }
        return .done(pulled: s.lastPulled, errorCount: s.lastErrorCount)
    }
}
