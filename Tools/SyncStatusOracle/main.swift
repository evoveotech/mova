import Foundation

// SyncStatusOracle — the spec-035 parity oracle generator.
//
// Prints the canonical lines for the `SyncStreamCatalog` + `SyncStreamClassifier`
// pure twins over a fixed input spread. The stdout is pasted verbatim as the
// expected literal in `android/app/src/test/java/com/mova/sync/SyncStreamSwiftOracleTest.kt`
// — regenerate with:
//     swiftc -O Strand/Sync/SyncStreamStatus.swift Tools/SyncStatusOracle/main.swift \
//         -o /tmp/sync-status-oracle && /tmp/sync-status-oracle
// Never edit the Kotlin literal to make it pass.
//
// The file under test is the app-target twin — NOT copied into this tool; the
// compile line above pulls it in directly so the oracle can never drift from
// what ships.

// MARK: - Catalog dump

for stream in SyncStreamCatalog.all {
    print("catalog:\(stream.id)=\(stream.tables.joined(separator: ","))")
}
let sorted = SyncStreamCatalog.all.flatMap(\.tables).sorted()
print("tables=\(sorted.joined(separator: ","))")

// MARK: - errorTable

for entry in [
    "upload:hr_sample:HTTP 429",
    "pull:sleep_session:timeout",
    "hot-pull:workout:HTTP 500",
    "bare message",
    "upload:",
    "upload::x",
    "nocolon",
    "pull:metric_series:quota exceeded: retry later",
] {
    print("err:\(entry)=\(SyncStreamClassifier.errorTable(entry) ?? "nil")")
}

// MARK: - classify matrix

func line(_ id: String, _ i: SyncStreamInputs) {
    let s = SyncStreamClassifier.classify(id: id, i)
    let reason = s.pendingReason?.rawValue ?? "-"
    let rows = s.serverRows.map(String.init) ?? "nil"
    print("case:\(id)=\(s.state.rawValue):\(reason):\(rows):\(s.lastPulledAt):\(s.error ?? "nil")")
}

// attention — a member error outranks everything
line("heart", SyncStreamInputs(pullHighwater: 100, everSynced: true,
    serverRows: 5, serverUpdatedAt: 90, hasPendingUpload: false,
    error: "upload:hr_sample:HTTP 429"))
// serverNewer — snapshot ahead of pull highwater
line("sleep", SyncStreamInputs(pullHighwater: 100, everSynced: true,
    serverRows: 12, serverUpdatedAt: 200, hasPendingUpload: false, error: nil))
// localNewer — unsent local rows
line("body", SyncStreamInputs(pullHighwater: 100, everSynced: true,
    serverRows: 3, serverUpdatedAt: 100, hasPendingUpload: true, error: nil))
// error beats pending
line("vitals", SyncStreamInputs(pullHighwater: 0, everSynced: false,
    serverRows: 7, serverUpdatedAt: 50, hasPendingUpload: true,
    error: "pull:battery:HTTP 500"))
// serverNewer beats localNewer (first match wins)
line("scores", SyncStreamInputs(pullHighwater: 10, everSynced: true,
    serverRows: nil, serverUpdatedAt: 20, hasPendingUpload: true, error: nil))
// neverSynced — no watermarks, no snapshot rows, nothing pending
line("lift", SyncStreamInputs(pullHighwater: 0, everSynced: false,
    serverRows: 0, serverUpdatedAt: nil, hasPendingUpload: false, error: nil))
// neverSynced without any snapshot at all
line("journal", SyncStreamInputs(pullHighwater: 0, everSynced: false,
    serverRows: nil, serverUpdatedAt: nil, hasPendingUpload: false, error: nil))
// neverSynced → pending(localNewer) when local rows wait (data exists locally)
line("body", SyncStreamInputs(pullHighwater: 0, everSynced: false,
    serverRows: 0, serverUpdatedAt: nil, hasPendingUpload: true, error: nil))
// synced — everything clean, snapshot present
line("activity", SyncStreamInputs(pullHighwater: 300, everSynced: true,
    serverRows: 42, serverUpdatedAt: 300, hasPendingUpload: false, error: nil))
// synced — no snapshot this session, still fine
line("devices", SyncStreamInputs(pullHighwater: 0, everSynced: true,
    serverRows: nil, serverUpdatedAt: nil, hasPendingUpload: false, error: nil))
// synced — server has rows and pull caught up exactly (boundary: not newer)
line("workouts", SyncStreamInputs(pullHighwater: 500, everSynced: true,
    serverRows: 9, serverUpdatedAt: 500, hasPendingUpload: false, error: nil))
// pending(serverNewer) — never pulled but server holds rows (second device)
line("system", SyncStreamInputs(pullHighwater: 0, everSynced: false,
    serverRows: 2, serverUpdatedAt: 42, hasPendingUpload: false, error: nil))
