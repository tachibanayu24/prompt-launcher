import AppKit
import SwiftUI

/// The type the panel is set in: the system font, with room between the lines, which Japanese needs more of than
/// Latin text does.
enum Typography {
    /// Next to SF Pro on dark glass the Japanese the system picks looks heavy: Hiragino Sans W3 matches it. Only
    /// where Japanese is what the user reads, since Chinese has the same characters in other shapes.
    private static let prefersJapanese = prefersJapanese(systemLanguages)

    static func prefersJapanese(_ languages: [String]) -> Bool {
        languages.first { $0.hasPrefix("ja") || $0.hasPrefix("zh") || $0.hasPrefix("ko") }?.hasPrefix("ja") == true
    }

    /// The Mac's languages, not the app's: with the app itself set to English, `Locale.preferredLanguages` is English only.
    static var systemLanguages: [String] {
        CFPreferencesCopyValue("AppleLanguages" as CFString, kCFPreferencesAnyApplication, kCFPreferencesCurrentUser,
                               kCFPreferencesAnyHost) as? [String] ?? Locale.preferredLanguages
    }

    static func font(_ size: CGFloat, weight: NSFont.Weight = .regular) -> NSFont {
        let system = NSFont.systemFont(ofSize: size, weight: weight)
        guard prefersJapanese else { return system }
        let japanese = NSFontDescriptor(name: weight.rawValue >= NSFont.Weight.semibold.rawValue ? "HiraginoSans-W6" : "HiraginoSans-W3", size: size)
        return NSFont(descriptor: system.fontDescriptor.addingAttributes([.cascadeList: [japanese]]), size: size) ?? system
    }

    static func lineSpacing(_ size: CGFloat) -> CGFloat { (size * 0.58).rounded() }
}

extension Font {
    static func panel(_ size: CGFloat, weight: NSFont.Weight = .regular) -> Font { Font(Typography.font(size, weight: weight)) }
}
