import Foundation
import XCTest
@testable import MonknotCore

/// What writing assistance never checks or completes: code, link addresses, URLs, HTML, front matter
/// and Markdown's own marks. The prose around them stays editable.
final class FlowProtectedRangeTests: XCTestCase {
    private let service = FlowProtectedRangeService()

    private struct Row {
        let name: String
        let text: String
        /// Parts that must be protected whole, and parts no protected range may touch.
        var protected: [String] = []
        var editable: [String] = []
        /// Every protected range, where the test says exactly what they are.
        var exactly: [String]?
        var modes: [FlowSourceMode] = [.markdown]
    }

    private func check(_ rows: [Row], file: StaticString = #filePath, line: UInt = #line) {
        for row in rows {
            let source = row.text as NSString
            for mode in row.modes {
                let ranges = service.protectedRanges(in: row.text, mode: mode)
                if let exactly = row.exactly {
                    XCTAssertEqual(ranges.map(source.substring(with:)), exactly, "\(row.name) (\(mode))", file: file, line: line)
                }
                for part in row.protected {
                    let range = source.range(of: part)
                    XCTAssertNotEqual(range.location, NSNotFound, "\(row.name) has no “\(part)”", file: file, line: line)
                    XCTAssertTrue(
                        ranges.contains { NSIntersectionRange($0, range).length == range.length },
                        "\(row.name) (\(mode)): “\(part)” is not protected",
                        file: file, line: line
                    )
                }
                for part in row.editable {
                    let range = source.range(of: part)
                    XCTAssertNotEqual(range.location, NSNotFound, "\(row.name) has no “\(part)”", file: file, line: line)
                    XCTAssertFalse(
                        ranges.contains { NSIntersectionRange($0, range).length > 0 },
                        "\(row.name) (\(mode)): “\(part)” is not editable",
                        file: file, line: line
                    )
                }
            }
        }
    }

    func testFrontMatterIsProtectedOnlyAtTheStart() {
        check([
            Row(name: "YAML, and rules further down", text: "---\ntitle: Draft\ntags: [flow]\n---\nEditable prose.\n\n---\nNot front matter.\n---",
                exactly: ["---\ntitle: Draft\ntags: [flow]\n---\n", "---", "---"]),
            Row(name: "YAML still being typed", text: "---\ntitle: Draft\nunfinished metadata", exactly: ["---\ntitle: Draft\nunfinished metadata"]),
            Row(name: "a rule above prose", text: "---\nOrdinary prose continues.\nMore prose.", editable: ["Ordinary prose continues."], exactly: ["---"]),
            Row(name: "one root scalar", text: "---\nOrdinary root scalar\n---\nEditable after front matter.",
                protected: ["---\nOrdinary root scalar\n---\n"], editable: ["Editable after front matter."]),
            Row(name: "a root list closed by dots", text: "---\n- first\n- second\n...\nEditable prose.",
                protected: ["---\n- first\n- second\n...\n"], editable: ["Editable prose."]),
            Row(name: "TOML", text: "+++\ntitle = \"Draft\"\n[flow]\nenabled = true\n+++\nEditable prose.",
                exactly: ["+++\ntitle = \"Draft\"\n[flow]\nenabled = true\n+++\n"]),
            Row(name: "an HTML tag in a value", text: "---\ntitle: \"<pre>\"\n---\nEditable after front matter.", editable: ["Editable after front matter."]),
        ])
    }

    func testCodeIsProtectedAndTheProseAroundItIsNot() {
        check([
            Row(name: "a closed fence and an open one", text: "Before.\n\n```swift\nlet value = 1\n````\n\nBetween.\n\n~~~text\nunfinished",
                exactly: ["```swift\nlet value = 1\n````\n", "~~~text\nunfinished"]),
            Row(name: "fences in a quote and in a list in a quote",
                text: "> ~~~\n> quoted teh\n> ~~~\nEditable quote aftermath.\n\n> > 1. ```swift\n> >    let teh = 1\n> >    ```\nEditable nested aftermath.",
                protected: ["> ~~~\n> quoted teh\n> ~~~\n", "> > 1. ```swift\n> >    let teh = 1\n> >    ```\n"],
                editable: ["Editable quote aftermath.", "Editable nested aftermath."]),
            Row(name: "a fence ends with the quote it is in",
                text: "> ```\n> first quoted code\nOutside the first quote.\n> ```\n> second quoted code\n> ```\nAfter quoted blocks.",
                protected: ["first quoted code", "second quoted code"], editable: ["Outside the first quote.", "After quoted blocks."]),
            Row(name: "a fence ends with the list it is in",
                text: "- ```\n  first listed code\nOutside the first list.\n- ```\n  second listed code\n  ```\nAfter listed blocks.",
                protected: ["first listed code", "second listed code"], editable: ["Outside the first list.", "After listed blocks."]),
            Row(name: "a quote in a list", text: "- > ```\n  > listed quoted code\n  > ```\nEditable after list quote.",
                protected: ["listed quoted code"], editable: ["Editable after list quote."]),
            Row(name: "a quote in a list in a quote", text: "> - > ~~~\n>   > alternating container code\n>   > ~~~\nEditable after alternating containers.",
                protected: ["alternating container code"], editable: ["Editable after alternating containers."]),
            Row(name: "code spans", text: "Edit `one()` and ``a ` nested tick`` but not \\`escaped.", exactly: ["`one()`", "``a ` nested tick``", "\\`"]),
            Row(name: "a code span still being typed", text: "Type `teh", protected: ["`teh"]),
            Row(name: "an indented line that continues a paragraph", text: "Paragraph\n    continued prose", editable: ["continued prose"]),
            Row(name: "an indented line after a heading", text: "# Heading\n    let teh = 1\nEditable", protected: ["let teh = 1"], editable: ["Editable"]),
            Row(name: "an indented line alone", text: "    let value = 1", exactly: ["    let value = 1"]),
            Row(name: "indentation counts from the quote or list",
                text: ">     let quotedTeh = 1\n>     let quotedValue = 2\n> Ordinary quoted prose.\n\n- List item\n\n    ordinary list continuation prose\n-     let listedTeh = 2",
                protected: ["let quotedTeh = 1", "let quotedValue = 2", "let listedTeh = 2"],
                editable: ["Ordinary quoted prose.", "ordinary list continuation prose"]),
            Row(name: "link and HTML examples in code",
                text: "Inline `Open [[unfinished` editable after wikilink example.\nInline `[label](unfinished` editable after link example.\nInline `<pre>` example and `<!--` example. Editable after inline HTML.\n\n```markdown\nOpen [[unfinished\n[label](unfinished\n<pre>\n<!--\n```\nEditable after fenced examples.",
                editable: ["editable after wikilink example.", "editable after link example.", "Editable after inline HTML.", "Editable after fenced examples."]),
            Row(name: "an HTML tag in indented code", text: "    <pre>\nEditable after indented code.", editable: ["Editable after indented code."]),
        ])
    }

    func testMarkdownsOwnMarksAreProtectedAndTheTextTheyMarkIsNot() {
        check([
            Row(name: "a heading, bold and a link", text: "# **Editable** [label](Guide.md)", protected: ["#", "**", "[", "](", ")"], editable: ["Editable", "label"]),
            Row(name: "ordinary punctuation", text: "Wow! (ordinary_prose) uses #hashtags and a | pipe.", exactly: []),
            Row(name: "marks at the start of a line", text: "# Heading\n- [x] Task\n1. Item\n> Quote\n---",
                protected: ["#", "-", "[x]", "1.", ">", "---"], editable: ["Heading", "Task", "Item", "Quote"]),
            Row(name: "nested marks, a closing ATX run and long emphasis", text: ">   - [ ] # Nested heading ###\n****bold**** and café_culture",
                protected: [">", "-", "[ ]", "#", "###", "****"], editable: ["Nested heading", "bold", "café_culture"]),
            Row(name: "an empty quote line", text: "  \n>\nProse", protected: [">"], editable: ["Prose"]),
            Row(name: "a quote line with only a space", text: "  \n> \nProse", protected: [">"], editable: ["Prose"]),
            Row(name: "a table, and pipes in prose", text: "Name | Value\n--- | :---:\nOne | Two\n\nA | B | ordinary prose",
                protected: ["|", "--- | :---:"], editable: ["Name", "Two", "A | B | ordinary prose"]),
        ])
    }

    func testLinkAddressesAreProtectedAndLinkTextIsNot() {
        check([
            Row(name: "an address still being typed", text: "[label](docs/teh", protected: ["teh"]),
            Row(name: "a wikilink still being typed", text: "Open [[teh", protected: ["teh"]),
            Row(name: "a wikilink's alias still being typed", text: "Open [[target|unfinished alias", protected: ["unfinished alias"]),
            Row(name: "a wikilink with an alias", text: "See [[Daily Note#Plan|today's editable alias]] afterward.",
                protected: ["[[", "Daily Note#Plan", "|", "]]"], editable: ["today's editable alias", "afterward"]),
            Row(name: "no bracket opens it", text: "array](ordinary prose)", exactly: []),
            Row(name: "its bracket is escaped", text: #"\[label](ordinary prose)"#, exactly: [#"\["#]),
            Row(name: "brackets in the label", text: "[outer [inner]](docs/file.md)", protected: ["docs/file.md"]),
            Row(name: "parentheses in the address", text: "[label](docs/foo(bar).md)", protected: ["docs/foo(bar).md)"]),
            Row(name: "escaped parentheses in the address", text: #"[label](docs/foo\(bar\).md)"#, protected: [#"docs/foo\(bar\).md)"#]),
            Row(name: "every kind of workspace link", text: "[guide](docs/Guide.md) [[Daily Note#Plan|today]] ![cover](images/cover.png) [use][ref]\n\n[ref]: references/Source.md",
                protected: ["docs/Guide.md", "Daily Note#Plan", "images/cover.png", "references/Source.md"], editable: ["guide", "today", "cover"]),
            Row(name: "footnotes and references", text: "Use [^note] and [visible label][guide].\n\n[^note]: Footnote body stays editable.\n[guide]: Guide.md",
                protected: ["[^note]", "][guide]", "[^note]:", "[guide]:"], editable: ["visible label", "Footnote body stays editable."]),
            Row(name: "URLs", text: "Visit https://example.com/docs and <https://example.org/a?q=1>.", exactly: ["https://example.com/docs", "<https://example.org/a?q=1>"]),
            Row(name: "URLs still being typed", text: "https:// www.exa mailto:user@ user@example",
                protected: ["https://", "www.exa", "mailto:user@", "user@example"], modes: [.markdown, .plainText]),
            Row(name: "other schemes still being typed", text: "Open monknot:// obsidian:// ssh:// file:// then ordinary prose remains editable.",
                protected: ["monknot://", "obsidian://", "ssh://", "file://"], editable: ["then ordinary prose remains editable."], modes: [.markdown, .plainText]),
            Row(name: "plain text has no Markdown", text: "`code` [guide](Guide.md) <em>tag</em> https://example.com/path",
                exactly: ["https://example.com/path"], modes: [.plainText]),
        ])
    }

    func testHTMLTagsAndTheCodeInThemAreProtected() {
        check([
            Row(name: "tags and a comment", text: "<section data-label=\">\">Editable</section> and <!-- protected\ncomment --> prose.",
                exactly: ["<section data-label=\">\">", "</section>", "<!-- protected\ncomment -->"]),
            Row(name: "code elements", text: "<pre>teh <strong>code</strong></pre>\n<code>inline teh</code>",
                protected: ["teh <strong>code</strong>", "inline teh"]),
            Row(name: "only the element's own closing tag ends it", text: "<code>first </codeblock> still code</code> editable prose",
                protected: ["<code>first </codeblock> still code</code>"], editable: ["editable prose"]),
            Row(name: "an element whose name starts like one", text: "<code-example>editable</code-example> <code>protected</code>",
                protected: ["<code>protected</code>"], editable: ["editable"]),
            Row(name: "elements closed at once", text: "<code />Editable after code. <pre/>Editable after pre.",
                protected: ["<code />", "<pre/>"], editable: ["Editable after code.", "Editable after pre."]),
            Row(name: "scripts and styles in any case",
                text: "<SCRIPT type=\"module\">const teh = \"</script-example>\";</sCrIpT>\nEditable after script.\n<style>.teh { color: red; }</STYLE>\nEditable after style.\n<script-example>editable custom-element body</script-example>",
                protected: ["const teh = \"</script-example>\";", ".teh { color: red; }"],
                editable: ["Editable after script.", "Editable after style.", "editable custom-element body"]),
            Row(name: "a script still being typed", text: "Before <script>const teh = 1", protected: ["<script>const teh = 1"], editable: ["Before"]),
            Row(name: "a style still being typed", text: "Before <style>.teh { color: red; }", protected: ["<style>.teh { color: red; }"], editable: ["Before"]),
            Row(name: "a tag in a comment", text: "<!-- mention <pre> -->\nEditable after comment.", editable: ["Editable after comment."]),
            Row(name: "tags in a script", text: "<script>const s = \"<pre>\"; const c = \"<!--\";</script>\nEditable after script.", editable: ["Editable after script."]),
        ])
    }

    func testEnclosingRangeReturnsClippedDocumentRelativeIntersections() throws {
        let markdown = "Before `protected` after"
        let protectedRange = (markdown as NSString).range(of: "`protected`")
        let enclosingRange = NSRange(location: protectedRange.location + 2, length: protectedRange.length)

        let intersection = try XCTUnwrap(
            service.protectedRanges(
                in: markdown,
                mode: .markdown,
                intersecting: enclosingRange
            ).first
        )

        XCTAssertEqual(intersection.location, enclosingRange.location)
        XCTAssertEqual(intersection.length, protectedRange.length - 2)
        XCTAssertEqual((markdown as NSString).substring(with: intersection), "rotected`")
    }

    func testOverlappingAndAdjacentRangesAreMerged() {
        let markdown = "<https://example.com><!--comment--><strong>"

        XCTAssertEqual(
            service.protectedRanges(in: markdown, mode: .markdown),
            [NSRange(location: 0, length: (markdown as NSString).length)]
        )
    }

    func testRangesUseUTF16Coordinates() throws {
        let markdown = "😀 text [note](docs/📘.md) and `café`"
        let source = markdown as NSString
        let destination = source.range(of: "docs/📘.md")
        let code = source.range(of: "`café`")
        let ranges = service.protectedRanges(in: markdown, mode: .markdown)

        XCTAssertTrue(ranges.contains {
            NSIntersectionRange($0, destination).length == destination.length
        })
        XCTAssertTrue(ranges.contains(code))
        XCTAssertEqual(destination.location, 15)
        XCTAssertEqual(destination.length, 10)
        XCTAssertEqual(source.substring(with: destination), "docs/📘.md")
    }

    func testCancellationDoesNotWaitForOneWholeDocumentURLMatch() async {
        let source = String(repeating: "https://example.com/path?x=1 ", count: 100_000)
        let workStarted = expectation(description: "protected-range task entered service call")
        let task = Task.detached(priority: .utility) {
            workStarted.fulfill()
            _ = FlowProtectedRangeService().protectedRanges(in: source, mode: .plainText)
        }

        await fulfillment(of: [workStarted], timeout: 1)
        let cancellationStarted = Date()
        task.cancel()
        _ = await task.value

        XCTAssertLessThan(
            Date().timeIntervalSince(cancellationStarted),
            1.0,
            "URL detection should observe cancellation between bounded match calls."
        )
    }

    func testBoundedURLDetectionDoesNotSplitTokensAtChunkEdges() {
        let padding = String(repeating: "word ", count: 3_300)
        let url = "https://example.com/path"
        let text = padding + url
        let urlRange = (text as NSString).range(of: url)

        XCTAssertTrue(service.protectedRanges(in: text, mode: .plainText).contains {
            NSIntersectionRange($0, urlRange).length == urlRange.length
        })
    }

    func testOversizedURLTokenIsProtectedWithoutOneUnboundedDetectorCall() {
        let text = "monknot://" + String(repeating: "segment", count: 3_000)

        XCTAssertEqual(
            service.protectedRanges(in: text, mode: .plainText),
            [NSRange(location: 0, length: (text as NSString).length)]
        )
    }
}
