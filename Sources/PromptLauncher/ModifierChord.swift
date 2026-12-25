import AppKit

/// ⌃⇧⌘ pressed together and let go, with nothing else pressed meanwhile. Firing on release, and not on press,
/// leaves every shortcut that starts with the three (⌃⇧⌘4, say) alone.
struct ModifierChord {
    static let label = "⌃⇧⌘"
    private static let keys: CGEventFlags = [.maskCommand, .maskShift, .maskControl]

    private var isHeld = false
    private var completed = false
    private var spoiled = false

    /// A key or a mouse button went down.
    mutating func pressed() { spoiled = true }

    /// Takes every change of the modifiers. True when the chord was just let go.
    mutating func changed(to flags: CGEventFlags) -> Bool {
        let held = flags.intersection([.maskCommand, .maskShift, .maskControl, .maskAlternate, .maskSecondaryFn])
        // The first modifier starts afresh: what was pressed before it doesn't count.
        guard !held.isEmpty else {
            let fires = completed && !spoiled
            self = ModifierChord()
            return fires
        }
        if !isHeld { self = ModifierChord() }
        isHeld = true
        if !held.isSubset(of: Self.keys) { spoiled = true }
        if held == Self.keys { completed = true }
        return false
    }
}

/// Watches the keyboard for the chord, which the shortcut API can't: it needs a key next to the modifiers.
/// A listen-only event tap, allowed by the Accessibility permission, sees the presses in order, and also those
/// of shortcuts that macOS or another app takes (an `NSEvent` monitor doesn't). Which key it was is not looked at.
@MainActor
final class ModifierChordMonitor {
    private let onChord: () -> Void
    private var chord = ModifierChord()
    private var tap: CFMachPort?
    private var source: CFRunLoopSource?
    private var trustPoll: Timer?

    init(onChord: @escaping () -> Void) { self.onChord = onChord }

    var isEnabled = false {
        didSet {
            guard isEnabled != oldValue else { return }
            stop()
            if isEnabled { start() }
        }
    }

    private func start() {
        // Without the permission there is no tap: wait until it is given.
        if Selection.isTrusted, installTap() { return }
        trustPoll = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, Selection.isTrusted, self.installTap() else { return }
                self.trustPoll?.invalidate()
                self.trustPoll = nil
            }
        }
    }

    private func stop() {
        trustPoll?.invalidate()
        trustPoll = nil
        if let source { CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes) }
        if let tap { CFMachPortInvalidate(tap) }
        source = nil
        tap = nil
        chord = ModifierChord()
    }

    private func installTap() -> Bool {
        let types: [CGEventType] = [.flagsChanged, .keyDown, .leftMouseDown, .rightMouseDown, .otherMouseDown]
        let callback: CGEventTapCallBack = { _, type, event, info in
            if let info {
                // The tap's source is on the main run loop.
                MainActor.assumeIsolated {
                    Unmanaged<ModifierChordMonitor>.fromOpaque(info).takeUnretainedValue().handle(type, flags: event.flags)
                }
            }
            return Unmanaged.passUnretained(event)
        }
        // The app keeps its monitor for as long as it runs; `stop` invalidates the tap.
        guard let tap = CGEvent.tapCreate(tap: .cghidEventTap, place: .headInsertEventTap, options: .listenOnly,
                                          eventsOfInterest: types.reduce(0) { $0 | 1 << CGEventMask($1.rawValue) },
                                          callback: callback, userInfo: Unmanaged.passUnretained(self).toOpaque()) else { return false }
        let source = CFMachPortCreateRunLoopSource(nil, tap, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        self.tap = tap
        self.source = source
        return true
    }

    private func handle(_ type: CGEventType, flags: CGEventFlags) {
        switch type {
        case .flagsChanged:
            if chord.changed(to: flags) { onChord() }
        case .tapDisabledByTimeout, .tapDisabledByUserInput:
            // macOS turns a tap off when the app was slow to answer. Events were missed: start over.
            chord = ModifierChord()
            if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
        default:
            chord.pressed()
        }
    }
}
