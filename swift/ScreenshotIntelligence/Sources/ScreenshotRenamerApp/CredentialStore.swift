import Darwin
import Foundation
import Security
import ScreenshotRenamerCore

enum CredentialStoreError: LocalizedError {
    case keychain(OSStatus)

    var errorDescription: String? {
        switch self {
        case let .keychain(status):
            return SecCopyErrorMessageString(status, nil) as String? ?? "Keychain operation failed (\(status))"
        }
    }
}

final class CredentialStore {
    enum Source: String {
        case keychain = "macOS Keychain"
    }

    /// Checks whether a credential exists without asking Keychain to return
    /// (and therefore decrypt) the secret value. This method is safe for UI
    /// refreshes, state polling, and enablement preflight checks.
    func hasAPIKey(for provider: AIProvider) -> Bool {
        credentialSource(for: provider) != nil
    }

    /// Reports Keychain metadata without reading the stored value.
    func credentialSource(for provider: AIProvider) -> Source? {
        if keychainContainsCredential(for: provider) {
            return .keychain
        }

        return nil
    }

    /// Loads secret material. Callers must restrict this to an explicit
    /// provider request boundary (`testConnection` or screenshot processing).
    func loadAPIKey(for provider: AIProvider) -> (key: String, source: Source)? {
        if let key = loadFromKeychain(for: provider), isUsable(key) {
            return (key, .keychain)
        }

        return nil
    }

    func saveToKeychain(_ key: String, for provider: AIProvider) throws {
        let trimmed = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard isUsable(trimmed) else {
            throw CocoaError(.validationMissingMandatoryProperty)
        }

        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service(for: provider),
            kSecAttrAccount as String: provider.environmentVariable
        ]
        let valueData = Data(trimmed.utf8)
        let updateStatus = SecItemUpdate(
            query as CFDictionary,
            [kSecValueData as String: valueData] as CFDictionary
        )
        if updateStatus == errSecSuccess { return }
        guard updateStatus == errSecItemNotFound else {
            throw CredentialStoreError.keychain(updateStatus)
        }

        var addQuery = query
        addQuery[kSecValueData as String] = valueData
        let addStatus = SecItemAdd(addQuery as CFDictionary, nil)
        guard addStatus == errSecSuccess else {
            throw CredentialStoreError.keychain(addStatus)
        }
    }

    func removeFromKeychain(for provider: AIProvider) throws {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service(for: provider),
            kSecAttrAccount as String: provider.environmentVariable
        ]
        let status = SecItemDelete(query as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw CredentialStoreError.keychain(status)
        }
    }

    private func loadFromKeychain(for provider: AIProvider) -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service(for: provider),
            kSecAttrAccount as String: provider.environmentVariable,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]

        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess,
              let data = item as? Data else {
            return nil
        }
        return String(data: data, encoding: .utf8)
    }

    private func keychainContainsCredential(for provider: AIProvider) -> Bool {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service(for: provider),
            kSecAttrAccount as String: provider.environmentVariable,
            // Returning attributes is deliberately metadata-only. Do not add
            // kSecReturnData here: doing so can prompt for secret access during
            // ordinary panel refreshes.
            kSecReturnAttributes as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var item: CFTypeRef?
        return SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess
    }

    private func isUsable(_ key: String) -> Bool {
        key.trimmingCharacters(in: .whitespacesAndNewlines).count > 20
    }

    private func service(for provider: AIProvider) -> String {
        switch provider {
        case .openAI:
            return "app.froganize.Froganize.ScreenshotIntelligence.credentials.openai"
        case .openRouter:
            return "app.froganize.Froganize.ScreenshotIntelligence.credentials.openrouter"
        case .alibabaBailian:
            return "app.froganize.Froganize.ScreenshotIntelligence.credentials.alibaba-bailian"
        case .customOpenAICompatible:
            return "app.froganize.byok." + SharedScreenshotConfiguration.customEndpointString()
        }
    }
}
