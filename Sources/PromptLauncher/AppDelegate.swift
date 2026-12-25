import AppKit
import Combine
import KeyboardShortcuts
import SwiftUI

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate, NSMenuDelegate {
    private let prefs = Preferences.shared
    private let keys = APIKeyStore.shared
    private let store = CommandStore()
    private var session: RunSession!
    private var panel: PanelController!
    private var settingsWindow: NSWindow?
    /// Where the text in the panel was selected: the only place its result may be pasted.
    private var origin: Selection.Origin?
    /// Reading a selection takes a moment; a second press in that moment must not start a second read.
    private var isReadingSelection = false
    /// Between Return and the paste the run is kept, whatever closes the panel: a paste that can't happen
    /// hands the result back.
    private var isPasting = false
    private var noSelectionNotice = 0
    private let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    private lazy var chordMonitor = ModifierChordMonitor { [weak self] in self?.ask() }
    private var cancellables = Set<AnyCancellable>()

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        let keys = keys
        session = RunSession(generator: GeminiClient(apiKey: { keys.key }))
        panel = PanelController(session: session)
        panel.actions = PanelActions(replace: { [weak self] in self?.replaceSelection() },
                                     submit: { [weak self] in self?.submitQuestion() },
                                     useModel: { [weak self] in self?.useModel($0) },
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
    /// With the panel already up, the command runs on the text that is in it (Japanese ↔ English, say).
    private func trigger(_ id: String) {
        guard let command = store.command(id: id), !panel.isSuspended else { return }
        if panel.isShown, !session.source.isEmpty {
            session.run(command, on: session.source, defaultModel: prefs.effectiveModel)
            return
        }
        // A question without a selection is on screen: the keyboard is ours, there is nothing to read.
        if panel.isShown, origin != nil { return }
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
            self.origin = selection.origin
            self.run(command, on: selection.text)
        }
    }

    /// Opens the panel to type a prompt, with the selection of the app in front if there is one. With the panel
    /// already up, the next question is about the same text.
    private func ask() {
        if panel.isShown, origin != nil {
            if session.phase != .asking { session.ask(about: session.source, model: prefs.askModel, defaultModel: prefs.effectiveModel) }
            return
        }
        guard let app = appToRead(for: .ask()) else { return }
        isReadingSelection = true
        Task { [weak self] in
            var isOpen = false
            let selection = await Selection.readIfAny(from: app) { origin in
                // Don't make the user wait for a selection there may not be: it is added when it comes.
                isOpen = true
                self?.openQuestion(about: "", from: origin)
            }
            guard let self else { return }
            self.isReadingSelection = false
            // Closed or sent in the meantime: the selection has nothing to be added to.
            if isOpen, !self.panel.isShown || self.session.phase != .asking { return }
            guard self.accepts(selection.text, for: .ask()) else { return }
            if isOpen {
                self.session.attach(selection.text)
            } else {
                self.openQuestion(about: selection.text, from: selection.origin)
            }
        }
    }

    private func openQuestion(about text: String, from origin: Selection.Origin) {
        self.origin = origin
        session.ask(about: text, model: prefs.askModel, defaultModel: prefs.effectiveModel)
        panel.show()
    }

    private func submitQuestion() {
        guard panel.isShown else { return }
        session.submitQuestion(defaultModel: prefs.effectiveModel)
    }

    /// The camera button: the panel steps aside while a part of the screen is picked, and comes back with it.
    private func captureScreen() {
        guard panel.isShown, !panel.isSuspended, session.takesQuestion else { return }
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
            if let image { self.session.attach(image) }
            self.panel.resume()
        }
    }

    /// The app in front, when its selection can be read now.
    private func appToRead(for command: PromptCommand) -> NSRunningApplication? {
        guard Selection.isTrusted else {
            Selection.requestTrust()
            session.fail(.needsAccessibility, command: command)
            panel.show()
            return nil
        }
        // Our own windows (Settings) hold nothing to work on.
        guard let app = NSWorkspace.shared.frontmostApplication, app != .current, !isReadingSelection else { return nil }
        return app
    }

    /// False, having said so, when the selection is too long to send.
    private func accepts(_ text: String, for command: PromptCommand) -> Bool {
        guard text.count > TextSafety.maxSelectionLength else { return true }
        session.fail(.message("The selection is too long: \(text.count.formatted()) characters, and the limit is \(TextSafety.maxSelectionLength.formatted())."), command: command)
        panel.show()
        return false
    }

    /// Nothing to work on: say so, then get out of the way.
    private func showNoSelection(for command: PromptCommand) {
        session.fail(.noSelection, command: command)
        panel.show()
        noSelectionNotice += 1
        let notice = noSelectionNotice
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.6) { [weak self] in
            // Still this notice: a later one gets its own time.
            guard let self, self.noSelectionNotice == notice, self.session.phase == .failed(.noSelection) else { return }
            self.closePanel()
        }
    }

    private func run(_ command: PromptCommand, on text: String, takeFocus: Bool = true) {
        session.run(command, on: text, defaultModel: prefs.effectiveModel)
        panel.show(takeFocus: takeFocus)
    }

    private func retry() {
        session.retry(defaultModel: prefs.effectiveModel)
    }

    /// The model picked in the panel is kept for the command on screen, or for questions.
    private func useModel(_ model: String) {
        guard let command = session.command, panel.isShown, !isPasting else { return }
        if command.isQuestion {
            prefs.askModel = model
        } else if var saved = store.command(id: command.id) {
            saved.model = model
            store.save(saved)
        }
        session.use(model: model)
    }

    /// Return: the result goes where the selection was — once, and only there.
    private func replaceSelection() {
        guard session.hasResult, panel.isShown, !isPasting, let origin else { return }
        let text = session.output
        isPasting = true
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
                    self.panel.show()
                    self.panel.showToast("Couldn’t paste there — copied instead")
                }
            }
        }
    }

    private func copyResult() {
        guard session.hasResult, panel.isShown else { return }
        let text = session.output
        copyToClipboard(text)
        panel.showToast("Copied")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
            // Still the same result on screen: a new run in the meantime keeps its panel.
            guard let self, self.session.output == text else { return }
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
        session.cancel()
        panel.hide { [weak self] in self?.forgetRun() }
    }

    /// Nothing of a run outlives its panel: the selected text and the answer are dropped.
    private func forgetRun() {
        guard !panel.isShown, !isPasting else { return }
        session.clear()
        origin = nil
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
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { self.ask() }
    }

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
            app.run(command, on: String(parts[1]), takeFocus: false)
        }
        observeDev("fail") { app, object in
            let failure: RunSession.Failure = switch object {
            case "missingKey": .missingKey
            case "noSelection": .noSelection
            case "needsAccessibility": .needsAccessibility
            default: .message(object ?? "Something went wrong")
            }
            app.session.fail(failure, command: app.store.commands.first)
            app.panel.show(takeFocus: false)
        }
        // The selected text, which may be empty; then the question typed about it.
        observeDev("ask") { app, object in
            app.session.ask(about: object ?? "", model: app.prefs.askModel, defaultModel: app.prefs.effectiveModel)
            app.panel.show(takeFocus: false)
        }
        // The real thing, as ⌃⇧⌘ does it: reads the selection of the app in front and takes the keyboard.
        observeDev("summon") { app, _ in
            app.panel.panel.allowsKey = true
            app.ask()
        }
        observeDev("submit") { app, object in
            app.session.question = object ?? ""
            app.submitQuestion()
        }
        observeDev("model") { app, object in app.useModel(object ?? "") }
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
