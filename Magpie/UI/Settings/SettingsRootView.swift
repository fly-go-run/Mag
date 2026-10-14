import AppKit
import SwiftUI

struct SettingsRootView: View {
    @ObservedObject var settingsManager: SettingsManager
    let startupManager: StartupManager
    let permissionService: AccessibilityPermissionService
    let onClearHistory: () -> Void

    @State private var accessibilityGranted = false

    @State private var startupError: String?
    @State private var savedMessage: String?
    @State private var savedFeedbackTask: Task<Void, Never>?
    @State private var manualBundleID = ""
    @State private var isRecordingHotkey = false
    @State private var hotkeyEventMonitor: Any?

    var body: some View {
        Form {
            Section("General") {
                Toggle("Launch at login", isOn: launchAtLoginBinding)

                HStack {
                    Text("Global Shortcut")
                    Spacer()
                    Button {
                        toggleHotkeyRecording()
                    } label: {
                        Text(isRecordingHotkey
                            ? "Type shortcut… (Esc cancels)"
                            : settingsManager.settings.resolvedHotkey.displayName)
                            .frame(minWidth: 150)
                    }
                    if settingsManager.settings.customHotkey != nil {
                        Button("Reset") {
                            stopHotkeyRecording()
                            updateSettings { $0.customHotkey = nil }
                        }
                    }
                }

                Picker("Preset Shortcuts", selection: hotkeyPresetBinding) {
                    ForEach(HotkeyPreset.allCases) { preset in
                        Text(preset.displayName).tag(preset)
                    }
                }

                Picker("Theme", selection: themeModeBinding) {
                    Text("Follow System").tag(ThemeMode.followSystem)
                    Text("Light").tag(ThemeMode.light)
                    Text("Dark").tag(ThemeMode.dark)
                }

                Picker("Panel Style", selection: panelStyleBinding) {
                    ForEach(PanelStyle.allCases) { style in
                        Text(style.displayName).tag(style)
                    }
                }

                Toggle("Show source app icons in the list", isOn: showSourceAppIconsBinding)

                Text("Solid style is pure white with the Light theme and near-black with the Dark theme.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)

                Text("If the shortcut conflicts with another app, Magpie keeps the previous shortcut.")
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

                Text("Pinned clips don't count toward these limits and are kept when you clear history.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }

            Section("Advanced") {
                Toggle("Merge duplicates (move existing item to top)", isOn: ignoreDuplicatesBinding)
                Toggle("Ignore whitespace text", isOn: ignoreWhitespaceBinding)
                Toggle("Restore previous clipboard after paste", isOn: restoreClipboardBinding)
            }

            Section("Permissions") {
                HStack {
                    Image(systemName: accessibilityGranted ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                        .foregroundStyle(accessibilityGranted ? Color.green : Color.orange)
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Accessibility")
                        Text(accessibilityGranted
                            ? "Granted — pressing Return pastes directly into the frontmost app."
                            : "Not granted — items are only copied; press Command+V yourself.")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    if !accessibilityGranted {
                        Button("Open System Settings") {
                            permissionService.openAccessibilitySettings()
                        }
                    }
                }
            }

            Section("Privacy") {
                Text("Copies from excluded apps are never recorded.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)

                ForEach(settingsManager.settings.excludedBundleIdentifiers, id: \.self) { bundleID in
                    HStack {
                        VStack(alignment: .leading, spacing: 1) {
                            Text(appDisplayName(for: bundleID))
                            Text(bundleID)
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button {
                            removeExcludedApp(bundleID)
                        } label: {
                            Image(systemName: "minus.circle.fill")
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                    }
                }

                Menu("Add Running App…") {
                    ForEach(candidateRunningApps(), id: \.bundleID) { candidate in
                        Button(candidate.name) {
                            addExcludedApp(candidate.bundleID)
                        }
                    }
                }

                HStack {
                    TextField("Bundle identifier (e.g. com.apple.Terminal)", text: $manualBundleID)
                        .textFieldStyle(.roundedBorder)
                    Button("Add") {
                        addExcludedApp(manualBundleID)
                        manualBundleID = ""
                    }
                    .disabled(manualBundleID.trimmingCharacters(in: .whitespaces).isEmpty)
                }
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
        .frame(width: 460, height: 560)
        .onAppear {
            accessibilityGranted = permissionService.isTrusted(prompt: false)
        }
        .onReceive(Timer.publish(every: 2, on: .main, in: .common).autoconnect()) { _ in
            accessibilityGranted = permissionService.isTrusted(prompt: false)
        }
        .onDisappear {
            savedFeedbackTask?.cancel()
            savedFeedbackTask = nil
            stopHotkeyRecording()
        }
    }

    private func toggleHotkeyRecording() {
        if isRecordingHotkey {
            stopHotkeyRecording()
        } else {
            startHotkeyRecording()
        }
    }

    private func startHotkeyRecording() {
        guard hotkeyEventMonitor == nil else { return }
        isRecordingHotkey = true
        hotkeyEventMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            if Int(event.keyCode) == 53 { // escape
                stopHotkeyRecording()
                return nil
            }

            guard let spec = HotkeySpec.from(event: event) else {
                NSSound.beep()
                return nil
            }

            updateSettings { $0.customHotkey = spec }
            stopHotkeyRecording()
            return nil
        }
    }

    private func stopHotkeyRecording() {
        if let hotkeyEventMonitor {
            NSEvent.removeMonitor(hotkeyEventMonitor)
            self.hotkeyEventMonitor = nil
        }
        isRecordingHotkey = false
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

    private var showSourceAppIconsBinding: Binding<Bool> {
        Binding(
            get: { settingsManager.settings.showSourceAppIcons },
            set: { value in
                updateSettings { $0.showSourceAppIcons = value }
            }
        )
    }

    private var panelStyleBinding: Binding<PanelStyle> {
        Binding(
            get: { settingsManager.settings.panelStyle },
            set: { value in
                updateSettings { $0.panelStyle = value }
            }
        )
    }

    private var hotkeyPresetBinding: Binding<HotkeyPreset> {
        Binding(
            get: { settingsManager.settings.hotkeyPreset },
            set: { value in
                updateSettings {
                    $0.hotkeyPreset = value
                    $0.customHotkey = nil
                }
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

    private struct RunningAppCandidate {
        let bundleID: String
        let name: String
    }

    private func candidateRunningApps() -> [RunningAppCandidate] {
        let excluded = Set(settingsManager.settings.excludedBundleIdentifiers.map { $0.lowercased() })
        return NSWorkspace.shared.runningApplications
            .filter { $0.activationPolicy == .regular }
            .compactMap { app in
                guard let bundleID = app.bundleIdentifier,
                      !excluded.contains(bundleID.lowercased()) else {
                    return nil
                }
                return RunningAppCandidate(
                    bundleID: bundleID,
                    name: app.localizedName ?? bundleID
                )
            }
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    private func appDisplayName(for bundleID: String) -> String {
        if let app = NSWorkspace.shared.runningApplications.first(where: {
            $0.bundleIdentifier?.caseInsensitiveCompare(bundleID) == .orderedSame
        }), let name = app.localizedName {
            return name
        }

        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID),
           let name = Bundle(url: url)?.localizedInfoDictionary?["CFBundleDisplayName"] as? String
            ?? Bundle(url: url)?.infoDictionary?["CFBundleName"] as? String {
            return name
        }

        return bundleID
    }

    private func addExcludedApp(_ bundleID: String) {
        let trimmed = bundleID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        guard !settingsManager.settings.excludedBundleIdentifiers.contains(where: {
            $0.caseInsensitiveCompare(trimmed) == .orderedSame
        }) else { return }

        updateSettings { $0.excludedBundleIdentifiers.append(trimmed) }
    }

    private func removeExcludedApp(_ bundleID: String) {
        updateSettings {
            $0.excludedBundleIdentifiers.removeAll {
                $0.caseInsensitiveCompare(bundleID) == .orderedSame
            }
        }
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
