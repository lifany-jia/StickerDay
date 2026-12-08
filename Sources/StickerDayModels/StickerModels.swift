import Foundation

public enum StickerKind: String, Codable, CaseIterable, Sendable {
    case emoji
    case symbol
    case builtInAsset
    case customImage
}

public enum SyncStatus: String, Codable, CaseIterable, Sendable {
    case localOnly
    case pendingUpload
    case synced
    case pendingDelete
    case conflict
}

public struct StickerCategory: Codable, Identifiable, Hashable, Sendable {
    public var id: UUID
    public var name: String
    public var coverStickerID: UUID?
    public var description: String?
    public var sortOrder: Int
    public var createdAt: Date
    public var updatedAt: Date
    public var remoteId: String?
    public var syncStatus: SyncStatus?

    public init(
        id: UUID = UUID(),
        name: String,
        description: String? = nil,
        sortOrder: Int,
        createdAt: Date = Date(),
        updatedAt: Date = Date(),
        remoteId: String? = nil,
        syncStatus: SyncStatus? = .localOnly
    ) {
        self.id = id
        self.name = name
        self.description = description
        self.sortOrder = sortOrder
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.remoteId = remoteId
        self.syncStatus = syncStatus
    }
}

public struct Sticker: Codable, Identifiable, Hashable, Sendable {
    public var id: UUID
    public var categoryId: UUID
    public var name: String
    public var kind: StickerKind
    public var value: String
    public var isRemovedFromLibrary: Bool?
    public var meaning: String?
    public var sortOrder: Int
    public var isBuiltIn: Bool
    public var createdAt: Date
    public var updatedAt: Date
    public var remoteId: String?
    public var syncStatus: SyncStatus?

    public init(
        id: UUID = UUID(),
        categoryId: UUID,
        name: String,
        kind: StickerKind,
        value: String,
        meaning: String? = nil,
        sortOrder: Int,
        isBuiltIn: Bool = true,
        createdAt: Date = Date(),
        updatedAt: Date = Date(),
        remoteId: String? = nil,
        syncStatus: SyncStatus? = .localOnly
    ) {
        self.id = id
        self.categoryId = categoryId
        self.name = name
        self.kind = kind
        self.value = value
        self.meaning = meaning
        self.sortOrder = sortOrder
        self.isBuiltIn = isBuiltIn
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.remoteId = remoteId
        self.syncStatus = syncStatus
    }
}

public struct StickerUsage: Codable, Identifiable, Hashable, Sendable {
    public var id: UUID
    public var dailyRecordId: UUID
    public var stickerId: UUID
    public var slotIndex: Int
    public var note: String?
    public var createdAt: Date
    public var updatedAt: Date
    public var remoteId: String?
    public var syncStatus: SyncStatus?

    public init(
        id: UUID = UUID(),
        dailyRecordId: UUID,
        stickerId: UUID,
        slotIndex: Int,
        note: String? = nil,
        createdAt: Date = Date(),
        updatedAt: Date = Date(),
        remoteId: String? = nil,
        syncStatus: SyncStatus? = .localOnly
    ) {
        self.id = id
        self.dailyRecordId = dailyRecordId
        self.stickerId = stickerId
        self.slotIndex = slotIndex
        self.note = note
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.remoteId = remoteId
        self.syncStatus = syncStatus
    }
}

