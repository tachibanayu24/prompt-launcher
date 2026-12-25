import AppKit
import Combine

enum ThemeMode: String, CaseIterable, Identifiable {
    case system, light, dark
    var id: String { rawValue }
    var label: String {
        switch self {
        case .system: "Auto"
        case .light: "Light"
        case .dark: "Dark"
        }
    }
    var appearance: NSAppearance? {
        switch self {
        case .system: nil
        case .light: NSAppearance(named: .aqua)
        case .dark: NSAppearance(named: .darkAqua)
        }
    }
}

final class Preferences: ObservableObject {
    static let shared = Preferences()
    private let defaults = UserDefaults.standard

    /// 0 = tinted clear Liquid Glass, 0.5 = frosted as well, 1 = nearly solid.
    @Published var opacity: Double { didSet { defaults.set(opacity, forKey: "opacity") } }
    @Published var theme: ThemeMode { didSet { defaults.set(theme.rawValue, forKey: "theme") } }
    @Published var textSize: Double { didSet { defaults.set(textSize, forKey: "textSize") } }
    /// Used by every command that doesn't name its own model.
    @Published var model: String { didSet { defaults.set(model, forKey: "model") } }

    /// Whether ⌃⇧⌘ on its own opens the panel to type a prompt.
    @Published var asksOnChord: Bool { didSet { defaults.set(asksOnChord, forKey: "asksOnChord") } }

    /// The model questions go to; empty = the default one.
    @Published var askModel: String { didSet { defaults.set(askModel, forKey: "askModel") } }

    static let textSizeRange: ClosedRange<Double> = 11...20
    static let defaultTextSize: Double = 14
    /// The cheapest current model that translated every test text, every time, and never took selected text
    /// for instructions. (gemini-3.5-flash-lite answers sooner, but returned one text in eight untranslated.)
    static let defaultModel = "gemini-3.1-flash-lite"

    var effectiveModel: String {
        let trimmed = model.trimmingCharacters(in: .whitespaces)
        return trimmed.isEmpty ? Preferences.defaultModel : trimmed
    }

    private init() {
        opacity = defaults.object(forKey: "opacity") as? Double ?? 0.4
        theme = ThemeMode(rawValue: defaults.string(forKey: "theme") ?? "") ?? .system
        textSize = defaults.object(forKey: "textSize") as? Double ?? Preferences.defaultTextSize
        asksOnChord = defaults.object(forKey: "asksOnChord") as? Bool ?? true
        askModel = defaults.string(forKey: "askModel") ?? ""
        model = defaults.string(forKey: "model") ?? Preferences.defaultModel
    }
}
