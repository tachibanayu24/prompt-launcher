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
            // Whatever its height, the window is as tall as its content: a shorter one cuts the header off.
            for question in ["one", "one\ntwo\nthree", "one"] {
                session.question = question
                try await Task.sleep(for: .milliseconds(100))
                #expect(controller.panel.contentView?.frame.size == controller.panel.frame.size)
            }
            controller.hide { session.clear() }
            try await Task.sleep(for: .milliseconds(300))
        }
    }
}
