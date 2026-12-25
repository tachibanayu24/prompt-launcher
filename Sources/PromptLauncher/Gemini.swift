import Foundation

/// What a run cost, as the API counts it.
struct TokenUsage: Equatable {
    var input: Int
    /// Thinking included: it is billed as output.
    var output: Int
}

/// The models offered in the panel, lightest first: Gemini 3.1 and later, general text only, without those that
/// are retired and forwarded to another. Any other id can be typed in Settings. (As of December 2026.)
enum ModelCatalog {
    static let ids = [
        "gemini-3.1-flash-lite", "gemini-3.5-flash-lite",
        "gemini-3.6-flash", "gemini-3.8-flash",
        "gemini-helium", "gemini-4-hydrogen",
        "gemini-3.1-pro-preview", "gemini-4-neon", "gemini-4-carbon",
    ]

    /// The list, with the model in use in it even when it was typed by hand.
    static func choices(current: String) -> [String] {
        current.isEmpty || ids.contains(current) ? ids : [current] + ids
    }
}

/// One message of what is sent; a conversation is several, taking turns.
struct ChatMessage: Equatable {
    enum Role: String { case user, model }
    var role: Role
    var text: String
    var images: [AttachedImage] = []

    var parts: [[String: Any]] {
        images.map { ["inlineData": ["mimeType": $0.mimeType, "data": $0.data.base64EncodedString()]] } + [["text": text]]
    }
}

/// A piece of a streamed answer.
enum AnswerChunk: Equatable {
    case text(String)
    case usage(TokenUsage)
}

/// Something that turns a prompt and a text into streamed output.
protocol TextGenerator {
    func stream(model: String, system: String, messages: [ChatMessage]) -> AsyncThrowingStream<AnswerChunk, Error>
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

    /// Thinking makes a short answer wait; each model family has its own way to turn it down, and refuses
    /// the others. Tried in this order, the first one a model accepts is remembered.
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

    /// An answer longer than this is not a translation of a selection any more.
    static let maxOutputLength = 200_000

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

    func stream(model: String, system: String, messages: [ChatMessage]) -> AsyncThrowingStream<AnswerChunk, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    guard let key = apiKey(), !key.isEmpty else { throw GeminiError.missingKey }
                    guard Self.isValidModel(model) else {
                        throw GeminiError(status: 0, message: "“\(model.prefix(60))” is not a model name. Check Settings.")
                    }
                    let known = thinking(for: model)
                    var variants = known.map { [$0] } ?? Thinking.allCases
                    while !variants.isEmpty {
                        let variant = variants.removeFirst()
                        let response = try await transport(Self.request(model: model, system: system, messages: messages, thinking: variant, key: key))
                        guard response.status == 200 else {
                            var body = ""
                            for try await line in response.lines { body += line + "\n" }
                            let message = Self.errorMessage(from: body, status: response.status)
                            // Only a refused thinking setting is worth another request; anything else is the answer.
                            if Self.isThinkingRefusal(status: response.status, message: message) {
                                if known != nil {
                                    remember(nil, for: model)
                                    variants = Thinking.allCases.filter { $0 != variant }
                                }
                                if !variants.isEmpty { continue }
                            }
                            throw GeminiError(status: response.status, message: message)
                        }
                        remember(variant, for: model)
                        var length = 0
                        var finish: String?
                        var usage: TokenUsage?
                        for try await line in response.lines {
                            guard let event = Self.event(fromSSELine: line) else { continue }
                            if let error = event.error { throw GeminiError(status: 0, message: error) }
                            if let text = event.text {
                                length += text.count
                                guard length <= Self.maxOutputLength else {
                                    throw GeminiError(status: 0, message: "The answer is too long to show.")
                                }
                                continuation.yield(.text(text))
                            }
                            // Counted up as the answer grows: the last one is the total.
                            usage = event.usage ?? usage
                            finish = event.finishReason ?? event.blockReason ?? finish
                        }
                        // A stream can end early (length limit, safety filter, a dropped connection): only one
                        // that says it is complete is a result to paste.
                        if length == 0, finish == nil || finish == "STOP" {
                            throw GeminiError(status: 0, message: "Gemini returned no text.")
                        }
                        guard finish == "STOP" else {
                            throw GeminiError(status: 0, message: "Gemini stopped before finishing" + (finish.map { " (\($0.prefix(40)))." } ?? "."))
                        }
                        if let usage { continuation.yield(.usage(usage)) }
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

    /// Model ids go into the URL path: letters, digits, dots, dashes and underscores only.
    static func isValidModel(_ model: String) -> Bool {
        !model.isEmpty && model.count <= 100 && model.unicodeScalars.allSatisfy {
            ($0.isASCII && CharacterSet.alphanumerics.contains($0)) || $0 == "." || $0 == "-" || $0 == "_"
        }
    }

    static func request(model: String, system: String, messages: [ChatMessage], thinking: Thinking, key: String) -> URLRequest {
        var generation: [String: Any] = ["temperature": 0]
        if let config = thinking.config { generation["thinkingConfig"] = config }
        let body: [String: Any] = [
            "systemInstruction": ["parts": [["text": system]]],
            "contents": messages.map { ["role": $0.role.rawValue, "parts": $0.parts] },
            "generationConfig": generation,
        ]
        var request = URLRequest(url: URL(string: "https://generativelanguage.googleapis.com/v1beta/models/\(model):streamGenerateContent?alt=sse")!)
        request.httpMethod = "POST"
        request.cachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        request.setValue(key, forHTTPHeaderField: "x-goog-api-key")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try? JSONSerialization.data(withJSONObject: body, options: [.sortedKeys])
        request.timeoutInterval = 60
        return request
    }

    struct Event: Equatable {
        var text: String?
        var finishReason: String?
        /// Set when the prompt itself was refused.
        var blockReason: String?
        var usage: TokenUsage?
        /// An error reported after the response had started.
        var error: String?
    }

    /// What one server-sent event line carries; thoughts are not part of the answer.
    static func event(fromSSELine line: String) -> Event? {
        guard line.hasPrefix("data:") else { return nil }
        let payload = line.dropFirst(5).trimmingCharacters(in: .whitespaces)
        guard let object = try? JSONSerialization.jsonObject(with: Data(payload.utf8)) as? [String: Any] else { return nil }
        var event = Event()
        if let error = object["error"] as? [String: Any] {
            event.error = redacted(error["message"] as? String ?? "Gemini reported an error.")
            return event
        }
        var text = ""
        for candidate in object["candidates"] as? [[String: Any]] ?? [] {
            let parts = (candidate["content"] as? [String: Any])?["parts"] as? [[String: Any]] ?? []
            for part in parts where part["thought"] as? Bool != true {
                text += part["text"] as? String ?? ""
            }
            if let reason = candidate["finishReason"] as? String { event.finishReason = reason }
        }
        if !text.isEmpty { event.text = text }
        if let usage = object["usageMetadata"] as? [String: Any], let input = usage["promptTokenCount"] as? Int {
            event.usage = TokenUsage(input: input, output: (usage["candidatesTokenCount"] as? Int ?? 0) + (usage["thoughtsTokenCount"] as? Int ?? 0))
        }
        event.blockReason = (object["promptFeedback"] as? [String: Any])?["blockReason"] as? String
        return event == Event() ? nil : event
    }

    static func errorMessage(from body: String, status: Int) -> String {
        if let object = try? JSONSerialization.jsonObject(with: Data(body.utf8)) as? [String: Any],
           let message = (object["error"] as? [String: Any])?["message"] as? String, !message.isEmpty {
            return redacted(message)
        }
        return "Gemini returned HTTP \(status)"
    }

    /// The API reports a thinking setting it doesn't take as a 400 that names it.
    static func isThinkingRefusal(status: Int, message: String) -> Bool {
        status == 400 && message.range(of: "thinking", options: .caseInsensitive) != nil
    }

    /// Error messages are shown on screen: nothing shaped like a key may ride along.
    static func redacted(_ message: String) -> String {
        message.replacingOccurrences(of: #"(AIza|AQ\.)[0-9A-Za-z_\-]{8,}"#, with: "[key]", options: .regularExpression)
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

    /// Nothing of a request may outlive it: the shared session would keep the key, the selected text and
    /// the answer in an on-disk cache.
    static let sessionConfiguration: URLSessionConfiguration = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.urlCache = nil
        configuration.requestCachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        configuration.httpCookieStorage = nil
        configuration.urlCredentialStorage = nil
        configuration.httpShouldSetCookies = false
        return configuration
    }()

    private static let session = URLSession(configuration: sessionConfiguration)

    static let urlSession: Transport = { request in
        let (bytes, response) = try await session.bytes(for: request)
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
