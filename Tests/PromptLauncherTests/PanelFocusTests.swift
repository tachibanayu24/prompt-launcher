import AppKit
import Testing
@testable import PromptLauncher

/// Takes the keyboard for a moment, so it runs in CI only, or with `CI=1 swift test`.
@MainActor
@Suite(.serialized, .enabled(if: ProcessInfo.processInfo.environment["CI"] != nil))
struct PanelFocusTests {
    @Test func whatIsTypedOutlivesPickingAPartOfTheScreen() async throws {
        NSApplication.shared.setActivationPolicy(.accessory)
        let session = RunSession(generator: ScriptedGenerator { _ in RunSessionTests.yielding(["ok"]) })
        let controller = PanelController(session: session)
        // The second time the panel opens the focus is asked for in another way.
        for _ in 0..<2 {
            session.ask(about: "")
            controller.show()
            try await Task.sleep(for: .milliseconds(300))
            func type(_ text: String) throws {
                let field = try #require(controller.panel.firstResponder as? NSTextView)
                field.insertText(text, replacementRange: NSRange(location: NSNotFound, length: 0))
            }
            try type("before")
            for _ in 0..<2 {
                controller.suspend()
                try await Task.sleep(for: .milliseconds(150))
                controller.resume()
                try await Task.sleep(for: .milliseconds(300))
            }
            try type(" after")
            try await Task.sleep(for: .milliseconds(100))
            #expect(session.question == "before after")
            controller.hide { session.clear() }
            try await Task.sleep(for: .milliseconds(300))
        }
    }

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
