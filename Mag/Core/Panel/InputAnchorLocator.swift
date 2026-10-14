import AppKit
import ApplicationServices
import Foundation

/// Resolves the currently focused input-like element frame (if available) for panel anchoring.
///
/// Anchoring is a nice-to-have — it never asks the user for Accessibility permission. When
/// permission is missing the locator silently returns nil and the panel falls back to a
/// top-centered frame. The permission prompt is reserved for actions the user explicitly
/// triggers (auto-paste).
final class InputAnchorLocator {
    private let permissionService: AccessibilityPermissionService
    private var hasLoggedMissingPermission = false

    init(permissionService: AccessibilityPermissionService) {
        self.permissionService = permissionService
    }

    func focusedElementFrameInScreen() -> NSRect? {
        guard permissionService.isTrusted(prompt: false) else {
            if !hasLoggedMissingPermission {
                hasLoggedMissingPermission = true
                Logger.debug("Accessibility permission missing; panel anchor falls back to default position.")
            }
            return nil
        }

        hasLoggedMissingPermission = false

        if let appElement = frontmostApplicationElement(),
           let frame = focusedElementOrWindowFrame(from: appElement) {
            return convertAXRectToAppKit(frame)
        }

        let systemWide = AXUIElementCreateSystemWide()
        if let focusedElement = focusedUIElement(from: systemWide),
           let frame = frame(for: focusedElement) {
            return convertAXRectToAppKit(frame)
        }

        if let focusedApp = focusedApplication(from: systemWide),
           let frame = focusedElementOrWindowFrame(from: focusedApp) {
            return convertAXRectToAppKit(frame)
        }

        return nil
    }

    private func frontmostApplicationElement() -> AXUIElement? {
        guard let app = NSWorkspace.shared.frontmostApplication else {
            return nil
        }
        return AXUIElementCreateApplication(app.processIdentifier)
    }

    private func focusedApplication(from systemWide: AXUIElement) -> AXUIElement? {
        copyAXElement(from: systemWide, attribute: kAXFocusedApplicationAttribute as CFString)
    }

    private func focusedUIElement(from axElement: AXUIElement) -> AXUIElement? {
        copyAXElement(from: axElement, attribute: kAXFocusedUIElementAttribute as CFString)
    }

    private func focusedWindow(from axElement: AXUIElement) -> AXUIElement? {
        copyAXElement(from: axElement, attribute: kAXFocusedWindowAttribute as CFString)
    }

    private func copyAXElement(from element: AXUIElement, attribute: CFString) -> AXUIElement? {
        var value: CFTypeRef?
        let result = AXUIElementCopyAttributeValue(
            element,
            attribute,
            &value
        )
        guard result == .success, let rawValue = value else {
            return nil
        }
        guard CFGetTypeID(rawValue) == AXUIElementGetTypeID() else {
            return nil
        }
        return (rawValue as! AXUIElement)
    }

    private func focusedElementOrWindowFrame(from axElement: AXUIElement) -> CGRect? {
        if let focusedElement = focusedUIElement(from: axElement),
           let focusedElementFrame = frame(for: focusedElement) {
            return focusedElementFrame
        }

        if let focusedWindow = focusedWindow(from: axElement),
           let focusedWindowFrame = frame(for: focusedWindow) {
            return focusedWindowFrame
        }

        return nil
    }

    private func frame(for element: AXUIElement) -> CGRect? {
        guard let positionValue = copyAXValue(from: element, attribute: kAXPositionAttribute as CFString),
              let sizeValue = copyAXValue(from: element, attribute: kAXSizeAttribute as CFString) else {
            return nil
        }

        var position = CGPoint.zero
        var size = CGSize.zero
        guard AXValueGetValue(positionValue, .cgPoint, &position),
              AXValueGetValue(sizeValue, .cgSize, &size),
              size.width > 0,
              size.height > 0 else {
            return nil
        }

        return CGRect(origin: position, size: size)
    }

    private func copyAXValue(from element: AXUIElement, attribute: CFString) -> AXValue? {
        var value: CFTypeRef?
        let result = AXUIElementCopyAttributeValue(element, attribute, &value)
        guard result == .success, let rawValue = value else {
            return nil
        }
        guard CFGetTypeID(rawValue) == AXValueGetTypeID() else {
            return nil
        }
        return (rawValue as! AXValue)
    }

    private func convertAXRectToAppKit(_ rect: CGRect) -> NSRect? {
        guard let primaryScreen = NSScreen.screens.first else {
            return nil
        }

        let converted = CGRect(
            x: rect.origin.x,
            y: primaryScreen.frame.maxY - rect.maxY,
            width: rect.width,
            height: rect.height
        )
        guard NSScreen.screens.contains(where: { $0.frame.intersects(converted) }) else {
            return nil
        }
        return converted
    }
}
