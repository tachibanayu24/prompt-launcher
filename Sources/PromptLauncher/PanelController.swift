import AppKit
import Carbon.HIToolbox
import Combine
import SwiftUI

/// Borderless glass panel in the middle of the screen. It takes keyboard focus without activating the app
/// (like Spotlight), so the app the text was selected in stays in front and can take the result back.
final class LauncherPanel: NSPanel {
    /// Dev builds run next to the user's real work: they may only take the keyboard when a test explicitly asks.
    var allowsKey = !AppInfo.isDevBuild
    override var canBecomeKey: Bool { allowsKey }
    override var canBecomeMain: Bool { true }
    var onCancel: (() -> Void)?
    /// Sees key presses before the text view does; returns true for the ones it handled.
    var onKeyDown: ((NSEvent) -> Bool)?
    /// Mouse-down on the panel's header: the controller moves the window itself (so it can snap).
    var beginDrag: ((NSEvent) -> Void)?

    /// Liquid Glass (and glass controls) switch to a lighter "inactive" rendering when the window loses key
    /// status. AppKit asks these (private) hooks which look to use; always answering "active" keeps the panel
    /// identical with or without focus. Key handling itself is untouched.
    @objc func _hasActiveAppearance() -> Bool { true }
    @objc func _hasActiveAppearanceIgnoringKeyFocus() -> Bool { true }
    @objc func _hasKeyAppearance() -> Bool { true }
    @objc func hasKeyAppearance() -> Bool { true }

    override func sendEvent(_ event: NSEvent) {
        if event.type == .keyDown, onKeyDown?(event) == true { return }
        super.sendEvent(event)
    }

    /// The app is usually not active, so ⌘-shortcuts must be routed to the main menu here.
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if event.type == .keyDown, onKeyDown?(event) == true { return true }
        if super.performKeyEquivalent(with: event) { return true }
        return NSApp.mainMenu?.performKeyEquivalent(with: event) ?? false
    }

    override func cancelOperation(_ sender: Any?) { onCancel?() }

    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
}

/// Owns the panel: where it appears, how tall it is, and what Return, ⌘C and Esc do in it.
@MainActor
final class PanelController: NSObject {
    let panel: LauncherPanel
    private let content: PanelContent
    /// What the panel shows.
    var session: RunSession { content.session }
    private let prefs = Preferences.shared
    var actions = PanelActions()

    private let clearGlass = NSGlassEffectView()
    private let glass = NSGlassEffectView()
    private let sheen = GlassSheen()
    private let toast = ToastView()
    private var cancellables = Set<AnyCancellable>()
    private var outsideClickMonitor: Any?
    private(set) var isShown = false
    /// Out of the way for a moment, with everything in it kept.
    private(set) var isSuspended = false
    private var animationGeneration = 0
    /// How tall the content wants to be, and how the panel gets there.
    private var height = HeightSpring(76)
    private var heightLink: CADisplayLink?
    private var lastFrameTime: CFTimeInterval = 0
    /// Until then the panel takes its height at once: it opens at its size, and only changes are animated.
    private var opensUntil = Date.distantPast
    private let placements = PanelPlacementStore()
    /// Where the panel hangs on the display it is on: its top edge stays put while it grows with the text.
    private var placement = PanelPlacement(centerOffset: 0, topMargin: 0)
    /// The visible frame of the display the panel is on, which `placement` is measured in.
    private var area = NSRect.zero
    private var isDragging = false

    private let cornerRadius: CGFloat = 22
    private var width: CGFloat = 680
    /// Box-drawn text is not wrapped, so it gets more room.
    private let preformattedWidth: CGFloat = 1040
    private let maxTextHeight: CGFloat = 420

    init(session: RunSession) {
        content = PanelContent(session: session)
        panel = LauncherPanel(contentRect: NSRect(x: 0, y: 0, width: width, height: 76),
                              styleMask: [.borderless, .nonactivatingPanel],
                              backing: .buffered, defer: false)
        super.init()
        configurePanel()
        buildContent()
        bind()
    }

    // MARK: Setup

    private func configurePanel() {
        panel.level = .popUpMenu
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle, .transient]
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.animationBehavior = .none
        panel.onCancel = { [weak self] in self?.actions.close() }
        panel.onKeyDown = { [weak self] event in self?.handleKeyDown(event) ?? false }
        panel.beginDrag = { [weak self] event in self?.drag(with: event) }
    }

    private func buildContent() {
        // Clipped to the rounded shape: the active glass rendering otherwise tints the square corners too.
        let root = NSView()
        root.wantsLayer = true
        root.layer?.cornerRadius = cornerRadius
        root.layer?.cornerCurve = .continuous
        root.layer?.masksToBounds = true
        panel.contentView = root

        // Two real Liquid Glass layers, both tinted deep: Apple's clear glass at the bottom, which keeps what
        // is behind it sharp and bright at the edges, and regular (frosted) glass above it, faded in by the
        // Opacity setting. A faint sheen on top gives the dark surface its edge.
        clearGlass.style = .clear
        clearGlass.cornerRadius = cornerRadius
        glass.style = .regular
        glass.cornerRadius = cornerRadius
        let view = PanelView(content: content,
                              actions: PanelActions(replace: { [weak self] in self?.actions.replace() },
                                                    submit: { [weak self] in self?.actions.submit() },
                                                    useModel: { [weak self] in self?.actions.useModel($0) },
                                                    stop: { [weak self] in self?.actions.stop() },
                                                    newConversation: { [weak self] in self?.actions.newConversation() },
                                                    capture: { [weak self] in self?.actions.capture() },
                                                    copy: { [weak self] in self?.actions.copy() },
                                                    retry: { [weak self] in self?.actions.retry() },
                                                    openSettings: { [weak self] in self?.actions.openSettings() },
                                                    close: { [weak self] in self?.actions.close() }),
                              maxTextHeight: maxTextHeight,
                              onHeight: { [weak self] height in self?.setContentHeight(height) })
        let host = NSHostingView(rootView: view)
        host.sizingOptions = []
        sheen.cornerRadius = cornerRadius
        for v in [clearGlass, glass, sheen, host] as [NSView] {
            v.frame = root.bounds
            v.autoresizingMask = [.width, .height]
            root.addSubview(v)
        }
        toast.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(toast)
        NSLayoutConstraint.activate([
            toast.centerXAnchor.constraint(equalTo: root.centerXAnchor),
            toast.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -8),
        ])
    }

    private func bind() {
        // Like a menu: switching to another app (⌘Tab, Dock) closes the panel.
        NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didActivateApplicationNotification)
            .compactMap { $0.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication }
            .filter { $0 != NSRunningApplication.current }
            .sink { [weak self] _ in self?.actions.close() }
            .store(in: &cancellables)

        prefs.$opacity.combineLatest(prefs.$theme)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _, _ in self?.applyAppearance() }
            .store(in: &cancellables)

        panel.publisher(for: \.effectiveAppearance)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.applyAppearance() }
            .store(in: &cancellables)
    }

    private func applyAppearance() {
        panel.appearance = prefs.theme.appearance
        let isDark = panel.effectiveAppearance.isDark
        // Smoked glass in dark mode, milk glass in light mode.
        let base = isDark
            ? NSColor(srgbRed: 0.035, green: 0.04, blue: 0.06, alpha: 1)
            : NSColor(srgbRed: 0.985, green: 0.985, blue: 0.98, alpha: 1)
        // 0 = tinted clear glass, 0.5 = frosted as well, 1 = nearly solid.
        let v = prefs.opacity
        clearGlass.tintColor = base.withAlphaComponent(isDark ? 0.56 : 0.3)
        glass.alphaValue = min(1, v / 0.5)
        glass.tintColor = base.withAlphaComponent((isDark ? 0.56 : 0.3) + max(0, v - 0.5) * 0.9)
        sheen.isDark = isDark
    }

    func showToast(_ message: String) {
        toast.show(message)
    }

    // MARK: Keys

    private func handleKeyDown(_ event: NSEvent) -> Bool {
        // While it fades out the panel takes no more keys; and a held Return acts once, not once per repeat.
        guard isShown else { return true }
        let isReturn = Int(event.keyCode) == kVK_Return || Int(event.keyCode) == kVK_ANSI_KeypadEnter
        if event.isARepeat, isReturn { return true }
        let modifiers = event.modifierFlags.intersection([.command, .shift, .option, .control])
        if modifiers == [.command], event.charactersIgnoringModifiers == "." {
            if session.phase == .running { actions.stop() }
            return true
        }
        if session.isConversation {
            let field = panel.firstResponder as? NSTextView
            // An input method is composing (Japanese, say): Return and Esc are for its candidates.
            if field?.hasMarkedText() == true { return false }
            if isReturn, modifiers == [.shift], let field, field.isEditable {
                field.insertNewlineIgnoringFieldEditor(nil)
                return true
            }
            if modifiers == [.command], event.charactersIgnoringModifiers?.lowercased() == "v",
               let image = AttachedImage.onPasteboard(.general) {
                session.attach(image)
                return true
            }
            // With nothing typed, Return is about the answer, as for any command.
            if isReturn, modifiers.isEmpty, !session.question.isBlank {
                actions.submit()
                return true
            }
        }
        switch (Int(event.keyCode), modifiers) {
        case (kVK_Return, []), (kVK_ANSI_KeypadEnter, []):
            actions.replace()
            return true
        case (kVK_Escape, []):
            actions.close()
            return true
        default:
            // By the letter, not the key: C sits elsewhere on other layouts.
            guard modifiers == [.command], event.charactersIgnoringModifiers?.lowercased() == "c" else { return false }
            // With part of the result selected, ⌘C copies that part, as anywhere else.
            if let text = panel.firstResponder as? NSTextView, text.selectedRange().length > 0 { return false }
            actions.copy()
            return true
        }
    }

    // MARK: Show / hide

    /// `takeFocus: false` only for dev previews.
    func show(_ session: RunSession? = nil, takeFocus: Bool = true) {
        if let session, session !== content.session { content.session = session }
        let screen = pointerScreen()
        let vf = screen.visibleFrame
        animationGeneration += 1
        if isShown {
            // Already up (another command on the same text): stay where the user is looking.
            if takeFocus { panel.makeKeyAndOrderFront(nil) }
            return
        }
        placement = PanelPlacementStore.resolve(placements.saved, on: screen.displayInfo)
        area = vf
        width = !self.session.isConversation && TextShape.isPreformatted(self.session.source) ? preformattedWidth : 680
        opensUntil = .now + 0.15
        height.jump()
        isShown = true
        if NSApp.isHidden { NSApp.unhideWithoutActivation() }
        panel.alphaValue = 0
        // Only the fade is animated: the frame keeps following the text while it streams in.
        panel.setFrame(frame(on: vf), display: true)
        panel.orderFrontRegardless()
        if takeFocus { panel.makeKeyAndOrderFront(nil) }
        installOutsideClickMonitor()

        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.18
            ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
            panel.animator().alphaValue = 1
        }
    }

    /// `completion` runs once the panel has given the keyboard back to the app underneath.
    func hide(completion: (() -> Void)? = nil) {
        guard isShown else {
            completion?()
            return
        }
        removeOutsideClickMonitor()
        animationGeneration += 1
        let generation = animationGeneration
        isShown = false
        stopHeightLink()
        // Clicks go through to what is underneath at once; the fade is only for the eye.
        panel.ignoresMouseEvents = true

        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = 0.14
            ctx.timingFunction = CAMediaTimingFunction(name: .easeIn)
            panel.animator().alphaValue = 0
        }, completionHandler: { [weak self] in
            MainActor.assumeIsolated {
                guard let self else { return }
                if generation == self.animationGeneration {
                    self.panel.orderOut(nil)
                }
                self.panel.ignoresMouseEvents = false
                completion?()
            }
        })
    }

    /// Takes the panel off the screen without closing it.
    func suspend() {
        guard isShown, !isSuspended else { return }
        isSuspended = true
        removeOutsideClickMonitor()
        panel.orderOut(nil)
    }

    func resume() {
        guard isSuspended else { return }
        isSuspended = false
        panel.makeKeyAndOrderFront(nil)
        panel.orderFrontRegardless()
        installOutsideClickMonitor()
    }

    private func frame(on visible: NSRect? = nil) -> NSRect {
        placement.frame(for: NSSize(width: width, height: height.value.rounded()), in: visible ?? area)
    }

    private func pointerScreen() -> NSScreen {
        let mouse = NSEvent.mouseLocation
        return NSScreen.screens.first { NSMouseInRect(mouse, $0.frame, false) } ?? NSScreen.main ?? NSScreen.screens[0]
    }

    /// Moves the window with the pointer until the button is released, snapping to the center line and the
    /// screen edges (⌘ = no snap). Where it is dropped is where it comes up next on that display.
    private func drag(with event: NSEvent) {
        let grab = NSEvent.mouseLocation
        // The top-left corner is what the pointer holds: the text may still be growing downwards.
        let corner = NSPoint(x: panel.frame.minX, y: panel.frame.maxY)
        var moved = false
        isDragging = true
        defer { isDragging = false }
        while let next = panel.nextEvent(matching: [.leftMouseDragged, .leftMouseUp]), next.type != .leftMouseUp {
            // Closed under the pointer (Esc, a shortcut): the drag is over.
            guard isShown else { return }
            let mouse = NSEvent.mouseLocation
            let dx = mouse.x - grab.x, dy = mouse.y - grab.y
            guard moved || abs(dx) > 2 || abs(dy) > 2 else { continue }
            moved = true
            let size = panel.frame.size
            let frame = NSRect(x: corner.x + dx, y: corner.y + dy - size.height, width: size.width, height: size.height)
            panel.setFrameOrigin(PanelPlacement.dragged(frame, in: pointerScreen().visibleFrame,
                                                        snapping: !next.modifierFlags.contains(.command)).origin)
        }
        guard moved, isShown else { return }
        // From here on the panel belongs to the display it was dropped on.
        let screen = pointerScreen()
        area = screen.visibleFrame
        placement = PanelPlacement(frame: panel.frame, in: area)
        placements.save(placement, on: screen.displayInfo)
    }

    private func setContentHeight(_ target: CGFloat) {
        guard abs(target - height.target) > 0.5 else { return }
        height.target = target
        // Not from within the layout pass that reports the height: resized there, the window can end up smaller
        // than its content, which then loses its top.
        DispatchQueue.main.async { [weak self] in self?.followContent() }
    }

    private func followContent() {
        guard isShown, !height.isSettled else { return }
        if Date.now < opensUntil || NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            height.jump()
            applyHeight()
        } else if heightLink == nil {
            lastFrameTime = CACurrentMediaTime()
            heightLink = panel.contentView?.displayLink(target: self, selector: #selector(stepHeight))
            // While the header is dragged too.
            heightLink?.add(to: .main, forMode: .common)
        }
    }

    @objc private func stepHeight(_ link: CADisplayLink) {
        let now = CACurrentMediaTime()
        height.step(min(now - lastFrameTime, 1.0 / 30))
        lastFrameTime = now
        applyHeight()
        if height.isSettled { stopHeightLink() }
    }

    private func stopHeightLink() {
        heightLink?.invalidate()
        heightLink = nil
    }

    private func applyHeight() {
        guard isDragging else {
            panel.setFrame(frame(), display: true)
            return
        }
        // Under the pointer the panel grows from its top edge, wherever that is being held.
        let current = panel.frame, height = height.value.rounded()
        panel.setFrame(NSRect(x: current.minX, y: current.maxY - height, width: current.width, height: height), display: true)
    }

    /// Like a menu: a click anywhere else closes the panel. (Clicks in Settings are events of this app,
    /// which a global monitor never sees.)
    private func installOutsideClickMonitor() {
        removeOutsideClickMonitor()
        outsideClickMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            MainActor.assumeIsolated { self?.actions.close() }
        }
    }

    private func removeOutsideClickMonitor() {
        if let monitor = outsideClickMonitor { NSEvent.removeMonitor(monitor) }
        outsideClickMonitor = nil
    }
}

/// What makes a dark pane read as glass: light caught along the top edge, fading into the surface, and a
/// hairline all the way round.
final class GlassSheen: NSView {
    private let gradient = CAGradientLayer()
    private let rim = CAGradientLayer()
    private let rimMask = CAShapeLayer()
    var cornerRadius: CGFloat = 22
    var isDark = true { didSet { needsLayout = true } }

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.addSublayer(gradient)
        layer?.addSublayer(rim)
        rimMask.fillColor = nil
        rimMask.strokeColor = NSColor.black.cgColor
        rimMask.lineWidth = 1
        rim.mask = rimMask
    }

    required init?(coder: NSCoder) { fatalError() }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let light = isDark ? NSColor.white : NSColor.white
        // AppKit layers are not flipped: 1 is the top.
        gradient.frame = bounds
        gradient.startPoint = CGPoint(x: 0.5, y: 1)
        gradient.endPoint = CGPoint(x: 0.5, y: 0)
        gradient.colors = [light.withAlphaComponent(isDark ? 0.07 : 0.35).cgColor, light.withAlphaComponent(0).cgColor]
        gradient.locations = [0, NSNumber(value: Double(min(1, 110 / max(bounds.height, 1))))]
        rim.frame = bounds
        rim.startPoint = CGPoint(x: 0.5, y: 1)
        rim.endPoint = CGPoint(x: 0.5, y: 0)
        rim.colors = [light.withAlphaComponent(isDark ? 0.3 : 0.7).cgColor, light.withAlphaComponent(isDark ? 0.07 : 0.3).cgColor]
        rimMask.frame = bounds
        rimMask.path = CGPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), cornerWidth: cornerRadius - 0.5,
                              cornerHeight: cornerRadius - 0.5, transform: nil)
        CATransaction.commit()
    }
}

/// A small glass pill message that fades in and out at the bottom of the panel.
final class ToastView: NSView {
    private let label = NSTextField(labelWithString: "")
    private var hideWork: DispatchWorkItem?

    override init(frame: NSRect) {
        super.init(frame: frame)
        alphaValue = 0
        label.font = .systemFont(ofSize: 12, weight: .medium)
        label.textColor = .labelColor
        label.lineBreakMode = .byTruncatingTail
        label.translatesAutoresizingMaskIntoConstraints = false

        let glass = NSGlassEffectView()
        glass.cornerRadius = 14
        let inner = NSView()
        glass.contentView = inner
        inner.addSubview(label)
        glass.translatesAutoresizingMaskIntoConstraints = false
        addSubview(glass)
        NSLayoutConstraint.activate([
            glass.leadingAnchor.constraint(equalTo: leadingAnchor),
            glass.trailingAnchor.constraint(equalTo: trailingAnchor),
            glass.topAnchor.constraint(equalTo: topAnchor),
            glass.bottomAnchor.constraint(equalTo: bottomAnchor),
            glass.heightAnchor.constraint(equalToConstant: 28),
            label.leadingAnchor.constraint(equalTo: glass.leadingAnchor, constant: 14),
            label.trailingAnchor.constraint(equalTo: glass.trailingAnchor, constant: -14),
            label.centerYAnchor.constraint(equalTo: glass.centerYAnchor),
            label.widthAnchor.constraint(lessThanOrEqualToConstant: 300),
        ])
    }

    required init?(coder: NSCoder) { fatalError() }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    func show(_ message: String) {
        label.stringValue = message
        hideWork?.cancel()
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.18
            animator().alphaValue = 1
        }
        let work = DispatchWorkItem { [weak self] in
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.3
                self?.animator().alphaValue = 0
            }
        }
        hideWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.2, execute: work)
    }
}
