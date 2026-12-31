import SwiftUI
import ScreenshotRenamerCore

struct SettingsView: View {
    @ObservedObject var model: AppModel
    @State private var apiKey = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 24) {
            VStack(alignment: .leading, spacing: 5) {
                Text("Froganize Screenshot Intelligence")
                    .font(.title2.weight(.semibold))
                Text("Give system screenshots clear, searchable names.")
                    .foregroundStyle(.secondary)
            }

            VStack(alignment: .leading, spacing: 18) {
                VStack(alignment: .leading, spacing: 8) {
                    Text("AI endpoint")
                        .font(.headline)
                    TextField(
                        "Endpoint, e.g. https://example.com/v1/chat/completions",
                        text: $model.customEndpointText
                    )
                    .textFieldStyle(.roundedBorder)
                    TextField("Model ID", text: $model.customModelText)
                        .textFieldStyle(.roundedBorder)
                    Button("Save settings") {
                        model.saveCustomProviderConfiguration()
                    }
                    Text("Enter an HTTPS endpoint that supports the Chat Completions format.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text(model.apiKeyLabel)
                            .font(.headline)
                        Spacer()
                        Text(model.credentialDescription)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }

                    HStack(spacing: 10) {
                        SecureField(
                            model.credentialDescription.hasPrefix("Saved") ? "••••••••••••" : "Paste API key",
                            text: $apiKey
                        )
                        .textFieldStyle(.plain)
                        .padding(.horizontal, 12)
                        .frame(height: 40)
                        .background(fieldBackground)

                        Button("Save") {
                            model.saveAPIKeyToKeychain(apiKey)
                            apiKey = ""
                        }
                        .buttonStyle(.borderedProminent)
                        .disabled(apiKey.trimmingCharacters(in: .whitespacesAndNewlines).count <= 20)

                        Button("Test connection") {
                            model.testConnection()
                        }
                        .buttonStyle(.bordered)
                        .disabled(!model.hasSavedCredential || model.isWorking)
                    }

                    Text("Saving stores the key in macOS Keychain without contacting your provider. Testing the connection or enabling processing sends requests.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

            }

            Divider()

            VStack(alignment: .leading, spacing: 16) {
                Toggle("Allow uploads and automatically name new screenshots", isOn: $model.isEnabled)

                Text("Only matching screenshots are sent to your configured provider while enabled. Other desktop files are not uploaded.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                HStack {
                    Text("Screenshot folder")
                        .font(.headline)
                    Spacer()
                    Text(model.folderPath)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Button("Choose…") { model.chooseFolder() }
                }

                Text(model.status)
                    .font(.callout)
                    .foregroundStyle(model.status.contains("failed") || model.status.contains("Missing") ? .red : .secondary)
                    .textSelection(.enabled)
            }
        }
        .padding(28)
        .frame(width: 580)
        .onChange(of: model.provider) { _ in
            apiKey = ""
        }
    }

    private func field<Content: View>(
        _ title: String,
        @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(.headline)
            content()
                .padding(.horizontal, 10)
                .frame(maxWidth: .infinity, minHeight: 40, alignment: .leading)
                .background(fieldBackground)
        }
    }

    private var fieldBackground: some View {
        RoundedRectangle(cornerRadius: 6)
            .fill(Color(nsColor: .controlBackgroundColor))
            .overlay {
                RoundedRectangle(cornerRadius: 6)
                    .stroke(Color.secondary.opacity(0.25), lineWidth: 1)
            }
    }
}
