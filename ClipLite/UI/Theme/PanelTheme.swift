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

    private static let glassLight = PanelTheme(
        panelSurface: .glass(material: .popover, tint: Color.white.opacity(0.35)),
        bubbleSurface: .glass(material: .popover, tint: Color.white.opacity(0.4)),
        panelBorder: Color.black.opacity(0.14),
        panelShadow: Color.black.opacity(0.12),
        bubbleBorder: Color.primary.opacity(0.1),
        bubbleShadow: Color.black.opacity(0.14),
        rowSelectedFill: Color.accentColor,
        rowSelectedText: .white,
        rowHoverFill: Color.primary.opacity(0.05),
        divider: Color.primary.opacity(0.06),
        accent: Color.accentColor,
        searchHighlight: Color.yellow.opacity(0.4),
        pinAccent: Color.orange.opacity(0.8)
    )

    private static let glassDark = PanelTheme(
        panelSurface: .glass(material: .hudWindow, tint: Color.black.opacity(0.18)),
        bubbleSurface: .glass(material: .popover, tint: Color.black.opacity(0.14)),
        panelBorder: Color.white.opacity(0.1),
        panelShadow: Color.black.opacity(0.22),
        bubbleBorder: Color.primary.opacity(0.1),
        bubbleShadow: Color.black.opacity(0.3),
        rowSelectedFill: Color.accentColor,
        rowSelectedText: .white,
        rowHoverFill: Color.primary.opacity(0.05),
        divider: Color.primary.opacity(0.06),
        accent: Color.accentColor,
        searchHighlight: Color.yellow.opacity(0.4),
        pinAccent: Color.orange.opacity(0.8)
    )

    private static let solidLight = PanelTheme(
        panelSurface: .solid(Color.white),
        bubbleSurface: .solid(Color.white),
        panelBorder: Color.black.opacity(0.12),
        panelShadow: Color.black.opacity(0.12),
        bubbleBorder: Color.primary.opacity(0.1),
        bubbleShadow: Color.black.opacity(0.14),
        rowSelectedFill: Color.accentColor,
        rowSelectedText: .white,
        rowHoverFill: Color.primary.opacity(0.05),
        divider: Color.primary.opacity(0.06),
        accent: Color.accentColor,
        searchHighlight: Color.yellow.opacity(0.4),
        pinAccent: Color.orange.opacity(0.8)
    )

    private static let solidDark = PanelTheme(
        panelSurface: .solid(Color(red: 0.11, green: 0.11, blue: 0.12)),
        bubbleSurface: .solid(Color(red: 0.11, green: 0.11, blue: 0.12)),
        panelBorder: Color.white.opacity(0.12),
        panelShadow: Color.black.opacity(0.22),
        bubbleBorder: Color.primary.opacity(0.1),
        bubbleShadow: Color.black.opacity(0.3),
        rowSelectedFill: Color.accentColor,
        rowSelectedText: .white,
        rowHoverFill: Color.white.opacity(0.07),
        divider: Color.white.opacity(0.08),
        accent: Color.accentColor,
        searchHighlight: Color.yellow.opacity(0.4),
        pinAccent: Color.orange.opacity(0.8)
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
        pinAccent: Color(red: 0.65, green: 0.45, blue: 0.15)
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
        pinAccent: Color(red: 0.80, green: 0.65, blue: 0.42)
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
