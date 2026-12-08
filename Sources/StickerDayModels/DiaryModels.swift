import Foundation

public struct DiaryEntry: Codable, Identifiable, Hashable, Sendable {
    public var id: UUID
    public var dailyRecordId: UUID
    public var text: String
    public var createdAt: Date
    public var updatedAt: Date
    public var remoteId: String?
    public var syncStatus: SyncStatus?

    public init(
        id: UUID = UUID(),
        dailyRecordId: UUID,
        text: String,
        createdAt: Date = Date(),
        updatedAt: Date = Date(),
        remoteId: String? = nil,
        syncStatus: SyncStatus? = .localOnly
    ) {
        self.id = id
        self.dailyRecordId = dailyRecordId
        self.text = text
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.remoteId = remoteId
        self.syncStatus = syncStatus
    }
}

public struct DailyRecord: Codable, Identifiable, Hashable, Sendable {
    public var id: UUID
    public var date: LocalDate
    public var stickerUsages: [StickerUsage]
    public var diaryEntries: [DiaryEntry]
    public var createdAt: Date
    public var updatedAt: Date
    public var remoteId: String?
    public var syncStatus: SyncStatus?

    public init(
        id: UUID = UUID(),
        date: LocalDate,
        stickerUsages: [StickerUsage] = [],
        diaryEntries: [DiaryEntry] = [],
        createdAt: Date = Date(),
        updatedAt: Date = Date(),
        remoteId: String? = nil,
        syncStatus: SyncStatus? = .localOnly
    ) {
        self.id = id
        self.date = date
        self.stickerUsages = stickerUsages
        self.diaryEntries = diaryEntries
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.remoteId = remoteId
        self.syncStatus = syncStatus
    }
}

