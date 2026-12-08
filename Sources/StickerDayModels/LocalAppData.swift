import Foundation

public struct LocalAppData: Codable, Hashable, Sendable {
    public static let customStickerCategoryID = UUID(uuidString: "00000000-0000-0000-0000-000000000106")!
    public var categories: [StickerCategory]
    public var stickers: [Sticker]
    public var dailyRecords: [DailyRecord]

    public init(
        categories: [StickerCategory] = DefaultStickerLibrary.categories,
        stickers: [Sticker] = DefaultStickerLibrary.stickers,
        dailyRecords: [DailyRecord] = []
    ) {
        self.categories = categories
        self.stickers = stickers
        self.dailyRecords = dailyRecords
    }

    public func dailyRecord(for date: LocalDate) -> DailyRecord? {
        dailyRecords.first { $0.date == date }
    }

    public func stickers(in category: StickerCategory) -> [Sticker] {
        stickers(inCategoryID: category.id)
    }

    public func stickers(inCategoryID categoryID: UUID) -> [Sticker] {
        stickers
            .filter { $0.categoryId == categoryID }
            .sorted { $0.sortOrder < $1.sortOrder }
    }

    public func dates(containingStickerID stickerID: UUID) -> Set<LocalDate> {
        Set(
            dailyRecords.compactMap { record in
                record.stickerUsages.contains { $0.stickerId == stickerID } ? record.date : nil
            }
        )
    }

    public func dates(containingCategoryID categoryID: UUID) -> Set<LocalDate> {
        let stickerIDs = Set(stickers(inCategoryID: categoryID).map(\.id))
        guard stickerIDs.isEmpty == false else {
            return []
        }

        return Set(
            dailyRecords.compactMap { record in
                record.stickerUsages.contains { stickerIDs.contains($0.stickerId) } ? record.date : nil
            }
        )
    }

    public func stickersByDate(containingCategoryID categoryID: UUID) -> [LocalDate: [Sticker]] {
        let categoryStickers = stickers(inCategoryID: categoryID)
        let stickersByID = Dictionary(uniqueKeysWithValues: categoryStickers.map { ($0.id, $0) })
        guard stickersByID.isEmpty == false else {
            return [:]
        }

        return dailyRecords.reduce(into: [LocalDate: [Sticker]]()) { result, record in
            let stickersForDate = record.stickerUsages
                .sorted { $0.slotIndex < $1.slotIndex }
                .compactMap { stickersByID[$0.stickerId] }

            guard stickersForDate.isEmpty == false else {
                return
            }

            result[record.date] = stickersForDate
        }
    }

    public mutating func upsertDailyRecord(_ record: DailyRecord) {
        if let index = dailyRecords.firstIndex(where: { $0.date == record.date }) {
            dailyRecords[index] = record
        } else {
            dailyRecords.append(record)
            dailyRecords.sort { $0.date < $1.date }
        }
    }

    public mutating func refreshBuiltInStickerLibrary() {
        let previousStickers = stickers
        let customStickers = stickers.filter { !$0.isBuiltIn }
        let builtInCategoryIDs = Set(DefaultStickerLibrary.categories.map(\.id))
        var customCategories = categories.filter { !builtInCategoryIDs.contains($0.id) }
        if !customCategories.contains(where: { $0.id == Self.customStickerCategoryID }) {
            customCategories.append(StickerCategory(
                id: Self.customStickerCategoryID,
                name: "我的贴纸",
                sortOrder: 100
            ))
        }
        let defaultStickers = DefaultStickerLibrary.stickers
        let defaultStickerIds = Set(defaultStickers.map(\.id))
        let defaultStickersByName = Dictionary(grouping: defaultStickers, by: \.name)

        dailyRecords = dailyRecords.map { record in
            var updatedRecord = record
            updatedRecord.stickerUsages = record.stickerUsages.map { usage in
                guard defaultStickerIds.contains(usage.stickerId) == false,
                      let previousSticker = previousStickers.first(where: { $0.id == usage.stickerId }),
                      previousSticker.isBuiltIn,
                      let defaultSticker = defaultStickersByName[previousSticker.name]?.first else {
                    return usage
                }

                var updatedUsage = usage
                updatedUsage.stickerId = defaultSticker.id
                return updatedUsage
            }
            return updatedRecord
        }

        categories = DefaultStickerLibrary.categories.map { seed in
            categories.first { $0.id == seed.id } ?? seed
        } + customCategories
        stickers = defaultStickers.map { seed in
            guard let saved = previousStickers.first(where: { $0.id == seed.id }) else { return seed }
            var sticker = seed
            sticker.name = saved.name
            sticker.isRemovedFromLibrary = saved.isRemovedFromLibrary
            sticker.updatedAt = saved.updatedAt
            return sticker
        } + customStickers
    }
}
