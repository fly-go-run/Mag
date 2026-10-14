import XCTest
@testable import Magpie

final class AppSettingsCodableTests: XCTestCase {
    func test_decode_LegacyJSONWithoutPanelStyle_DefaultsToGlass() throws {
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

        XCTAssertEqual(settings.panelStyle, .glass)
        XCTAssertFalse(settings.showSourceAppIcons)
    }

    func test_encodeDecode_RoundTripsPanelStyle() throws {
        var settings = AppSettings.default
        settings.panelStyle = .paper
        settings.showSourceAppIcons = true

        let encoded = try JSONEncoder().encode(settings)
        let decoded = try JSONDecoder().decode(AppSettings.self, from: encoded)

        XCTAssertEqual(decoded.panelStyle, .paper)
        XCTAssertEqual(decoded, settings)
    }
}
