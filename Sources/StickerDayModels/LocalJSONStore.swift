import Foundation

public struct LocalJSONStore: Sendable {
    public enum StoreError: Error, Sendable {
        case documentsDirectoryUnavailable
    }

    public var fileURL: URL

    public init(fileURL: URL) {
        self.fileURL = fileURL
    }

    public static func defaultStore(fileManager: FileManager = .default) throws -> LocalJSONStore {
        guard let documentsURL = fileManager.urls(for: .documentDirectory, in: .userDomainMask).first else {
            throw StoreError.documentsDirectoryUnavailable
        }

        return LocalJSONStore(fileURL: documentsURL.appendingPathComponent("StickerDayData.json"))
    }

    public func load() throws -> LocalAppData {
        guard FileManager.default.fileExists(atPath: fileURL.path) else {
            return LocalAppData()
        }

        let data = try Data(contentsOf: fileURL)
        return try JSONDecoder.stickerDay.decode(LocalAppData.self, from: data)
    }

    public func save(_ appData: LocalAppData) throws {
        let directoryURL = fileURL.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: directoryURL, withIntermediateDirectories: true)
        let data = try JSONEncoder.stickerDay.encode(appData)
        try data.write(to: fileURL, options: [.atomic])
    }
}

private extension JSONEncoder {
    static var stickerDay: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return encoder
    }
}

private extension JSONDecoder {
    static var stickerDay: JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }
}

