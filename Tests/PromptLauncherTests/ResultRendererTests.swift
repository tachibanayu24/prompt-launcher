import AppKit
import Testing
@testable import PromptLauncher

/// On the main thread, where the panel renders: AppKit's fonts are not to be asked from several threads at once.
@MainActor @Suite struct ResultRendererTests {
    func render(_ markdown: String) -> NSAttributedString {
        MarkdownRenderer(fontSize: 14).render(markdown)
    }

    func attribute<T>(_ key: NSAttributedString.Key, of text: String, in rendered: NSAttributedString) -> T? {
        let range = (rendered.string as NSString).range(of: text)
        guard range.location != NSNotFound else { return nil }
        return rendered.attribute(key, at: range.location, effectiveRange: nil) as? T
    }

    // MARK: Shape

    @Test func boxDrawnTextIsPreformatted() {
        #expect(TextShape(of: "┌──┬──┐\n│ a│ b│") == .preformatted)
    }

    @Test func proseStaysPlain() {
        #expect(TextShape(of: "Thanks! I re-ran the CI.\nAlso, 30 minutes next Wednesday * would be great.") == .plain)
        #expect(TextShape(of: "snake_case_name and 2 * 3 = 6, a|b") == .plain)
        #expect(TextShape(of: "error: failed to push\nhint: use 'git pull'") == .plain)
    }

    @Test(arguments: [
        "## Heading\ntext",
        "Intro\n\n- one\n- two",
        "1. first\n2. second",
        "> quoted",
        "```\ncode\n```",
        "| A | B |\n|---|---|\n| 1 | 2 |",
        "Some **bold** word",
        "Run `swift build` first",
        "See [the docs](https://example.com)",
    ])
    func markdownSyntaxIsRendered(_ text: String) {
        #expect(TextShape(of: text) == .markdown)
    }

    @Test func noTextMakesTheCheckSlow() {
        let clock = ContinuousClock()
        let hostile = [String(repeating: "\n", count: 20_000), String(repeating: "|", count: 20_000),
                       String(repeating: "[", count: 20_000), String(repeating: " ", count: 20_000) + "x",
                       String(repeating: "* ", count: 10_000)]
        let elapsed = clock.measure { for text in hostile { _ = TextShape(of: text) } }
        #expect(elapsed < .milliseconds(500))
    }

    // MARK: Markdown

    @Test func anEmptyCellKeepsItsColumn() {
        let rendered = render("| a | b | c |\n|---|---|---|\n|  | x | z |\n| p |  |  |")
        var cells: [String] = []
        let text = rendered.string as NSString
        text.enumerateSubstrings(in: NSRange(location: 0, length: text.length), options: .byParagraphs) { paragraph, range, _, _ in
            let style = rendered.attribute(.paragraphStyle, at: range.location == text.length ? range.location - 1 : range.location, effectiveRange: nil) as? NSParagraphStyle
            guard let block = style?.textBlocks.compactMap({ $0 as? NSTextTableBlock }).first else { return }
            cells.append("\(block.startingRow):\(block.startingColumn):\(paragraph ?? "")")
        }
        #expect(cells == ["0:0:a", "0:1:b", "0:2:c", "1:0:", "1:1:x", "1:2:z", "2:0:p", "2:1:", "2:2:"])
    }

    @Test func whatRenderingWouldLoseIsShownAsWritten() {
        // Both sides of a diff would become bullets.
        #expect(TextShape(of: "- const a = 1\n+ const a = 2") == .plain)
        // A link definition would vanish, and still be pasted.
        #expect(TextShape(of: "See [the docs][x].\n\n[x]: https://example.com \"hidden\"") == .plain)
        // Indented output with a backtick in it would lose its indentation.
        #expect(TextShape(of: "error: no such command `foo`\n    at main.swift:3\n    at start") == .plain)
        #expect(TextShape(of: "Keep `code` as is.") == .markdown)
        #expect(TextShape(of: "- one\n  - nested `two`") == .markdown)
    }

    /// Each of these is Markdown with text that rendering leaves out, and that pasting would not.
    @Test(arguments: [
        "**See** [a].\n\n[a]:https://example.com/hidden",
        "**See** [a].\n\n[a]:\nhttps://example.com/hidden",
        "**See** [a].\n\n[a]: https://example.com\n\"hidden\nlines\"",
        "> **See** [a].\n>\n> [a]: https://example.com/hidden",
        "- **See** [a].\n\n  [a]: https://example.com/hidden",
        "**Note**[^1]\n\n[^1]: hidden",
        "```swift hidden words\nlet x = 1\n```",
        "```hidden\nlet x = 1\n```",
        "~~~ ;&$\nlet x = 1\n~~~",
        "```swift\n```\n\n**text**",
        "**An** ![image](https://example.com/hidden.png)",
        "**A** [link](https://example.com \"hidden\")",
        "**A** [link](https://example.com 'hidden\nlines')",
        "**A** [link](file:///hidden)",
        "**An** empty [](https://example.com/hidden) link",
        "| a |\n|---|\n| 1 | hidden |",
        "**An** entity: &#104;idden",
        "4. four\n9. shown as five",
        "1. ```swift\n   let x = 1\n   ```",
        "1. - nested",
        "**Note**\n\n[#]: #",
    ])
    func markdownThatWouldHideTextIsShownAsWritten(_ text: String) {
        #expect(TextShape(of: text) == .plain)
    }

    @Test(arguments: [
        "# Title #\n\nSetext\n===\n\nSome ***both***, __bold__, ~~gone~~, `` a`b `` and 2 \\* 3.  \nNext\n\n---\n\nEnd",
        "3. three\n4. four\n   - nested **x**\n\n     ```sh\n     ls -la | wc\n     ```\n5) other",
        "- [x] done\n- [ ] todo\n* - -1",
        "> quoted\n> > twice, with `code`\n\n```c++\n// [a]: b\n# x\n```\n\n~~~\n- plain\n~~~",
        "| a | b |\n|:--|--:|\n| x\\|y | |\n| [l](https://example.com) | **2** |",
        "[a](https://example.com/a_(b)?q=1&r=2), [**b** c](https://example.com/日本), <https://example.com/d>, https://example.com/e and [[1]](https://example.com).",
        "**太字**と`コード`、<b>HTML</b> <!-- shown --> 👩‍👩‍👧 é",
    ])
    func markdownThatShowsAllOfItsTextIsRendered(_ text: String) {
        #expect(TextShape(of: text) == .markdown)
    }

    /// The end of an answer that is still coming in must not flip the whole of it back and forth.
    @Test func anAnswerBeingWrittenStaysRendered() {
        let text = "# Title\n\nSome [link](https://example.com).\n\n```swift\nlet x = 1\n```\n\n1. one\n2. two"
        for end in 3...text.count {
            #expect(TextShape(of: String(text.prefix(end)), isComplete: false) == .markdown, "at \(end)")
        }
        #expect(TextShape(of: text) == .markdown)
    }

    @Test func aCheckboxIsOnlyTakenOutWhereABoxIsDrawn() {
        #expect(render("- a\n\n  [x] b").string == "•\ta\n[x] b")
        #expect(render("1. [x] a").string == "1.\t[x] a")
    }

    @Test func onlyWebLinksCanBeClicked() {
        let rendered = render("[site](https://example.com/a) [app](file:///Applications/Calculator.app) [share](smb://evil.example/x) "
                              + "[js](javascript:alert(1)) [pane](x-apple.systempreferences:com.apple.preference.security) [mail](mailto:a@example.com)")
        let site: URL? = attribute(.link, of: "site", in: rendered)
        #expect(site?.absoluteString == "https://example.com/a")
        let tip: String? = attribute(.toolTip, of: "site", in: rendered)
        #expect(tip == "https://example.com/a")
        for text in ["app", "share", "js", "pane", "mail"] {
            let link: URL? = attribute(.link, of: text, in: rendered)
            #expect(link == nil, "\(text) must not be clickable")
        }
    }

    @Test func syntaxIsGoneFromTheText() {
        let rendered = render("# Title\n\nSome **bold**, `code` and a [link](https://example.com).")
        #expect(rendered.string == "Title\nSome bold, code and a link.")
        let heading: NSFont? = attribute(.font, of: "Title", in: rendered)
        let body: NSFont? = attribute(.font, of: "Some", in: rendered)
        #expect((heading?.pointSize ?? 0) > (body?.pointSize ?? 0))
        let bold: NSFont? = attribute(.font, of: "bold", in: rendered)
        #expect(bold?.fontDescriptor.symbolicTraits.contains(.bold) == true)
        let code: NSFont? = attribute(.font, of: "code", in: rendered)
        #expect(code?.isFixedPitch == true)
        let link: URL? = attribute(.link, of: "link", in: rendered)
        #expect(link?.absoluteString == "https://example.com")
    }

    @Test func aLineBreakInsideAParagraphIsKept() {
        let rendered = render("First **line**\nsecond line")
        #expect(rendered.string == "First line\u{2028}second line")
    }

    @Test func listsGetMarkersAndNumbers() {
        let rendered = render("- one\n- two\n  1. nested\n  2. again\n- [x] done\n- [ ] todo")
        #expect(rendered.string == "•\tone\n•\ttwo\n1.\tnested\n2.\tagain\n☑\tdone\n☐\ttodo")
        let outer: NSParagraphStyle? = attribute(.paragraphStyle, of: "one", in: rendered)
        let nested: NSParagraphStyle? = attribute(.paragraphStyle, of: "nested", in: rendered)
        #expect((nested?.headIndent ?? 0) > (outer?.headIndent ?? 0))
    }

    @Test func codeBlocksKeepTheirLinesInOneBlock() {
        let rendered = render("Before\n\n```swift\nlet x = 1\n  indented\n```\n\nAfter")
        // An empty line sets the block apart on both sides.
        #expect(rendered.string == "Before\n\nlet x = 1\n  indented\n\nAfter")
        let first: NSParagraphStyle? = attribute(.paragraphStyle, of: "let x", in: rendered)
        let second: NSParagraphStyle? = attribute(.paragraphStyle, of: "indented", in: rendered)
        #expect(first?.textBlocks.first is CodeTextBlock)
        #expect(first?.textBlocks.first === second?.textBlocks.first)
        let font: NSFont? = attribute(.font, of: "let x", in: rendered)
        #expect(font?.isFixedPitch == true)
    }

    @Test func tablesBecomeRealTables() {
        let rendered = render("| Model | Price |\n|---|--:|\n| lite | 0.30 |\n| flash | **1.50** |")
        #expect(rendered.string == "Model\nPrice\nlite\n0.30\nflash\n1.50\n")
        let header: NSParagraphStyle? = attribute(.paragraphStyle, of: "Model", in: rendered)
        let cell: NSParagraphStyle? = attribute(.paragraphStyle, of: "1.50", in: rendered)
        let headerBlock = header?.textBlocks.first as? NSTextTableBlock
        let cellBlock = cell?.textBlocks.first as? NSTextTableBlock
        #expect(headerBlock?.table === cellBlock?.table)
        #expect(headerBlock?.table.numberOfColumns == 2)
        #expect(cellBlock?.startingRow == 2)
        #expect(cellBlock?.startingColumn == 1)
        #expect(cell?.alignment == .right)
    }

    @Test func blocksThatStandApartKeepTheirDistanceFromEachOther() {
        let rendered = render("```\ncode\n```\n| A |\n|---|\n| 1 |\n\n> quote\n\ntext\nmore")
        #expect(rendered.string == "code\n\nA\n1\n\nquote\n\ntext\u{2028}more")
        let gapRange = (rendered.string as NSString).range(of: "\n\n")
        let gap = rendered.attribute(.paragraphStyle, at: gapRange.location + 1, effectiveRange: nil) as? NSParagraphStyle
        #expect(gap?.maximumLineHeight == 12)
        #expect(gap?.textBlocks.isEmpty == true)
    }

    @Test func quotesAreSetOff() {
        let rendered = render("> quoted\n\nplain")
        let quote: NSParagraphStyle? = attribute(.paragraphStyle, of: "quoted", in: rendered)
        let plain: NSParagraphStyle? = attribute(.paragraphStyle, of: "plain", in: rendered)
        #expect(quote?.textBlocks.count == 1)
        #expect(plain?.textBlocks.isEmpty == true)
    }

    @Test func plainAndPreformattedKeepTheTextAsItIs() {
        let table = "┌──┐\n│ a│"
        #expect(ResultRenderer.render(table, shape: .preformatted, fontSize: 14).string == table)
        let font = ResultRenderer.render(table, shape: .preformatted, fontSize: 14).attribute(.font, at: 0, effectiveRange: nil) as? NSFont
        #expect(font?.isFixedPitch == true)
        #expect(ResultRenderer.render("a\nb", shape: .plain, fontSize: 14).string == "a\nb")
    }
}

@Suite struct TypographyTests {
    @Test func japaneseTypeIsForThoseWhoReadJapanese() {
        #expect(Typography.prefersJapanese(["ja-JP"]))
        #expect(Typography.prefersJapanese(["en-JP", "ja-JP"]))
        #expect(!Typography.prefersJapanese(["en-US"]))
        #expect(!Typography.prefersJapanese(["zh-Hans-CN", "ja-JP"]))
    }
}
