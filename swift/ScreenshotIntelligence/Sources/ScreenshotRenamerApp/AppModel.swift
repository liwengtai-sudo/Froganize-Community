import AppKit
import Foundation
import ScreenshotRenamerCore

@MainActor
final class AppModel: ObservableObject {
    @Published var isEnabled: Bool {
        didSet {
            guard !isApplyingExternalConfiguration else { return }
            defaults.set(isEnabled, forKey: SharedScreenshotConfiguration.enabledKey)
            if isEnabled {
                defaults.set(true, forKey: SharedScreenshotConfiguration.uploadConsentKey)
            } else {
                defaults.set(false, forKey: SharedScreenshotConfiguration.uploadConsentKey)
            }
            guard hasStarted else { return }
            if isEnabled {
                guard credentials.hasAPIKey(for: provider) else {
                    isEnabled = false
                    status = "Save the \(provider.displayName) API key first"
                    return
                }
                Task { await configureSelectedFolderAndStartMonitoring() }
            } else {
                stopMonitoring()
            }
        }
    }

    @Published var provider: AIProvider {
        didSet {
            guard !isApplyingExternalConfiguration else { return }
            defaults.set(provider.rawValue, forKey: SharedScreenshotConfiguration.providerKey)
            modelName = SharedScreenshotConfiguration.model(for: provider, in: defaults)
            if hasStarted {
                refreshCredentialStatus()
                if isEnabled, !credentials.hasAPIKey(for: provider) {
                    isEnabled = false
                    status = "Provider changed. Save its key before enabling uploads again."
                }
            }
        }
    }

    @Published var modelName: String {
        didSet {
            guard !isApplyingExternalConfiguration else { return }
            guard provider.supports(model: modelName) else { return }
            let key = provider == .customOpenAICompatible
                ? SharedScreenshotConfiguration.customModelKey
                : SharedScreenshotConfiguration.modelKey(for: provider)
            defaults.set(modelName, forKey: key)
        }
    }

    @Published var customEndpointText: String
    @Published var customModelText: String

    @Published private(set) var selectedFolder: URL
    @Published private(set) var status = "Ready"
    @Published private(set) var isWorking = false
    @Published private(set) var credentialDescription = "Checking API key…"
    @Published private(set) var lastRenameEventID: UUID?

    private let defaults = UserDefaults.standard
    private let watcher = FolderWatcher()
    private let analyzer: ScreenshotAnalyzing
    private let broker: FileOperationBrokerClient
    private let credentials: CredentialStore
    private let processor: ScreenshotProcessingService
    private var seenPaths = Set<String>()
    private var hasStarted = false
    private var isScanning = false
    private var scanRequested = false
    private var retryNotBefore: [String: Date] = [:]
    private var retryAttempts: [String: Int] = [:]
    private var retryWakeups = Set<String>()
    private var failedPaths = Set<String>()
    private var isApplyingExternalConfiguration = false
    private var configurationObserver: NSObjectProtocol?

    init(
        analyzer: ScreenshotAnalyzing = OpenAIClient(),
        broker: FileOperationBrokerClient = FileOperationBrokerClient()
    ) {
        let initialProvider = SharedScreenshotConfiguration.provider()
        let credentialStore = CredentialStore()
        self.analyzer = analyzer
        self.broker = broker
        self.credentials = credentialStore
        self.processor = ScreenshotProcessingService(
            analyzer: analyzer,
            broker: broker,
            credentials: credentialStore
        )
        self.isEnabled = SharedScreenshotConfiguration.enabled()
        self.provider = initialProvider
        self.modelName = SharedScreenshotConfiguration.model(for: initialProvider)
        self.customEndpointText = SharedScreenshotConfiguration.customEndpointString()
        self.customModelText = SharedScreenshotConfiguration.customModel()
        self.lastRenameEventID = SharedScreenshotConfiguration.lastRenameEventID()
        self.selectedFolder = SharedScreenshotConfiguration.folder()

        configurationObserver = DistributedNotificationCenter.default().addObserver(
            forName: SharedScreenshotConfiguration.changedNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.reloadExternalConfiguration()
            }
        }
    }

    deinit {
        if let configurationObserver {
            DistributedNotificationCenter.default().removeObserver(configurationObserver)
        }
    }

    var folderPath: String { selectedFolder.path }
    var apiKeyLabel: String { provider.apiKeyLabel }
    var modelOptions: [AIModelOption] {
        if provider == .customOpenAICompatible {
            return [AIModelOption(id: modelName, name: modelName)]
        }
        return provider.models
    }
    var hasSavedCredential: Bool { credentials.hasAPIKey(for: provider) }

    func startIfNeeded() {
        guard !hasStarted else { return }
        hasStarted = true
        refreshCredentialStatus()
        Task { await configureSelectedFolderAndStartMonitoring() }
    }

    func reloadExternalConfiguration() {
        let nextProvider = SharedScreenshotConfiguration.provider(in: defaults)
        isApplyingExternalConfiguration = true
        provider = nextProvider
        modelName = SharedScreenshotConfiguration.model(for: nextProvider, in: defaults)
        customEndpointText = SharedScreenshotConfiguration.customEndpointString(in: defaults)
        customModelText = SharedScreenshotConfiguration.customModel(in: defaults)
        selectedFolder = SharedScreenshotConfiguration.folder(in: defaults)
        isEnabled = SharedScreenshotConfiguration.enabled(in: defaults)
        lastRenameEventID = SharedScreenshotConfiguration.lastRenameEventID(in: defaults)
        isApplyingExternalConfiguration = false
        refreshCredentialStatus()
        if let externalStatus = defaults.string(
            forKey: SharedScreenshotConfiguration.statusMessageKey
        ) {
            status = externalStatus
        }
        guard hasStarted else { return }
        Task { await configureSelectedFolderAndStartMonitoring() }
    }

    func chooseFolder() {
        let panel = NSOpenPanel()
        panel.title = "Choose a screenshot folder"
        panel.prompt = "Choose"
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.directoryURL = selectedFolder

        guard panel.runModal() == .OK, let url = panel.url else { return }
        Task {
            status = "Checking screenshot folder…"
            do {
                _ = try await broker.configureScreenshotRoot(url)
                selectedFolder = url.standardizedFileURL
                defaults.set(
                    selectedFolder.path,
                    forKey: SharedScreenshotConfiguration.folderPathKey
                )
                if isEnabled {
                    startMonitoring()
                } else {
                    status = "Folder ready. Screenshot naming is still off."
                }
            } catch {
                status = "Cannot use this folder: \(error.localizedDescription)"
            }
        }
    }

    func scanForNewScreenshots() {
        guard isEnabled else {
            scanRequested = false
            return
        }
        scanRequested = true
        guard !isScanning else { return }
        isScanning = true
        Task {
            await processPendingScreenshots()
            isScanning = false
            if scanRequested { scanForNewScreenshots() }
        }
    }

    func testMostRecentScreenshot() {
        guard isEnabled else {
            status = "Enable screenshot naming first. No screenshots are uploaded while it is off."
            return
        }
        guard !isScanning else { return }
        isScanning = true
        Task {
            defer { isScanning = false }
            guard let latest = screenshotURLs().first else {
                status = "No recognized system screenshots in this folder."
                return
            }
            await process(url: latest, isManualTest: true)
        }
    }

    func undoLatest() {
        guard !isWorking else { return }
        isWorking = true
        status = "Undoing the latest rename…"
        Task {
            defer { isWorking = false }
            do {
                let response = try await broker.undoScreenshotRename(eventID: lastRenameEventID)
                if response.status == "skipped" {
                    lastRenameEventID = nil
                    defaults.removeObject(
                        forKey: SharedScreenshotConfiguration.lastRenameEventIDKey
                    )
                    status = "No screenshot rename to undo"
                    return
                }
                lastRenameEventID = nil
                defaults.removeObject(
                    forKey: SharedScreenshotConfiguration.lastRenameEventIDKey
                )
                if let restoredName = response.restoredName {
                    status = "Restored: \(restoredName)"
                } else {
                    status = "Latest screenshot rename undone"
                }
            } catch {
                status = "Undo failed: \(error.localizedDescription)"
            }
        }
    }

    func saveAPIKeyToKeychain(_ key: String) {
        do {
            try CredentialAction.save(key) { value in
                try credentials.saveToKeychain(value, for: provider)
            }
            refreshCredentialStatus()
            status = "Saved the \(provider.displayName) key locally. No request sent."
        } catch {
            status = "Save failed: \(error.localizedDescription)"
        }
    }

    func saveCustomProviderConfiguration() {
        guard CustomProviderEndpoint.validated(customEndpointText) != nil else {
            status = "Enter the full HTTPS Chat Completions endpoint."
            return
        }
        guard AIProvider.customOpenAICompatible.supports(model: customModelText) else {
            status = "Enter a valid model ID."
            return
        }
        if customEndpointText != SharedScreenshotConfiguration.customEndpointString() { isEnabled = false }
        defaults.set(customEndpointText, forKey: SharedScreenshotConfiguration.customEndpointKey)
        defaults.set(customModelText, forKey: SharedScreenshotConfiguration.customModelKey)
        provider = .customOpenAICompatible
        modelName = customModelText
        status = "Endpoint saved. No request sent."
    }

    func testConnection() {
        guard !isWorking else { return }
        guard let credential = credentials.loadAPIKey(for: provider) else {
            refreshCredentialStatus()
            status = "Save the \(provider.displayName) API key first"
            return
        }
        let testedProvider = provider
        let testedModel = modelName
        isWorking = true
        status = "Testing \(testedProvider.displayName)…"
        Task {
            defer { isWorking = false }
            await validateCredential(
                apiKey: credential.key,
                provider: testedProvider,
                model: testedModel
            )
        }
    }

    func removeKeychainAPIKey() {
        do {
            try credentials.removeFromKeychain(for: provider)
            if isEnabled {
                isEnabled = false
            } else {
                defaults.set(false, forKey: SharedScreenshotConfiguration.enabledKey)
                defaults.set(false, forKey: SharedScreenshotConfiguration.uploadConsentKey)
            }
            refreshCredentialStatus()
            status = "Removed the \(provider.displayName) key"
        } catch {
            status = "Removal failed: \(error.localizedDescription)"
        }
    }

    private func startMonitoring() {
        watcher.stop()
        seenPaths = Set(screenshotURLs().map(\.path))

        do {
            try watcher.start(watching: selectedFolder) { [weak self] in
                Task { @MainActor in
                    self?.scanForNewScreenshots()
                }
            }
            status = "Watching for new screenshots"
        } catch {
            status = "Cannot watch folder: \(error.localizedDescription)"
        }
    }

    private func stopMonitoring() {
        watcher.stop()
        status = "Screenshot naming off"
    }

    private func configureSelectedFolderAndStartMonitoring() async {
        let folder = selectedFolder
        status = "Connecting to the local file helper…"
        do {
            _ = try await broker.configureScreenshotRoot(folder)
            guard folder == selectedFolder else { return }
            if isEnabled {
                startMonitoring()
            } else {
                status = "Screenshot naming off. No screenshots will be uploaded."
            }
        } catch {
            if isEnabled {
                isEnabled = false
            }
            status = "File helper unavailable: \(error.localizedDescription)"
        }
    }

    private func processPendingScreenshots() async {
        guard isEnabled else {
            scanRequested = false
            return
        }
        guard credentials.hasAPIKey(for: provider) else {
            refreshCredentialStatus()
            status = "Missing \(provider.displayName) API key"
            scanRequested = false
            return
        }

        repeat {
            scanRequested = false
            let now = Date()
            let candidates = screenshotURLs()
                .filter { !seenPaths.contains($0.path) }
                .filter { retryNotBefore[$0.path].map { $0 <= now } ?? true }
                .reversed()

            for url in candidates {
                seenPaths.insert(url.path)
                await process(url: url, isManualTest: false)
            }
        } while scanRequested
    }

    private func process(url: URL, isManualTest: Bool) async {
        let activeProvider = provider
        let activeModel = modelName

        isWorking = true
        status = isManualTest ? "Processing existing screenshot: \(url.lastPathComponent)" : "Recognizing: \(url.lastPathComponent)"
        defer { isWorking = false }

        do {
            let result = try await processor.process(
                url: url,
                folder: selectedFolder,
                provider: activeProvider,
                model: activeModel,
                enabled: isEnabled
            )
            lastRenameEventID = result.eventID
            defaults.set(
                result.eventID.uuidString.lowercased(),
                forKey: SharedScreenshotConfiguration.lastRenameEventIDKey
            )
            let renamedName = result.renamedURL.lastPathComponent
            seenPaths.insert(result.renamedURL.path)
            retryNotBefore.removeValue(forKey: url.path)
            retryAttempts.removeValue(forKey: url.path)
            failedPaths.remove(url.path)
            status = "Renamed: \(renamedName)"
        } catch {
            status = "Processing failed: \(error.localizedDescription)"
            guard !isManualTest else { return }

            let shouldRetry = OpenAIClient.isRetryable(error)
                || (error as? SecureScreenshotFileError)?.isTransientDuringWrite == true
                || (error as? ScreenshotProcessingError) == .alreadyProcessing
            if shouldRetry, retryAttempts[url.path, default: 0] < 2 {
                let attempt = retryAttempts[url.path, default: 0] + 1
                retryAttempts[url.path] = attempt
                let delay = TimeInterval(20 * attempt)
                retryNotBefore[url.path] = Date().addingTimeInterval(delay)
                seenPaths.remove(url.path)
                scheduleRetry(for: url.path, after: delay)
            } else {
                failedPaths.insert(url.path)
            }
        }
    }

    private func scheduleRetry(for path: String, after delay: TimeInterval) {
        guard retryWakeups.insert(path).inserted else { return }
        Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
            guard let self else { return }
            retryWakeups.remove(path)
            scanForNewScreenshots()
        }
    }

    private func validateCredential(apiKey: String, provider: AIProvider, model: String) async {
        do {
            try await CredentialAction.testConnection(
                apiKey: apiKey,
                model: model,
                provider: provider,
                customEndpoint: provider == .customOpenAICompatible
                    ? SharedScreenshotConfiguration.customEndpoint(in: defaults)
                    : nil,
                analyzer: analyzer
            )
            guard self.provider == provider else { return }
            refreshCredentialStatus()
            status = "Connected to \(provider.displayName)"
            for path in failedPaths { seenPaths.remove(path) }
            failedPaths.removeAll()
            if isEnabled {
                scanForNewScreenshots()
            }
        } catch {
            guard self.provider == provider else { return }
            status = "Verification failed: \(error.localizedDescription)"
        }
    }

    private func screenshotURLs() -> [URL] {
        ScreenshotProcessingService.screenshotURLs(in: selectedFolder)
    }

    private func refreshCredentialStatus() {
        if let source = credentials.credentialSource(for: provider) {
            credentialDescription = "Saved (\(source.rawValue))"
        } else {
            credentialDescription = "Not saved"
        }
    }
}
