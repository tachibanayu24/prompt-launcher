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
    /// What is being typed while the phase is `asking`.
    @Published var question = ""

    private let generator: TextGenerator
    private let makeTag: () -> String
    private var task: Task<Void, Never>?
    /// Bumped by every run, so a stream that was replaced can't write into the new one.
    private var generation = 0

    init(generator: TextGenerator, makeTag: @escaping () -> String = Prompt.newTag) {
        self.generator = generator
        self.makeTag = makeTag
    }

    var hasResult: Bool { phase == .done && !output.isEmpty }

    private static let updateInterval: Duration = .milliseconds(80)

    @discardableResult
    func run(_ command: PromptCommand, on text: String, defaultModel: String) -> Task<Void, Never> {
        task?.cancel()
        generation += 1
        let generation = generation
        let own = command.model.trimmingCharacters(in: .whitespacesAndNewlines)
        let model = own.isEmpty ? defaultModel : own
        self.command = command
        self.model = model
        source = text
        output = ""
        phase = .running
        let tag = makeTag()
        let request = Prompt.request(for: command, on: text, tag: tag)
        let stream = generator.stream(model: model, system: request.system, text: request.user)
        let task = Task { [weak self] in
            do {
                // Every change of the output lays the whole text out again: the words are handed over a dozen
                // times a second, not once per chunk.
                var pending = ""
                var shownAt = ContinuousClock.now - .seconds(1)
                for try await delta in stream {
                    guard let self, self.generation == generation else { return }
                    pending += TextSafety.clean(delta)
                    if ContinuousClock.now - shownAt >= RunSession.updateInterval {
                        self.output += pending
                        pending = ""
                        shownAt = .now
                    }
                }
                guard let self, self.generation == generation else { return }
                self.output = (self.output + pending).trimmingCharacters(in: .whitespacesAndNewlines)
                self.phase = .done
            } catch {
                guard let self, self.generation == generation, !(error is CancellationError) else { return }
                self.phase = .failed((error as? GeminiError) == .missingKey ? .missingKey : .message(error.localizedDescription))
            }
        }
        self.task = task
        return task
    }

    /// Asks the user what to do with `text`, which may be empty.
    func ask(about text: String) {
        clear()
        command = .ask()
        source = text
        phase = .asking
    }

    /// Runs what the user typed; nil when there is nothing to run.
    @discardableResult
    func submitQuestion(defaultModel: String) -> Task<Void, Never>? {
        guard phase == .asking, !question.isBlank else { return nil }
        return run(.ask(question), on: source, defaultModel: defaultModel)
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
        phase = .idle
    }
}
