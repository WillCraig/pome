import XCTest
@testable import NotesBridge

final class NotesRichTextTests: XCTestCase {
    func testMarkdownPlanWritesChecklistPlaceholdersInOrder() throws {
        let source = """
        # Grocery

        Buy **milk** and *bread*.

        - [ ] oat milk
        - [x] eggs

        See [Apple](https://www.apple.com/mac).
        """
        let plan = NotesRichText.plan(markdown: source)

        XCTAssertEqual(plan.checklistItems, [
            NotesChecklistItem(text: "oat milk", checked: false),
            NotesChecklistItem(text: "eggs", checked: true)
        ])
        XCTAssertEqual(plan.omissions, [])
        XCTAssertFalse(plan.basicHTML.contains("- [ ]"))
        XCTAssertFalse(plan.basicHTML.contains("checkbox"))
        XCTAssertFalse(plan.basicHTML.contains("x-apple"))
        XCTAssertTrue(plan.basicHTML.contains("<h1>Grocery</h1>"))
        XCTAssertTrue(plan.basicHTML.contains("<b>milk</b>"))
        XCTAssertTrue(plan.basicHTML.contains("<i>bread</i>"))
        XCTAssertTrue(plan.basicHTML.contains("<div>[ ] oat milk</div>"))
        XCTAssertTrue(plan.basicHTML.contains("<div>[x] eggs</div>"))
        XCTAssertTrue(plan.basicHTML.contains("<a href=\"https://www.apple.com/mac\">Apple</a>"))
        let milk = try XCTUnwrap(plan.basicHTML.range(of: "[ ] oat milk"))
        let eggs = try XCTUnwrap(plan.basicHTML.range(of: "[x] eggs"))
        let link = try XCTUnwrap(plan.basicHTML.range(of: "https://www.apple.com/mac"))
        XCTAssertLessThan(milk.lowerBound, eggs.lowerBound)
        XCTAssertLessThan(eggs.lowerBound, link.lowerBound)
        XCTAssertTrue(plan.markdown.contains("- [ ] oat milk"))
        XCTAssertTrue(plan.markdown.contains("- [x] eggs"))
    }

    func testBasicHTMLUsesWhitelistTagsAndEscapesText() {
        let source = """
        ## Heading

        <script>alert(1)</script> & "quotes"

        - one
        - two

        1. first
        2. second

        > a quote

        ```
        code <tag>
        ```

        `inline <code>`

        ~~done~~

        [bad](javascript:alert(1))
        """
        let html = NotesRichText.plan(markdown: source).basicHTML
        XCTAssertTrue(html.contains("<h2>Heading</h2>"))
        XCTAssertTrue(html.contains("&lt;script&gt;alert(1)&lt;/script&gt;"))
        XCTAssertTrue(html.contains("&amp;"))
        XCTAssertTrue(html.contains("&quot;quotes&quot;"))
        XCTAssertTrue(html.contains("<ul>\n<li>one</li>\n<li>two</li>\n</ul>"))
        XCTAssertTrue(html.contains("<ol>\n<li>first</li>\n<li>second</li>\n</ol>"))
        XCTAssertTrue(html.contains("<blockquote><div>a quote</div></blockquote>"))
        XCTAssertTrue(html.contains("<font face=\"Menlo\">code &lt;tag&gt;</font>"))
        XCTAssertTrue(html.contains("<font face=\"Menlo\">inline &lt;code&gt;</font>"))
        XCTAssertTrue(html.contains("<s>done</s>"))
        XCTAssertFalse(html.contains("javascript:"))
        XCTAssertFalse(html.contains("<table"))
        XCTAssertFalse(html.contains("<img"))
        XCTAssertFalse(html.contains("class="))
        XCTAssertFalse(html.contains("style="))
    }

    func testTablesAndImagesAreOmittedFromHTMLAndKeptInMarkdown() {
        let source = """
        | Item | Qty |
        | --- | --- |
        | Milk | 1 |

        ![scan](https://example.com/scan.png)
        """
        let plan = NotesRichText.plan(markdown: source)
        XCTAssertEqual(plan.basicHTML, "")
        XCTAssertEqual(plan.omissions, [
            NotesRichOmission(kind: "image", count: 1),
            NotesRichOmission(kind: "table", count: 1)
        ])
        XCTAssertTrue(plan.markdown.contains("| Item | Qty |"))
        XCTAssertTrue(plan.markdown.contains("| Milk | 1 |"))
        XCTAssertTrue(plan.markdown.contains("![scan](https://example.com/scan.png)"))
    }

    func testStarChecklistMarkerAndCheckedState() {
        let plan = NotesRichText.plan(markdown: "* [X] Packed\n* [ ] Tickets")
        XCTAssertEqual(plan.checklistItems, [
            NotesChecklistItem(text: "Packed", checked: true),
            NotesChecklistItem(text: "Tickets", checked: false)
        ])
        XCTAssertTrue(plan.markdown.contains("- [x] Packed"))
        XCTAssertTrue(plan.markdown.contains("- [ ] Tickets"))
    }
}
