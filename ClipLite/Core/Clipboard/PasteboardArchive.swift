import AppKit
import Foundation
import UniformTypeIdentifiers

protocol ClipboardReadingPasteboard: AnyObject {
    var pasteboardItems: [NSPasteboardItem]? { get }
    var types: [NSPasteboard.PasteboardType]? { get }

    func data(forType dataType: NSPasteboard.PasteboardType) -> Data?
    func string(forType dataType: NSPasteboard.PasteboardType) -> String?
    func propertyList(forType dataType: NSPasteboard.PasteboardType) -> Any?
}

extension NSPasteboard: ClipboardReadingPasteboard {}

struct PasteboardArchive: Codable, Sendable {
    let items: [ArchivedPasteboardItem]

    static func capture(from pasteboard: some ClipboardReadingPasteboard) -> PasteboardArchive? {
        if let pasteboardItems = pasteboard.pasteboardItems, !pasteboardItems.isEmpty {
            let archivedItems = pasteboardItems.compactMap(ArchivedPasteboardItem.init(pasteboardItem:))
            guard !archivedItems.isEmpty else { return nil }
            return PasteboardArchive(items: archivedItems)
        }

        if let topLevelTypes = pasteboard.types,
           let archivedItem = ArchivedPasteboardItem(pasteboard: pasteboard, types: topLevelTypes) {
            return PasteboardArchive(items: [archivedItem])
        }

        return nil
    }

    func encodedData() throws -> Data {
        try JSONEncoder().encode(self)
    }

    static func decode(from data: Data) throws -> PasteboardArchive {
        try JSONDecoder().decode(PasteboardArchive.self, from: data)
    }

    func makePasteboardItems() -> [NSPasteboardItem] {
        items.map { $0.makePasteboardItem() }
    }

    var plainText: String? {
        firstString(matching: Self.plainTextTypes)
    }

    var fileURLs: [URL] {
        representations(matching: Self.fileURLTypes)
            .compactMap(\.stringValue)
            .compactMap(URL.init(string:))
            .filter(\.isFileURL)
    }

    func firstData(matching types: [NSPasteboard.PasteboardType]) -> Data? {
        representations(matching: types).compactMap(\.dataValue).first
    }

    func imageRepresentations(excluding excludedTypes: Set<String>) -> [ArchivedPasteboardRepresentation] {
        items
            .flatMap(\.representations)
            .filter { representation in
                representation.dataValue != nil && !excludedTypes.contains(representation.type)
            }
    }

    private func firstString(matching types: [NSPasteboard.PasteboardType]) -> String? {
        representations(matching: types).compactMap(\.stringValue).first
    }

    private func representations(
        matching types: [NSPasteboard.PasteboardType]
    ) -> [ArchivedPasteboardRepresentation] {
        let allowedTypes = Set(types.map(\.rawValue))
        return items
            .flatMap(\.representations)
            .filter { allowedTypes.contains($0.type) }
    }

    static let plainTextTypes: [NSPasteboard.PasteboardType] = [
        .string,
        NSPasteboard.PasteboardType(UTType.plainText.identifier),
        NSPasteboard.PasteboardType(UTType.utf8PlainText.identifier),
    ]

    static let fileURLTypes: [NSPasteboard.PasteboardType] = [
        .fileURL,
        NSPasteboard.PasteboardType(UTType.fileURL.identifier),
    ]

    static let pdfTypes: [NSPasteboard.PasteboardType] = [
        .pdf,
        NSPasteboard.PasteboardType(UTType.pdf.identifier),
    ]
}

struct ArchivedPasteboardItem: Codable, Sendable {
    let representations: [ArchivedPasteboardRepresentation]

    init?(pasteboardItem: NSPasteboardItem) {
        let representations = pasteboardItem.types.compactMap {
            ArchivedPasteboardRepresentation(pasteboardItem: pasteboardItem, type: $0)
        }
        guard !representations.isEmpty else { return nil }
        self.representations = representations
    }

    init?(pasteboard: some ClipboardReadingPasteboard, types: [NSPasteboard.PasteboardType]) {
        let representations = types.compactMap {
            ArchivedPasteboardRepresentation(pasteboard: pasteboard, type: $0)
        }
        guard !representations.isEmpty else { return nil }
        self.representations = representations
    }

    func makePasteboardItem() -> NSPasteboardItem {
        let item = NSPasteboardItem()
        for representation in representations {
            representation.restore(on: item)
        }
        return item
    }
}

struct ArchivedPasteboardRepresentation: Codable, Sendable {
    enum Kind: String, Codable, Sendable {
        case data
        case string
        case propertyList
    }

    let type: String
    let kind: Kind
    let payload: Data

    init?(pasteboardItem: NSPasteboardItem, type: NSPasteboard.PasteboardType) {
        if let data = pasteboardItem.data(forType: type) {
            self.type = type.rawValue
            self.kind = .data
            self.payload = data
            return
        }

        if let string = pasteboardItem.string(forType: type) {
            self.type = type.rawValue
            self.kind = .string
            self.payload = Data(string.utf8)
            return
        }

        if let propertyList = pasteboardItem.propertyList(forType: type),
           let propertyData = try? PropertyListSerialization.data(
            fromPropertyList: propertyList,
            format: .binary,
            options: 0
           ) {
            self.type = type.rawValue
            self.kind = .propertyList
            self.payload = propertyData
            return
        }

        return nil
    }

    init?(pasteboard: some ClipboardReadingPasteboard, type: NSPasteboard.PasteboardType) {
        if let data = pasteboard.data(forType: type) {
            self.type = type.rawValue
            self.kind = .data
            self.payload = data
            return
        }

        if let string = pasteboard.string(forType: type) {
            self.type = type.rawValue
            self.kind = .string
            self.payload = Data(string.utf8)
            return
        }

        if let propertyList = pasteboard.propertyList(forType: type),
           let propertyData = try? PropertyListSerialization.data(
            fromPropertyList: propertyList,
            format: .binary,
            options: 0
           ) {
            self.type = type.rawValue
            self.kind = .propertyList
            self.payload = propertyData
            return
        }

        return nil
    }

    var pasteboardType: NSPasteboard.PasteboardType {
        NSPasteboard.PasteboardType(type)
    }

    var dataValue: Data? {
        guard kind == .data else {
            return nil
        }
        return payload
    }

    var stringValue: String? {
        switch kind {
        case .string:
            return String(data: payload, encoding: .utf8)
        case .propertyList:
            return propertyListValue as? String
        case .data:
            if let string = String(data: payload, encoding: .utf8) {
                return string
            }
            return propertyListValue as? String
        }
    }

    var propertyListValue: Any? {
        guard kind == .propertyList || kind == .data else {
            return nil
        }

        return try? PropertyListSerialization.propertyList(
            from: payload,
            options: [],
            format: nil
        )
    }

    func restore(on item: NSPasteboardItem) {
        switch kind {
        case .data:
            item.setData(payload, forType: pasteboardType)
        case .string:
            if let string = String(data: payload, encoding: .utf8) {
                item.setString(string, forType: pasteboardType)
            }
        case .propertyList:
            if let propertyList = propertyListValue {
                item.setPropertyList(propertyList, forType: pasteboardType)
            }
        }
    }
}
