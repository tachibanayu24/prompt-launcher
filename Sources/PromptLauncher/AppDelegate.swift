import AppKit
import Combine
import KeyboardShortcuts
import SwiftUI

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate, NSMenuDelegate {
    private let prefs = Preferences.shared
    private let keys = APIKeyStore.shared
    private let store = CommandStore()
    /// The command that ran on a text; forgotten when the panel closes.
    private var run: RunSession!
    /// Questions and answers; kept for a while after the panel closes, and not touched by commands.
    private var conversation: RunSession!
    /// When the panel closed on the conversation.
    private var conversationClosedAt: Date?
    private static let conversationLifetime: TimeInterval = 5 * 60
    private var panel: PanelController!
    private var settingsWindow: NSWindow?
    /// Reading a selection takes a moment; a second press in that moment must not start a second read.
    private var isReadingSelection = false
    /// Between Return and the paste the run is kept, whatever closes the panel: a paste that can't happen
    /// hands the result back.
    private var isPasting = false
    private var noSelectionNotice = 0
    private let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    private lazy var chordMonitor = ModifierChordMonitor { [weak self] in self?.toggleConversation() }
    private var cancellables = Set<AnyCancellable>()

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        let keys = keys
        let gemini = GeminiClient(apiKey: { keys.key })
        run = RunSession(generator: gemini)
        conversation = RunSession(generator: gemini)
        panel = PanelController(session: run)
        panel.actions = PanelActions(replace: { [weak self] in self?.replaceSelection() },
                                     submit: { [weak self] in self?.submitQuestion() },
                                     useModel: { [weak self] in self?.useModel($0) },
                                     stop: { [weak self] in self?.stop() },
                                     newConversation: { [weak self] in self?.newConversation() },
                                     capture: { [weak self] in self?.captureScreen() },
                                     copy: { [weak self] in self?.copyResult() },
                                     retry: { [weak self] in self?.retry() },
                                     openSettings: { [weak self] in self?.openSettings() },
                                     close: { [weak self] in self?.closePanel() })

        buildMainMenu()
        configureStatusItem()
        installDefaultShortcuts()
        // Shortcuts follow the list of commands.
        store.$commands
            .map { $0.map(\.id) }
            .removeDuplicates()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.registerShortcuts() }
            .store(in: &cancellables)
        prefs.$theme
            .receive(on: DispatchQueue.main)
            .sink { [weak self] theme in self?.settingsWindow?.appearance = theme.appearance }
            .store(in: &cancellables)
        // Not in dev builds, like the other shortcuts.
        if !AppInfo.isDevBuild {
            prefs.$asksOnChord
                .receive(on: DispatchQueue.main)
                .sink { [weak self] enabled in self?.chordMonitor.isEnabled = enabled }
                .store(in: &cancellables)
        }
        installDevHooks()

        // First run: the key is the one thing that can't have a default.
        if !keys.hasKey && !AppInfo.isDevBuild {
            DispatchQueue.main.async { self.openSettings() }
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        openSettings()
        return false
    }

    // MARK: Shortcuts

    /// The built-in commands start with shortcuts; set once, so clearing one in Settings sticks.
    private func installDefaultShortcuts() {
        let key = "didInstallDefaultShortcuts"
        // Not in dev builds: they must not grab the shortcuts of the installed app.
        guard !AppInfo.isDevBuild, !UserDefaults.standard.bool(forKey: key) else { return }
        UserDefaults.standard.set(true, forKey: key)
        for command in store.commands {
            guard let shortcut = PromptCommand.defaultShortcuts[command.id] else { continue }
            KeyboardShortcuts.setShortcut(shortcut, for: command.shortcutName)
        }
    }

    private func registerShortcuts() {
        KeyboardShortcuts.removeAllHandlers()
        for command in store.commands {
            let id = command.id
            KeyboardShortcuts.onKeyDown(for: command.shortcutName) { [weak self] in self?.trigger(id) }
        }
    }

    // MARK: Running a command

    /// A command's shortcut or menu item: take the selection of the app in front and run the command on it.
    /// With the panel already up, the command runs on the text that is in it (Japanese ↔ English, say), and the
    /// command that is on screen closes it.
    private func trigger(_ id: String) {
        guard let command = store.command(id: id), !panel.isSuspended else { return }
        if panel.isShown {
            let shown = panel.session
            if shown === run, shown.command?.id == id {
                closePanel()
                return
            }
            if !shown.source.isEmpty {
                run.origin = shown.origin
                start(command, on: shown.source)
                return
            }
            // A question without a selection is on screen: the keyboard is ours, there is nothing to read.
            if shown.isConversation { return }
        }
        guard let app = appToRead(for: command) else { return }
        isReadingSelection = true
        Task { [weak self] in
            let selection = await Selection.read(from: app)
            guard let self else { return }
            self.isReadingSelection = false
            guard let selection else {
                self.showNoSelection(for: command)
                return
            }
            guard self.accepts(selection.text, for: command) else { return }
            self.run.origin = selection.origin
            self.start(command, on: selection.text)
        }
    }

    private func start(_ command: PromptCommand, on text: String, takeFocus: Bool = true) {
        run.run(command, on: text, defaultModel: prefs.effectiveModel)
        showRun(takeFocus: takeFocus)
    }

    private func showRun(takeFocus: Bool = true) {
        if panel.isShown, panel.session === conversation { expireConversation() }
        panel.show(run, takeFocus: takeFocus)
    }

    /// The app in front, when its selection can be read now.
    private func appToRead(for command: PromptCommand) -> NSRunningApplication? {
        guard Selection.isTrusted else {
            Selection.requestTrust()
            fail(.needsAccessibility, command: command)
            return nil
        }
        // Our own windows (Settings) hold nothing to work on.
        guard let app = NSWorkspace.shared.frontmostApplication, app != .current, !isReadingSelection else { return nil }
        return app
    }

    /// False, having said so, when the selection is too long to send.
    private func accepts(_ text: String, for command: PromptCommand) -> Bool {
        guard text.count > TextSafety.maxSelectionLength else { return true }
        fail(.message("The selection is too long: \(text.count.formatted()) characters, and the limit is \(TextSafety.maxSelectionLength.formatted())."), command: command)
        return false
    }

    private func fail(_ failure: RunSession.Failure, command: PromptCommand, takeFocus: Bool = true) {
        // Said by a session of its own, also about a question: the conversation is still there afterwards.
        run.fail(failure, command: command.isQuestion ? nil : command)
        showRun(takeFocus: takeFocus)
    }

    /// Nothing to work on: say so, then get out of the way.
    private func showNoSelection(for command: PromptCommand) {
        fail(.noSelection, command: command)
        noSelectionNotice += 1
        let notice = noSelectionNotice
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.6) { [weak self] in
            // Still this notice: a later one gets its own time.
            guard let self, self.noSelectionNotice == notice, self.panel.session === self.run,
                  self.run.phase == .failed(.noSelection) else { return }
            self.closePanel()
        }
    }

    // MARK: Conversation

    /// ⌃⇧⌘ opens the conversation where it was left, and closes it again. A selection it isn't about yet starts
    /// a new one.
    private func toggleConversation() {
        guard !panel.isSuspended else { return }
        if panel.isShown, panel.session === conversation {
            closePanel()
            return
        }
        if panel.isShown, !run.source.isEmpty {
            showConversation(about: run.source, from: run.origin)
            return
        }
        // Closed and opened again before the app has answered: its selection is still on the way.
        if isReadingSelection, let origin = conversation.origin {
            showConversation(about: "", from: origin)
            return
        }
        guard let app = appToRead(for: .ask()) else { return }
        isReadingSelection = true
        Task { [weak self] in
            var opened: Int?
            let selection = await Selection.readIfAny(from: app) { origin in
                // Don't make the user wait for a selection there may not be: it is added when it comes.
                self?.showConversation(about: "", from: origin)
                opened = self?.conversation.generation
            }
            guard let self else { return }
            self.isReadingSelection = false
            // Closed or sent in the meantime: the selection has nothing to be added to.
            if let opened, !self.panel.isShown || self.conversation.generation != opened { return }
            guard self.accepts(selection.text, for: .ask()) else { return }
            self.showConversation(about: selection.text, from: selection.origin)
        }
    }

    private func showConversation(about text: String, from origin: Selection.Origin?, takeFocus: Bool = true) {
        if let closed = conversationClosedAt, Date.now.timeIntervalSince(closed) >= Self.conversationLifetime { conversation.clear() }
        conversationClosedAt = nil
        if !conversation.isConversation || (!text.isEmpty && text != conversation.source) {
            conversation.ask(about: text, model: prefs.askModel, defaultModel: prefs.effectiveModel)
        }
        conversation.origin = origin
        conversation.replacesSelection = !text.isEmpty
        panel.show(conversation, takeFocus: takeFocus)
    }

    /// ⌘N: a clean slate, in the same place.
    private func newConversation() {
        guard panel.isShown, !panel.isSuspended, panel.session === conversation else { return }
        let origin = conversation.origin, replacesSelection = conversation.replacesSelection
        conversation.clear()
        showConversation(about: "", from: origin)
        conversation.replacesSelection = replacesSelection
    }

    /// Nothing that was asked stays around for longer than it takes to come back to it.
    private func expireConversation() {
        let closedAt = Date.now
        conversationClosedAt = closedAt
        DispatchQueue.main.asyncAfter(wallDeadline: .now() + Self.conversationLifetime) { [weak self] in
            guard let self, self.conversationClosedAt == closedAt else { return }
            self.conversation.clear()
        }
    }

    private func submitQuestion() {
        guard panel.isShown, panel.session === conversation else { return }
        conversation.submitQuestion(defaultModel: prefs.effectiveModel)
    }

    /// The camera button: the panel steps aside while a part of the screen is picked, and comes back with it.
    private func captureScreen() {
        guard panel.isShown, !panel.isSuspended, panel.session === conversation else { return }
        guard ScreenCapture.isAllowed else {
            // Out of the way of the system's dialog; macOS restarts the app once it is allowed.
            closePanel()
            ScreenCapture.requestAccess()
            return
        }
        panel.suspend()
        Task { [weak self] in
            let image = await ScreenCapture.selectArea()
            guard let self else { return }
            if let image { self.conversation.attach(image) }
            self.panel.resume()
        }
    }

    // MARK: What can be done with a result

    private func stop() {
        let session = panel.session
        session.stop()
        // A command stopped before its first word has nothing to show.
        if session.phase == .idle { closePanel() }
    }

    /// The model picked in the panel is kept for the command on screen, or for questions.
    private func useModel(_ model: String) {
        let session = panel.session
        guard let command = session.command, panel.isShown, !isPasting else { return }
        if command.isQuestion {
            prefs.askModel = model
        } else if var saved = store.command(id: command.id) {
            saved.model = model
            store.save(saved)
        }
        session.use(model: model)
    }

    private func retry() {
        panel.session.retry(defaultModel: prefs.effectiveModel)
    }

    /// Return: the result goes where the selection was — once, and only there.
    private func replaceSelection() {
        let session = panel.session
        guard session.hasResult, panel.isShown, !isPasting, let origin = session.origin else { return }
        let text = session.output
        isPasting = true
        if session === conversation { expireConversation() }
        panel.hide { [weak self] in
            Task {
                let pasted = await Selection.paste(text, into: origin)
                guard let self else { return }
                self.isPasting = false
                if pasted {
                    self.forgetRun()
                } else {
                    // The keyboard has moved on: hand the result over instead of typing it somewhere else.
                    self.copyToClipboard(text)
                    self.conversationClosedAt = nil
                    self.panel.show(session)
                    self.panel.showToast("Couldn’t paste there — copied instead")
                }
            }
        }
    }

    private func copyResult() {
        let session = panel.session
        guard session.hasResult, panel.isShown else { return }
        let text = session.output
        copyToClipboard(text)
        panel.showToast("Copied")
        // A conversation goes on.
        guard session === run else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
            // Still the same result on screen: a new run in the meantime keeps its panel.
            guard let self, self.panel.session === self.run, self.run.output == text else { return }
            self.closePanel()
        }
    }

    private func copyToClipboard(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }

    private func closePanel() {
        // Picking a part of the screen clicks outside of the panel; that doesn't close it.
        guard !panel.isSuspended else { return }
        if panel.isShown {
            // An answer goes on being written while nobody looks; a command is over.
            if panel.session === conversation { expireConversation() } else { run.cancel() }
        }
        panel.hide { [weak self] in self?.forgetRun() }
    }

    /// Nothing of a command outlives its panel: the selected text and the result are dropped.
    private func forgetRun() {
        guard !panel.isShown || panel.session !== run, !isPasting else { return }
        run.clear()
    }

    // MARK: Menus

    private func configureStatusItem() {
        // Named, so macOS remembers where the user ⌘-drags it, across launches and updates.
        statusItem.autosaveName = "PromptLauncher"
        let image = NSImage(systemSymbolName: "character.cursor.ibeam", accessibilityDescription: "Prompt Launcher")?
            .withSymbolConfiguration(.init(pointSize: 14, weight: .medium))
        image?.isTemplate = true
        statusItem.button?.image = image
        let menu = NSMenu()
        menu.delegate = self
        statusItem.menu = menu
    }

    /// The menu bar menu lists the commands as they are now, each with its shortcut.
    func menuNeedsUpdate(_ menu: NSMenu) {
        guard menu === statusItem.menu else { return }
        menu.removeAllItems()
        menu.addItem(withTitle: "Ask…", action: #selector(askFromMenu), keyEquivalent: "").target = self
        for command in store.commands {
            let item = menu.addItem(withTitle: command.name, action: #selector(runFromMenu(_:)), keyEquivalent: "")
            item.representedObject = command.id
            item.target = self
            item.setShortcut(for: command.shortcutName)
        }
        menu.addItem(.separator())
        menu.addItem(withTitle: "Settings…", action: #selector(openSettings), keyEquivalent: ",").target = self
        menu.addItem(.separator())
        menu.addItem(withTitle: "Quit Prompt Launcher", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
    }

    /// Accessory apps show no menu bar, but key equivalents still route through the main menu.
    private func buildMainMenu() {
        let main = NSMenu()

        let appMenu = NSMenu()
        appMenu.addItem(withTitle: "Settings…", action: #selector(openSettings), keyEquivalent: ",").target = self
        appMenu.addItem(withTitle: "Quit Prompt Launcher", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        main.addItem(submenu: appMenu, title: "Prompt Launcher")

        let file = NSMenu(title: "File")
        file.addItem(withTitle: "New Conversation", action: #selector(newConversationFromMenu), keyEquivalent: "n").target = self
        file.addItem(withTitle: "Retry", action: #selector(retryFromMenu), keyEquivalent: "r").target = self
        file.addItem(withTitle: "Close", action: #selector(closeWindow), keyEquivalent: "w").target = self
        main.addItem(submenu: file, title: "File")

        let edit = NSMenu(title: "Edit")
        edit.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
        edit.addItem(withTitle: "Redo", action: Selector(("redo:")), keyEquivalent: "Z")
        edit.addItem(.separator())
        edit.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        main.addItem(submenu: edit, title: "Edit")

        let view = NSMenu(title: "View")
        view.addItem(withTitle: "Bigger", action: #selector(increaseText), keyEquivalent: "+").target = self
        view.addItem(withTitle: "Bigger", action: #selector(increaseText), keyEquivalent: "=").target = self
        view.addItem(withTitle: "Smaller", action: #selector(decreaseText), keyEquivalent: "-").target = self
        view.addItem(withTitle: "Actual Size", action: #selector(resetText), keyEquivalent: "0").target = self
        main.addItem(submenu: view, title: "View")

        NSApp.mainMenu = main
    }

    // MARK: Actions

    @objc private func runFromMenu(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? String else { return }
        // Let the menu close first, so the keyboard is back with the app that holds the selection.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { self.trigger(id) }
    }

    @objc private func askFromMenu() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { self.toggleConversation() }
    }

    @objc private func newConversationFromMenu() { newConversation() }

    @objc private func retryFromMenu() {
        guard panel.isShown else { return }
        retry()
    }

    @objc private func closeWindow() {
        if let window = NSApp.keyWindow, window === settingsWindow {
            window.performClose(nil)
        } else {
            closePanel()
        }
    }

    @objc private func increaseText() { prefs.textSize = min(Preferences.textSizeRange.upperBound, prefs.textSize + 1) }
    @objc private func decreaseText() { prefs.textSize = max(Preferences.textSizeRange.lowerBound, prefs.textSize - 1) }
    @objc private func resetText() { prefs.textSize = Preferences.defaultTextSize }

    /// Settings is an ordinary window: the panel steps aside and the app activates for it, so it can't end
    /// up behind the panel or floating over other apps.
    @objc func openSettings() {
        closePanel()
        if settingsWindow == nil {
            let window = NSWindow(contentRect: .zero, styleMask: [.titled, .closable], backing: .buffered, defer: false)
            let host = NSHostingController(rootView: SettingsView(store: store))
            host.sizingOptions = [.preferredContentSize]
            window.contentViewController = host
            window.setContentSize(host.view.fittingSize)
            window.title = "Prompt Launcher Settings"
            window.appearance = prefs.theme.appearance
            window.isReleasedWhenClosed = false
            window.delegate = self
            settingsWindow = window
            window.center()
        }
        NSApp.activate()
        settingsWindow?.makeKeyAndOrderFront(nil)
    }

    func windowWillClose(_ notification: Notification) {
        // Hand the keyboard back to the app used before Settings.
        guard (notification.object as? NSWindow) === settingsWindow, !panel.isShown else { return }
        NSApp.hide(nil)
    }

    // MARK: Dev hooks

    /// Dev builds only: lets tests drive the panel without synthesizing keyboard input or a selection.
    /// `PromptLauncherDev.run` takes "<command id>\n<text>" as its object.
    private func installDevHooks() {
        guard AppInfo.isDevBuild else { return }
        observeDev("run") { app, object in
            let parts = (object ?? "").split(separator: "\n", maxSplits: 1, omittingEmptySubsequences: false)
            guard parts.count == 2, let command = app.store.command(id: String(parts[0])) else { return }
            app.start(command, on: String(parts[1]), takeFocus: false)
        }
        observeDev("fail") { app, object in
            let failure: RunSession.Failure = switch object {
            case "missingKey": .missingKey
            case "noSelection": .noSelection
            case "needsAccessibility": .needsAccessibility
            default: .message(object ?? "Something went wrong")
            }
            guard let command = app.store.commands.first else { return }
            app.fail(failure, command: command, takeFocus: false)
        }
        // The selected text, which may be empty; then the question typed about it.
        observeDev("ask") { app, object in
            app.showConversation(about: object ?? "", from: nil, takeFocus: false)
        }
        // The real thing, as ⌃⇧⌘ does it: reads the selection of the app in front and takes the keyboard.
        observeDev("summon") { app, _ in
            app.panel.panel.allowsKey = true
            app.toggleConversation()
        }
        observeDev("submit") { app, object in
            app.conversation.question = object ?? ""
            app.submitQuestion()
        }
        observeDev("model") { app, object in app.useModel(object ?? "") }
        observeDev("stop") { app, _ in app.stop() }
        observeDev("copy") { app, _ in app.copyResult() }
        observeDev("close") { app, _ in app.closePanel() }
        observeDev("settings") { app, _ in app.openSettings() }
    }

    private func observeDev(_ name: String, _ handler: @escaping @MainActor (AppDelegate, String?) -> Void) {
        DistributedNotificationCenter.default().addObserver(forName: .init("PromptLauncherDev." + name), object: nil,
                                                            queue: .main) { [weak self] notification in
            let object = notification.object as? String
            MainActor.assumeIsolated {
                guard let self else { return }
                handler(self, object)
            }
        }
    }
}

private extension NSMenu {
    func addItem(submenu: NSMenu, title: String) {
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        item.submenu = submenu
        addItem(item)
    }
}
