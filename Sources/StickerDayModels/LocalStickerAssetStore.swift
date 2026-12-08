import Foundation

/// PNG files live next to the JSON. Metadata stores only their portable UUID filename.
public struct LocalStickerAssetStore: Sendable {
    public let directoryURL: URL

    public init(directoryURL: URL) {
        self.directoryURL = directoryURL
    }

    public static func defaultStore() throws -> LocalStickerAssetStore {
        let jsonStore = try LocalJSONStore.defaultStore()
        return LocalStickerAssetStore(directoryURL: jsonStore.fileURL.deletingLastPathComponent()
            .appendingPathComponent("StickerAssets", isDirectory: true))
    }

    public func fileURL(for fileName: String) -> URL? {
        guard fileName.hasSuffix(".png"),
              UUID(uuidString: String(fileName.dropLast(4))) != nil else { return nil }
        return directoryURL.appendingPathComponent(fileName)
    }

    public func savePNG(_ data: Data, id: UUID) throws -> String {
        guard data.starts(with: [137, 80, 78, 71, 13, 10, 26, 10]) else {
            throw CocoaError(.fileReadCorruptFile)
        }
        let fileName = "\(id.uuidString).png"
        try FileManager.default.createDirectory(at: directoryURL, withIntermediateDirectories: true)
        try data.write(to: directoryURL.appendingPathComponent(fileName), options: .atomic)
        return fileName
    }

    public func removeNewAsset(fileName: String) throws {
        guard let url = fileURL(for: fileName) else { throw CocoaError(.fileReadInvalidFileName) }
        try FileManager.default.removeItem(at: url)
    }
}
