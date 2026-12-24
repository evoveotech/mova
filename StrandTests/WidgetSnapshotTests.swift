import XCTest

final class WidgetSnapshotTests: XCTestCase {
    func testAltStoreProvisionedGroupWinsOverBuildTimeIdentifier() {
        let configured = "group.com.evoveo.mova.staging"
        let remapped = configured + ".TEAM123456"

        XCTAssertEqual(
            WidgetSnapshot.resolveSuiteName(infoDictionary: [
                "AppGroupIdentifier": configured,
                "ALTAppGroups": [remapped]
            ]),
            remapped
        )
    }

    func testXcodeBuildFallsBackToConfiguredGroup() {
        XCTAssertEqual(
            WidgetSnapshot.resolveSuiteName(infoDictionary: [
                "AppGroupIdentifier": "group.example.mova"
            ]),
            "group.example.mova"
        )
    }

    func testUnrelatedAltStoreGroupsDoNotOverrideConfiguredGroup() {
        XCTAssertEqual(
            WidgetSnapshot.resolveSuiteName(infoDictionary: [
                "AppGroupIdentifier": "group.example.mova",
                "ALTAppGroups": [
                    "group.example.first",
                    "group.example.second"
                ]
            ]),
            "group.example.mova"
        )
    }

    func testSingleProvisionedGroupIsUsableWithoutConfiguredIdentifier() {
        XCTAssertEqual(
            WidgetSnapshot.resolveSuiteName(infoDictionary: [
                "ALTAppGroups": ["group.example.mova.TEAM123456"]
            ]),
            "group.example.mova.TEAM123456"
        )
    }

    func testProvisionedProbeKeepsPrimaryWhenItOpens() {
        // Two unrelated ALTAppGroups leave the configured identifier as the declared winner; when
        // it opens, the probe must not substitute a candidate. (A SINGLE ALTAppGroups entry wins
        // outright — pinned by testSingleProvisionedGroupIsUsableWithoutConfiguredIdentifier.)
        XCTAssertEqual(
            WidgetSnapshot.resolveProvisionedSuiteName(infoDictionary: [
                "AppGroupIdentifier": "group.example.mova",
                "ALTAppGroups": ["group.example.first", "group.example.second"]
            ], canOpen: { _ in true }),
            "group.example.mova"
        )
    }

    func testProvisionedProbeFallsThroughToAnOpeningCandidate() {
        // The resolver's declared winner is unprovisioned, but a re-signer-granted candidate opens —
        // the silent-sideline case a `nil` suite used to hide.
        XCTAssertEqual(
            WidgetSnapshot.resolveProvisionedSuiteName(infoDictionary: [
                "AppGroupIdentifier": "group.example.mova",
                "ALTAppGroups": ["group.example.mova.TEAM123456"]
            ], canOpen: { $0.hasSuffix("TEAM123456") }),
            "group.example.mova.TEAM123456"
        )
    }

    func testProvisionedProbeReturnsPrimaryWhenNothingOpens() {
        XCTAssertEqual(
            WidgetSnapshot.resolveProvisionedSuiteName(infoDictionary: [
                "AppGroupIdentifier": "group.example.mova"
            ], canOpen: { _ in false }),
            "group.example.mova"
        )
    }

    func testProvisionedProbeDoesNotReprobeThePrimary() {
        var probed: [String] = []
        _ = WidgetSnapshot.resolveProvisionedSuiteName(infoDictionary: [
            "AppGroupIdentifier": "group.example.mova",
            "ALTAppGroups": ["group.example.mova"]
        ], canOpen: { probed.append($0); return false })
        XCTAssertEqual(probed.filter { $0 == "group.example.mova" }.count, 1)
    }

    func testRuntimeUnavailableSnapshotContainsNoDemoValues() {
        let snapshot = WidgetSnapshot.unavailable

        XCTAssertNil(snapshot.recovery)
        XCTAssertNil(snapshot.bpm)
        XCTAssertNil(snapshot.batteryPct)
        XCTAssertFalse(snapshot.bonded)
    }

    private func renderedSnapshot(updated: Date = Date(timeIntervalSince1970: 1_700_000_000)) -> WidgetSnapshot {
        WidgetSnapshot(recovery: 72, bpm: 58, batteryPct: 84, bonded: true, updated: updated,
                       effort: 38, rest: 81, hrv: 64, restingHr: 52,
                       effortDisplay: "38", effortWhoop: false)
    }

    func testRenderedContentFirstPublishAlwaysChanges() {
        XCTAssertTrue(WidgetSnapshot.renderedContentChanged(from: nil, to: renderedSnapshot()))
    }

    func testRenderedContentIgnoresTimestampOnlyChange() {
        let previous = renderedSnapshot()
        let next = renderedSnapshot(updated: previous.updated.addingTimeInterval(900))

        XCTAssertFalse(WidgetSnapshot.renderedContentChanged(from: previous, to: next))
    }

    func testRenderedContentDetectsLiveFieldChange() {
        let previous = renderedSnapshot()
        var next = previous
        next.bpm = 59

        XCTAssertTrue(WidgetSnapshot.renderedContentChanged(from: previous, to: next))
    }

    func testRenderedContentDetectsScoreFieldChange() {
        let previous = renderedSnapshot()
        var next = previous
        next.rest = 82

        XCTAssertTrue(WidgetSnapshot.renderedContentChanged(from: previous, to: next))
    }

    func testLiveUpdateReusesSnapshotWithinSameLocalDay() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let previous = renderedSnapshot(updated: Date(timeIntervalSince1970: 1_700_000_000))
        let oneHourLater = previous.updated.addingTimeInterval(3_600)

        XCTAssertFalse(WidgetSnapshot.liveUpdateRequiresFullBuild(
            previous: previous, now: oneHourLater, calendar: calendar))
    }

    func testLiveUpdateRequiresFullBuildAfterLocalDayRollover() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let previous = renderedSnapshot(updated: Date(timeIntervalSince1970: 1_700_000_000))
        let nextDay = previous.updated.addingTimeInterval(86_400)

        XCTAssertTrue(WidgetSnapshot.liveUpdateRequiresFullBuild(
            previous: previous, now: nextDay, calendar: calendar))
        XCTAssertTrue(WidgetSnapshot.liveUpdateRequiresFullBuild(
            previous: nil, now: nextDay, calendar: calendar))
    }
}
