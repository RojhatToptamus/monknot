import Foundation
import XCTest

final class ApplicationSecurityContractTests: RepositoryContractTestCase {
    /// The scripts of an HTML file run, so nothing of Monknot's may be within their reach: its page
    /// script, its message handler and every call into the page use a content world of their own.
    func testHTMLPreviewKeepsMonknotsScriptOutOfThePagesReach() throws {
        let root = repositoryRoot
        let source = try String(
            contentsOf: root.appendingPathComponent("Sources/Monknot/Views/HTMLPreviewView.swift"),
            encoding: .utf8
        )

        XCTAssertTrue(source.contains("WKContentWorld.world(name:"))
        XCTAssertFalse(source.contains("in: .page"))
        XCTAssertFalse(source.contains("userContentController.add(context.coordinator, name:"))
        let calls = source.components(separatedBy: "evaluateJavaScript(").dropFirst()
        XCTAssertFalse(calls.isEmpty)
        for call in calls {
            XCTAssertTrue(call.prefix(160).contains("in: Self.world"), "Runs in the page's world: \(call.prefix(80))")
        }
    }
}
