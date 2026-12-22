import Foundation

/// Limits and cleaning for text that comes from outside: the selection going in, the answer coming out.
enum TextSafety {
    /// Longer selections are refused: they are almost always a slip (Select All), and every character is sent.
    static let maxSelectionLength = 20_000

    /// The answer as it may be shown and pasted: without control characters (an escape sequence pasted into a
    /// terminal is a command) and without the bidirectional overrides that make text read differently from
    /// what it is. Line breaks and tabs stay.
    static func clean(_ text: String) -> String {
        String(String.UnicodeScalarView(text.unicodeScalars.filter { scalar in
            switch scalar.value {
            case 0x09, 0x0A: true
            case 0x0D: false
            case 0x00...0x1F, 0x7F...0x9F: false
            case 0x202A...0x202E, 0x2066...0x2069: false
            default: true
            }
        }))
    }
}
