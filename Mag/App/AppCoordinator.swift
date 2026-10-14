import AppKit
import Foundation

private struct StorageCleanupPolicy: Equatable {
    let maxItemCount: Int
    let maxRetentionDays: Int

    init(settings: AppSettings) {
        maxItemCount = settings.maxItemCount
        maxRetentionDays = settings.maxRetentionDays
    }
}

@MainActor
final class AppCoordinator {
    private static let autoPasteDelayNanoseconds: UInt64 = 50_000_000
    private static let clipboardRestoreDelayNanoseconds: UInt64 = 300_000_000

    private let viewModel = ClipboardPanelViewModel()
    private let permissionService = AccessibilityPermissionService()
    private let pasteFeedbackController = PasteFeedbackController()
    private let settingsManager = SettingsManager()
    private let startupManager = StartupManager()

    private lazy var pasteExecutor = PasteExecutor(permissionService: permissionService)
    private lazy var panelController = ClipboardPanelController(
        viewModel: viewModel,
        actions: ClipboardPanelActions(
            confirmSelection: { [weak self] in self?.handleConfirmSelection() },
            deleteItem: { [weak self] item in self?.handleDeleteItem(item) },
            togglePin: { [weak self] item in self?.handleTogglePin(item) },
            copyPlainText: { [weak self] item in self?.handleCopyItemPlainText(item) },
            beginRename: { [weak self] item in self?.viewModel.beginTitleEditing(id: item.id) },
            commitTitle: { [weak self] item, title in self?.handleCommitTitle(item, title: title) },
            movePinned: { [weak self] item, offset in self?.handleMovePinned(item, by: offset) }
        )
    )
    private lazy var keyRouter = PanelKeyEventRouter(
        onMoveUp: { [weak self] in self?.handleMoveSelectionUp() },
        onMoveDown: { [weak self] in self?.handleMoveSelectionDown() },
        onMoveToEdge: { [weak self] isStart in
            self?.handleSelectionChange { viewModel in
                isStart ? viewModel.moveSelectionToStart() : viewModel.moveSelectionToEnd()
            }
        },
        onMoveByPage: { [weak self] isUp in
            self?.handleSelectionChange { viewModel in
                viewModel.moveSelection(by: isUp ? -8 : 8)
            }
        },
        onConfirm: { [weak self] in self?.handleConfirmSelection() },
        onConfirmPlainText: { [weak self] in self?.handleConfirmSelectionAsPlainText() },
        onCopySelection: { [weak self] in self?.handleCopySelection() ?? false },
        onSelectByNumber: { [weak self] number in self?.handleQuickSelect(number) ?? false },
        onSearchTrigger: { [weak self] in self?.handleSearchTrigger() ?? false },
        onTypeToSearch: { [weak self] text in self?.handleTypeToSearch(text) ?? false },
        onCycleFilter: { [weak self] forward in self?.handleCycleFilter(forward: forward) ?? false },
        onTogglePreview: { [weak self] in self?.handlePreviewToggle() ?? false },
        onDeleteSelection: { [weak self] in self?.handleDeleteSelection() ?? false },
        onEscape: { [weak self] in self?.handleEscape() },
        onClose: { [weak self] in self?.hidePanel() },
        onOpenSettings: { [weak self] in self?.handleOpenSettingsShortcut() ?? false },
        onTogglePin: { [weak self] in self?.handleTogglePinSelection() ?? false },
        onRename: { [weak self] in self?.handleRenameSelection() ?? false },
        onMovePinned: { [weak self] isUp in self?.handleMovePinnedSelection(isUp: isUp) ?? false },
        onCancelTitleEditing: { [weak self] in self?.viewModel.endTitleEditing() },
        isEditingTitle: { [weak self] in self?.viewModel.isEditingTitle ?? false },
        isSearchFieldFocused: { [weak self] in self?.viewModel.isSearchFieldFocused ?? false }
    )

    private var historyStore: HistoryStore?
    private var cleanupService: CleanupService?
    private var clipboardMonitor: ClipboardMonitor?
    private var settingsWindowController: SettingsWindowController?
    private var clipInsertedObserver: NSObjectProtocol?
    private var settingsObserver: NSObjectProtocol?
    private var hotkeyManager: HotkeyManager?
    private var statusBarController: StatusBarController?
    private var activeHotkeySpec: HotkeySpec?
    private struct PendingDeletion {
        let item: ClipItem
        let task: Task<Void, Never>
    }

    private var pendingPasteTask: Task<Void, Never>?
    private var activeCleanupPolicy: StorageCleanupPolicy?
    private var isRecordingPaused = false
    private var pendingDeletions: [UUID: PendingDeletion] = [:]

    func start() {
        Logger.info("Mag launching")
        startupManager.reconcileLaunchAtLogin(enabled: settingsManager.settings.launchAtLogin)

        settingsWindowController = SettingsWindowController(
            settingsManager: settingsManager,
            startupManager: startupManager,
            permissionService: permissionService,
            onClearHistory: { [weak self] in
                Task { @MainActor [weak self] in
                    self?.confirmAndClearHistory()
                }
            }
        )

        configureStorageAndMonitor()
        configureSettingsObservation()
        applyTheme(settingsManager.settings.themeMode)

        panelController.onDidHide = { [weak self] in
            self?.keyRouter.stop()
        }

        statusBarController = StatusBarController(delegate: self)
        updateHotkeyPresentation()
        viewModel.updatePanelStyle(settingsManager.settings.panelStyle)
        viewModel.updateShowSourceAppIcons(settingsManager.settings.showSourceAppIcons)
        updateStatusBarMetadata()

        pasteExecutor.onDidWritePasteboard = { [weak self] changeCount in
            self?.clipboardMonitor?.markIgnoredChangeCount(changeCount)
        }

        let hotkeyManager = HotkeyManager()
        hotkeyManager.onHotkeyPressed = { [weak self] in
            Task { @MainActor [weak self] in
                self?.togglePanelVisibility()
            }
        }
        self.hotkeyManager = hotkeyManager
        applyHotkey(settingsManager.settings.resolvedHotkey)

        if !applyDevelopmentLaunchOverrides() {
            showWelcomeIfNeeded()
        }

        Logger.info("Mag started")
    }

    /// Debug-only launch flags for visual testing against an isolated HOME:
    /// `--panel-style glass|paper|solid`, `--theme light|dark|followSystem`,
    /// `--show-panel-on-launch`, `--debug-filter`. Returns true when the welcome flow should be skipped.
    private func applyDevelopmentLaunchOverrides() -> Bool {
        #if DEBUG
        let arguments = ProcessInfo.processInfo.arguments

        func value(after flag: String) -> String? {
            guard let index = arguments.firstIndex(of: flag), index + 1 < arguments.count else {
                return nil
            }
            return arguments[index + 1]
        }

        if let style = value(after: "--panel-style").flatMap(PanelStyle.init(rawValue:)) {
            settingsManager.update { $0.panelStyle = style }
        }
        if let mode = value(after: "--theme").flatMap(ThemeMode.init(rawValue:)) {
            settingsManager.update { $0.themeMode = mode }
        }

        guard arguments.contains("--show-panel-on-launch") else {
            return false
        }

        // `--debug-filter pinned|text|image` opens the panel on that tab.
        let filter = value(after: "--debug-filter").flatMap(ClipboardPanelViewModel.ItemFilter.init(rawValue:))
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in
            self?.showPanel()
            if let filter {
                self?.viewModel.setFilter(filter)
            }
        }
        return true
        #else
        return false
        #endif
    }

    private func showWelcomeIfNeeded() {
        let key = "Mag.HasShownWelcome"
        guard !UserDefaults.standard.bool(forKey: key) else {
            return
        }
        UserDefaults.standard.set(true, forKey: key)

        guard !permissionService.isTrusted(prompt: false) else {
            return
        }

        Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 800_000_000)
            guard let self else { return }

            NSApp.activate(ignoringOtherApps: true)
            let alert = NSAlert()
            alert.messageText = "Welcome to Mag"
            alert.informativeText = """
            Press \(self.activeHotkeyDisplayName) to open your clipboard history, then Return to paste.

            Pasting directly into other apps needs the macOS Accessibility permission. Without it, selecting an item only copies it and you press Command+V yourself. You can grant it anytime from Settings.
            """
            alert.addButton(withTitle: "Open Accessibility Settings")
            alert.addButton(withTitle: "Later")

            if alert.runModal() == .alertFirstButtonReturn {
                _ = self.permissionService.isTrusted(prompt: true)
                self.permissionService.openAccessibilitySettings()
            }
        }
    }

    func stop() {
        flushPendingDeletions()
        clipboardMonitor?.stop()

        if let clipInsertedObserver {
            NotificationCenter.default.removeObserver(clipInsertedObserver)
            self.clipInsertedObserver = nil
        }

        if let settingsObserver {
            NotificationCenter.default.removeObserver(settingsObserver)
            self.settingsObserver = nil
        }

        pendingPasteTask?.cancel()
        pendingPasteTask = nil
        hotkeyManager?.unregister()
        keyRouter.stop()
        Logger.info("Mag stopped")
    }

    private func configureStorageAndMonitor() {
        do {
            let store = try HistoryStore()
            historyStore = store
            cleanupService = CleanupService(historyStore: store)

            viewModel.searchExecutor = { [weak self] keyword, completion in
                guard let self, let historyStore = self.historyStore else {
                    completion([])
                    return
                }
                let limit = HistoryFetchPolicy.fetchLimit(
                    maxItemCount: self.settingsManager.settings.maxItemCount
                )
                historyStore.searchAsync(keyword: keyword, limit: limit, completion: completion)
            }

            refreshItemsFromStore()

            let monitor = ClipboardMonitor(
                parser: ClipboardParser(),
                historyStore: store,
                pollingInterval: 0.25
            )
            monitor.settingsProvider = { [weak self] in
                self?.settingsManager.settings ?? .default
            }
            monitor.start()
            clipboardMonitor = monitor

            clipInsertedObserver = NotificationCenter.default.addObserver(
                forName: .magDidInsertClip,
                object: nil,
                queue: .main
            ) { [weak self] notification in
                let insertedItem = notification.object as? ClipItem
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    if let insertedItem {
                        let limit = HistoryFetchPolicy.fetchLimit(
                            maxItemCount: self.settingsManager.settings.maxItemCount
                        )
                        self.viewModel.upsertItem(insertedItem, limit: limit)
                        self.updateStatusBarMetadata()
                    } else {
                        self.refreshItemsFromStore()
                    }
                    self.statusBarController?.flashActivity()
                    self.cleanupService?.scheduleThrottled(
                        settings: self.settingsManager.settings,
                        reason: "new clip"
                    )
                }
            }

            cleanupService?.runNow(settings: settingsManager.settings, reason: "startup")
            activeCleanupPolicy = StorageCleanupPolicy(settings: settingsManager.settings)

            DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 10) { [weak store] in
                guard let store else { return }
                let deleted = store.collectOrphanFiles()
                if deleted > 0 {
                    Logger.info("Orphan file GC removed \(deleted) files")
                }
            }
        } catch {
            Logger.error("Failed to initialize storage: \(error)")
            loadMockDataFallback()
        }
    }

    private func configureSettingsObservation() {
        settingsObserver = NotificationCenter.default.addObserver(
            forName: .magSettingsDidChange,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                let currentSettings = self.settingsManager.settings
                if currentSettings.resolvedHotkey != self.activeHotkeySpec {
                    self.applyHotkey(currentSettings.resolvedHotkey)
                }
                self.applyTheme(currentSettings.themeMode)
                self.viewModel.updatePanelStyle(currentSettings.panelStyle)
                self.viewModel.updateShowSourceAppIcons(currentSettings.showSourceAppIcons)
                self.refreshItemsFromStore()
                self.updateHotkeyPresentation()

                let cleanupPolicy = StorageCleanupPolicy(settings: currentSettings)
                if cleanupPolicy != self.activeCleanupPolicy {
                    self.activeCleanupPolicy = cleanupPolicy
                    self.cleanupService?.scheduleThrottled(
                        settings: currentSettings,
                        reason: "storage settings changed",
                        delay: 0.1
                    )
                }
            }
        }
    }

    private func applyTheme(_ theme: ThemeMode) {
        switch theme {
        case .followSystem:
            NSApp.appearance = nil
        case .light:
            NSApp.appearance = NSAppearance(named: .aqua)
        case .dark:
            NSApp.appearance = NSAppearance(named: .darkAqua)
        }
    }

    private func applyHotkey(_ spec: HotkeySpec) {
        guard let hotkeyManager else {
            return
        }

        if hotkeyManager.register(hotkey: spec) {
            activeHotkeySpec = spec
            updateHotkeyPresentation()
            return
        }

        let fallback = activeHotkeySpec ?? HotkeyPreset.commandShiftV.spec
        Logger.warning("Hotkey registration failed for \(spec.displayName). Reverting to \(fallback.displayName)")
        NSSound.beep()

        if spec != fallback {
            if hotkeyManager.register(hotkey: fallback) {
                activeHotkeySpec = fallback
            } else {
                Logger.error("Fallback hotkey registration also failed: \(fallback.displayName)")
            }
        } else {
            Logger.error("No fallback hotkey available after registration failure")
        }

        if let activeHotkeySpec, settingsManager.settings.resolvedHotkey != activeHotkeySpec {
            settingsManager.update { settings in
                if let matchingPreset = HotkeyPreset.allCases.first(where: { $0.spec == activeHotkeySpec }) {
                    settings.hotkeyPreset = matchingPreset
                    settings.customHotkey = nil
                } else {
                    settings.customHotkey = activeHotkeySpec
                }
            }
        }

        updateHotkeyPresentation()
    }

    private func refreshItemsFromStore() {
        guard let historyStore else {
            return
        }

        let limit = HistoryFetchPolicy.fetchLimit(maxItemCount: settingsManager.settings.maxItemCount)
        historyStore.fetchRecentAsync(limit: limit) { items in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.viewModel.setItems(items)
                self.updateStatusBarMetadata()
            }
        }
    }

    private func loadMockDataFallback() {
        let sampleTexts = [
            "Hello from Mag",
            "let value = 42",
            "https://example.com"
        ]

        let samples = sampleTexts.map {
            ClipItem(
                type: .text,
                hashValue: Hashing.sha256($0),
                textContent: $0,
                textPreview: $0
            )
        }

        viewModel.setItems(samples)
        updateStatusBarMetadata()
    }

    private var activeHotkeyDisplayName: String {
        (activeHotkeySpec ?? settingsManager.settings.resolvedHotkey).displayName
    }

    private func updateHotkeyPresentation() {
        viewModel.updateHotkeyDisplayName(activeHotkeyDisplayName)
        updateStatusBarMetadata()
    }

    private func updateStatusBarMetadata() {
        statusBarController?.updateStatus(
            itemCount: viewModel.totalItemCount,
            hotkeyDisplayName: activeHotkeyDisplayName
        )
    }

    private func handleConfirmSelection() {
        guard let selected = viewModel.selectedItem else {
            NSSound.beep()
            return
        }

        scheduleAutoPaste(item: selected, asPlainText: false)
    }

    private func handleConfirmSelectionAsPlainText() {
        guard let selected = viewModel.selectedItem else {
            NSSound.beep()
            return
        }

        scheduleAutoPaste(item: selected, asPlainText: true)
    }

    private func handleCopySelection() -> Bool {
        guard let selected = viewModel.selectedItem else {
            NSSound.beep()
            return true
        }

        hidePanel()
        pendingPasteTask?.cancel()
        pendingPasteTask = nil

        guard pasteExecutor.writeToPasteboard(item: selected) else {
            NSSound.beep()
            pasteFeedbackController.show(message: "Copy failed. Clipboard was not updated.")
            return true
        }

        pasteFeedbackController.show(message: "Copied to clipboard.")
        return true
    }

    private func scheduleAutoPaste(item: ClipItem, asPlainText: Bool) {
        hidePanel()
        pendingPasteTask?.cancel()
        pendingPasteTask = Task { @MainActor [weak self] in
            do {
                try await Task.sleep(nanoseconds: Self.autoPasteDelayNanoseconds)
            } catch {
                return
            }

            guard let self, !Task.isCancelled else {
                return
            }

            defer { self.pendingPasteTask = nil }
            let snapshot = self.settingsManager.settings.restoreClipboardAfterPaste
                ? self.pasteExecutor.snapshotPasteboard()
                : nil
            let result = asPlainText
                ? self.pasteExecutor.pastePlainText(item: item, promptForPermissionIfNeeded: true)
                : self.pasteExecutor.paste(item: item, promptForPermissionIfNeeded: true)
            self.handlePasteResult(result)

            if case .autoPasted = result, let snapshot {
                self.scheduleClipboardRestore(snapshot)
            }
        }
    }

    private func scheduleClipboardRestore(_ snapshot: PasteboardArchive) {
        Task { @MainActor [weak self] in
            do {
                try await Task.sleep(nanoseconds: Self.clipboardRestoreDelayNanoseconds)
            } catch {
                return
            }

            guard let self else { return }
            if self.pasteExecutor.restorePasteboard(from: snapshot) {
                Logger.debug("Restored previous clipboard contents after paste")
            } else {
                Logger.warning("Failed to restore previous clipboard contents")
            }
        }
    }

    private func handlePasteResult(_ result: PasteExecutionResult) {
        switch result {
        case .autoPasted:
            Logger.info("Auto paste succeeded")
        case .copiedOnly(let reason):
            Logger.warning("Copied only: \(reason.logMessage)")
            showCopiedOnlyFeedback(reason: reason)
        case .failed(let reason):
            Logger.error("Paste failed: \(reason)")
            pasteFeedbackController.show(message: "Paste failed. Clipboard was not updated.")
            NSSound.beep()
        }
    }

    private func showCopiedOnlyFeedback(reason: PasteCopyFallbackReason) {
        switch reason {
        case .missingAccessibilityPermission:
            pasteFeedbackController.show(
                message: "Copied. Enable Accessibility to paste automatically.",
                actionTitle: "Open Settings",
                action: { [weak self] in
                    self?.permissionService.openAccessibilitySettings()
                }
            )
        case .syntheticPasteFailed:
            pasteFeedbackController.show(message: "Copied. Press Command+V to paste.")
        }
    }

    private func handleQuickSelect(_ number: Int) -> Bool {
        let targetIndex = number - 1
        guard viewModel.select(index: targetIndex) else {
            NSSound.beep()
            return true
        }
        handleConfirmSelection()
        return true
    }

    private func handleSearchTrigger() -> Bool {
        viewModel.activateSearchFromShortcut()
        return true
    }

    private func handleTypeToSearch(_ text: String) -> Bool {
        viewModel.activateSearch(withInitialText: text)
        return true
    }

    private func handleCycleFilter(forward: Bool) -> Bool {
        viewModel.cycleFilter(forward: forward)
        return true
    }

    private func handleOpenSettingsShortcut() -> Bool {
        hidePanel()
        settingsWindowController?.showOrFocus()
        return true
    }

    private func handleMoveSelectionUp() {
        handleSelectionChange { $0.moveSelectionUp() }
    }

    private func handleMoveSelectionDown() {
        handleSelectionChange { $0.moveSelectionDown() }
    }

    private func handleSelectionChange(_ move: (ClipboardPanelViewModel) -> Void) {
        let previousSelectedID = viewModel.selectedItem?.id
        move(viewModel)
        if viewModel.selectedItem?.id != previousSelectedID {
            viewModel.notifyKeyboardNavigation()
        }
    }

    private func handleEscape() {
        if viewModel.previewedItemID != nil {
            viewModel.clearPreview()
            return
        }

        if viewModel.isSearchMode {
            viewModel.exitSearchMode()
            return
        }
        hidePanel()
    }

    private func handlePreviewToggle() -> Bool {
        if viewModel.isSearchFieldFocused {
            return false
        }

        if viewModel.togglePreviewForSelectedItem() {
            return true
        }

        NSSound.beep()
        return true
    }

    private func handleCopyItemPlainText(_ item: ClipItem) {
        hidePanel()
        pendingPasteTask?.cancel()
        pendingPasteTask = nil

        guard pasteExecutor.writePlainTextToPasteboard(item: item) else {
            NSSound.beep()
            pasteFeedbackController.show(message: "Copy failed. Clipboard was not updated.")
            return
        }

        pasteFeedbackController.show(message: "Copied as plain text.")
    }

    private func handleTogglePinSelection() -> Bool {
        guard let selectedItem = viewModel.selectedItem else {
            NSSound.beep()
            return true
        }

        handleTogglePin(selectedItem)
        return true
    }

    private func handleTogglePin(_ item: ClipItem) {
        let newPinned = !item.pinned
        if let historyStore {
            guard historyStore.setPinned(id: item.id, pinned: newPinned) else {
                NSSound.beep()
                return
            }
        }

        viewModel.updatePinned(id: item.id, pinned: newPinned)
        pasteFeedbackController.show(message: newPinned ? "Pinned — find it under Pinned." : "Unpinned.")
    }

    private func handleRenameSelection() -> Bool {
        guard let selectedItem = viewModel.selectedItem,
              viewModel.beginTitleEditing(id: selectedItem.id) else {
            NSSound.beep()
            return true
        }
        return true
    }

    /// Naming a clip is a strong "keep this" signal, so it also pins it.
    private func handleCommitTitle(_ item: ClipItem, title rawTitle: String) {
        viewModel.endTitleEditing()

        let trimmed = rawTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        let title = trimmed.isEmpty ? nil : trimmed
        guard title != item.displayTitle else {
            return
        }

        if let historyStore {
            guard historyStore.setTitle(id: item.id, title: title) else {
                NSSound.beep()
                return
            }
        }
        viewModel.updateTitle(id: item.id, title: title)

        if title != nil, !item.pinned {
            handleTogglePin(item)
        }
    }

    private func handleMovePinnedSelection(isUp: Bool) -> Bool {
        guard let selectedItem = viewModel.selectedItem else {
            return false
        }
        handleMovePinned(selectedItem, by: isUp ? -1 : 1)
        return true
    }

    private func handleMovePinned(_ item: ClipItem, by offset: Int) {
        guard viewModel.canReorderPinned,
              let order = viewModel.movePinnedItem(id: item.id, by: offset) else {
            NSSound.beep()
            return
        }

        if let historyStore, !historyStore.setPinOrder(ids: order) {
            Logger.warning("Persisting pinned order failed")
        }
    }

    private func handleDeleteSelection() -> Bool {
        guard let selectedItem = viewModel.selectedItem else {
            NSSound.beep()
            return true
        }

        handleDeleteItem(selectedItem)
        return true
    }

    private static let deletionGraceNanoseconds: UInt64 = 6_000_000_000

    // Deletion is deferred so Undo can restore the item without touching disk.
    private func handleDeleteItem(_ item: ClipItem) {
        guard pendingDeletions[item.id] == nil else {
            return
        }

        viewModel.removeItem(id: item.id)
        updateStatusBarMetadata()

        let itemID = item.id
        let task = Task { @MainActor [weak self] in
            do {
                try await Task.sleep(nanoseconds: Self.deletionGraceNanoseconds)
            } catch {
                return
            }
            self?.finalizeDeletion(id: itemID)
        }
        pendingDeletions[itemID] = PendingDeletion(item: item, task: task)

        pasteFeedbackController.show(
            message: "Deleted clipboard item.",
            actionTitle: "Undo",
            action: { [weak self] in
                Task { @MainActor [weak self] in
                    self?.undoDeletion(id: itemID)
                }
            }
        )
    }

    private func finalizeDeletion(id: UUID) {
        guard let pending = pendingDeletions.removeValue(forKey: id) else {
            return
        }

        if let historyStore, !historyStore.deleteClip(id: pending.item.id) {
            Logger.warning("Deferred delete failed for clip \(pending.item.id)")
        }
    }

    private func undoDeletion(id: UUID) {
        guard let pending = pendingDeletions.removeValue(forKey: id) else {
            return
        }

        pending.task.cancel()
        // The row never left the database; a refresh restores the exact ordering.
        refreshItemsFromStore()
    }

    private func flushPendingDeletions() {
        for id in Array(pendingDeletions.keys) {
            pendingDeletions[id]?.task.cancel()
            finalizeDeletion(id: id)
        }
    }

    private func showPanel() {
        refreshItemsFromStore()
        viewModel.prepareForPresentation()
        var anchorPoint = NSEvent.mouseLocation
        var makeKey = true
        #if DEBUG
        // `--debug-anchor X,Y` pins the panel for screenshots; `--debug-no-key`
        // keeps it from stealing keyboard focus while a script drives it.
        let arguments = ProcessInfo.processInfo.arguments
        if let index = arguments.firstIndex(of: "--debug-anchor"), index + 1 < arguments.count {
            let parts = arguments[index + 1].split(separator: ",").compactMap { Double($0) }
            if parts.count == 2 {
                anchorPoint = CGPoint(x: parts[0], y: parts[1])
            }
        }
        makeKey = !arguments.contains("--debug-no-key")
        #endif
        Logger.debug("Panel mouse anchor: x=\(Int(anchorPoint.x)) y=\(Int(anchorPoint.y))")
        panelController.show(anchorPoint: anchorPoint, makeKey: makeKey)
        #if DEBUG
        // `--debug-auto-preview` opens the preview of the first item shortly after
        // the panel appears, closes it, then reopens it, so both directions of the
        // expand/collapse path can be exercised and captured without a mouse.
        if arguments.contains("--debug-auto-preview") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) { [weak self] in
                guard let self, let first = self.viewModel.items.first else { return }
                self.viewModel.selectAndShowPreview(id: first.id)
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) { [weak self] in
                self?.viewModel.clearPreview()
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 4.0) { [weak self] in
                guard let self, let first = self.viewModel.items.first else { return }
                self.viewModel.selectAndShowPreview(id: first.id)
            }
        }
        #endif
        viewModel.notifyPresentationReset()
        keyRouter.start()
        Logger.debug("Clipboard panel shown")
    }

    private func hidePanel() {
        panelController.hide()
        keyRouter.stop()
        Logger.debug("Clipboard panel hidden")
    }

    private func togglePanelVisibility() {
        if panelController.isVisible {
            hidePanel()
        } else {
            showPanel()
        }
    }

    private func confirmAndClearHistory() {
        let currentCount = viewModel.unpinnedItemCount
        guard currentCount > 0 else {
            pasteFeedbackController.show(
                message: viewModel.totalItemCount > 0
                    ? "Only pinned items left — nothing to clear."
                    : "Clipboard history is already empty."
            )
            return
        }

        NSApp.activate(ignoringOtherApps: true)

        let alert = NSAlert()
        alert.messageText = "Clear Clipboard History?"
        alert.informativeText = "This removes \(currentCount) saved items and their stored files. Pinned items are kept."
        alert.alertStyle = .warning
        alert.addButton(withTitle: "Clear History")
        alert.addButton(withTitle: "Cancel")

        guard alert.runModal() == .alertFirstButtonReturn else {
            return
        }

        let deletedCount: Int
        if let historyStore {
            guard let count = historyStore.deleteUnpinnedClips() else {
                NSSound.beep()
                pasteFeedbackController.show(message: "Failed to clear clipboard history.")
                return
            }
            deletedCount = count
        } else {
            deletedCount = currentCount
        }

        viewModel.removeUnpinnedItems()
        updateStatusBarMetadata()
        hidePanel()
        pasteFeedbackController.show(message: "Cleared \(deletedCount) clipboard items.")
    }
}

extension AppCoordinator: StatusBarControllerDelegate {
    func statusBarDidRequestShowPanel() {
        togglePanelVisibility()
    }

    func statusBarDidRequestOpenSettings() {
        settingsWindowController?.showOrFocus()
    }

    func statusBarDidRequestClearHistory() {
        confirmAndClearHistory()
    }

    func statusBarDidTogglePauseRecording() {
        isRecordingPaused.toggle()
        if isRecordingPaused {
            clipboardMonitor?.stop()
        } else {
            clipboardMonitor?.start()
        }
        statusBarController?.setPaused(isRecordingPaused)
        pasteFeedbackController.show(
            message: isRecordingPaused ? "Clipboard recording paused." : "Clipboard recording resumed."
        )
    }

    func statusBarDidRequestQuit() {
        NSApplication.shared.terminate(nil)
    }
}
