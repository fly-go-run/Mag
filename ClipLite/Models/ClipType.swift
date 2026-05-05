import Foundation

enum ClipType: Int, Codable {
    case text = 0
    case image = 1
    case pdf = 2
    case file = 3

    var supportsVisualPreview: Bool {
        switch self {
        case .image, .pdf:
            return true
        case .text, .file:
            return false
        }
    }
}
