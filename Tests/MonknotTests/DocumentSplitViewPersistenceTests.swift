import XCTest
@testable import MonknotCore

final class DocumentSplitViewPersistenceTests: XCTestCase {
    func testStorageKeyUsesStablePathHash() {
        let path = "/tmp/workspace/notes/todo.md"
        let key = DocumentSplitViewPersistence.storageKey(forDocumentPath: path)
        XCTAssertTrue(key.hasPrefix("Monknot.markdownSplitView."))
        XCTAssertEqual(
            DocumentSplitViewPersistence.pathHash(path),
            DocumentSplitViewPersistence.pathHash(path + "/")
        )
    }

    func testEachDocumentKeepsItsOwnSplitAndRatio() {
        let defaults = IsolatedUserDefaults(prefix: "DocumentSplitViewPersistenceTests")
        for (path, isEnabled, ratio) in [("/tmp/first.md", true, 0.62), ("/tmp/second.md", false, 0.33)] {
            DocumentSplitViewPersistence.setEnabled(isEnabled, forDocumentPath: path, defaults: defaults.userDefaults)
            DocumentSplitViewPersistence.setSourcePaneRatio(ratio, forDocumentPath: path, defaults: defaults.userDefaults)
        }
        for (path, isEnabled, ratio) in [("/tmp/first.md", true, 0.62), ("/tmp/second.md", false, 0.33)] {
            XCTAssertEqual(DocumentSplitViewPersistence.isEnabled(forDocumentPath: path, defaults: defaults.userDefaults), isEnabled, path)
            XCTAssertEqual(DocumentSplitViewPersistence.sourcePaneRatio(forDocumentPath: path, defaults: defaults.userDefaults), ratio, accuracy: 0.001, path)
        }
    }

    func testDefaultSplitValuesDoNotCreatePerDocumentKeys() {
        let defaultsFixture = IsolatedUserDefaults(prefix: "DocumentSplitViewPersistenceTests")
        let defaults = defaultsFixture.userDefaults

        let path = "/tmp/default.md"
        DocumentSplitViewPersistence.setEnabled(false, forDocumentPath: path, defaults: defaults)
        DocumentSplitViewPersistence.setSourcePaneRatio(
            DocumentSplitViewPersistence.defaultSourcePaneRatio,
            forDocumentPath: path,
            defaults: defaults
        )

        XCTAssertNil(defaults.object(forKey: DocumentSplitViewPersistence.storageKey(forDocumentPath: path)))
        XCTAssertNil(defaults.object(forKey: DocumentSplitViewPersistence.ratioStorageKey(forDocumentPath: path)))
    }

    /// The one setting earlier versions had for all documents holds until a document has its own.
    func testTheEarlierSettingHoldsUntilADocumentHasItsOwn() {
        let fixture = IsolatedUserDefaults(prefix: "DocumentSplitViewPersistenceTests")
        let defaults = fixture.userDefaults
        defaults.set(true, forKey: "Monknot.markdownSplitView")
        XCTAssertTrue(DocumentSplitViewPersistence.isEnabled(forDocumentPath: "/tmp/new.md", defaults: defaults))

        DocumentSplitViewPersistence.setEnabled(false, forDocumentPath: "/tmp/own.md", defaults: defaults)
        XCTAssertFalse(DocumentSplitViewPersistence.isEnabled(forDocumentPath: "/tmp/own.md", defaults: defaults))
        XCTAssertTrue(DocumentSplitViewPersistence.isEnabled(forDocumentPath: "/tmp/new.md", defaults: defaults))
    }

    /// A renamed document takes its split and ratio along, and one that stored nothing stores nothing.
    func testARenameTakesTheSplitAndRatioAlong() {
        let fixture = IsolatedUserDefaults(prefix: "DocumentSplitViewPersistenceTests")
        let defaults = fixture.userDefaults
        let (old, new) = ("/tmp/workspace/old-name.md", "/tmp/workspace/new-name.md")
        DocumentSplitViewPersistence.setEnabled(true, forDocumentPath: old, defaults: defaults)
        DocumentSplitViewPersistence.setSourcePaneRatio(0.58, forDocumentPath: old, defaults: defaults)

        DocumentSplitViewPersistence.remapDocumentPath(from: old, to: new, defaults: defaults)
        DocumentSplitViewPersistence.remapDocumentPath(from: "/tmp/missing.md", to: "/tmp/renamed.md", defaults: defaults)

        XCTAssertTrue(DocumentSplitViewPersistence.isEnabled(forDocumentPath: new, defaults: defaults))
        XCTAssertEqual(DocumentSplitViewPersistence.sourcePaneRatio(forDocumentPath: new, defaults: defaults), 0.58, accuracy: 0.001)
        for path in [old, "/tmp/renamed.md"] {
            XCTAssertNil(defaults.object(forKey: DocumentSplitViewPersistence.storageKey(forDocumentPath: path)), path)
            XCTAssertNil(defaults.object(forKey: DocumentSplitViewPersistence.ratioStorageKey(forDocumentPath: path)), path)
        }
    }

    func testSplitRatioClampsToSupportedRange() {
        XCTAssertEqual(DocumentSplitViewPersistence.clampedSourcePaneRatio(0.1), DocumentSplitViewPersistence.minSourcePaneRatio, accuracy: 0.001)
        XCTAssertEqual(DocumentSplitViewPersistence.clampedSourcePaneRatio(0.95), DocumentSplitViewPersistence.maxSourcePaneRatio, accuracy: 0.001)
    }
}
