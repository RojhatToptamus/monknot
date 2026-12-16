import XCTest
@testable import MonknotCore

final class MarkdownOutlineParserTests: XCTestCase {
    func testParsesATXHeadingsWithLineNumbers() {
        let markdown = """
        # Title

        Body
        ## Details
        #### Deep
        """

        let items = MarkdownOutlineParser().parse(markdown)

        XCTAssertEqual(items.map(\.title), ["Title", "Details", "Deep"])
        XCTAssertEqual(items.map(\.level), [1, 2, 4])
        XCTAssertEqual(items.map { $0.location.line }, [1, 4, 5])
    }

    /// The outline shows a heading as the page does, without its Markdown.
    func testTitlesReadAsTheyRender() {
        for (heading, title) in [
            ("# C#", "C#"),
            ("## Title ###", "Title"),
            ("### Keep###Together", "Keep###Together"),
            ("# **Bold** and *italic*", "Bold and italic"),
            ("# **Bold _nested_**", "Bold nested"),
            ("## `Code` [Link](https://example.com)", "Code Link"),
            ("### ![Alt](image.png)", "Alt"),
            ("## [A **bold** label](https://example.com/a.md) ![Alt image](assets/img.png)", "A bold label Alt image"),
            ("### `code` and ~~strike~~", "code and strike"),
            (#"## Keep C:\Users\Name and \[brackets\]"#, #"Keep C:\Users\Name and [brackets]"#),
        ] {
            XCTAssertEqual(MarkdownOutlineParser().parse(heading).map(\.title), [title], heading)
        }
    }

    func testLinesInAFenceAreNoHeadings() {
        for (name, markdown, lines) in [
            ("a fence", "# Real\n\n```swift\n# Not one\n```\n\n## Visible", [1, 7]),
            ("a longer fence, closed only by its own length", "# Real\n````swift\n## Not one\n```\n## Nor this\n````\n## Visible", [1, 7]),
            ("tildes and CRLF", "# Real\r\n~~~\r\n## Not one\r\n~~~\r\n## Visible\r\n", [1, 5]),
        ] {
            let items = MarkdownOutlineParser().parse(markdown)
            XCTAssertEqual(items.map(\.title), ["Real", "Visible"], name)
            XCTAssertEqual(items.map(\.location.line), lines, name)
        }
    }
}
