import Foundation

// Derived, render-ready state for the text detail bubble. Computing this walks the
// full clip text (trim, code detection, link/swatch parsing), so it is built once
// per item and memoized by `TextDetailContentCache` instead of on every body pass.
struct TextDetailContent {
    struct SwatchRGB: Equatable {
        let red: Double
        let green: Double
        let blue: Double
    }

    // NSTextView copes fine with this much text; beyond it the preview is capped so
    // multi-megabyte clips never stall attributed-string construction or layout.
    static let maxRenderedCharacters = 100_000

    let title: String
    let isTruncated: Bool
    let charCount: Int?
    let isLong: Bool
    let usesMonospacedFont: Bool
    let linkURL: URL?
    let swatch: SwatchRGB?

    static func make(for item: ClipItem) -> TextDetailContent {
        var title = fullTitle(for: item)
        var isTruncated = false
        if title.count > maxRenderedCharacters {
            title = String(title.prefix(maxRenderedCharacters)) + "\n…"
            isTruncated = true
        }

        return TextDetailContent(
            title: title,
            isTruncated: isTruncated,
            charCount: item.type == .text ? item.textContent?.count : nil,
            isLong: isLongContent(title),
            usesMonospacedFont: looksLikeCode(title),
            linkURL: parsedLink(from: title),
            swatch: parsedSwatch(from: title)
        )
    }

    private static func fullTitle(for item: ClipItem) -> String {
        if item.type == .file {
            let filePaths = item.fileURLs.map(\.path)
            if !filePaths.isEmpty {
                return filePaths.joined(separator: "\n")
            }
        }

        if let textContent = item.textContent?.trimmingCharacters(in: .whitespacesAndNewlines),
           !textContent.isEmpty {
            return textContent
        }
        return item.textPreview
    }

    private static func isLongContent(_ content: String) -> Bool {
        if content.prefix(281).count > 280 {
            return true
        }

        var newlineCount = 0
        for character in content where character == "\n" {
            newlineCount += 1
            if newlineCount > 9 {
                return true
            }
        }
        return false
    }

    static func looksLikeCode(_ content: String) -> Bool {
        guard content.contains("\n") else {
            return false
        }

        let markers = ["{", "};", "()", "=>", "</", "#!/", "func ", "def ", "import ", "class ", "let ", "var ", "const ", "$ ", "if ", "return "]
        return markers.contains { content.contains($0) }
    }

    static func parsedLink(from content: String) -> URL? {
        guard content.prefix(2_049).count <= 2_048 else {
            return nil
        }
        let trimmed = content.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.contains(where: \.isWhitespace),
              trimmed.lowercased().hasPrefix("http://") || trimmed.lowercased().hasPrefix("https://"),
              let url = URL(string: trimmed) else {
            return nil
        }
        return url
    }

    static func looksLikeEmail(_ content: String) -> Bool {
        guard content.prefix(255).count < 255 else {
            return false
        }
        let trimmed = content.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.contains(where: \.isWhitespace),
              let at = trimmed.firstIndex(of: "@"),
              at != trimmed.startIndex else {
            return false
        }
        let domain = trimmed[trimmed.index(after: at)...]
        return domain.contains(".") && !domain.hasSuffix(".") && !domain.contains("@")
    }

    static func parsedSwatch(from content: String) -> SwatchRGB? {
        guard content.prefix(33).count <= 32 else {
            return nil
        }
        let trimmed = content.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasPrefix("#") else {
            return nil
        }

        let candidate = trimmed.dropFirst().prefix(9)
        guard candidate.count <= 8 else {
            return nil
        }
        let hex = String(candidate)
        guard hex.count == 6 || hex.count == 3 || hex.count == 8,
              hex.allSatisfy(\.isHexDigit) else {
            return nil
        }

        var normalized = hex
        if normalized.count == 3 {
            normalized = normalized.map { "\($0)\($0)" }.joined()
        }
        if normalized.count == 8 {
            normalized = String(normalized.prefix(6))
        }

        var value: UInt64 = 0
        guard Scanner(string: normalized).scanHexInt64(&value) else {
            return nil
        }

        return SwatchRGB(
            red: Double((value >> 16) & 0xFF) / 255,
            green: Double((value >> 8) & 0xFF) / 255,
            blue: Double(value & 0xFF) / 255
        )
    }
}

// Content for a given item id never changes, so a small LRU keyed by id is enough
// to keep repeated body evaluations from re-walking large clip text.
@MainActor
final class TextDetailContentCache {
    private static let capacity = 8

    private var cache: [UUID: TextDetailContent] = [:]
    private var order: [UUID] = []

    func content(for item: ClipItem) -> TextDetailContent {
        if let cached = cache[item.id] {
            return cached
        }

        let content = TextDetailContent.make(for: item)
        cache[item.id] = content
        order.append(item.id)
        while order.count > Self.capacity {
            cache.removeValue(forKey: order.removeFirst())
        }
        return content
    }
}
