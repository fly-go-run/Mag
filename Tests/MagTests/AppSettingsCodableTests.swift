import XCTest
@testable import Mag

final class AppSettingsCodableTests: XCTestCase {
    func test_decode_LegacyJSONWithoutOptionalKeys_UsesDefaults() throws {
        let legacyJSON = """
        {
            "launchAtLogin": false,
            "hotkeyPreset": "commandSemicolon",
            "themeMode": "followSystem",
            "maxItemCount": 300,
            "maxRetentionDays": 30,
            "ignoreConsecutiveDuplicates": true,
            "ignoreWhitespaceText": true,
            "restoreClipboardAfterPaste": true,
            "excludedBundleIdentifiers": []
        }
        """

        let data = Data(legacyJSON.utf8)
        let settings = try JSONDecoder().decode(AppSettings.self, from: data)

        XCTAssertFalse(settings.showSourceAppIcons)
        XCTAssertNil(settings.customHotkey)
    }

    // The panel used to offer paper and solid styles. Settings saved by those
    // builds must still load in full; the retired key is simply ignored.
    func test_decode_RetiredPanelStyleValues_KeepsEveryOtherSetting() throws {
        for style in ["glass", "paper", "solid", "somethingNew"] {
            let storedJSON = """
            {
                "launchAtLogin": true,
                "hotkeyPreset": "commandSemicolon",
                "themeMode": "dark",
                "panelStyle": "\(style)",
                "showSourceAppIcons": true,
                "maxItemCount": 750,
                "maxRetentionDays": 90,
                "ignoreConsecutiveDuplicates": false,
                "ignoreWhitespaceText": false,
                "restoreClipboardAfterPaste": false,
                "excludedBundleIdentifiers": ["com.example.Secrets"]
            }
            """

            let settings = try JSONDecoder().decode(AppSettings.self, from: Data(storedJSON.utf8))

            XCTAssertTrue(settings.launchAtLogin, style)
            XCTAssertEqual(settings.hotkeyPreset, .commandSemicolon, style)
            XCTAssertEqual(settings.themeMode, .dark, style)
            XCTAssertTrue(settings.showSourceAppIcons, style)
            XCTAssertEqual(settings.maxItemCount, 750, style)
            XCTAssertEqual(settings.maxRetentionDays, 90, style)
            XCTAssertFalse(settings.ignoreConsecutiveDuplicates, style)
            XCTAssertFalse(settings.ignoreWhitespaceText, style)
            XCTAssertFalse(settings.restoreClipboardAfterPaste, style)
            XCTAssertEqual(settings.excludedBundleIdentifiers, ["com.example.Secrets"], style)
        }
    }

    func test_encodeDecode_RoundTripsSettings() throws {
        var settings = AppSettings.default
        settings.showSourceAppIcons = true
        settings.maxItemCount = 1_200

        let encoded = try JSONEncoder().encode(settings)
        let decoded = try JSONDecoder().decode(AppSettings.self, from: encoded)

        XCTAssertEqual(decoded, settings)
        let object = try JSONSerialization.jsonObject(with: encoded) as? [String: Any]
        XCTAssertNil(object?["panelStyle"], "the retired key must not be written back")
    }
}
