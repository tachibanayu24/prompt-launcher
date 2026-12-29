import Foundation

/// Tells whether rendering a Markdown text shows all of it. The panel shows the rendering and `Return` pastes the
/// source: whatever only the source has would be pasted unseen.
///
/// The parsed text is found again in the source, character by character. What is left over may be nothing but
/// Markdown's own punctuation, so anything a rendering drops is caught, whichever syntax it was written in.
struct MarkdownFidelity {
    /// What may go missing between two characters that are shown. Parentheses, quotes and the like are left out:
    /// they only come with links, whose address is looked for by itself.
    private static let syntax = Set("*_~`#>-+=|:\\[]<".unicodeScalars)

    /// The languages a code block may name without being shown as written. The name is not on screen, so it can't
    /// be just any word.
    private static let languages: Set<String> = [
        "applescript", "bash", "bat", "c", "c#", "c++", "clojure", "cmake", "console", "cpp", "cs", "csharp", "css", "csv",
        "dart", "diff", "docker", "dockerfile", "elixir", "erlang", "fish", "fsharp", "go", "golang", "gradle", "graphql",
        "groovy", "h", "haskell", "hcl", "html", "http", "ini", "java", "javascript", "js", "json", "json5", "jsonc", "jsonl",
        "jsx", "julia", "kotlin", "kt", "latex", "less", "lua", "make", "makefile", "markdown", "md", "mermaid", "nginx", "nix",
        "objc", "objective-c", "objectivec", "ocaml", "patch", "perl", "php", "plaintext", "plain", "postgresql", "powershell",
        "prisma", "proto", "protobuf", "ps1", "py", "python", "r", "rb", "regex", "rs", "ruby", "rust", "sass", "scala", "scss",
        "sh", "shell", "sql", "svelte", "svg", "swift", "terraform", "tex", "text", "toml", "ts", "tsx", "txt", "typescript",
        "vb", "vim", "vue", "xml", "yaml", "yml", "zig", "zsh",
    ]

    private let source: [Unicode.Scalar]
    private var position = 0

    /// The answers already looked at: views ask again every time they are drawn. Only a hash of each is kept, as
    /// no text may outlive its panel.
    private static let known = {
        let cache = NSCache<NSNumber, NSNumber>()
        cache.countLimit = 100
        return cache
    }()

    /// `isComplete` is false for a text still being written: the construct at its end may yet be closed.
    static func showsAll(of text: String, isComplete: Bool = true) -> Bool {
        var hasher = Hasher()
        hasher.combine(text)
        hasher.combine(isComplete)
        let key = NSNumber(value: hasher.finalize())
        if let known = known.object(forKey: key) { return known.boolValue }
        let result = check(text, isComplete: isComplete)
        known.setObject(NSNumber(value: result), forKey: key)
        return result
    }

    private static func check(_ text: String, isComplete: Bool) -> Bool {
        var text = text[...]
        if !isComplete { text = text[..<(text.lastIndex(of: "\n") ?? text.startIndex)] }
        guard let parsed = MarkdownRenderer.parse(String(text)) else { return false }
        var check = MarkdownFidelity(source: Array(text.unicodeScalars))
        guard check.finds(parsed) else { return false }
        if !isComplete { return true }
        check.skipSyntax()
        return check.position == check.source.count
    }

    private init(source: [Unicode.Scalar]) { self.source = source }

    private mutating func finds(_ parsed: AttributedString) -> Bool {
        var block: PresentationIntent?
        var items = Set<Int>()
        var link: URL?
        for run in parsed.runs {
            if run.presentationIntent != block || run.link != link {
                if let link, !findsAddress(link) { return false }
                link = run.link
            }
            if run.presentationIntent != block {
                block = run.presentationIntent
                if !findsMarkers(of: block?.components ?? [], &items) { return false }
            }
            // The parser's own stand-in for a rule.
            if block?.components.contains(where: { $0.kind == .thematicBreak }) == true { continue }
            for scalar in parsed[run.range].unicodeScalars where !scalar.properties.isWhitespace {
                while position < source.count, source[position] != scalar {
                    guard isSkippable else { return false }
                    position += 1
                }
                guard position < source.count else { return false }
                position += 1
            }
        }
        return link.map { findsAddress($0) } ?? true
    }

    /// The number of a list item, which must be the one shown, and the language of a code block.
    /// A number is drawn only where text follows it: not before a code block, a rule or a list of its own.
    private mutating func findsMarkers(of kinds: [PresentationIntent.IntentType], _ items: inout Set<Int>) -> Bool {
        let innermostItem = kinds.firstIndex { if case .listItem = $0.kind { true } else { false } }
        let drawsMarker = !kinds.contains {
            switch $0.kind {
            case .codeBlock, .thematicBreak: true
            default: false
            }
        }
        // Innermost first: a list comes right after its item.
        for (index, component) in kinds.enumerated().reversed() {
            switch component.kind {
            case .listItem(let ordinal):
                guard items.insert(component.identity).inserted, index + 1 < kinds.count,
                      kinds[index + 1].kind == .orderedList else { continue }
                guard drawsMarker, index == innermostItem else { return false }
                skipSyntax()
                guard take(String(ordinal)), take(".") || take(")") else { return false }
            case .codeBlock(let language?) where !language.isEmpty:
                guard Self.languages.contains(language.lowercased()) else { return false }
                skipSyntax()
                guard take(language) else { return false }
            default: break
            }
        }
        return true
    }

    /// The address of a link whose text was just found. A web address is shown when the link is hovered; any other
    /// one, and a title, is not shown at all. A bare address is its own text and has nothing after it.
    private mutating func findsAddress(_ link: URL) -> Bool {
        let start = position
        while position < source.count, isSkippable, !isNext("](") { position += 1 }
        guard take("](") else {
            position = start
            return true
        }
        guard MarkdownRenderer.isOpenable(link) else { return false }
        var address = String.UnicodeScalarView()
        var depth = 0
        while position < source.count, !source[position].properties.isWhitespace {
            let scalar = source[position]
            if scalar == "(" { depth += 1 }
            if scalar == ")" {
                if depth == 0 { break }
                depth -= 1
            }
            address.append(scalar)
            position += 1
        }
        return take(")") && URL(string: String(address))?.absoluteString == link.absoluteString
    }

    private var isSkippable: Bool {
        // Left over like this it is a link definition, which can be made of nothing but punctuation.
        if isNext("]:") { return false }
        return source[position].properties.isWhitespace || Self.syntax.contains(source[position])
    }

    private mutating func skipSyntax() {
        while position < source.count, isSkippable { position += 1 }
    }

    private func isNext(_ text: String) -> Bool {
        source[position...].starts(with: text.unicodeScalars)
    }

    private mutating func take(_ text: String) -> Bool {
        guard isNext(text) else { return false }
        position += text.unicodeScalars.count
        return true
    }
}
