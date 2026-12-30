import AppKit
import Foundation

@MainActor
final class PanelKeyEventRouter {
    private static let textNavigationKeyCodes: Set<Int> = [115, 116, 119, 121, 125, 126]

    private var localMonitor: Any?

    private let onMoveUp: () -> Void
    private let onMoveDown: () -> Void
    private let onMoveToEdge: (_ isStart: Bool) -> Void
    private let onMoveByPage: (_ isUp: Bool) -> Void
    private let onConfirm: () -> Void
    private let onConfirmPlainText: () -> Void
    private let onCopySelection: () -> Bool
    private let onSelectByNumber: (Int) -> Bool
    private let onSearchTrigger: () -> Bool
    private let onTypeToSearch: (String) -> Bool
    private let onCycleFilter: (Bool) -> Bool
    private let onTogglePreview: () -> Bool
    private let onDeleteSelection: () -> Bool
    private let onEscape: () -> Void
    private let onClose: () -> Void
    private let onOpenSettings: () -> Bool
    private let onTogglePin: () -> Bool
    private let onRename: () -> Bool
    private let onMovePinned: (_ isUp: Bool) -> Bool
    private let onCancelTitleEditing: () -> Void
    private let isEditingTitle: () -> Bool
    private let isSearchFieldFocused: () -> Bool

    init(
        onMoveUp: @escaping () -> Void,
        onMoveDown: @escaping () -> Void,
        onMoveToEdge: @escaping (_ isStart: Bool) -> Void = { _ in },
        onMoveByPage: @escaping (_ isUp: Bool) -> Void = { _ in },
        onConfirm: @escaping () -> Void,
        onConfirmPlainText: @escaping () -> Void,
        onCopySelection: @escaping () -> Bool,
        onSelectByNumber: @escaping (Int) -> Bool,
        onSearchTrigger: @escaping () -> Bool,
        onTypeToSearch: @escaping (String) -> Bool,
        onCycleFilter: @escaping (Bool) -> Bool,
        onTogglePreview: @escaping () -> Bool,
        onDeleteSelection: @escaping () -> Bool,
        onEscape: @escaping () -> Void,
        onClose: @escaping () -> Void,
        onOpenSettings: @escaping () -> Bool,
        onTogglePin: @escaping () -> Bool,
        onRename: @escaping () -> Bool = { false },
        onMovePinned: @escaping (_ isUp: Bool) -> Bool = { _ in false },
        onCancelTitleEditing: @escaping () -> Void = {},
        isEditingTitle: @escaping () -> Bool = { false },
        isSearchFieldFocused: @escaping () -> Bool
    ) {
        self.onMoveUp = onMoveUp
        self.onMoveDown = onMoveDown
        self.onMoveToEdge = onMoveToEdge
        self.onMoveByPage = onMoveByPage
        self.onConfirm = onConfirm
        self.onConfirmPlainText = onConfirmPlainText
        self.onCopySelection = onCopySelection
        self.onSelectByNumber = onSelectByNumber
        self.onSearchTrigger = onSearchTrigger
        self.onTypeToSearch = onTypeToSearch
        self.onCycleFilter = onCycleFilter
        self.onTogglePreview = onTogglePreview
        self.onDeleteSelection = onDeleteSelection
        self.onEscape = onEscape
        self.onClose = onClose
        self.onOpenSettings = onOpenSettings
        self.onTogglePin = onTogglePin
        self.onRename = onRename
        self.onMovePinned = onMovePinned
        self.onCancelTitleEditing = onCancelTitleEditing
        self.isEditingTitle = isEditingTitle
        self.isSearchFieldFocused = isSearchFieldFocused
    }

    func start() {
        guard localMonitor == nil else { return }

        localMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            self?.handle(event: event) == true ? nil : event
        }
    }

    func stop() {
        guard let localMonitor else { return }
        NSEvent.removeMonitor(localMonitor)
        self.localMonitor = nil
    }

    private func handle(event: NSEvent) -> Bool {
        // The inline title field owns the keyboard; it commits on Return itself.
        if isEditingTitle() {
            if Int(event.keyCode) == 53 {
                onCancelTitleEditing()
                return true
            }
            return false
        }

        if handlePinnedReorder(event: event) {
            return true
        }

        if handleSearchTrigger(event: event) {
            return true
        }

        if handleWindowCommand(event: event) {
            return true
        }

        if handleFilterCycling(event: event) {
            return true
        }

        if handleNumericSelection(event: event) {
            return true
        }

        if handleTypeToSearch(event: event) {
            return true
        }

        if shouldPassNavigationToTextView(event) {
            return false
        }

        switch Int(event.keyCode) {
        case 126: // up
            onMoveUp()
            return true
        case 125: // down
            onMoveDown()
            return true
        case 115: // home
            onMoveToEdge(true)
            return true
        case 119: // end
            onMoveToEdge(false)
            return true
        case 116: // page up
            onMoveByPage(true)
            return true
        case 121: // page down
            onMoveByPage(false)
            return true
        case 36, 76: // return / keypad enter
            return handleConfirm(event: event)
        case 49: // space
            return handleSpaceToggle(event: event)
        case 51, 117: // delete / forward delete
            return handleDelete(event: event)
        case 53: // escape
            onEscape()
            return true
        default:
            return false
        }
    }

    private func shouldPassNavigationToTextView(_ event: NSEvent) -> Bool {
        guard Self.textNavigationKeyCodes.contains(Int(event.keyCode)) else {
            return false
        }
        guard let textView = event.window?.firstResponder as? NSTextView else {
            return false
        }
        // Single-line search/rename TextFields use the window's field editor
        // (an NSTextView with `isFieldEditor == true`). Keep arrow and page keys
        // driving the list instead of being swallowed by the search input.
        return !textView.isFieldEditor
    }

    private func handleConfirm(event: NSEvent) -> Bool {
        let modifiers = event.modifierFlags.intersection([.command, .control, .option, .shift])
        switch modifiers {
        case []:
            onConfirm()
            return true
        case [.shift]:
            onConfirmPlainText()
            return true
        case [.command]:
            return onCopySelection()
        default:
            return false
        }
    }

    private func handleNumericSelection(event: NSEvent) -> Bool {
        guard
            let chars = event.charactersIgnoringModifiers,
            chars.count == 1,
            let char = chars.first,
            let number = Int(String(char)),
            (1...9).contains(number)
        else {
            return false
        }

        let modifiers = event.modifierFlags.intersection([.command, .control, .option, .shift])
        guard modifiers == [.command] else {
            return false
        }

        return onSelectByNumber(number)
    }

    private func handleFilterCycling(event: NSEvent) -> Bool {
        guard Int(event.keyCode) == 48 else {
            return false
        }

        let modifiers = event.modifierFlags.intersection([.command, .control, .option, .shift])
        guard modifiers.isEmpty || modifiers == [.shift] else {
            return false
        }

        return onCycleFilter(!modifiers.contains(.shift))
    }

    private func handleWindowCommand(event: NSEvent) -> Bool {
        let modifiers = event.modifierFlags.intersection([.command, .control, .option, .shift])
        guard modifiers == [.command],
              let chars = event.charactersIgnoringModifiers?.lowercased() else {
            return false
        }

        switch chars {
        case "w":
            onClose()
            return true
        case ",":
            return onOpenSettings()
        case "p":
            return onTogglePin()
        case "r":
            return onRename()
        default:
            return false
        }
    }

    private func handlePinnedReorder(event: NSEvent) -> Bool {
        let modifiers = event.modifierFlags.intersection([.command, .control, .option, .shift])
        guard modifiers == [.command, .option] else {
            return false
        }

        switch Int(event.keyCode) {
        case 126:
            return onMovePinned(true)
        case 125:
            return onMovePinned(false)
        default:
            return false
        }
    }

    private func handleDelete(event: NSEvent) -> Bool {
        guard !isSearchFieldFocused() else {
            return false
        }

        if !event.modifierFlags.intersection([.command, .control, .option, .shift]).isEmpty {
            return false
        }

        return onDeleteSelection()
    }

    private func handleTypeToSearch(event: NSEvent) -> Bool {
        guard !isSearchFieldFocused() else {
            return false
        }

        if !event.modifierFlags.intersection([.command, .control, .option]).isEmpty {
            return false
        }

        guard let chars = event.characters, isSearchableText(chars) else {
            return false
        }

        return onTypeToSearch(chars)
    }

    private func isSearchableText(_ text: String) -> Bool {
        guard !text.isEmpty, text != " " else {
            return false
        }

        return text.unicodeScalars.allSatisfy { scalar in
            !CharacterSet.controlCharacters.contains(scalar) &&
                !CharacterSet.newlines.contains(scalar)
        }
    }

    private func handleSearchTrigger(event: NSEvent) -> Bool {
        let modifiers = event.modifierFlags.intersection([.command, .control, .option])
        guard modifiers == [.command] else {
            return false
        }

        guard event.charactersIgnoringModifiers?.lowercased() == "f" else {
            return false
        }

        return onSearchTrigger()
    }

    private func handleSpaceToggle(event: NSEvent) -> Bool {
        if !event.modifierFlags.intersection([.command, .control, .option]).isEmpty {
            return false
        }

        return onTogglePreview()
    }
}
