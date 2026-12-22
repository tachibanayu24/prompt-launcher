import Combine
import Foundation
import Security

/// One generic-password item per app holding the Gemini API key.
enum Keychain {
    private static var service: String { Bundle.main.bundleIdentifier ?? "com.tachibanayu24.PromptLauncher" }
    private static let account = "gemini"

    private static var query: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service, kSecAttrAccount as String: account]
    }

    static func load() -> String? {
        var query = query
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: AnyObject?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess, let data = result as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    static func save(_ value: String) {
        let data = Data(value.utf8)
        let status = SecItemUpdate(query as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        if status == errSecItemNotFound {
            var add = query
            add[kSecValueData as String] = data
            add[kSecAttrLabel as String] = "Prompt Launcher"
            SecItemAdd(add as CFDictionary, nil)
        }
    }

    static func delete() {
        SecItemDelete(query as CFDictionary)
    }
}

/// The API key, read from the keychain once and kept in memory: every read may put up a keychain prompt.
final class APIKeyStore: ObservableObject, @unchecked Sendable {
    static let shared = APIKeyStore()
    private let lock = NSLock()
    private var value: String?
    @Published private(set) var hasKey = false

    private init() {
        // Dev builds have their own (empty) keychain item; tests hand them a key through the environment.
        if AppInfo.isDevBuild, let key = ProcessInfo.processInfo.environment["PROMPT_LAUNCHER_API_KEY"], !key.isEmpty {
            value = key
        } else {
            value = Keychain.load()
        }
        hasKey = value?.isEmpty == false
    }

    var key: String? { lock.withLock { value } }

    func set(_ key: String) {
        let key = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else { return }
        Keychain.save(key)
        lock.withLock { value = key }
        hasKey = true
    }

    func remove() {
        Keychain.delete()
        lock.withLock { value = nil }
        hasKey = false
    }
}
