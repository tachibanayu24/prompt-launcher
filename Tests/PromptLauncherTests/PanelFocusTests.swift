import AppKit
import Testing
@testable import PromptLauncher

/// Takes the keyboard for a moment, so it runs in CI only, or with `CI=1 swift test`.
@MainActor
@Suite(.enabled(if: ProcessInfo.processInfo.environment["CI"] != nil))
struct PanelFocusTests {
    @Test func theQuestionCanBeTypedAtOnceEveryTimeThePanelOpens() async throws {
        NSApplication.shared.setActivationPolicy(.accessory)
        let session = RunSession(generator: ScriptedGenerator { _ in RunSessionTests.yielding(["ok"]) })
        let controller = PanelController(session: session)
        // The panel is reused: the second time is not like the first.
        for _ in 0..<3 {
            session.ask(about: "selected")
            controller.show()
            try await Task.sleep(for: .milliseconds(300))
            #expect((controller.panel.firstResponder as? NSTextView)?.isEditable == true)
            controller.hide { session.clear() }
            try await Task.sleep(for: .milliseconds(300))
        }
    }
}
