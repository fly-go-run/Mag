import SwiftUI

struct SettingsRootView: View {
    @ObservedObject var settingsManager: SettingsManager
    let startupManager: StartupManager
    let onClearHistory: () -> Void

    @State private var startupError: String?
    @State private var savedMessage: String?
    @State private var savedFeedbackTask: Task<Void, Never>?

    var body: some View {
        Form {
            Section("General") {
                Toggle("Launch at login", isOn: launchAtLoginBinding)

                Picker("Global Shortcut", selection: hotkeyPresetBinding) {
                    ForEach(HotkeyPreset.allCases) { preset in
                        Text(preset.displayName).tag(preset)
                    }
                }

                Picker("Theme", selection: themeModeBinding) {
                    Text("Follow System").tag(ThemeMode.followSystem)
                    Text("Light").tag(ThemeMode.light)
                    Text("Dark").tag(ThemeMode.dark)
                }

                Text("If the shortcut conflicts with another app, ClipLite keeps the previous shortcut.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }

            Section("Storage") {
                Stepper(value: maxItemCountBinding, in: 50...5000, step: 50) {
                    Text("Max history items: \(settingsManager.settings.maxItemCount)")
                }

                Stepper(value: maxRetentionDaysBinding, in: 1...365, step: 1) {
                    Text("Retention days: \(settingsManager.settings.maxRetentionDays)")
                }

                Button(role: .destructive) {
                    onClearHistory()
                } label: {
                    Label("Clear History...", systemImage: "trash")
                }
            }

            Section("Advanced") {
                Toggle("Merge duplicates (move existing item to top)", isOn: ignoreDuplicatesBinding)
                Toggle("Ignore whitespace text", isOn: ignoreWhitespaceBinding)
                Toggle("Restore previous clipboard after paste", isOn: restoreClipboardBinding)
            }

            if let startupError {
                Section {
                    Text(startupError)
                        .font(.footnote)
                        .foregroundStyle(.red)
                }
            }

            if let savedMessage {
                Section {
                    Label(savedMessage, systemImage: "checkmark.circle.fill")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .formStyle(.grouped)
        .padding(16)
        .frame(width: 460, height: 470)
        .onDisappear {
            savedFeedbackTask?.cancel()
            savedFeedbackTask = nil
        }
    }

    private var launchAtLoginBinding: Binding<Bool> {
        Binding(
            get: { settingsManager.settings.launchAtLogin },
            set: { value in
                do {
                    try startupManager.setLaunchAtLogin(enabled: value)
                    startupError = nil
                    updateSettings { $0.launchAtLogin = value }
                } catch {
                    startupError = "Failed to update launch at login: \(error)"
                }
            }
        )
    }

    private var themeModeBinding: Binding<ThemeMode> {
        Binding(
            get: { settingsManager.settings.themeMode },
            set: { value in
                updateSettings { $0.themeMode = value }
            }
        )
    }

    private var hotkeyPresetBinding: Binding<HotkeyPreset> {
        Binding(
            get: { settingsManager.settings.hotkeyPreset },
            set: { value in
                updateSettings { $0.hotkeyPreset = value }
            }
        )
    }

    private var maxItemCountBinding: Binding<Int> {
        Binding(
            get: { settingsManager.settings.maxItemCount },
            set: { value in
                updateSettings { $0.maxItemCount = value }
            }
        )
    }

    private var maxRetentionDaysBinding: Binding<Int> {
        Binding(
            get: { settingsManager.settings.maxRetentionDays },
            set: { value in
                updateSettings { $0.maxRetentionDays = value }
            }
        )
    }

    private var ignoreDuplicatesBinding: Binding<Bool> {
        Binding(
            get: { settingsManager.settings.ignoreConsecutiveDuplicates },
            set: { value in
                updateSettings { $0.ignoreConsecutiveDuplicates = value }
            }
        )
    }

    private var restoreClipboardBinding: Binding<Bool> {
        Binding(
            get: { settingsManager.settings.restoreClipboardAfterPaste },
            set: { value in
                updateSettings { $0.restoreClipboardAfterPaste = value }
            }
        )
    }

    private var ignoreWhitespaceBinding: Binding<Bool> {
        Binding(
            get: { settingsManager.settings.ignoreWhitespaceText },
            set: { value in
                updateSettings { $0.ignoreWhitespaceText = value }
            }
        )
    }

    private func updateSettings(_ mutate: (inout AppSettings) -> Void) {
        settingsManager.update(mutate)
        showSavedFeedback()
    }

    private func showSavedFeedback() {
        savedMessage = "Saved"
        savedFeedbackTask?.cancel()
        savedFeedbackTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 1_200_000_000)
            guard !Task.isCancelled else {
                return
            }

            savedMessage = nil
            savedFeedbackTask = nil
        }
    }
}
