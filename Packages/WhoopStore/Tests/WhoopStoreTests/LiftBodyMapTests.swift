import XCTest
import GRDB
@testable import WhoopStore

/// The Muscles screen's shared shape table (spec 034) and its window read.
///
/// The shape assertions are the geometric invariants BOTH renderers rely on — the Kotlin twin's
/// `LiftBodyMapTest` asserts the same list, so a table edited on one side and not the other fails
/// here before it can paint two different bodies.
final class LiftBodyMapTests: XCTestCase {

    /// Every coordinate and radius must sit inside the figure's normalised box, on both sides —
    /// a shape that escapes is a rendering bug with no crash to catch it.
    func testEveryShapeStaysInsideTheFigure() {
        for side in LiftBodySide.allCases {
            for region in LiftBodyMap.regions(on: side) {
                let s = region.shape
                XCTAssertGreaterThanOrEqual(s.dx, 0, "\(side)")
                XCTAssertLessThanOrEqual(s.dx + s.rx, 0.5, "\(side): \(region.muscle?.rawValue ?? "base") off edge")
                XCTAssertGreaterThan(s.cy - s.ry, 0)
                XCTAssertLessThan(s.cy + s.ry, 1)
            }
        }
    }

    /// The side lists are what the Front/Back toggle paints. Both must cover the muscles a user
    /// expects to see light — and every `LiftMuscle` must appear on AT LEAST one side, or it can
    /// credit work the figure can never show.
    func testSideCoverage() {
        let front = Set(LiftBodyMap.regions(on: .front).compactMap(\.muscle))
        let back = Set(LiftBodyMap.regions(on: .back).compactMap(\.muscle))
        XCTAssertTrue(front.isSuperset(of: [.chest, .frontDelts, .sideDelts, .biceps, .forearms,
                                          .abs, .obliques, .quads, .adductors, .calves]))
        XCTAssertTrue(back.isSuperset(of: [.lats, .upperBack, .traps, .rearDelts, .triceps,
                                           .lowerBack, .glutes, .hamstrings, .calves]))
        XCTAssertEqual(front.union(back), Set(LiftMuscle.ordered),
                       "every muscle must be drawable on at least one side")
    }

    /// The muscles a side can light, filtered into `LiftMuscle.ordered` order — the row
    /// list the screen sorts against — must stay a subsequence of declaration order.
    func testMuscleListIsInDeclarationOrder() {
        for side in LiftBodySide.allCases {
            let lit = Set(LiftBodyMap.regions(on: side).compactMap(\.muscle))
            let positions = LiftMuscle.ordered.filter(lit.contains)
                .map { m in LiftMuscle.ordered.firstIndex(of: m)! }
            XCTAssertEqual(positions, positions.sorted())
        }
    }

    /// Structural shapes exist (the figure reads as a body even with nothing lit) and they are
    /// FIRST in draw order, so a muscle shape is never covered by the base it sits on.
    func testBaseShapesDrawFirst() {
        for side in LiftBodySide.allCases {
            let regions = LiftBodyMap.regions(on: side)
            XCTAssertTrue(regions.contains { $0.muscle == nil })
            let lastBase = regions.lastIndex { $0.muscle == nil }!
            XCTAssertTrue(regions[..<lastBase].allSatisfy { $0.muscle == nil })
        }
    }
}

final class LiftWindowSetsTests: XCTestCase {

    private func path() -> String {
        NSTemporaryDirectory() + "lift-window-\(UUID().uuidString).sqlite"
    }

    /// The muscle map reads ACROSS owners and import lanes — a session's namespace says where it
    /// lives, not whose body did the work — and drops warm-ups, unperformed sets, and sessions
    /// outside the window.
    func testWindowSetsReadsAcrossOwnersAndFilters() async throws {
        let path = path()
        defer { try? FileManager.default.removeItem(atPath: path) }
        let store = try await WhoopStore(path: path)
        try await store.syncWrite { db in
            // Two owners' sessions inside the window + one outside it + one imported.
            try db.execute(sql: """
                INSERT INTO liftSession (id, deviceId, startTs, endTs, sport, importKey)
                VALUES
                  ('a', 'dev1', 1000, 2000, 'Strength', ''),
                  ('b', 'hevy-import', 1500, 2500, 'Strength', 'hevy:1'),
                  ('c', 'dev1', 5000, 6000, 'Strength', ''),
                  ('outside', 'dev1', 10, 20, 'Strength', '');
                INSERT INTO liftSet (id, deviceId, sessionId, ord, exercise, setIndex,
                                     primaryMuscle, reps, weightKg, isWarmup)
                VALUES
                  ('a0', 'dev1', 'a', 0, 'Bench Press', 1, 'chest', 8, 80, 0),
                  ('a1', 'dev1', 'a', 1, 'Bench Press', 2, 'chest', 0, 80, 0),
                  ('a2', 'dev1', 'a', 2, 'Bench Press', 3, 'chest', 12, 20, 1),
                  ('b0', 'hevy-import', 'b', 0, 'Squat', 1, 'quads', 5, 100, 0),
                  ('c0', 'dev1', 'c', 0, 'Row', 1, NULL, 6, 60, 0),
                  ('o0', 'dev1', 'outside', 0, 'Press', 1, 'frontDelts', 8, 40, 0);
                """)
        }

        let rows = try await store.liftWindowSets(fromTs: 500, toTs: 3000)
        // a0 + b0 only: a1 is zero-reps (not performed), a2 is a warm-up, c's session is past
        // the window, 'outside' is before it.
        XCTAssertEqual(rows.map(\.id), ["a0", "b0"])
        XCTAssertEqual(rows.map(\.primaryMuscle), [.chest, .quads])
        XCTAssertEqual(rows.map(\.exercise), ["Bench Press", "Squat"])
    }

    /// Session order, then set order — the rollup doesn't care, but a stable order keeps the
    /// screen's list deterministic and the Kotlin DAO honest.
    func testWindowSetsOrder() async throws {
        let path = path()
        defer { try? FileManager.default.removeItem(atPath: path) }
        let store = try await WhoopStore(path: path)
        try await store.syncWrite { db in
            try db.execute(sql: """
                INSERT INTO liftSession (id, deviceId, startTs, endTs, sport)
                VALUES ('late', 'dev', 2000, 3000, 'Strength'),
                       ('early', 'dev', 1000, 1500, 'Strength');
                INSERT INTO liftSet (id, deviceId, sessionId, ord, exercise, setIndex, reps)
                VALUES ('e1', 'dev', 'early', 1, 'Squat', 2, 5),
                       ('e0', 'dev', 'early', 0, 'Squat', 1, 5),
                       ('l0', 'dev', 'late', 0, 'Bench Press', 1, 5);
                """)
        }
        let rows = try await store.liftWindowSets(fromTs: 0, toTs: 10_000)
        XCTAssertEqual(rows.map(\.id), ["e0", "e1", "l0"])
    }
}
