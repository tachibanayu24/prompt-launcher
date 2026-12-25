import Combine
import Foundation

/// What the panel shows: one command running over one piece of text.
@MainActor
final class RunSession: ObservableObject {
    enum Phase: Equatable {
        case idle
        /// Waiting for the user to type what to do.
        case asking
        case running
        case done
        case failed(Failure)
    }

    /// How long a finished run took, and its tokens when the API said.
    struct Stats: Equatable {
        var duration: Duration
        var usage: TokenUsage?

        var label: String {
            let seconds = duration.formatted(.units(allowed: [.seconds], width: .narrow, fractionalPart: .show(length: 1)))
            guard let usage else { return seconds }
            return "\(seconds) · ↑\(usage.input.formatted()) ↓\(usage.output.formatted())"
        }
    }

    enum Failure: Equatable {
        case missingKey
        case noSelection
        case needsAccessibility
        case message(String)
    }

    @Published private(set) var command: PromptCommand?
    @Published private(set) var model = ""
    @Published private(set) var source = ""
    @Published private(set) var output = ""
    @Published private(set) var phase: Phase = .idle
    @Published private(set) var stats: Stats?
    /// The questions before the one on screen, with their answers.
    @Published private(set) var history: [Turn] = []
    /// What is being typed, in a conversation.
    @Published var question = ""
    /// The pictures that go with what is being typed, and those that went with the question on screen.
    @Published private(set) var images: [AttachedImage] = []
    @Published private(set) var sentImages: [AttachedImage] = []

    private let generator: TextGenerator
    private let makeTag: () -> String
    private var task: Task<Void, Never>?
    /// Bumped by every run, so a stream that was replaced can't write into the new one.
    private(set) var generation = 0
    /// Where the text was selected, or the keyboard was: the only place a result may be pasted.
    var origin: Selection.Origin?
    /// Whether something is selected there, so that a result replaces it.
    @Published var replacesSelection = false

    init(generator: TextGenerator, makeTag: @escaping () -> String = Prompt.newTag) {
        self.generator = generator
        self.makeTag = makeTag
    }

    var hasResult: Bool { phase == .done && !output.isEmpty }

    /// Questions and answers, with a field to type the next one in; otherwise a command that ran on a text.
    var isConversation: Bool { command?.isQuestion == true }
    /// Whether something was asked already.
    var hasTranscript: Bool { isConversation && command?.prompt.isEmpty == false }
    var canSubmit: Bool { isConversation && phase != .running && !question.isBlank }

    private static let updateInterval: Duration = .milliseconds(80)

    @discardableResult
    func run(_ command: PromptCommand, on text: String, defaultModel: String) -> Task<Void, Never> {
        task?.cancel()
        generation += 1
        let generation = generation
        let model = Self.model(for: command, defaultModel: defaultModel)
        self.command = command
        self.model = model
        source = text
        output = ""
        if !command.isQuestion {
            history = []
            sentImages = []
        }
        stats = nil
        phase = .running
        let startedAt = ContinuousClock.now
        let tag = makeTag()
        let request = Prompt.request(for: command, on: text, with: sentImages, after: history, tag: tag)
        let stream = generator.stream(model: model, system: request.system, messages: request.messages)
        let task = Task { [weak self] in
            do {
                // Every change of the output lays the whole text out again: the words are handed over a dozen
                // times a second, not once per chunk.
                var pending = ""
                var shownAt = ContinuousClock.now - .seconds(1)
                var usage: TokenUsage?
                for try await chunk in stream {
                    guard let self, self.generation == generation else { return }
                    guard case .text(let delta) = chunk else {
                        if case .usage(let total) = chunk { usage = total }
                        continue
                    }
                    pending += TextSafety.clean(delta)
                    if ContinuousClock.now - shownAt >= RunSession.updateInterval {
                        self.output += pending
                        pending = ""
                        shownAt = .now
                    }
                }
                guard let self, self.generation == generation else { return }
                self.output = (self.output + pending).trimmingCharacters(in: .whitespacesAndNewlines)
                self.stats = Stats(duration: ContinuousClock.now - startedAt, usage: usage)
                self.phase = .done
            } catch {
                guard let self, self.generation == generation, !(error is CancellationError) else { return }
                self.phase = .failed((error as? GeminiError) == .missingKey ? .missingKey : .message(error.localizedDescription))
            }
        }
        self.task = task
        return task
    }

    private static func model(for command: PromptCommand, defaultModel: String) -> String {
        let own = command.model.trimmingCharacters(in: .whitespacesAndNewlines)
        return own.isEmpty ? defaultModel : own
    }

    /// Switches what is on screen to another model: a run is done over with it, a question yet to be sent
    /// will go to it.
    func use(model: String) {
        guard var command, model != self.model else { return }
        command.model = model
        self.command = command
        self.model = model
        if phase != .asking { retry(defaultModel: model) }
    }

    /// Starts a conversation about `text`, which may be empty. What is typed and not sent yet stays.
    func ask(about text: String, model: String = "", defaultModel: String = "") {
        let draft = (question, images)
        clear()
        (question, images) = draft
        let command = PromptCommand.ask(model: model)
        self.command = command
        self.model = Self.model(for: command, defaultModel: defaultModel)
        source = text
        phase = .asking
    }

    func attach(_ image: AttachedImage) {
        guard isConversation else { return }
        images.append(image)
    }

    func remove(_ image: AttachedImage) {
        images.removeAll { $0 == image }
    }

    /// Runs what the user typed; nil when there is nothing to run.
    @discardableResult
    func submitQuestion(defaultModel: String) -> Task<Void, Never>? {
        guard canSubmit else { return nil }
        if hasResult, let command { history.append(Turn(question: command.prompt, images: sentImages, answer: output)) }
        // Only what is sent leaves the field: a rerun keeps a question that is half typed.
        let command = PromptCommand.ask(question, model: command?.model ?? "")
        question = ""
        sentImages = images
        images = []
        return run(command, on: source, defaultModel: defaultModel)
    }

    /// Ends a run early. What was written so far is kept; before the first word it is as if it was never sent.
    func stop() {
        guard phase == .running else { return }
        cancel()
        output = output.trimmingCharacters(in: .whitespacesAndNewlines)
        guard output.isEmpty else {
            phase = .done
            return
        }
        guard isConversation, let command else { return }
        if question.isBlank { question = command.prompt }
        images = sentImages + images
        if let last = history.popLast() {
            self.command = .ask(last.question, model: command.model)
            sentImages = last.images
            output = last.answer
            phase = .done
        } else {
            self.command = .ask(model: command.model)
            sentImages = []
            phase = .asking
        }
    }

    /// Runs the same text through the same command again.
    func retry(defaultModel: String) {
        guard phase != .asking, let command, !source.isEmpty || (command.isQuestion && !command.prompt.isEmpty) else { return }
        run(command, on: source, defaultModel: defaultModel)
    }

    func fail(_ failure: Failure, command: PromptCommand?) {
        cancel()
        self.command = command
        source = ""
        output = ""
        history = []
        sentImages = []
        phase = .failed(failure)
    }

    func cancel() {
        task?.cancel()
        task = nil
        generation += 1
        if phase == .running { phase = .idle }
    }

    /// Forgets the selected text and the answer: nothing of a run is kept once its panel is gone.
    func clear() {
        cancel()
        command = nil
        model = ""
        source = ""
        output = ""
        question = ""
        history = []
        images = []
        sentImages = []
        stats = nil
        origin = nil
        phase = .idle
    }
}
