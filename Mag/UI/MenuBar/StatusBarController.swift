import AppKit
import Foundation

@MainActor
protocol StatusBarControllerDelegate: AnyObject {
    func statusBarDidRequestShowPanel()
    func statusBarDidRequestOpenSettings()
    func statusBarDidRequestClearHistory()
    func statusBarDidTogglePauseRecording()
    func statusBarDidRequestQuit()
}

@MainActor
final class StatusBarController: NSObject {
    private let statusItem: NSStatusItem
    private weak var delegate: StatusBarControllerDelegate?
    private var flashTask: Task<Void, Never>?

    private var itemCount = 0
    private var hotkeyDisplayName = ""
    private var isPaused = false

    init(delegate: StatusBarControllerDelegate) {
        self.statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        self.delegate = delegate
        super.init()
        configureStatusItem()
    }

    private func configureStatusItem() {
        if let button = statusItem.button {
            button.image = loadStatusBarIcon()
            button.imagePosition = .imageOnly
            button.toolTip = "Mag"
            button.target = self
            button.action = #selector(handleButtonClick)
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
        }
    }

    private func loadStatusBarIcon() -> NSImage? {
        if let url = Bundle.main.url(forResource: "StatusBarIconTemplate", withExtension: "png"),
           let image = NSImage(contentsOf: url) {
            image.isTemplate = true
            image.size = NSSize(width: 18, height: 18)
            return image
        }

        return NSImage(systemSymbolName: "paperclip", accessibilityDescription: "Mag")
    }

    @objc
    private func handleButtonClick() {
        let event = NSApp.currentEvent
        if event?.type == .rightMouseUp || event?.modifierFlags.contains(.control) == true {
            showMenu()
        } else {
            delegate?.statusBarDidRequestShowPanel()
        }
    }

    private func showMenu() {
        statusItem.menu = buildMenu()
        statusItem.button?.performClick(nil)
        // Detach again so the next left click opens the panel instead of the menu.
        statusItem.menu = nil
    }

    private func buildMenu() -> NSMenu {
        let menu = NSMenu()

        let itemLabel = itemCount == 1 ? "1 item" : "\(itemCount) items"
        let headerTitle = hotkeyDisplayName.isEmpty ? itemLabel : "\(itemLabel) · \(hotkeyDisplayName)"
        let headerItem = NSMenuItem(title: headerTitle, action: nil, keyEquivalent: "")
        headerItem.isEnabled = false
        menu.addItem(headerItem)

        menu.addItem(.separator())

        let openItem = NSMenuItem(title: "Open Clipboard", action: #selector(handleOpenClipboard), keyEquivalent: "")
        openItem.target = self
        menu.addItem(openItem)

        let pauseItem = NSMenuItem(
            title: isPaused ? "Resume Recording" : "Pause Recording",
            action: #selector(handleTogglePause),
            keyEquivalent: ""
        )
        pauseItem.target = self
        menu.addItem(pauseItem)

        menu.addItem(.separator())

        let settingsItem = NSMenuItem(title: "Settings", action: #selector(handleOpenSettings), keyEquivalent: ",")
        settingsItem.target = self
        menu.addItem(settingsItem)

        let clearHistoryItem = NSMenuItem(title: "Clear History", action: #selector(handleClearHistory), keyEquivalent: "")
        clearHistoryItem.target = self
        menu.addItem(clearHistoryItem)

        menu.addItem(.separator())

        let quitItem = NSMenuItem(title: "Quit Mag", action: #selector(handleQuit), keyEquivalent: "q")
        quitItem.target = self
        menu.addItem(quitItem)

        return menu
    }

    func updateStatus(itemCount: Int, hotkeyDisplayName: String) {
        self.itemCount = itemCount
        self.hotkeyDisplayName = hotkeyDisplayName
        refreshTooltip()
    }

    func setPaused(_ paused: Bool) {
        isPaused = paused
        statusItem.button?.appearsDisabled = paused
        refreshTooltip()
    }

    private func refreshTooltip() {
        let itemLabel = itemCount == 1 ? "1 item" : "\(itemCount) items"
        let state = isPaused ? " - paused" : ""
        let tooltip = "Mag - \(itemLabel) - \(hotkeyDisplayName)\(state)"
        // Reassigning an unchanged toolTip resets AppKit's tooltip tracking,
        // which can pop the tooltip at the current mouse location anywhere on screen.
        guard let button = statusItem.button, button.toolTip != tooltip else {
            return
        }
        button.toolTip = tooltip
    }

    func flashActivity() {
        flashTask?.cancel()

        guard let button = statusItem.button else {
            return
        }

        button.contentTintColor = .controlAccentColor
        flashTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 350_000_000)
            guard !Task.isCancelled else {
                return
            }

            self?.statusItem.button?.contentTintColor = nil
            self?.flashTask = nil
        }
    }

    @objc
    private func handleOpenClipboard() {
        delegate?.statusBarDidRequestShowPanel()
    }

    @objc
    private func handleTogglePause() {
        delegate?.statusBarDidTogglePauseRecording()
    }

    @objc
    private func handleOpenSettings() {
        delegate?.statusBarDidRequestOpenSettings()
    }

    @objc
    private func handleClearHistory() {
        delegate?.statusBarDidRequestClearHistory()
    }

    @objc
    private func handleQuit() {
        delegate?.statusBarDidRequestQuit()
    }
}
