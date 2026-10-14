import Foundation
import XCTest
@testable import Magpie

final class AppPathsTests: XCTestCase {
    private var tempDirectory: URL?

    override func setUpWithError() throws {
        let tempDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent("MagpieAppPathsTests-\(UUID().uuidString)", isDirectory: true)
        self.tempDirectory = tempDirectory
        AppPaths.rootDirectoryOverride = tempDirectory
    }

    override func tearDownWithError() throws {
        AppPaths.rootDirectoryOverride = nil
        if let tempDirectory {
            try? FileManager.default.removeItem(at: tempDirectory)
        }
    }

    func test_resolveRelativePath_PathTraversal_ThrowsOutsideRoot() throws {
        XCTAssertThrowsError(try AppPaths.resolveRelativePath("../../etc/passwd")) { error in
            guard case AppPathError.outsideRoot = error else {
                XCTFail("Unexpected error: \(error)")
                return
            }
        }
    }

    func test_resolveRelativePath_ValidPath_StaysInsideRoot() throws {
        let resolved = try AppPaths.resolveRelativePath("Images/originals/sample.png")
        let root = try AppPaths.rootDirectory()
            .standardizedFileURL
            .resolvingSymlinksInPath()

        XCTAssertTrue(resolved.path.hasPrefix(root.path + "/"))
    }

    func test_makeRelativePath_PathOutsideRoot_ThrowsOutsideRoot() throws {
        let outside = URL(fileURLWithPath: "/tmp/clip-lite-outside-check")
        XCTAssertThrowsError(try AppPaths.makeRelativePath(from: outside)) { error in
            guard case AppPathError.outsideRoot = error else {
                XCTFail("Unexpected error: \(error)")
                return
            }
        }
    }
}
