import Foundation

struct AppSettings: Codable, Equatable {
    var launchAtLogin: Bool
    var hotkeyPreset: HotkeyPreset
    var themeMode: ThemeMode
    var showSourceAppIcons: Bool
    var maxItemCount: Int
    var maxRetentionDays: Int
    var ignoreConsecutiveDuplicates: Bool
    var ignoreWhitespaceText: Bool
    var restoreClipboardAfterPaste: Bool
    var excludedBundleIdentifiers: [String]
    var customHotkey: HotkeySpec?

    var resolvedHotkey: HotkeySpec {
        customHotkey ?? hotkeyPreset.spec
    }

    static let `default` = AppSettings(
        launchAtLogin: false,
        hotkeyPreset: .commandSemicolon,
        themeMode: .followSystem,
        showSourceAppIcons: false,
        maxItemCount: 300,
        maxRetentionDays: 30,
        ignoreConsecutiveDuplicates: true,
        ignoreWhitespaceText: true,
        restoreClipboardAfterPaste: true,
        excludedBundleIdentifiers: [],
        customHotkey: nil
    )

    // Settings written by older builds may still carry a "panelStyle" key from
    // when the panel had paper and solid variants. It is deliberately not listed
    // here, so the decoder ignores it whatever its value.
    enum CodingKeys: String, CodingKey {
        case launchAtLogin
        case hotkeyPreset
        case themeMode
        case showSourceAppIcons
        case maxItemCount
        case maxRetentionDays
        case ignoreConsecutiveDuplicates
        case ignoreWhitespaceText
        case restoreClipboardAfterPaste
        case excludedBundleIdentifiers
        case customHotkey
    }

    init(
        launchAtLogin: Bool,
        hotkeyPreset: HotkeyPreset,
        themeMode: ThemeMode,
        showSourceAppIcons: Bool = false,
        maxItemCount: Int,
        maxRetentionDays: Int,
        ignoreConsecutiveDuplicates: Bool,
        ignoreWhitespaceText: Bool,
        restoreClipboardAfterPaste: Bool,
        excludedBundleIdentifiers: [String],
        customHotkey: HotkeySpec? = nil
    ) {
        self.launchAtLogin = launchAtLogin
        self.hotkeyPreset = hotkeyPreset
        self.themeMode = themeMode
        self.showSourceAppIcons = showSourceAppIcons
        self.maxItemCount = maxItemCount
        self.maxRetentionDays = maxRetentionDays
        self.ignoreConsecutiveDuplicates = ignoreConsecutiveDuplicates
        self.ignoreWhitespaceText = ignoreWhitespaceText
        self.restoreClipboardAfterPaste = restoreClipboardAfterPaste
        self.excludedBundleIdentifiers = excludedBundleIdentifiers
        self.customHotkey = customHotkey
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        launchAtLogin = try container.decode(Bool.self, forKey: .launchAtLogin)
        hotkeyPreset = try container.decodeIfPresent(HotkeyPreset.self, forKey: .hotkeyPreset) ?? .commandSemicolon
        themeMode = try container.decode(ThemeMode.self, forKey: .themeMode)
        showSourceAppIcons = try container.decodeIfPresent(Bool.self, forKey: .showSourceAppIcons) ?? false
        maxItemCount = try container.decode(Int.self, forKey: .maxItemCount)
        maxRetentionDays = try container.decode(Int.self, forKey: .maxRetentionDays)
        ignoreConsecutiveDuplicates = try container.decode(Bool.self, forKey: .ignoreConsecutiveDuplicates)
        ignoreWhitespaceText = try container.decode(Bool.self, forKey: .ignoreWhitespaceText)
        restoreClipboardAfterPaste = try container.decodeIfPresent(Bool.self, forKey: .restoreClipboardAfterPaste) ?? true
        excludedBundleIdentifiers = try container.decodeIfPresent([String].self, forKey: .excludedBundleIdentifiers) ?? []
        customHotkey = try container.decodeIfPresent(HotkeySpec.self, forKey: .customHotkey)
    }

    func isSourceExcluded(bundleIdentifier: String?) -> Bool {
        guard let bundleIdentifier, !bundleIdentifier.isEmpty else {
            return false
        }
        return excludedBundleIdentifiers.contains {
            $0.caseInsensitiveCompare(bundleIdentifier) == .orderedSame
        }
    }
}
