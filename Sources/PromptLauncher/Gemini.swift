import Foundation

/// Something that turns a prompt and a text into streamed output.
protocol TextGenerator {
    func stream(model: String, system: String, text: String) -> AsyncThrowingStream<String, Error>
}

struct GeminiError: LocalizedError, Equatable {
    var status: Int
    var message: String
    var errorDescription: String? { message }

    static let missingKey = GeminiError(status: 0, message: "No API key")
}

/// A response whose body arrives line by line.
struct HTTPStream {
    var status: Int
    var lines: AsyncThrowingStream<String, Error>
}

/// Talks to the Gemini API directly, streaming the answer as it is written.
final class GeminiClient: TextGenerator, @unchecked Sendable {
    typealias Transport = @Sendable (URLRequest) async throws -> HTTPStream

    /// Thinking makes a short answer wait; each model family has its own way to turn it down, and rejects
    /// the others with a 400. Tried in this order, the first one a model accepts is remembered.
    enum Thinking: String, CaseIterable {
        case minimalLevel, zeroBudget, lowLevel, modelDefault

        var config: [String: Any]? {
            switch self {
            case .minimalLevel: ["thinkingLevel": "minimal"]
            case .zeroBudget: ["thinkingBudget": 0]
            case .lowLevel: ["thinkingLevel": "low"]
            case .modelDefault: nil
            }
        }
    }

    private let apiKey: @Sendable () -> String?
    private let transport: Transport
    private let defaults: UserDefaults
    private let lock = NSLock()

    init(apiKey: @escaping @Sendable () -> String?, defaults: UserDefaults = .standard,
         transport: @escaping Transport = GeminiClient.urlSession) {
        self.apiKey = apiKey
        self.defaults = defaults
        self.transport = transport
    }

    func stream(model: String, system: String, text: String) -> AsyncThrowingStream<String, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    guard let key = apiKey(), !key.isEmpty else { throw GeminiError.missingKey }
                    let known = thinking(for: model)
                    let variants = known.map { [$0] } ?? Thinking.allCases
                    for (index, variant) in variants.enumerated() {
                        let response = try await transport(Self.request(model: model, system: system, text: text, thinking: variant, key: key))
                        guard response.status == 200 else {
                            var body = ""
                            for try await line in response.lines { body += line + "\n" }
                            // A 400 before any other variant was tried is most likely this variant being refused.
                            if response.status == 400, index < variants.count - 1 { continue }
                            if response.status == 400, known != nil { remember(nil, for: model) }
                            throw GeminiError(status: response.status, message: Self.errorMessage(from: body, status: response.status))
                        }
                        remember(variant, for: model)
                        for try await line in response.lines {
                            if let delta = Self.textDelta(fromSSELine: line) { continuation.yield(delta) }
                        }
                        break
                    }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    // MARK: Wire format

    static func request(model: String, system: String, text: String, thinking: Thinking, key: String) -> URLRequest {
        var generation: [String: Any] = ["temperature": 0]
        if let config = thinking.config { generation["thinkingConfig"] = config }
        let body: [String: Any] = [
            "systemInstruction": ["parts": [["text": system]]],
            "contents": [["role": "user", "parts": [["text": Prompt.user(text)]]]],
            "generationConfig": generation,
        ]
        let name = model.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? model
        var request = URLRequest(url: URL(string: "https://generativelanguage.googleapis.com/v1beta/models/\(name):streamGenerateContent?alt=sse")!)
        request.httpMethod = "POST"
        request.setValue(key, forHTTPHeaderField: "x-goog-api-key")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try? JSONSerialization.data(withJSONObject: body, options: [.sortedKeys])
        request.timeoutInterval = 60
        return request
    }

    /// The answer text carried by one server-sent event line; thoughts and bookkeeping events carry none.
    static func textDelta(fromSSELine line: String) -> String? {
        guard line.hasPrefix("data:") else { return nil }
        let payload = line.dropFirst(5).trimmingCharacters(in: .whitespaces)
        guard let object = try? JSONSerialization.jsonObject(with: Data(payload.utf8)) as? [String: Any],
              let candidates = object["candidates"] as? [[String: Any]] else { return nil }
        var text = ""
        for candidate in candidates {
            let parts = (candidate["content"] as? [String: Any])?["parts"] as? [[String: Any]] ?? []
            for part in parts where part["thought"] as? Bool != true {
                text += part["text"] as? String ?? ""
            }
        }
        return text.isEmpty ? nil : text
    }

    static func errorMessage(from body: String, status: Int) -> String {
        if let object = try? JSONSerialization.jsonObject(with: Data(body.utf8)) as? [String: Any],
           let message = (object["error"] as? [String: Any])?["message"] as? String, !message.isEmpty {
            return message
        }
        return "Gemini returned HTTP \(status)"
    }

    // MARK: Remembered thinking variant

    private func defaultsKey(_ model: String) -> String { "thinking." + model }

    func thinking(for model: String) -> Thinking? {
        lock.withLock { defaults.string(forKey: defaultsKey(model)).flatMap(Thinking.init(rawValue:)) }
    }

    private func remember(_ thinking: Thinking?, for model: String) {
        lock.withLock { defaults.set(thinking?.rawValue, forKey: defaultsKey(model)) }
    }

    // MARK: Transport

    static let urlSession: Transport = { request in
        let (bytes, response) = try await URLSession.shared.bytes(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        return HTTPStream(status: status, lines: AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    for try await line in bytes.lines { continuation.yield(line) }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        })
    }
}
