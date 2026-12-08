import AppKit
import SwiftUI

/// The single look shared by every floating surface Mag draws: the clipboard list,
/// its preview bubble, and the paste toast. Everything is derived from system
/// materials and semantic colours so it follows light/dark and the user's accent
/// without any palette of our own.
enum PanelTheme {
    /// Liquid Glass shapes on macOS 26 are rounder than the older popover chrome;
    /// matching each era keeps the panel looking like the system drew it.
    static var cornerRadius: CGFloat {
        if #available(macOS 26, *) {
            return 18
        }
        return 12
    }

    /// Neutral fills, not a brand tint: selection should read like a Spotlight or
    /// menu highlight on glass, with enough contrast over busy backgrounds.
    static func selectionFill(for colorScheme: ColorScheme) -> Color {
        Color.primary.opacity(colorScheme == .dark ? 0.16 : 0.09)
    }

    /// Subtle inner edge on the selected row so keyboard focus stays readable
    /// even when bright background text refracts through the glass behind it.
    static func selectionStroke(for colorScheme: ColorScheme) -> Color {
        colorScheme == .dark
            ? Color.white.opacity(0.11)
            : Color.black.opacity(0.06)
    }

    /// Low-key structural divider shown at rest; deepens to the system separator
    /// when list content scrolls underneath it.
    static func restingHairline(for colorScheme: ColorScheme) -> Color {
        colorScheme == .dark
            ? Color.white.opacity(0.08)
            : Color.black.opacity(0.07)
    }

    /// Soft neutral chrome for the filter bar track and active pill on glass.
    static func filterTrackFill(for colorScheme: ColorScheme) -> Color {
        colorScheme == .dark
            ? Color.white.opacity(0.06)
            : Color.black.opacity(0.05)
    }

    static func filterSelectionFill(for colorScheme: ColorScheme) -> Color {
        colorScheme == .dark
            ? Color.white.opacity(0.16)
            : Color.white.opacity(0.82)
    }

    static func filterSelectionStroke(for colorScheme: ColorScheme) -> Color {
        colorScheme == .dark
            ? Color.white.opacity(0.14)
            : Color.black.opacity(0.08)
    }

    static func filterHoverFill(for colorScheme: ColorScheme) -> Color {
        Color.primary.opacity(colorScheme == .dark ? 0.06 : 0.04)
    }

    /// Gentle scrim over Liquid Glass so high-contrast text behind the window
    /// does not wash out secondary labels and shortcut hints.
    static func glassReadabilityScrim(for colorScheme: ColorScheme) -> Color {
        colorScheme == .dark
            ? Color.black.opacity(0.16)
            : Color.white.opacity(0.08)
    }

    /// Mirrors the yellow of system Find highlights, kept faint so the matched
    /// text stays readable on glass in both appearances.
    static func searchHighlight(for colorScheme: ColorScheme) -> Color {
        Color.yellow.opacity(colorScheme == .dark ? 0.32 : 0.40)
    }
}

extension View {
    /// Puts the view on Mag's floating surface: system Liquid Glass on macOS 26 and
    /// later, a plain behind-window material before that. The content is clipped to
    /// the same shape so scrolled rows never draw past the rounded corners.
    func panelSurface(cornerRadius: CGFloat = PanelTheme.cornerRadius) -> some View {
        modifier(PanelSurfaceModifier(cornerRadius: cornerRadius))
    }
}

private struct PanelSurfaceModifier: ViewModifier {
    let cornerRadius: CGFloat
    @Environment(\.colorScheme) private var colorScheme

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        if #available(macOS 26, *) {
            // Glass draws its own specular rim, so no stroke is added on top.
            // A faint scrim softens bright text refracted from windows behind.
            content
                .background(PanelTheme.glassReadabilityScrim(for: colorScheme))
                .clipShape(shape)
                .background(GlassSurfaceView(cornerRadius: cornerRadius))
        } else {
            content
                .background(VisualEffectView(material: .popover, blendingMode: .behindWindow))
                .clipShape(shape)
                // Without glass there is no rim; a hairline keeps the panel distinct
                // from a window of the same material behind it.
                .overlay(shape.strokeBorder(Color(nsColor: .separatorColor), lineWidth: 0.5))
        }
    }
}

/// System Liquid Glass via `NSGlassEffectView`. Hosted as a background, it samples
/// what is behind this borderless, transparent, non-activating panel (checked
/// against live screenshots in both appearances) and draws its own rim, so the
/// panel needs no stroke or tint of its own.
@available(macOS 26, *)
private struct GlassSurfaceView: NSViewRepresentable {
    let cornerRadius: CGFloat

    func makeNSView(context: Context) -> NSGlassEffectView {
        let view = NSGlassEffectView()
        view.style = .regular
        view.cornerRadius = cornerRadius
        return view
    }

    func updateNSView(_ nsView: NSGlassEffectView, context: Context) {
        nsView.cornerRadius = cornerRadius
    }
}

struct VisualEffectView: NSViewRepresentable {
    let material: NSVisualEffectView.Material
    let blendingMode: NSVisualEffectView.BlendingMode

    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = material
        view.blendingMode = blendingMode
        view.state = .active
        return view
    }

    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {
        nsView.material = material
        nsView.blendingMode = blendingMode
        nsView.state = .active
    }
}
