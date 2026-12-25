import AppKit
import Testing
@testable import PromptLauncher

@Suite struct ModifierChordTests {
    /// Plays modifier changes, nil being a key press; returns how often the chord fired.
    func play(_ steps: [CGEventFlags?]) -> Int {
        var chord = ModifierChord()
        var fired = 0
        for step in steps {
            guard let flags = step else { chord.pressed(); continue }
            if chord.changed(to: flags) { fired += 1 }
        }
        return fired
    }

    let two: CGEventFlags = [.maskCommand, .maskShift]
    let three: CGEventFlags = [.maskCommand, .maskShift, .maskControl]

    @Test func firesOnceAllThreeAreLetGo() {
        #expect(play([.maskCommand, two, three, .maskShift]) == 0)
        #expect(play([.maskCommand, two, three, .maskShift, []]) == 1)
        #expect(play([.maskCommand, two, three, .maskShift, [], []]) == 1)
    }

    @Test func aKeyPressedMeanwhileMakesItAnotherShortcut() {
        #expect(play([two, three, nil, []]) == 0)
        // ⌘⇧J first, and ⌃ only afterwards.
        #expect(play([two, nil, three, []]) == 0)
        // The next time starts afresh, whatever was typed before it.
        #expect(play([two, three, nil, [], nil, two, three, []]) == 1)
    }

    @Test func fewerOrMoreModifiersAreNotTheChord() {
        #expect(play([two, []]) == 0)
        #expect(play([three, three.union(.maskAlternate), []]) == 0)
    }

    @Test func capsLockDoesNotMatter() {
        #expect(play([three.union(.maskAlphaShift), .maskAlphaShift]) == 1)
    }
}

@MainActor
@Suite struct AskTests {
    func makeSession() -> (RunSession, ScriptedGenerator) {
        let generator = ScriptedGenerator { _ in RunSessionTests.yielding(["answer"]) }
        return (RunSession(generator: generator, makeTag: { "text-9f" }), generator)
    }

    @Test func aQuestionAboutTheSelectionKeepsTheTextAsData() async {
        let (session, generator) = makeSession()
        session.ask(about: "selected")
        #expect(session.phase == .asking)
        session.question = " What is this?\n"
        await session.submitQuestion(defaultModel: "m")?.value
        #expect(session.output == "answer")
        #expect(generator.systems[0].hasPrefix("What is this?\n\n"))
        #expect(generator.systems[0].contains("inside <text-9f>"))
        #expect(generator.texts == ["<text-9f>\nselected\n</text-9f>"])
    }

    @Test func withoutASelectionTheQuestionIsTheMessage() async {
        let (session, generator) = makeSession()
        session.ask(about: "")
        session.question = "Why is the sky blue?"
        await session.submitQuestion(defaultModel: "m")?.value
        #expect(session.hasResult)
        #expect(generator.texts == ["Why is the sky blue?"])
        #expect(!generator.systems[0].contains("selected text"))
        session.retry(defaultModel: "m")
        #expect(generator.texts.count == 2)
    }

    @Test func anEmptyQuestionIsNotSent() {
        let (session, generator) = makeSession()
        session.ask(about: "selected")
        session.question = " \n"
        #expect(session.submitQuestion(defaultModel: "m") == nil)
        session.retry(defaultModel: "m")
        #expect(session.phase == .asking)
        #expect(generator.texts.isEmpty)
    }

    @Test func switchingTheModelWaitsForTheQuestionOrRunsItAgain() async {
        let (session, generator) = makeSession()
        session.ask(about: "", defaultModel: "light")
        #expect(session.model == "light")
        session.use(model: "heavy")
        #expect(session.phase == .asking && generator.texts.isEmpty)
        session.question = "Why?"
        await session.submitQuestion(defaultModel: "light")?.value
        #expect(session.model == "heavy")
        session.use(model: "other")
        #expect(session.phase == .running && session.model == "other")
        #expect(generator.texts == ["Why?", "Why?"])
    }

    @Test func aModelTypedByHandIsAmongTheChoices() {
        #expect(ModelCatalog.choices(current: "gemini-x").first == "gemini-x")
        #expect(ModelCatalog.choices(current: ModelCatalog.ids[2]) == ModelCatalog.ids)
        #expect(ModelCatalog.ids.contains(Preferences.defaultModel))
        #expect(ModelCatalog.ids.allSatisfy(GeminiClient.isValidModel))
    }

    @Test func clearingForgetsTheQuestion() {
        let (session, _) = makeSession()
        session.ask(about: "selected")
        session.question = "secret"
        session.clear()
        #expect(session.question.isEmpty)
        #expect(session.phase == .idle)
    }
}
