import AppKit
import ApplicationServices
import Carbon.HIToolbox

/// Reads the text selected in another app, and pastes a result over it.
@MainActor
enum Selection {
    static var isTrusted: Bool { AXIsProcessTrusted() }

    /// Puts up the system's "allow in Accessibility" dialog (once; later calls are silent).
    static func requestTrust() {
        let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(options)
    }

    static func openAccessibilitySettings() {
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!)
    }

    /// The selection of `app`: asked through Accessibility, and — for the many apps that don't answer
    /// (terminals, Electron, some web views) — taken with ⌘C, leaving the clipboard as it was.
    static func read(from app: NSRunningApplication?) async -> String? {
        if let app, let text = accessibilitySelection(of: app), !text.isBlank { return text }
        return await copySelection()
    }

    /// Pastes `text` into the app that has the keyboard, then puts the clipboard back.
    static func paste(_ text: String) async {
        let pasteboard = NSPasteboard.general
        let saved = Snapshot(pasteboard)
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
        await waitForModifiersToClear()
        press(kVK_ANSI_V)
        // Apps read the clipboard when the keystroke reaches them, not when it is posted.
        try? await Task.sleep(for: .milliseconds(400))
        saved.restore(to: pasteboard)
    }

    // MARK: Accessibility

    private static func accessibilitySelection(of app: NSRunningApplication) -> String? {
        let element = AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetMessagingTimeout(element, 0.25)
        var focused: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXFocusedUIElementAttribute as CFString, &focused) == .success,
              let focused, CFGetTypeID(focused) == AXUIElementGetTypeID() else { return nil }
        var selected: CFTypeRef?
        guard AXUIElementCopyAttributeValue(focused as! AXUIElement, kAXSelectedTextAttribute as CFString, &selected) == .success else { return nil }
        return selected as? String
    }

    // MARK: Clipboard

    private static func copySelection() async -> String? {
        let pasteboard = NSPasteboard.general
        let saved = Snapshot(pasteboard)
        let before = pasteboard.changeCount
        await waitForModifiersToClear()
        press(kVK_ANSI_C)
        var text: String?
        for _ in 0..<25 {
            try? await Task.sleep(for: .milliseconds(20))
            if pasteboard.changeCount != before {
                text = pasteboard.string(forType: .string)
                break
            }
        }
        if pasteboard.changeCount != before { saved.restore(to: pasteboard) }
        guard let text, !text.isBlank else { return nil }
        return text
    }

    /// The shortcut that summoned us is usually still held down, and would turn ⌘C into ⌘⇧C.
    private static func waitForModifiersToClear() async {
        let unwanted: CGEventFlags = [.maskShift, .maskAlternate, .maskControl]
        for _ in 0..<40 {
            if CGEventSource.flagsState(.combinedSessionState).isDisjoint(with: unwanted) { return }
            try? await Task.sleep(for: .milliseconds(10))
        }
    }

    private static func press(_ key: Int) {
        let source = CGEventSource(stateID: .combinedSessionState)
        for down in [true, false] {
            let event = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(key), keyDown: down)
            event?.flags = .maskCommand
            event?.post(tap: .cghidEventTap)
        }
    }

    /// Everything on the clipboard, so a borrowed ⌘C / ⌘V doesn't cost the user what they had copied.
    private struct Snapshot {
        private let items: [[NSPasteboard.PasteboardType: Data]]

        init(_ pasteboard: NSPasteboard) {
            items = (pasteboard.pasteboardItems ?? []).map { item in
                Dictionary(uniqueKeysWithValues: item.types.compactMap { type in item.data(forType: type).map { (type, $0) } })
            }
        }

        func restore(to pasteboard: NSPasteboard) {
            pasteboard.clearContents()
            guard !items.isEmpty else { return }
            pasteboard.writeObjects(items.map { data in
                let item = NSPasteboardItem()
                data.forEach { item.setData($1, forType: $0) }
                return item
            })
        }
    }
}

extension String {
    var isBlank: Bool { allSatisfy(\.isWhitespace) }
}
