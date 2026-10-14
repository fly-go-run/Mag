import AppKit
import CoreImage
import SwiftUI

enum PanelStyle: String, CaseIterable, Codable, Identifiable {
    case glass
    case paper
    case solid

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .glass:
            return "Frosted Glass"
        case .paper:
            return "Paper"
        case .solid:
            return "Solid"
        }
    }
}

struct PanelTheme {
    enum Surface {
        case glass(material: NSVisualEffectView.Material, tint: Color)
        case solid(Color)
        case paper(base: Color, grainOpacity: Double)
    }

    let panelSurface: Surface
    let bubbleSurface: Surface
    let panelBorder: Color
    let panelShadow: Color
    let bubbleBorder: Color
    let bubbleShadow: Color
    let rowSelectedFill: Color
    let rowSelectedText: Color
    let rowHoverFill: Color
    let divider: Color
    let accent: Color
    let searchHighlight: Color
    let pinAccent: Color

    static func resolve(style: PanelStyle, colorScheme: ColorScheme) -> PanelTheme {
        let isDark = colorScheme == .dark
        switch style {
        case .glass:
            return isDark ? glassDark : glassLight
        case .solid:
            return isDark ? solidDark : solidLight
        case .paper:
            return isDark ? paperDark : paperLight
        }
    }

    // Magpie brand palette: peacock green for focus, wing-sheen green on dark
    // surfaces, and amber reserved for pinned clips and search hits.
    static let peacock = Color(red: 0.059, green: 0.431, blue: 0.337)      // #0F6E56
    static let wingSheen = Color(red: 0.365, green: 0.792, blue: 0.647)    // #5DCAA5
    static let amberInk = Color(red: 0.729, green: 0.459, blue: 0.090)     // #BA7517
    static let amber = Color(red: 0.980, green: 0.780, blue: 0.459)        // #FAC775

    // Selection is a quiet tint with unchanged text, so the list reads as a
    // floating palette rather than a Finder table.
    private static let lightBrand = (
        accent: peacock,
        selectedFill: peacock.opacity(0.16),
        highlight: amber.opacity(0.55),
        pin: amberInk
    )
    private static let darkBrand = (
        accent: wingSheen,
        selectedFill: wingSheen.opacity(0.17),
        highlight: amber.opacity(0.32),
        pin: amber
    )

    private static let glassLight = PanelTheme(
        panelSurface: .glass(material: .popover, tint: Color.white.opacity(0.35)),
        bubbleSurface: .glass(material: .popover, tint: Color.white.opacity(0.4)),
        panelBorder: Color.black.opacity(0.12),
        panelShadow: Color.black.opacity(0.12),
        bubbleBorder: Color.primary.opacity(0.1),
        bubbleShadow: Color.black.opacity(0.14),
        rowSelectedFill: lightBrand.selectedFill,
        rowSelectedText: .primary,
        rowHoverFill: Color.primary.opacity(0.045),
        divider: Color.primary.opacity(0.07),
        accent: lightBrand.accent,
        searchHighlight: lightBrand.highlight,
        pinAccent: lightBrand.pin
    )

    // A green-black tint keeps dark glass rich instead of turning flat grey
    // over bright windows.
    private static let glassDark = PanelTheme(
        panelSurface: .glass(material: .popover, tint: Color(red: 0.05, green: 0.08, blue: 0.07).opacity(0.55)),
        bubbleSurface: .glass(material: .popover, tint: Color(red: 0.05, green: 0.08, blue: 0.07).opacity(0.5)),
        panelBorder: Color.white.opacity(0.12),
        panelShadow: Color.black.opacity(0.3),
        bubbleBorder: Color.white.opacity(0.1),
        bubbleShadow: Color.black.opacity(0.32),
        rowSelectedFill: darkBrand.selectedFill,
        rowSelectedText: .primary,
        rowHoverFill: Color.white.opacity(0.06),
        divider: Color.white.opacity(0.08),
        accent: darkBrand.accent,
        searchHighlight: darkBrand.highlight,
        pinAccent: darkBrand.pin
    )

    private static let solidLight = PanelTheme(
        panelSurface: .solid(Color.white),
        bubbleSurface: .solid(Color.white),
        panelBorder: Color.black.opacity(0.1),
        panelShadow: Color.black.opacity(0.12),
        bubbleBorder: Color.primary.opacity(0.1),
        bubbleShadow: Color.black.opacity(0.14),
        rowSelectedFill: lightBrand.selectedFill,
        rowSelectedText: .primary,
        rowHoverFill: Color.primary.opacity(0.04),
        divider: Color.primary.opacity(0.07),
        accent: lightBrand.accent,
        searchHighlight: lightBrand.highlight,
        pinAccent: lightBrand.pin
    )

    private static let solidDark = PanelTheme(
        panelSurface: .solid(Color(red: 0.10, green: 0.11, blue: 0.105)),
        bubbleSurface: .solid(Color(red: 0.10, green: 0.11, blue: 0.105)),
        panelBorder: Color.white.opacity(0.12),
        panelShadow: Color.black.opacity(0.3),
        bubbleBorder: Color.white.opacity(0.1),
        bubbleShadow: Color.black.opacity(0.3),
        rowSelectedFill: darkBrand.selectedFill,
        rowSelectedText: .primary,
        rowHoverFill: Color.white.opacity(0.06),
        divider: Color.white.opacity(0.08),
        accent: darkBrand.accent,
        searchHighlight: darkBrand.highlight,
        pinAccent: darkBrand.pin
    )

    private static let paperLight = PanelTheme(
        panelSurface: .paper(base: Color(red: 0.968, green: 0.949, blue: 0.914), grainOpacity: 0.10),
        bubbleSurface: .paper(base: Color(red: 0.968, green: 0.949, blue: 0.914), grainOpacity: 0.10),
        panelBorder: Color(red: 0.55, green: 0.50, blue: 0.42).opacity(0.35),
        panelShadow: Color.black.opacity(0.10),
        bubbleBorder: Color(red: 0.55, green: 0.50, blue: 0.42).opacity(0.35),
        bubbleShadow: Color.black.opacity(0.10),
        rowSelectedFill: Color(red: 0.33, green: 0.30, blue: 0.26),
        rowSelectedText: Color(red: 0.97, green: 0.95, blue: 0.92),
        rowHoverFill: Color(red: 0.42, green: 0.37, blue: 0.29).opacity(0.08),
        divider: Color(red: 0.55, green: 0.50, blue: 0.42).opacity(0.18),
        accent: Color(red: 0.48, green: 0.35, blue: 0.19),
        searchHighlight: Color(red: 0.85, green: 0.65, blue: 0.13).opacity(0.3),
        pinAccent: amberInk
    )

    private static let paperDark = PanelTheme(
        panelSurface: .paper(base: Color(red: 0.176, green: 0.165, blue: 0.145), grainOpacity: 0.035),
        bubbleSurface: .paper(base: Color(red: 0.176, green: 0.165, blue: 0.145), grainOpacity: 0.035),
        panelBorder: Color(red: 0.85, green: 0.80, blue: 0.70).opacity(0.14),
        panelShadow: Color.black.opacity(0.3),
        bubbleBorder: Color(red: 0.85, green: 0.80, blue: 0.70).opacity(0.14),
        bubbleShadow: Color.black.opacity(0.3),
        rowSelectedFill: Color(red: 0.82, green: 0.77, blue: 0.68),
        rowSelectedText: Color(red: 0.15, green: 0.14, blue: 0.12),
        rowHoverFill: Color.white.opacity(0.06),
        divider: Color(red: 0.85, green: 0.80, blue: 0.70).opacity(0.10),
        accent: Color(red: 0.80, green: 0.65, blue: 0.42),
        searchHighlight: Color(red: 0.85, green: 0.65, blue: 0.13).opacity(0.35),
        pinAccent: amber
    )
}

enum PaperTexture {
    static let tile: NSImage? = makeTile()

    private static let dimension = 128

    private static func makeTile() -> NSImage? {
        guard let noise = CIFilter(name: "CIRandomGenerator")?.outputImage else {
            return nil
        }

        let rect = CGRect(x: 0, y: 0, width: dimension, height: dimension)
        let grayscale = noise
            .cropped(to: rect)
            .applyingFilter("CIColorControls", parameters: [
                kCIInputSaturationKey: 0,
                kCIInputContrastKey: 1,
            ])

        let context = CIContext(options: nil)
        guard let cgImage = context.createCGImage(grayscale, from: rect) else {
            return nil
        }

        return NSImage(cgImage: cgImage, size: NSSize(width: dimension, height: dimension))
    }
}

struct PanelSurfaceView: View {
    let surface: PanelTheme.Surface
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        switch surface {
        case let .glass(material, tint):
            ZStack {
                VisualEffectView(material: material, blendingMode: .behindWindow)
                tint
            }
        case let .solid(color):
            color
        case let .paper(base, grainOpacity):
            ZStack {
                base
                if let tile = PaperTexture.tile {
                    // Light paper darkens like ink soaking in (multiply); dark
                    // paper needs plain compositing — multiply-family blends
                    // are nearly invisible over a dark base.
                    if colorScheme == .dark {
                        Image(nsImage: tile)
                            .resizable(resizingMode: .tile)
                            .opacity(grainOpacity)
                            .allowsHitTesting(false)
                    } else {
                        Image(nsImage: tile)
                            .resizable(resizingMode: .tile)
                            .opacity(grainOpacity)
                            .blendMode(.multiply)
                            .allowsHitTesting(false)
                    }
                }
            }
        }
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
