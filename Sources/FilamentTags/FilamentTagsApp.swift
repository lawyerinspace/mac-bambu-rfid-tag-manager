import SwiftUI
import AppKit

@main
struct FilamentTagsApp: App {
    @StateObject private var model = AppModel()

    init() {
        // When launched as a bare executable (no Info.plist), make sure the app
        // takes focus and shows its window rather than staying a background
        // agent. Harmless when run from a proper .app bundle.
        NSApplication.shared.setActivationPolicy(.regular)
    }

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(model)
                .onAppear { NSApp.activate(ignoringOtherApps: true) }
        }
        .windowStyle(.automatic)
        .commands {
            CommandGroup(replacing: .newItem) {}   // no New-window menu item
            CommandGroup(after: .toolbar) {
                Button("Proxmark3 Log…") { model.showLog = true }.keyboardShortcut("l", modifiers: [.command, .shift])
            }
        }

        Settings {
            SettingsView().environmentObject(model)
        }
    }
}

struct SettingsView: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        Form {
            Section("proxmark3 client") {
                TextField("Path to proxmark3 (blank = auto-detect)", text: $model.clientPath)
                    .textFieldStyle(.roundedBorder)
                HStack {
                    Circle().fill(model.clientURL == nil ? .red : .green).frame(width: 8, height: 8)
                    Text(model.clientURL?.path ?? "Not found on PATH or in the usual places")
                        .font(.system(size: 11)).foregroundStyle(.secondary)
                    Spacer()
                    Button("Re-check") { model.refreshClient() }
                }
            }

            Section("Reader") {
                Toggle("Watch for a card automatically", isOn: $model.pollingEnabled)
                HStack {
                    Text("Check every")
                    Stepper("\(model.pollSeconds) s", value: $model.pollSeconds, in: 2...60)
                        .fixedSize()
                }
                .disabled(!model.pollingEnabled)
                Text("The reader is one-at-a-time, so checks pause while writing. Longer intervals disturb the device less.")
                    .font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }

            Section("Tag holder") {
                HStack {
                    TextField("Template .3mf (blank = none)", text: $model.templatePath).textFieldStyle(.roundedBorder)
                    Button("Choose…") { pickTemplate() }
                }
                Text("“Print holder” opens a copy of this file in Bambu Studio and copies the label to the clipboard — double-click the placeholder text and paste.")
                    .font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }

            Section("GitHub") {
                SecureField("Personal access token", text: $model.githubToken).textFieldStyle(.roundedBorder)
                Text("Stored in your login keychain. A token with no scopes is enough for browsing (lifts the 60/hour limit). To share tags via a pull request, use a token that can fork public repos (classic token with ‘public_repo’, or a fine-grained token with Contents + Pull requests).")
                    .font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(20)
        .frame(width: 480)
    }

    private func pickTemplate() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.allowsOtherFileTypes = true
        panel.canChooseDirectories = false
        if panel.runModal() == .OK, let url = panel.url { model.templatePath = url.path }
    }
}
