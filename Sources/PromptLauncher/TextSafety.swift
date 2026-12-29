import Foundation

/// Limits and cleaning for text that comes from outside: the selection going in, the answer coming out.
enum TextSafety {
    /// Longer selections are refused: they are almost always a slip (Select All), and every character is sent.
    static let maxSelectionLength = 20_000

    /// The answer as it may be shown and pasted: without control characters (an escape sequence pasted into a
    /// terminal is a command), without the bidirectional overrides that make text read differently from what it
    /// is, and without invisible characters, which can spell out a text of their own. Line breaks and tabs stay.
    /// `last` is what the text goes on from, when it comes in chunks.
    static func clean(_ text: String, after last: Unicode.Scalar? = nil) -> String {
        var cleaned = String.UnicodeScalarView()
        var previous = last
        for scalar in text.unicodeScalars where isKept(scalar, after: previous) {
            cleaned.append(scalar)
            previous = scalar
        }
        return String(cleaned)
    }

    private static func isKept(_ scalar: Unicode.Scalar, after previous: Unicode.Scalar?) -> Bool {
        switch scalar.value {
        case 0x09, 0x0A: return true
        case 0x00...0x1F, 0x7F...0x9F: return false
        case 0x202A...0x202E, 0x2066...0x2069: return false
        case 0xFFF9...0xFFFB: return false
        // These shape the character before them, and stay only where they can: in an emoji, in a variant of an
        // ideograph, between the letters of scripts that join.
        case 0xFE0E, 0xFE0F: return previous?.properties.isEmoji ?? false
        case 0xFE00...0xFE02, 0xE0100...0xE01EF: return previous?.properties.isIdeographic ?? false
        case 0x200C, 0x200D:
            guard let previous else { return false }
            // Arabic and the scripts of South and Southeast Asia, and emoji.
            switch previous.value {
            case 0x0600...0x109F, 0x1780...0x18AF, 0xFB50...0xFDFF, 0xFE70...0xFEFC, 0xFE0F: return true
            default: return !previous.isASCII && previous.properties.isEmoji
            }
        default: return !scalar.properties.isDefaultIgnorableCodePoint
        }
    }
}
