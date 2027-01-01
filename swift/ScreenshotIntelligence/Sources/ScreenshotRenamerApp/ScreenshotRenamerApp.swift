import AppKit
import SwiftUI

struct ScreenshotRenamerApp: App {
    @StateObject private var model: AppModel

    init() {
        let model = AppModel()
        _model = StateObject(wrappedValue: model)
        DispatchQueue.main.async {
            model.startIfNeeded()
        }
    }

    var body: some Scene {
        MenuBarExtra("Froganize · Screenshot naming", systemImage: model.isWorking ? "sparkles" : "text.viewfinder") {
            MenuContentView(model: model)
                .environment(\.locale, Locale(identifier: "en_US"))
                .task { model.startIfNeeded() }
        }
        .menuBarExtraStyle(.menu)

        Settings {
            SettingsView(model: model)
                .environment(\.locale, Locale(identifier: "en_US"))
                .task { model.startIfNeeded() }
        }
    }
}

private struct MenuContentView: View {
    @ObservedObject var model: AppModel

    var body: some View {
        Toggle("Allow uploads and automatically name new screenshots", isOn: Binding(
            get: { model.isEnabled },
            set: { model.isEnabled = $0 }
        ))

        Button("Name latest screenshot") {
            model.testMostRecentScreenshot()
        }
        .disabled(!model.isEnabled || model.isWorking)

        Button("Undo last rename") {
            model.undoLatest()
        }
        .disabled(model.isWorking)

        Divider()

        Button("Choose screenshot folder…") {
            model.chooseFolder()
        }

        if #available(macOS 14.0, *) {
            SettingsLink {
                Text("Open settings…")
            }
        } else {
            Button("Open settings…") {
                NSApp.sendAction(Selector(("showPreferencesWindow:")), to: nil, from: nil)
            }
        }

        Divider()

        Text(model.status)
        Text(model.folderPath)

        Divider()

        Button("Quit") {
            NSApp.terminate(nil)
        }
    }
}
