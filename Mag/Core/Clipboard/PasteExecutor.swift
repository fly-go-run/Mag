import AppKit
import Carbon
import Foundation

protocol ClipboardWritingPasteboard: AnyObject {
    var changeCount: Int { get }

    @discardableResult func clearContents() -> Int
    @discardableResult func declareTypes(_ newTypes: [NSPasteboard.PasteboardType], owner newOwner: Any?) -> Int
    @discardableResult func setString(_ string: String, forType dataType: NSPasteboard.PasteboardType) -> Bool
    @discardableResult func setData(_ data: Data?, forType dataType: NSPasteboard.PasteboardType) -> Bool
    func writeObjects(_ objects: [any NSPasteboardWriting]) -> Bool
}

extension NSPasteboard: ClipboardWritingPasteboard {}

enum PasteExecutionResult {
    case autoPasted
    case copiedOnly(reason: PasteCopyFallbackReason)
    case failed(reason: String)
}

enum PasteCopyFallbackReason {
    case missingAccessibilityPermission
    case syntheticPasteFailed

    var logMessage: String {
        switch self {
        case .missingAccessibilityPermission:
            return "Accessibility permission is missing. Content is copied; press Command+V manually."
        case .syntheticPasteFailed:
            return "Failed to synthesize Command+V. Content is copied; press Command+V manually."
        }
    }
}

final class PasteExecutor {
    var onDidWritePasteboard: ((Int) -> Void)?

    private let permissionService: AccessibilityPermissionService
    private let pasteboard: any ClipboardWritingPasteboard

    init(
        permissionService: AccessibilityPermissionService,
        pasteboard: any ClipboardWritingPasteboard = NSPasteboard.general
    ) {
        self.permissionService = permissionService
        self.pasteboard = pasteboard
    }

    func paste(item: ClipItem, promptForPermissionIfNeeded: Bool) -> PasteExecutionResult {
        guard writeToPasteboard(item: item) else {
            return .failed(reason: "Unable to write item into system pasteboard")
        }

        return postPasteCommand(promptForPermissionIfNeeded: promptForPermissionIfNeeded)
    }

    func pastePlainText(item: ClipItem, promptForPermissionIfNeeded: Bool) -> PasteExecutionResult {
        guard writePlainTextToPasteboard(item: item) else {
            return .failed(reason: "Unable to write plain text into system pasteboard")
        }

        return postPasteCommand(promptForPermissionIfNeeded: promptForPermissionIfNeeded)
    }

    private func postPasteCommand(promptForPermissionIfNeeded: Bool) -> PasteExecutionResult {
        let trusted = permissionService.isTrusted(prompt: promptForPermissionIfNeeded)
        guard trusted else {
            return .copiedOnly(reason: .missingAccessibilityPermission)
        }

        guard postCommandV() else {
            return .copiedOnly(reason: .syntheticPasteFailed)
        }

        return .autoPasted
    }

    func snapshotPasteboard() -> PasteboardArchive? {
        guard let readingPasteboard = pasteboard as? (any ClipboardReadingPasteboard) else {
            return nil
        }

        return PasteboardArchive.capture(from: readingPasteboard)
    }

    func restorePasteboard(from archive: PasteboardArchive) -> Bool {
        guard writeArchive(archive) else {
            return false
        }

        onDidWritePasteboard?(pasteboard.changeCount)
        return true
    }

    func writePlainTextToPasteboard(item: ClipItem) -> Bool {
        guard let text = plainTextRepresentation(for: item) else {
            return false
        }

        pasteboard.clearContents()
        let success = pasteboard.setString(text, forType: .string)
        if success {
            onDidWritePasteboard?(pasteboard.changeCount)
        }
        return success
    }

    func writeToPasteboard(item: ClipItem) -> Bool {
        if let archive = loadPasteboardArchive(for: item),
           writeArchive(archive) {
            onDidWritePasteboard?(pasteboard.changeCount)
            return true
        }

        pasteboard.clearContents()

        let success: Bool

        switch item.type {
        case .text:
            guard let text = item.textContent else { return false }
            success = pasteboard.setString(text, forType: .string)

        case .image:
            guard
                let relativePath = item.imagePath,
                let imageURL = try? AppPaths.resolveRelativePath(relativePath),
                let imageData = try? Data(contentsOf: imageURL)
            else {
                return false
            }

            if let format = ClipboardImageFormat.detect(from: imageData) {
                pasteboard.declareTypes([format.pasteboardType], owner: nil)
                success = pasteboard.setData(imageData, forType: format.pasteboardType)
            } else if let image = NSImage(data: imageData), pasteboard.writeObjects([image]) {
                success = true
            } else if let image = NSImage(data: imageData), let tiff = image.tiffRepresentation {
                success = pasteboard.setData(tiff, forType: .tiff)
            } else {
                success = false
            }

        case .pdf:
            guard
                let relativePath = item.binaryPath,
                let pdfURL = try? AppPaths.resolveRelativePath(relativePath),
                let pdfData = try? Data(contentsOf: pdfURL)
            else {
                return false
            }

            let types = PasteboardArchive.pdfTypes
            pasteboard.declareTypes(types, owner: nil)
            success = types.contains { pasteboard.setData(pdfData, forType: $0) }

        case .file:
            let urlObjects: [any NSPasteboardWriting] = item.fileURLs.map { $0 as NSURL }
            guard !urlObjects.isEmpty else {
                return false
            }
            success = pasteboard.writeObjects(urlObjects)
        }

        if success {
            onDidWritePasteboard?(pasteboard.changeCount)
        }

        return success
    }

    private func plainTextRepresentation(for item: ClipItem) -> String? {
        switch item.type {
        case .text:
            return item.textContent
        case .file:
            let paths = item.fileURLs.map(\.path)
            return paths.isEmpty ? item.textPreview : paths.joined(separator: "\n")
        case .image, .pdf:
            return item.textPreview.isEmpty ? nil : item.textPreview
        }
    }

    private func loadPasteboardArchive(for item: ClipItem) -> PasteboardArchive? {
        guard
            let relativePath = item.pasteboardPath,
            let archiveURL = try? AppPaths.resolveRelativePath(relativePath),
            let archiveData = try? Data(contentsOf: archiveURL)
        else {
            return nil
        }

        return try? PasteboardArchive.decode(from: archiveData)
    }

    private func writeArchive(_ archive: PasteboardArchive) -> Bool {
        let items = archive.makePasteboardItems()
        guard !items.isEmpty else {
            return false
        }

        pasteboard.clearContents()
        let objects: [any NSPasteboardWriting] = items.map { $0 }
        return pasteboard.writeObjects(objects)
    }

    private func postCommandV() -> Bool {
        guard let source = CGEventSource(stateID: .hidSystemState),
              let keyDown = CGEvent(
                keyboardEventSource: source,
                virtualKey: CGKeyCode(kVK_ANSI_V),
                keyDown: true
              ),
              let keyUp = CGEvent(
                keyboardEventSource: source,
                virtualKey: CGKeyCode(kVK_ANSI_V),
                keyDown: false
              ) else {
            return false
        }

        keyDown.flags = .maskCommand
        keyUp.flags = .maskCommand

        keyDown.post(tap: .cghidEventTap)
        keyUp.post(tap: .cghidEventTap)
        return true
    }
}
