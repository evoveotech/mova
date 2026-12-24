import XCTest

/// Guards the bug_report.yml structure the in-app report flow relies on (spec section 5.5). This is a
/// text-level structural check (we ship no YAML parser in the app target): it asserts the importer source
/// options, the reworked attach guidance and the attach checkbox are all present, so a hand-edit can't
/// silently break the report flow.
final class BugReportTemplateTests: XCTestCase {

    private func templateText() -> String {
        // The repo root is two levels above StrandTests at build time; resolve from this file.
        let here = URL(fileURLWithPath: #filePath)
        let repoRoot = here.deletingLastPathComponent().deletingLastPathComponent()
        let yml = repoRoot.appendingPathComponent(".github/ISSUE_TEMPLATE/bug_report.yml")
        return (try? String(contentsOf: yml, encoding: .utf8)) ?? ""
    }

    func testSourceDropdownGainsImporters() {
        let t = templateText()
        for label in ["Oura import", "Fitbit import", "Garmin import",
                      "Xiaomi import", "FIT / GPX / TCX import"] {
            XCTAssertTrue(t.contains(label), "missing source importer: \(label)")
        }
    }

    func testLogTextareaTellsToAttachZipNotPaste() {
        let t = templateText()
        XCTAssertTrue(t.contains("Attach your exported"))
        XCTAssertTrue(t.contains("Do NOT paste the whole log inline"))
    }

    func testAttachZipCheckboxPresent() {
        let t = templateText()
        XCTAssertTrue(t.contains("I attached my exported MOVA"))
        XCTAssertTrue(t.contains("not a screenshot of the Live screen"))
    }
}
