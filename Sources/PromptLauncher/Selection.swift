import AppKit
import ApplicationServices
import Carbon.HIToolbox

/// Reads the text selected in another app, and pastes a result over it.
@MainActor
enum Selection {
    /// Where a selection was read: the result may only go back to the same place.
    struct Origin {
        let pid: pid_t
        /// The element the text was selected in, for the apps that say (the others are only known by process).
        let element: AXUIElement?
    }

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
    static func read(from app: NSRunningApplication) async -> (text: String, origin: Origin)? {
        if let element = focusedElement(of: app), let text = selectedText(of: element), !text.isBlank {
            return (text, Origin(pid: app.processIdentifier, element: element))
        }
        guard let text = await copySelection() else { return nil }
        return (text, Origin(pid: app.processIdentifier, element: nil))
    }

    /// Like `read`, for when a selection is welcome but not needed: the text is empty without one. An app that
    /// says nothing is selected is believed, so it isn't sent a ⌘C it can only beep at.
    ///
    /// Many apps answer a ⌘C only when there is a selection, so the lack of one takes the full wait to know.
    /// `onWait` is called, once, when the answer isn't there at once: the ⌘C has reached the app by then, and the
    /// keyboard may go elsewhere.
    static func readIfAny(from app: NSRunningApplication, onWait: (Origin) -> Void) async -> (text: String, origin: Origin) {
        if let element = focusedElement(of: app), let text = selectedText(of: element) {
            return (text.isBlank ? "" : text, Origin(pid: app.processIdentifier, element: element))
        }
        let origin = Origin(pid: app.processIdentifier, element: nil)
        return (await copySelection(onWait: { onWait(origin) }) ?? "", origin)
    }

    /// Pastes `text` over the selection it was made from, then puts the clipboard back. Returns false, having
    /// touched nothing, when the keyboard is no longer where the selection was read (another app, another
    /// field): a result must never land somewhere the user didn't choose.
    static func paste(_ text: String, into origin: Origin) async -> Bool {
        guard await waitForModifiersToClear(), isStillFocused(origin) else { return false }
        let pasteboard = NSPasteboard.general
        let saved = Snapshot(pasteboard)
        let mine = write(text, to: pasteboard)
        press("v", fallback: kVK_ANSI_V)
        // Apps read the clipboard when the keystroke reaches them, not when it is posted.
        try? await Task.sleep(for: .milliseconds(600))
        // Only if it is still ours: whatever the user copied meanwhile is theirs to keep.
        if pasteboard.changeCount == mine { saved.restore(to: pasteboard) }
        return true
    }

    // MARK: Accessibility

    private static func focusedElement(of app: NSRunningApplication) -> AXUIElement? {
        let element = AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetMessagingTimeout(element, 0.25)
        var focused: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXFocusedUIElementAttribute as CFString, &focused) == .success,
              let focused, CFGetTypeID(focused) == AXUIElementGetTypeID() else { return nil }
        let focusedElement = focused as! AXUIElement
        // The timeout is per element: an app that hangs must not hang us with it.
        AXUIElementSetMessagingTimeout(focusedElement, 0.25)
        return focusedElement
    }

    private static func selectedText(of element: AXUIElement) -> String? {
        var selected: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXSelectedTextAttribute as CFString, &selected) == .success else { return nil }
        return selected as? String
    }

    private static func isStillFocused(_ origin: Origin) -> Bool {
        guard let front = NSWorkspace.shared.frontmostApplication, front.processIdentifier == origin.pid else { return false }
        guard let element = origin.element else { return true }
        guard let now = focusedElement(of: front) else { return false }
        return CFEqual(element, now)
    }

    // MARK: Clipboard

    private static func copySelection(onWait: () -> Void = {}) async -> String? {
        let pasteboard = NSPasteboard.general
        let saved = Snapshot(pasteboard)
        let before = pasteboard.changeCount
        guard await waitForModifiersToClear() else { return nil }
        press("c", fallback: kVK_ANSI_C)
        for attempt in 1...35 {
            try? await Task.sleep(for: .milliseconds(20))
            guard pasteboard.changeCount != before else {
                if attempt == 4 { onWait() }
                continue
            }
            return takeCopy(from: pasteboard, restoring: saved)
        }
        return nil
    }

    /// What an app just copied, with the clipboard put back. A secret — a password manager marks what it copies
    /// as one — is no selection to send anywhere.
    static func takeCopy(from pasteboard: NSPasteboard, restoring saved: Snapshot) -> String? {
        let copied = pasteboard.changeCount
        let isConcealed = pasteboard.types?.contains(concealedType) == true
        let text = isConcealed ? nil : pasteboard.string(forType: .string)
        // Changed while it was read: the text may not be the one that was looked at, and is not ours to put away.
        guard pasteboard.changeCount == copied else { return nil }
        saved.restore(to: pasteboard)
        guard let text, !text.isBlank else { return nil }
        return text
    }

    /// nspasteboard.org: a password or the like.
    private static let concealedType = NSPasteboard.PasteboardType("org.nspasteboard.ConcealedType")

    /// Our own text on the clipboard, marked so clipboard managers and other devices leave it alone.
    /// Returns the change count that identifies it.
    private static func write(_ text: String, to pasteboard: NSPasteboard) -> Int {
        pasteboard.prepareForNewContents(with: .currentHostOnly)
        let item = NSPasteboardItem()
        item.setString(text, forType: .string)
        // nspasteboard.org: not something the user copied, and not to be kept.
        item.setString("", forType: NSPasteboard.PasteboardType("org.nspasteboard.TransientType"))
        item.setString("", forType: NSPasteboard.PasteboardType("org.nspasteboard.AutoGeneratedType"))
        pasteboard.writeObjects([item])
        return pasteboard.changeCount
    }

    /// The shortcut that summoned us is usually still held down, and would turn ⌘C into ⌘⇧C. False when the
    /// keys are never let go: then no keystroke is sent at all.
    private static func waitForModifiersToClear() async -> Bool {
        let unwanted: CGEventFlags = [.maskShift, .maskAlternate, .maskControl]
        for _ in 0..<100 {
            if CGEventSource.flagsState(.combinedSessionState).isDisjoint(with: unwanted) { return true }
            try? await Task.sleep(for: .milliseconds(10))
        }
        return false
    }

    /// ⌘ and the key that types `character` on the current keyboard layout: on Dvorak, C is not where the
    /// ANSI layout has it.
    private static func press(_ character: String, fallback: Int) {
        let key = keyCode(typing: character) ?? CGKeyCode(fallback)
        let source = CGEventSource(stateID: .combinedSessionState)
        for down in [true, false] {
            let event = CGEvent(keyboardEventSource: source, virtualKey: key, keyDown: down)
            event?.flags = .maskCommand
            event?.post(tap: .cghidEventTap)
        }
    }

    static func keyCode(typing character: String) -> CGKeyCode? {
        guard let source = TISCopyCurrentKeyboardLayoutInputSource()?.takeRetainedValue(),
              let property = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData) else { return nil }
        let data = Unmanaged<CFData>.fromOpaque(property).takeUnretainedValue() as Data
        return data.withUnsafeBytes { bytes -> CGKeyCode? in
            guard let layout = bytes.bindMemory(to: UCKeyboardLayout.self).baseAddress else { return nil }
            // With ⌘ held, as the app will see it (some layouts type Latin letters only then).
            let command = UInt32(cmdKey >> 8) & 0xFF
            for code in UInt16(0)..<UInt16(127) {
                var deadKeys: UInt32 = 0
                var length = 0
                var characters = [UniChar](repeating: 0, count: 4)
                guard UCKeyTranslate(layout, code, UInt16(kUCKeyActionDown), command, UInt32(LMGetKbdType()),
                                     OptionBits(kUCKeyTranslateNoDeadKeysBit), &deadKeys, characters.count, &length, &characters) == noErr,
                      length == 1, String(utf16CodeUnits: characters, count: 1).lowercased() == character else { continue }
                return code
            }
            return nil
        }
    }

    /// Everything on the clipboard, so a borrowed ⌘C / ⌘V doesn't cost the user what they had copied.
    struct Snapshot {
        private let items: [[NSPasteboard.PasteboardType: Data]]

        init(_ pasteboard: NSPasteboard) {
            items = (pasteboard.pasteboardItems ?? []).map { item in
                Dictionary(uniqueKeysWithValues: item.types.compactMap { type in
                    // A mark says what it has to say without any data.
                    let isMark = type.rawValue.hasPrefix("org.nspasteboard.")
                    return (item.data(forType: type) ?? (isMark ? Data() : nil)).map { (type, $0) }
                })
            }
        }

        func restore(to pasteboard: NSPasteboard) {
            // Whether it was meant for this Mac only can't be read from the clipboard, so it is taken to be.
            pasteboard.prepareForNewContents(with: .currentHostOnly)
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
