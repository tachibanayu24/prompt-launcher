import Combine
import Foundation

/// What the panel shows: one command running over one piece of text.
@MainActor
final class RunSession: ObservableObject {
    enum Phase: Equatable {
        case idle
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

    private let generator: TextGenerator
    private var task: Task<Void, Never>?
    /// Bumped by every run, so a stream that was replaced can't write into the new one.
    private var generation = 0

    init(generator: TextGenerator) {
        self.generator = generator
    }

    var hasResult: Bool { phase == .done && !output.isEmpty }

    @discardableResult
    func run(_ command: PromptCommand, on text: String, defaultModel: String) -> Task<Void, Never> {
        task?.cancel()
        generation += 1
        let generation = generation
        let model = command.model.isEmpty ? defaultModel : command.model
        self.command = command
        self.model = model
        source = text
        output = ""
        phase = .running
        let stream = generator.stream(model: model, system: Prompt.system(for: command), text: text)
        let task = Task { [weak self] in
            do {
                for try await delta in stream {
                    guard let self, self.generation == generation else { return }
                    self.output += delta
                }
                guard let self, self.generation == generation else { return }
                self.output = self.output.trimmingCharacters(in: .whitespacesAndNewlines)
                self.phase = .done
            } catch {
                guard let self, self.generation == generation, !(error is CancellationError) else { return }
                self.phase = .failed((error as? GeminiError) == .missingKey ? .missingKey : .message(error.localizedDescription))
            }
        }
        self.task = task
        return task
    }

    /// Runs the same text through the same command again.
    func retry(defaultModel: String) {
        guard let command, !source.isEmpty else { return }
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
}
