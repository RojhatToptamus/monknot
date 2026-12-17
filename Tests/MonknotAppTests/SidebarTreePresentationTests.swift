import Foundation
import MonknotCore
import XCTest
@testable import MonknotApp

final class SidebarTreePresentationTests: XCTestCase {
    func testCompactsOnlyConsecutiveSingleFolderChains() {
        let file = SidebarNode(
            id: "/workspace/src/main/java/com/example/project/App.java",
            url: URL(fileURLWithPath: "/workspace/src/main/java/com/example/project/App.java"),
            name: "App.java",
            relativePath: "src/main/java/com/example/project/App.java",
            kind: .file
        )
        let project = folder("project", path: "src/main/java/com/example/project", children: [file])
        let example = folder("example", path: "src/main/java/com/example", children: [project])
        let com = folder("com", path: "src/main/java/com", children: [example])
        let java = folder("java", path: "src/main/java", children: [com])
        let main = folder("main", path: "src/main", children: [java])
        let test = folder("test", path: "src/test", children: [])
        let src = folder("src", path: "src", children: [main, test])
        let expanded = Set([src, main, java, com, example, project].map(\.id))

        let visible = SidebarTreePresentation.visibleNodes(
            from: [src],
            expandedFolderIDs: expanded
        )

        XCTAssertEqual(visible.map(\.displayName), [
            "src",
            "main/java/com/example/project",
            "App.java",
            "test",
        ])
        XCTAssertEqual(visible.map(\.depth), [0, 1, 2, 1])
        XCTAssertEqual(visible[1].node.id, main.id)
        XCTAssertEqual(visible[1].dropTargetNode.id, project.id)
        XCTAssertEqual(visible[1].folderNodeIDs, [main.id, java.id, com.id, example.id, project.id])
    }

    func testCollapsedCompactPathKeepsItsUnderlyingHierarchyAndCanExpandAsOneRow() {
        let leaf = folder("example", path: "java/com/example", children: [])
        let com = folder("com", path: "java/com", children: [leaf])
        let java = folder("java", path: "java", children: [com])

        let collapsed = SidebarTreePresentation.visibleNodes(
            from: [java],
            expandedFolderIDs: []
        )

        XCTAssertEqual(collapsed.count, 1)
        XCTAssertEqual(collapsed[0].displayName, "java/com/example")
        XCTAssertFalse(collapsed[0].isExpanded(in: []))
        XCTAssertEqual(collapsed[0].node.children?.first?.id, com.id)

        let expandedIDs = Set(collapsed[0].folderNodeIDs)
        XCTAssertTrue(collapsed[0].isExpanded(in: expandedIDs))
    }

    /// Recents shows whole rows only, at most five and at most a third of the sidebar, counting the
    /// 2 pt between them, and reserves no blank ones.
    func testRecentsShowsWholeRowsWithinItsShareOfTheSidebar() {
        for (entries, sidebarHeight, rows) in [
            (8, 800.0, 5), (8, 600, 5), (8, 240, 2), (2, 800, 2), (0, 800, 0),
            // 0.34 × 470 = 159.8 holds five rows and their four gaps (158); 0.34 × 460 = 156.4 does not.
            (8, 470, 5), (8, 460, 4),
        ] {
            let label = "\(entries) entries in \(sidebarHeight)"
            XCTAssertEqual(SidebarRecentDocumentsLayoutPolicy.visibleRowCount(
                entryCount: entries, availableSidebarHeight: sidebarHeight, rowHeight: 30, rowSpacing: 2
            ), rows, label)
            XCTAssertEqual(SidebarRecentDocumentsLayoutPolicy.viewportHeight(
                entryCount: entries, availableSidebarHeight: sidebarHeight, rowHeight: 30, rowSpacing: 2
            ), CGFloat(rows * 30 + max(0, rows - 1) * 2), label)
        }
    }

    private func folder(_ name: String, path: String, children: [SidebarNode]) -> SidebarNode {
        SidebarNode(
            id: "/workspace/\(path)",
            url: URL(fileURLWithPath: "/workspace/\(path)"),
            name: name,
            relativePath: path,
            kind: .folder,
            children: children
        )
    }
}
