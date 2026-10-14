import XCTest
@testable import Magpie

final class TextDetailContentTests: XCTestCase {
    func test_make_ShortPlainText_IsNotLongAndKeepsTrimmedTitle() {
        let content = TextDetailContent.make(for: makeTextItem(text: "  hello world  "))

        XCTAssertEqual(content.title, "hello world")
        XCTAssertFalse(content.isLong)
        XCTAssertFalse(content.isTruncated)
        XCTAssertFalse(content.usesMonospacedFont)
        XCTAssertNil(content.linkURL)
        XCTAssertNil(content.swatch)
        XCTAssertEqual(content.charCount, 15)
    }

    func test_make_TextOver280Characters_IsLong() {
        let content = TextDetailContent.make(for: makeTextItem(text: String(repeating: "a", count: 281)))

        XCTAssertTrue(content.isLong)
    }

    func test_make_TextWithMoreThanNineNewlines_IsLong() {
        let content = TextDetailContent.make(for: makeTextItem(text: "a\nb\nc\nd\ne\nf\ng\nh\ni\nj\nk"))

        XCTAssertTrue(content.isLong)
    }

    func test_make_MultilineCodeLikeText_UsesMonospacedFont() {
        let content = TextDetailContent.make(for: makeTextItem(text: "func run() {\n    print(1)\n}"))

        XCTAssertTrue(content.usesMonospacedFont)
    }

    func test_make_SingleLineCodeLikeText_DoesNotUseMonospacedFont() {
        let content = TextDetailContent.make(for: makeTextItem(text: "func run() { print(1) }"))

        XCTAssertFalse(content.usesMonospacedFont)
    }

    func test_make_HTTPSLink_ParsesLinkURL() {
        let content = TextDetailContent.make(for: makeTextItem(text: "https://example.com/path"))

        XCTAssertEqual(content.linkURL, URL(string: "https://example.com/path"))
    }

    func test_make_TextContainingWhitespaceAroundLink_DoesNotParseLinkURL() {
        let content = TextDetailContent.make(for: makeTextItem(text: "see https://example.com"))

        XCTAssertNil(content.linkURL)
    }

    func test_make_SixDigitHexColor_ParsesSwatch() {
        let content = TextDetailContent.make(for: makeTextItem(text: "#FF8000"))

        XCTAssertEqual(
            content.swatch,
            TextDetailContent.SwatchRGB(red: 1, green: 128.0 / 255.0, blue: 0)
        )
    }

    func test_make_ThreeDigitHexColor_ExpandsSwatch() {
        let content = TextDetailContent.make(for: makeTextItem(text: "#fff"))

        XCTAssertEqual(content.swatch, TextDetailContent.SwatchRGB(red: 1, green: 1, blue: 1))
    }

    func test_make_InvalidHexColor_HasNoSwatch() {
        let content = TextDetailContent.make(for: makeTextItem(text: "#zzzzzz"))

        XCTAssertNil(content.swatch)
    }

    func test_make_TextBeyondRenderCap_IsTruncatedWithEllipsis() {
        let text = String(repeating: "x", count: TextDetailContent.maxRenderedCharacters + 500)
        let content = TextDetailContent.make(for: makeTextItem(text: text))

        XCTAssertTrue(content.isTruncated)
        XCTAssertTrue(content.title.hasSuffix("\n…"))
        XCTAssertEqual(content.title.count, TextDetailContent.maxRenderedCharacters + 2)
        XCTAssertEqual(content.charCount, text.count)
    }

    func test_make_TextAtRenderCap_IsNotTruncated() {
        let text = String(repeating: "x", count: TextDetailContent.maxRenderedCharacters)
        let content = TextDetailContent.make(for: makeTextItem(text: text))

        XCTAssertFalse(content.isTruncated)
        XCTAssertEqual(content.title, text)
    }

    func test_make_FileItem_JoinsFilePathsAsTitle() throws {
        let urls = [URL(fileURLWithPath: "/tmp/a.txt"), URL(fileURLWithPath: "/tmp/b.txt")]
        let encoded = try XCTUnwrap(ClipItem.encodeFileURLs(urls))
        let item = ClipItem(
            type: .file,
            hashValue: Hashing.sha256("file-test"),
            textContent: encoded,
            textPreview: "a.txt"
        )

        let content = TextDetailContent.make(for: item)

        XCTAssertEqual(content.title, "/tmp/a.txt\n/tmp/b.txt")
        XCTAssertNil(content.charCount)
    }

    func test_make_EmptyTextContent_FallsBackToPreview() {
        let item = ClipItem(
            type: .text,
            hashValue: Hashing.sha256("empty"),
            textContent: "   ",
            textPreview: "preview text"
        )

        let content = TextDetailContent.make(for: item)

        XCTAssertEqual(content.title, "preview text")
    }

    @MainActor
    func test_cache_ReturnsSameContentWithoutRecomputingIdentity() {
        let cache = TextDetailContentCache()
        let item = makeTextItem(text: "cached content")

        let first = cache.content(for: item)
        let second = cache.content(for: item)

        XCTAssertEqual(first.title, second.title)
        XCTAssertEqual(first.title, "cached content")
    }

    private func makeTextItem(text: String) -> ClipItem {
        ClipItem(
            type: .text,
            hashValue: Hashing.sha256("text-\(text.prefix(64))-\(text.count)"),
            textContent: text,
            textPreview: String(text.prefix(80))
        )
    }

    func test_looksLikeEmail_RecognisesAddressesOnly() {
        XCTAssertTrue(TextDetailContent.looksLikeEmail("jluliu@example.com"))
        XCTAssertTrue(TextDetailContent.looksLikeEmail("  a.b+tag@mail.co.uk\n"))
        XCTAssertFalse(TextDetailContent.looksLikeEmail("ssh deploy@10.0.3.21 -p 2222"))
        XCTAssertFalse(TextDetailContent.looksLikeEmail("@handle.com"))
        XCTAssertFalse(TextDetailContent.looksLikeEmail("user@localhost"))
    }
}
