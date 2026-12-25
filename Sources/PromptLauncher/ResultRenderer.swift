import AppKit

/// How a result is laid out.
enum TextShape: Equatable {
    /// Wrapped prose, line breaks as written.
    case plain
    /// Terminal tables and other box-drawn text: monospaced and unwrapped, or nothing lines up.
    case preformatted
    /// Headings, lists, code, tables: rendered.
    case markdown

    init(of text: String) {
        if TextShape.isPreformatted(text) {
            self = .preformatted
        } else if TextShape.looksLikeMarkdown(text) {
            self = .markdown
        } else {
            self = .plain
        }
    }

    static func isPreformatted(_ text: String) -> Bool {
        text.unicodeScalars.contains { (0x2500...0x257F).contains($0.value) }
    }

    /// Plain prose is left alone: only text that uses Markdown's own syntax is rendered as Markdown.
    static func looksLikeMarkdown(_ text: String) -> Bool {
        func has(_ pattern: String, in text: String) -> Bool { text.range(of: pattern, options: .regularExpression) != nil }
        // What rendering would drop or merge is shown as written, since it is pasted as written: link
        // definitions vanish from rendered Markdown, and the two sides of a diff both become bullets.
        if has(#"(?m)^ {0,3}\[[^\]\n]{1,200}\]:[ \t]"#, in: text) { return false }
        if has(#"(?m)^\+[^+\n]"#, in: text), has(#"(?m)^-[^-\n]"#, in: text) { return false }
        // Beyond that the start of a text tells; reading all of a long one would only cost time.
        let head = String(text.prefix(4000))
        if blockSigns.contains(where: { has($0, in: head) }) { return true }
        // Emphasis, code and links alone make Markdown only of text with no indentation to lose (a log, say).
        return !has(#"(?m)^(\t| {2,})\S"#, in: head) && inlineSigns.contains { has($0, in: head) }
    }

    /// Every pattern stays on one line or two and repeats over bounded runs: no input may make them slow.
    private static let blockSigns = [
        #"(?m)^ {0,3}#{1,6} +\S"#,                                       // heading
        #"(?m)^ {0,3}(```|~~~)"#,                                        // fenced code
        #"(?m)^[ \t]{0,12}([-*+]|\d{1,3}[.)]) +\S"#,                     // list item
        #"(?m)^ {0,3}> ?\S"#,                                            // quote
        #"(?m)^[^\n|]{0,200}\|[^\n]*\n[ \t]{0,8}\|?[ \t]{0,8}:?-{3,}"#,   // table header and its rule
    ]

    private static let inlineSigns = [
        #"\*\*[^*\n]{1,200}\*\*"#,                                       // bold
        #"`[^`\n]{1,200}`"#,                                             // inline code
        #"\[[^\]\n]{1,200}\]\([^)\s]{1,500}\)"#,                         // link
    ]
}

/// Turns a result into the styled text the panel shows.
enum ResultRenderer {
    /// A conversation as one text, and where its latest question is.
    static func conversation(_ history: [Turn], question: String, answer: NSAttributedString, fontSize: CGFloat) -> (text: NSAttributedString, latest: NSRange) {
        let text = NSMutableAttributedString()
        func add(question: String, answer: NSAttributedString) -> NSRange {
            if text.length > 0 { text.append(NSAttributedString(string: "\n\n", attributes: [.font: NSFont.systemFont(ofSize: fontSize)])) }
            let start = text.length
            let paragraph = NSMutableParagraphStyle()
            paragraph.paragraphSpacing = fontSize * 0.5
            text.append(NSAttributedString(string: question + "\n", attributes: [
                .font: NSFont.systemFont(ofSize: fontSize, weight: .semibold), .foregroundColor: NSColor.secondaryLabelColor, .paragraphStyle: paragraph,
            ]))
            let range = NSRange(location: start, length: text.length - start)
            text.append(answer)
            return range
        }
        for turn in history {
            _ = add(question: turn.question, answer: render(turn.answer, shape: TextShape(of: turn.answer), fontSize: fontSize))
        }
        let latest = add(question: question, answer: answer)
        return (text, latest)
    }

    static func render(_ text: String, shape: TextShape, fontSize: CGFloat, color: NSColor = .labelColor) -> NSAttributedString {
        switch shape {
        case .plain:
            return NSAttributedString(string: text, attributes: [
                .font: NSFont.systemFont(ofSize: fontSize), .foregroundColor: color, .paragraphStyle: prose(),
            ])
        case .preformatted:
            return NSAttributedString(string: text, attributes: [
                .font: NSFont.monospacedSystemFont(ofSize: fontSize - 1, weight: .regular), .foregroundColor: color,
                .paragraphStyle: NSParagraphStyle.default,
            ])
        case .markdown:
            return MarkdownRenderer(fontSize: fontSize, color: color).render(text)
        }
    }

    static func prose(spacing: CGFloat = 0) -> NSMutableParagraphStyle {
        let style = NSMutableParagraphStyle()
        style.lineSpacing = 3
        style.paragraphSpacing = spacing
        return style
    }
}

/// Renders Markdown for reading: Foundation parses it, and every block becomes paragraphs styled here.
struct MarkdownRenderer {
    var fontSize: CGFloat
    var color: NSColor = .labelColor

    private static let codeBackground = NSColor(name: nil) { $0.isDark ? NSColor(white: 1, alpha: 0.09) : NSColor(white: 0, alpha: 0.055) }
    private static let rule = NSColor(name: nil) { $0.isDark ? NSColor(white: 1, alpha: 0.2) : NSColor(white: 0, alpha: 0.16) }
    private static let listIndent: CGFloat = 20
    /// A line break inside a paragraph (U+2028), so the lines stay one paragraph.
    static let lineSeparator = "\u{2028}"

    func render(_ source: String) -> NSAttributedString {
        let options = AttributedString.MarkdownParsingOptions(allowsExtendedAttributes: false, interpretedSyntax: .full,
                                                              failurePolicy: .returnPartiallyParsedIfPossible)
        guard let parsed = try? AttributedString(markdown: source, options: options) else {
            return ResultRenderer.render(source, shape: .plain, fontSize: fontSize, color: color)
        }

        // Consecutive runs of one block (same innermost identity) are laid out together.
        var blocks: [(intent: PresentationIntent?, runs: [AttributedString.Runs.Run])] = []
        for run in parsed.runs {
            if let last = blocks.last, last.intent == run.presentationIntent {
                blocks[blocks.count - 1].runs.append(run)
            } else {
                blocks.append((run.presentationIntent, [run]))
            }
        }

        let out = NSMutableAttributedString()
        var context = Context()
        var previousStandalone: Int?
        // The parser has nothing for an empty table cell; without one of its own the rest of its row would
        // slide a column to the left.
        var lastCell: TableCell?
        func closeRow() {
            guard let last = lastCell else { return }
            for column in (last.column + 1)..<max(last.column + 1, last.columns.count) {
                appendEmptyCell(TableCell(identity: last.identity, columns: last.columns, row: last.row, column: column, header: last.header), to: out, &context)
            }
            lastCell = nil
        }
        for (index, block) in blocks.enumerated() {
            let kinds = block.intent?.components ?? []
            let isLast = index == blocks.count - 1
            let cell = MarkdownRenderer.tableCell(of: kinds)
            let sameRow = cell != nil && cell?.identity == lastCell?.identity && cell?.row == lastCell?.row
            if !sameRow { closeRow() }
            // Code, tables, quotes and rules stand apart from the text around them — and from each other.
            let standalone = MarkdownRenderer.standaloneIdentity(of: kinds)
            if out.length > 0, standalone != previousStandalone { out.append(MarkdownRenderer.gap) }
            previousStandalone = standalone
            if let cell {
                let start = sameRow ? (lastCell?.column ?? -1) + 1 : 0
                for column in start..<max(start, cell.column) {
                    appendEmptyCell(TableCell(identity: cell.identity, columns: cell.columns, row: cell.row, column: column, header: cell.header), to: out, &context)
                }
                lastCell = cell
            }
            append(block.runs, in: parsed, kinds: kinds, isLast: isLast, to: out, &context)
        }
        closeRow()
        return out
    }

    /// Where a block sits in a table.
    private struct TableCell {
        var identity: Int
        var columns: [PresentationIntent.TableColumn]
        var row: Int
        var column: Int
        var header: Bool
    }

    private static func tableCell(of kinds: [PresentationIntent.IntentType]) -> TableCell? {
        var column: Int?
        var row = 0
        var header = false
        var table: (identity: Int, columns: [PresentationIntent.TableColumn])?
        for component in kinds {
            switch component.kind {
            case .tableCell(let index): column = index
            case .tableHeaderRow: header = true
            case .tableRow(let index): row = index
            case .table(let columns): table = (component.identity, columns)
            default: break
            }
        }
        guard let column, let table else { return nil }
        return TableCell(identity: table.identity, columns: table.columns, row: header ? 0 : row, column: column, header: header)
    }

    private func tableBlock(for cell: TableCell, _ context: inout Context) -> NSTextTableBlock {
        let textTable = context.tables[cell.identity] ?? {
            let textTable = NSTextTable()
            textTable.numberOfColumns = cell.columns.count
            textTable.layoutAlgorithm = .automaticLayoutAlgorithm
            textTable.collapsesBorders = true
            textTable.hidesEmptyCells = false
            context.tables[cell.identity] = textTable
            return textTable
        }()
        let block = NSTextTableBlock(table: textTable, startingRow: cell.row, rowSpan: 1, startingColumn: cell.column, columnSpan: 1)
        block.setWidth(0.5, type: .absoluteValueType, for: .border)
        block.setBorderColor(MarkdownRenderer.rule)
        block.setWidth(5, type: .absoluteValueType, for: .padding)
        block.setWidth(9, type: .absoluteValueType, for: .padding, edge: .minX)
        block.setWidth(9, type: .absoluteValueType, for: .padding, edge: .maxX)
        if cell.header { block.backgroundColor = MarkdownRenderer.codeBackground }
        return block
    }

    private func appendEmptyCell(_ cell: TableCell, to out: NSMutableAttributedString, _ context: inout Context) {
        let style = ResultRenderer.prose()
        style.textBlocks = [tableBlock(for: cell, &context)]
        out.append(NSAttributedString(string: "\n", attributes: [.font: NSFont.systemFont(ofSize: fontSize), .paragraphStyle: style]))
    }

    /// What carries over from block to block.
    private struct Context {
        /// List items whose marker is already written (an item can hold several paragraphs).
        var markedItems = Set<Int>()
        var tables: [Int: NSTextTable] = [:]
        var quotes: [Int: NSTextBlock] = [:]
        /// A list just ended: what follows keeps a little distance.
        var afterList = false
    }

    /// Space kept above and below the blocks that stand apart: an empty line of exactly this height.
    /// (The margins of text blocks would do, but TextKit drops them between a block and a table.)
    private static let blockGap: CGFloat = 12

    private static var gap: NSAttributedString {
        let style = NSMutableParagraphStyle()
        style.minimumLineHeight = blockGap
        style.maximumLineHeight = blockGap
        return NSAttributedString(string: "\n", attributes: [.font: NSFont.systemFont(ofSize: 1), .paragraphStyle: style])
    }

    /// The identity of the outermost code block, table, quote or rule a block belongs to; nil for running text.
    private static func standaloneIdentity(of kinds: [PresentationIntent.IntentType]) -> Int? {
        kinds.last { component in
            switch component.kind {
            case .codeBlock, .table, .blockQuote, .thematicBreak: true
            default: false
            }
        }?.identity
    }

    // MARK: Blocks

    private func append(_ runs: [AttributedString.Runs.Run], in parsed: AttributedString, kinds: [PresentationIntent.IntentType],
                        isLast: Bool, to out: NSMutableAttributedString, _ context: inout Context) {
        var headerLevel: Int?
        var codeBlock = false
        var isRule = false
        var items: [(identity: Int, ordinal: Int, ordered: Bool)] = []
        let cell = MarkdownRenderer.tableCell(of: kinds)
        var quoteIDs: [Int] = []
        var pendingItem: (identity: Int, ordinal: Int)?

        // Innermost first.
        for component in kinds {
            switch component.kind {
            case .header(let level): headerLevel = level
            case .codeBlock: codeBlock = true
            case .thematicBreak: isRule = true
            case .listItem(let ordinal): pendingItem = (component.identity, ordinal)
            case .orderedList, .unorderedList:
                if let item = pendingItem {
                    if case .orderedList = component.kind {
                        items.append((item.identity, item.ordinal, true))
                    } else {
                        items.append((item.identity, item.ordinal, false))
                    }
                    pendingItem = nil
                }
            case .blockQuote: quoteIDs.append(component.identity)
            default: break
            }
        }

        let style = ResultRenderer.prose(spacing: 8)
        var textBlocks: [NSTextBlock] = []
        var font = NSFont.systemFont(ofSize: fontSize)
        var textColor = color
        let body = NSMutableAttributedString()

        // Quotes: a bar down the left, outermost first.
        for id in quoteIDs.reversed() {
            let block = context.quotes[id] ?? {
                let block = NSTextBlock()
                block.setContentWidth(100, type: .percentageValueType)
                block.setWidth(3, type: .absoluteValueType, for: .border, edge: .minX)
                block.setBorderColor(MarkdownRenderer.rule, for: .minX)
                block.setWidth(12, type: .absoluteValueType, for: .padding, edge: .minX)
                context.quotes[id] = block
                return block
            }()
            textBlocks.append(block)
            textColor = color.blended(withFraction: 0.35, of: .clear) ?? color
        }

        if isRule || codeBlock { context.afterList = false }

        if isRule {
            let line = NSTextBlock()
            line.setContentWidth(100, type: .percentageValueType)
            line.setWidth(1, type: .absoluteValueType, for: .border, edge: .minY)
            line.setBorderColor(MarkdownRenderer.rule, for: .minY)
            textBlocks.append(line)
            style.textBlocks = textBlocks
            style.paragraphSpacing = 0
            style.lineSpacing = 0
            out.append(NSAttributedString(string: "\u{00A0}\n", attributes: [.font: NSFont.systemFont(ofSize: 2), .paragraphStyle: style]))
            return
        }

        if codeBlock {
            let block = CodeTextBlock()
            block.setContentWidth(100, type: .percentageValueType)
            block.setWidth(10, type: .absoluteValueType, for: .padding)
            block.setWidth(12, type: .absoluteValueType, for: .padding, edge: .minX)
            textBlocks.append(block)
            style.textBlocks = textBlocks
            style.lineSpacing = 2
            style.paragraphSpacing = 0
            var code = runs.map { String(parsed[$0.range].characters) }.joined()
            while code.hasSuffix("\n") { code.removeLast() }
            out.append(NSAttributedString(string: code + "\n", attributes: [
                .font: NSFont.monospacedSystemFont(ofSize: fontSize - 1.5, weight: .regular),
                .foregroundColor: textColor, .paragraphStyle: style,
            ]))
            return
        }

        if let cell {
            textBlocks.append(tableBlock(for: cell, &context))
            style.paragraphSpacing = 0
            if cell.column < cell.columns.count {
                switch cell.columns[cell.column].alignment {
                case .center: style.alignment = .center
                case .right: style.alignment = .right
                default: style.alignment = .left
                }
            }
            if cell.header { font = .systemFont(ofSize: fontSize, weight: .semibold) }
        }

        if let level = headerLevel {
            let sizes: [CGFloat] = [7, 4, 2, 1, 0, 0]
            font = .systemFont(ofSize: fontSize + sizes[min(max(level, 1), 6) - 1], weight: level <= 2 ? .bold : .semibold)
            style.paragraphSpacingBefore = out.length == 0 ? 0 : 10
            style.paragraphSpacing = 6
        }

        // Lists: a marker hanging in the indent, once per item.
        if let item = items.first {
            let depth = CGFloat(items.count)
            let indent = depth * MarkdownRenderer.listIndent
            style.firstLineHeadIndent = indent - MarkdownRenderer.listIndent
            style.headIndent = indent
            style.tabStops = [NSTextTab(textAlignment: .left, location: indent)]
            style.paragraphSpacing = 3
            if context.markedItems.insert(item.identity).inserted {
                var marker = item.ordered ? "\(item.ordinal)." : "•"
                var markerColor = color.blended(withFraction: 0.45, of: .clear) ?? color
                // Task items keep their text marker out of the way: drawn as a box instead.
                if let first = runs.first {
                    let head = String(parsed[first.range].characters)
                    if head.hasPrefix("[ ] ") { marker = "☐" } else if head.hasPrefix("[x] ") || head.hasPrefix("[X] ") { marker = "☑"; markerColor = .controlAccentColor }
                }
                body.append(NSAttributedString(string: marker + "\t", attributes: [
                    .font: item.ordered ? NSFont.monospacedDigitSystemFont(ofSize: fontSize, weight: .regular) : NSFont.systemFont(ofSize: fontSize),
                    .foregroundColor: markerColor,
                ]))
            } else {
                style.firstLineHeadIndent = indent
            }
        }

        // After a list (whose items sit close together) the next block starts a little lower.
        if items.isEmpty, context.afterList, headerLevel == nil, cell == nil { style.paragraphSpacingBefore = 6 }
        context.afterList = !items.isEmpty

        style.textBlocks = textBlocks
        var isFirstRun = true
        for run in runs {
            var text = String(parsed[run.range].characters)
            if isFirstRun, items.first != nil, text.hasPrefix("[ ] ") || text.hasPrefix("[x] ") || text.hasPrefix("[X] ") {
                text.removeFirst(4)
            }
            isFirstRun = false
            body.append(inline(text, run: run, font: font, color: textColor))
        }
        body.append(NSAttributedString(string: "\n"))
        body.addAttribute(.paragraphStyle, value: style, range: NSRange(location: 0, length: body.length))
        out.append(body)
        // The very last block ends without a line of its own, unless a table or a quote needs it closed.
        if isLast, textBlocks.isEmpty, out.string.hasSuffix("\n") {
            out.deleteCharacters(in: NSRange(location: out.length - 1, length: 1))
        }
    }

    // MARK: Inline

    private func inline(_ text: String, run: AttributedString.Runs.Run, font: NSFont, color: NSColor) -> NSAttributedString {
        let intent = run.inlinePresentationIntent ?? []
        if intent.contains(.softBreak) || intent.contains(.lineBreak) {
            return NSAttributedString(string: MarkdownRenderer.lineSeparator, attributes: [.font: font])
        }
        var attributes: [NSAttributedString.Key: Any] = [.foregroundColor: color]
        var font = font
        if intent.contains(.code) {
            font = .monospacedSystemFont(ofSize: font.pointSize - 1, weight: .regular)
            attributes[.backgroundColor] = MarkdownRenderer.codeBackground
        }
        if intent.contains(.stronglyEmphasized) { font = NSFontManager.shared.convert(font, toHaveTrait: .boldFontMask) }
        if intent.contains(.emphasized) {
            let italic = NSFontManager.shared.convert(font, toHaveTrait: .italicFontMask)
            font = italic
            // Japanese has no italic face: slant it instead.
            if !italic.fontDescriptor.symbolicTraits.contains(.italic) || text.unicodeScalars.contains(where: { $0.value > 0x2E7F }) {
                attributes[.obliqueness] = 0.16
            }
        }
        if intent.contains(.strikethrough) {
            attributes[.strikethroughStyle] = NSUnderlineStyle.single.rawValue
            attributes[.foregroundColor] = color.blended(withFraction: 0.4, of: .clear) ?? color
        }
        // Only web links can be clicked, and each says where it goes: the text of a link is no promise.
        if let link = run.link, MarkdownRenderer.isOpenable(link) {
            attributes[.link] = link
            attributes[.toolTip] = link.absoluteString
        }
        attributes[.font] = font
        return NSAttributedString(string: text, attributes: attributes)
    }

    static var codeBlockBackground: NSColor { codeBackground }

    /// Text from a model or a web page may point anywhere — at a local app, a file share, a settings pane.
    /// Clicking opens web pages only.
    static func isOpenable(_ url: URL) -> Bool {
        guard let scheme = url.scheme?.lowercased(), url.host?.isEmpty == false else { return false }
        return scheme == "https" || scheme == "http"
    }
}

/// A code block's background: one rounded rectangle behind all of its lines.
final class CodeTextBlock: NSTextBlock {
    override func drawBackground(withFrame frameRect: NSRect, in controlView: NSView?, characterRange charRange: NSRange,
                                 layoutManager: NSLayoutManager) {
        MarkdownRenderer.codeBlockBackground.setFill()
        NSBezierPath(roundedRect: frameRect, xRadius: 8, yRadius: 8).fill()
    }
}
