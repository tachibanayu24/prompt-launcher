import AppKit
import Testing
@testable import PromptLauncher

@Suite struct ResultRendererTests {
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

    // MARK: Markdown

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
