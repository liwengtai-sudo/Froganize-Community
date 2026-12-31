import Foundation
import ScreenshotRenamerCore

enum ScreenshotControlCLI {
    static func run() async -> Int32 {
        let input = readBoundedStandardInput()
        let requestID = requestIDFromUntrustedData(input)

        do {
            let request = try ScreenshotControlContract.decodeRequest(input)
            let result = try await handle(request)
            return emit(result, exitCode: 0)
        } catch {
            let safeError = mapError(error)
            let response: [String: Any] = [
                "schema_version": ScreenshotControlContract.schemaVersion,
                "request_id": requestID?.uuidString.lowercased() ?? NSNull(),
                "status": "error",
                "error": [
                    "code": safeError.code,
                    "message": safeError.message,
                    "retryable": safeError.retryable
                ]
            ]
            // A valid correlation ID means the caller can safely consume this
            // as an application-level error. Reserve non-zero exits for input
            // that cannot be correlated to a request.
            return emit(response, exitCode: requestID == nil ? 2 : 0)
        }
    }

    private static func readBoundedStandardInput() -> Data {
        let limit = ScreenshotControlContract.maximumRequestBytes + 1
        var result = Data()
        while result.count < limit {
            let remaining = limit - result.count
            let chunkSize = min(8 * 1_024, remaining)
            guard let chunk = try? FileHandle.standardInput.read(upToCount: chunkSize),
                  !chunk.isEmpty else { break }
            result.append(chunk)
        }
        return result
    }

    private static func handle(_ request: ScreenshotControlRequest) async throws -> [String: Any] {
        let defaults = UserDefaults.standard
        let credentials = CredentialStore()
        let broker = FileOperationBrokerClient()
        var message: String

        switch request.action {
        case .getState:
            message = "Screenshot settings loaded"

        case .configureFolder:
            let folder = URL(fileURLWithPath: request.folderPath!, isDirectory: true).standardizedFileURL
            _ = try await broker.configureScreenshotRoot(folder)
            defaults.set(folder.path, forKey: SharedScreenshotConfiguration.folderPathKey)
            defaults.set("Screenshot folder configured", forKey: SharedScreenshotConfiguration.statusMessageKey)
            SharedScreenshotConfiguration.publishChange()
            message = "Screenshot folder configured"

        case .setProviderModel:
            let provider = request.provider!
            defaults.set(provider.rawValue, forKey: SharedScreenshotConfiguration.providerKey)
            defaults.set(request.model!, forKey: SharedScreenshotConfiguration.modelKey(for: provider))
            if !credentials.hasAPIKey(for: provider) {
                defaults.set(false, forKey: SharedScreenshotConfiguration.enabledKey)
                defaults.set(false, forKey: SharedScreenshotConfiguration.uploadConsentKey)
            }
            defaults.set("Provider and model updated", forKey: SharedScreenshotConfiguration.statusMessageKey)
            SharedScreenshotConfiguration.publishChange()
            message = "Provider and model updated"

        case .configureCustomProvider:
            let provider = AIProvider.customOpenAICompatible
            defaults.set(provider.rawValue, forKey: SharedScreenshotConfiguration.providerKey)
            defaults.set(request.endpoint!, forKey: SharedScreenshotConfiguration.customEndpointKey)
            defaults.set(request.model!, forKey: SharedScreenshotConfiguration.customModelKey)
            if !credentials.hasAPIKey(for: provider) {
                defaults.set(false, forKey: SharedScreenshotConfiguration.enabledKey)
                defaults.set(false, forKey: SharedScreenshotConfiguration.uploadConsentKey)
            }
            defaults.set("Endpoint configuration saved", forKey: SharedScreenshotConfiguration.statusMessageKey)
            SharedScreenshotConfiguration.publishChange()
            message = "Compatible endpoint saved"

        case .setEnabled:
            if request.enabled == true {
                guard request.consentVersion == ScreenshotControlContract.consentVersion else {
                    throw SafeControlError(
                        code: "consent_required",
                        message: "Confirm screenshot uploads before enabling.",
                        retryable: false
                    )
                }
                let provider = SharedScreenshotConfiguration.provider(in: defaults)
                guard credentials.hasAPIKey(for: provider) else {
                    throw SafeControlError(
                        code: "credential_missing",
                        message: "Save a key for the current provider first.",
                        retryable: false
                    )
                }
                let folder = SharedScreenshotConfiguration.folder(in: defaults)
                _ = try await broker.configureScreenshotRoot(folder)
                defaults.set(true, forKey: SharedScreenshotConfiguration.uploadConsentKey)
                defaults.set(true, forKey: SharedScreenshotConfiguration.enabledKey)
                message = "Screenshot naming enabled"
            } else {
                defaults.set(false, forKey: SharedScreenshotConfiguration.enabledKey)
                defaults.set(false, forKey: SharedScreenshotConfiguration.uploadConsentKey)
                message = "Screenshot naming off"
            }
            defaults.set(message, forKey: SharedScreenshotConfiguration.statusMessageKey)
            SharedScreenshotConfiguration.publishChange()

        case .saveAPIKey:
            let provider = request.provider!
            try credentials.saveToKeychain(request.apiKey!, for: provider)
            defaults.set("Saved \(provider.displayName) key", forKey: SharedScreenshotConfiguration.statusMessageKey)
            SharedScreenshotConfiguration.publishChange()
            message = "Saved \(provider.displayName) key to macOS Keychain"

        case .removeAPIKey:
            let provider = request.provider!
            try credentials.removeFromKeychain(for: provider)
            if provider == SharedScreenshotConfiguration.provider(in: defaults) {
                defaults.set(false, forKey: SharedScreenshotConfiguration.enabledKey)
                defaults.set(false, forKey: SharedScreenshotConfiguration.uploadConsentKey)
            }
            defaults.set("Removed \(provider.displayName) key", forKey: SharedScreenshotConfiguration.statusMessageKey)
            SharedScreenshotConfiguration.publishChange()
            message = "Removed \(provider.displayName) key"

        case .testConnection:
            let provider = request.provider!
            guard let credential = credentials.loadAPIKey(for: provider) else {
                throw SafeControlError(
                    code: "credential_missing",
                    message: "Save a key for \(provider.displayName) first.",
                    retryable: false
                )
            }
            try await OpenAIClient().validate(
                apiKey: credential.key,
                model: request.model!,
                provider: provider,
                customEndpoint: provider == .customOpenAICompatible
                    ? SharedScreenshotConfiguration.customEndpoint(in: defaults)
                    : nil
            )
            message = "Connected to \(provider.displayName)"

        case .processLatest:
            let provider = SharedScreenshotConfiguration.provider(in: defaults)
            let result = try await ScreenshotProcessingService().processLatest(
                folder: SharedScreenshotConfiguration.folder(in: defaults),
                provider: provider,
                model: SharedScreenshotConfiguration.model(for: provider, in: defaults),
                enabled: SharedScreenshotConfiguration.enabled(in: defaults)
            )
            defaults.set(
                result.eventID.uuidString.lowercased(),
                forKey: SharedScreenshotConfiguration.lastRenameEventIDKey
            )
            message = "Renamed: \(result.renamedURL.lastPathComponent)"
            defaults.set(message, forKey: SharedScreenshotConfiguration.statusMessageKey)
            SharedScreenshotConfiguration.publishChange()

        case .undoLatest:
            let eventID = SharedScreenshotConfiguration.lastRenameEventID(in: defaults)
            let response = try await broker.undoScreenshotRename(eventID: eventID)
            if response.status == "skipped" {
                message = "No screenshot rename to undo"
            } else {
                guard let restoredName = response.restoredName else {
                    throw FileOperationBrokerError.invalidResponse
                }
                message = "Restored: \(restoredName)"
            }
            defaults.removeObject(forKey: SharedScreenshotConfiguration.lastRenameEventIDKey)
            defaults.set(message, forKey: SharedScreenshotConfiguration.statusMessageKey)
            SharedScreenshotConfiguration.publishChange()
        }

        return [
            "schema_version": ScreenshotControlContract.schemaVersion,
            "request_id": request.requestID.uuidString.lowercased(),
            "status": "ok",
            "message": message,
            "state": stateObject(defaults: defaults, credentials: credentials)
        ]
    }

    private static func stateObject(
        defaults: UserDefaults,
        credentials: CredentialStore
    ) -> [String: Any] {
        let provider = SharedScreenshotConfiguration.provider(in: defaults)
        let credentialSource = credentials.credentialSource(for: provider)
        let customModel = SharedScreenshotConfiguration.customModel(in: defaults)
        let providerOptions: [[String: Any]] = [[
            "id": AIProvider.customOpenAICompatible.rawValue,
            "name": "Compatible API",
            "models": [[
                "id": customModel.isEmpty
                    ? AIProvider.customOpenAICompatible.defaultModel
                    : customModel,
                "name": customModel.isEmpty ? "Enter a model name" : customModel
            ]]
        ]]
        return [
            "enabled": SharedScreenshotConfiguration.enabled(in: defaults),
            "upload_consent": SharedScreenshotConfiguration.uploadConsent(in: defaults),
            "provider": provider.rawValue,
            "model": SharedScreenshotConfiguration.model(for: provider, in: defaults),
            "folder_path": SharedScreenshotConfiguration.folder(in: defaults).path,
            "credential_configured": credentialSource != nil,
            "credential_source": credentialSource?.rawValue ?? NSNull(),
            "provider_options": providerOptions,
            "is_working": ScreenshotProcessingService.isProcessing,
            "status_message": defaults.string(
                forKey: SharedScreenshotConfiguration.statusMessageKey
            ) ?? "Ready",
            "last_rename_event_id": SharedScreenshotConfiguration.lastRenameEventID(in: defaults)
                .map { $0.uuidString.lowercased() } ?? NSNull(),
            "custom_endpoint": SharedScreenshotConfiguration.customEndpointString(in: defaults),
            "custom_model": SharedScreenshotConfiguration.customModel(in: defaults)
        ]
    }

    private static func requestIDFromUntrustedData(_ data: Data) -> UUID? {
        guard data.count <= ScreenshotControlContract.maximumRequestBytes,
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let value = object["request_id"] as? String,
              let id = UUID(uuidString: value),
              id.uuidString.lowercased() == value else { return nil }
        return id
    }

    private static func emit(_ object: [String: Any], exitCode: Int32) -> Int32 {
        guard JSONSerialization.isValidJSONObject(object),
              let data = try? JSONSerialization.data(
                withJSONObject: object,
                options: [.sortedKeys]
              ),
              data.count <= ScreenshotControlContract.maximumResponseBytes else {
            let fallbackObject: [String: Any] = [
                "schema_version": 1,
                "request_id": NSNull(),
                "status": "error",
                "error": [
                    "code": "response_encoding_failed",
                    "message": "Cannot generate a safe response",
                    "retryable": false
                ]
            ]
            var fallback = (try? JSONSerialization.data(
                withJSONObject: fallbackObject,
                options: [.sortedKeys]
            )) ?? Data("{}".utf8)
            fallback.append(0x0A)
            try? FileHandle.standardOutput.write(contentsOf: fallback)
            return 2
        }
        var output = data
        output.append(0x0A)
        try? FileHandle.standardOutput.write(contentsOf: output)
        return exitCode
    }

    private static func mapError(_ error: Error) -> SafeControlError {
        if let safe = error as? SafeControlError { return safe }
        if let contract = error as? ScreenshotControlContractError {
            return SafeControlError(
                code: contract.code,
                message: contract.localizedDescription,
                retryable: false
            )
        }
        if let processing = error as? ScreenshotProcessingError {
            let retryable: Bool
            let code: String
            switch processing {
            case .alreadyProcessing:
                code = "already_processing"; retryable = true
            case .featureDisabled:
                code = "feature_disabled"; retryable = false
            case .missingCredential:
                code = "credential_missing"; retryable = false
            case .noScreenshot:
                code = "no_screenshot"; retryable = false
            case .lowConfidence:
                code = "low_confidence"; retryable = false
            case .skipped:
                code = "rename_skipped"; retryable = false
            }
            return SafeControlError(
                code: code,
                message: processing.localizedDescription,
                retryable: retryable
            )
        }
        if let secureInput = error as? SecureScreenshotFileError {
            switch secureInput {
            case .fileChanged:
                return SafeControlError(
                    code: "screenshot_changed",
                    message: "Screenshot changed before upload. Refresh and try again.",
                    retryable: true
                )
            case .fileTooLarge:
                return SafeControlError(
                    code: "screenshot_too_large",
                    message: "Screenshot exceeds the size limit. Nothing uploaded.",
                    retryable: false
                )
            case .emptyFile:
                return SafeControlError(
                    code: "screenshot_not_stable",
                    message: "Screenshot may still be saving. Try again later.",
                    retryable: true
                )
            case .unreadable:
                return SafeControlError(
                    code: "screenshot_unreadable",
                    message: "Cannot safely read screenshot. Nothing uploaded.",
                    retryable: false
                )
            case .rootMustBeAbsolute, .unsafeRoot, .candidateNotDirectChild,
                 .unsafeCandidateName, .symbolicLink, .notRegularFile:
                return SafeControlError(
                    code: "unsafe_screenshot",
                    message: "Unsafe screenshot path. Nothing uploaded.",
                    retryable: false
                )
            }
        }
        if let provider = error as? OpenAIClientError {
            switch provider {
            case .missingAPIKey:
                return SafeControlError(code: "credential_missing", message: "No API key saved", retryable: false)
            case .unreadableImage:
                return SafeControlError(code: "unreadable_image", message: "Cannot read screenshot", retryable: false)
            case .invalidResponse, .malformedAnalysis:
                return SafeControlError(code: "provider_invalid_response", message: "Invalid provider response", retryable: false)
            case .invalidEndpoint:
                return SafeControlError(code: "invalid_endpoint", message: provider.localizedDescription, retryable: false)
            case let .api(statusCode, _):
                if statusCode == 401 || statusCode == 403 {
                    return SafeControlError(code: "provider_authentication_failed", message: "Invalid API key or permission denied", retryable: false)
                }
                if statusCode == 429 {
                    return SafeControlError(code: "provider_rate_limited", message: "Provider rate limit reached. Try again later.", retryable: true)
                }
                return SafeControlError(
                    code: "provider_request_failed",
                    message: "Provider could not complete the request.",
                    retryable: provider.isRetryable
                )
            }
        }
        if let urlError = error as? URLError {
            return SafeControlError(
                code: "network_error",
                message: "Cannot connect. Check your network and try again.",
                retryable: OpenAIClient.isRetryable(urlError)
            )
        }
        if let broker = error as? FileOperationBrokerError {
            let retryable = broker == .timedOut
            return SafeControlError(
                code: "file_operation_failed",
                message: broker.localizedDescription,
                retryable: retryable
            )
        }
        if error is CredentialStoreError {
            return SafeControlError(
                code: "keychain_error",
                message: "macOS Keychain operation failed",
                retryable: false
            )
        }
        return SafeControlError(
            code: "internal_error",
            message: "Screenshot request failed",
            retryable: false
        )
    }
}

private struct SafeControlError: Error {
    let code: String
    let message: String
    let retryable: Bool
}
