import Combine
import Foundation
import StickerDayModels

enum CustomStickerDestination: Equatable {
    case existing(UUID)
    case newCategory(String)

    enum NameError: LocalizedError {
        case empty
        case duplicate

        var errorDescription: String? {
            switch self {
            case .empty: "请输入分类名称。"
            case .duplicate: "分类已存在，请选择已有分类。"
            }
        }
    }

    static func validatedName(_ input: String, in categories: [StickerCategory]) throws -> String {
        let name = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { throw NameError.empty }
        guard !categories.contains(where: { $0.name.caseInsensitiveCompare(name) == .orderedSame }) else {
            throw NameError.duplicate
        }
        return name
    }
}

@MainActor
final class TodayRecordViewModel: ObservableObject {
    struct StickerSlot: Identifiable, Equatable {
        let index: Int
        var sticker: Sticker?

        var id: Int {
            index
        }
    }

    struct StickerCategoryGroup: Identifiable, Equatable {
        let category: StickerCategory
        let stickers: [Sticker]

        var id: UUID {
            category.id
        }

        var coverSticker: Sticker? {
            stickers.first { $0.id == category.coverStickerID } ?? stickers.first
        }

        var usesMenu: Bool {
            stickers.count > 1
        }
    }

    enum StickerPlacementMode {
        case adding
        case replacing
    }

    @Published private(set) var slots: [StickerSlot]
    @Published private(set) var categories: [StickerCategory]
    @Published private(set) var stickers: [Sticker]
    @Published private(set) var diaryEntries: [DiaryEntry]
    @Published private(set) var currentDate: LocalDate
    @Published private(set) var placementMode: StickerPlacementMode
    @Published var selectedSlotIndex: Int
    @Published var saveMessage: String?
    var isEditingDiary = false

    private let store: LocalJSONStore
    private let slotCount: Int
    private let stickerLimit: Int
    private var appData: LocalAppData
    private var dailyRecordId: UUID
    private var followedToday: LocalDate
    private let canSaveRecords: Bool
    private var isSavingCustomSticker = false
    private static let stickerStorage = CustomStickerStorage()

    init(
        store: LocalJSONStore? = try? LocalJSONStore.defaultStore(),
        today: LocalDate = .today(),
        slotCount: Int = 20
    ) {
        let resolvedStore = store ?? LocalJSONStore(fileURL: FileManager.default.temporaryDirectory.appendingPathComponent("StickerDayData.json"))
        var loadedAppData: LocalAppData
        var initialMessage: String?
        let canSaveRecords: Bool
        do {
            loadedAppData = try resolvedStore.load()
            canSaveRecords = true
        } catch {
            loadedAppData = LocalAppData()
            canSaveRecords = false
            initialMessage = "本地记录读取失败，已暂停保存以保护原文件。请保留原文件并检查后重新打开 App。"
        }
        loadedAppData.refreshBuiltInStickerLibrary()
        if canSaveRecords {
            do {
                try resolvedStore.save(loadedAppData)
            } catch {
                initialMessage = "保存失败，当前记录尚未写入设备。请稍后重试。"
            }
        }
        let existingRecord = loadedAppData.dailyRecord(for: today)

        self.store = resolvedStore
        self.canSaveRecords = canSaveRecords
        self.slotCount = slotCount
        self.stickerLimit = slotCount
        self.appData = loadedAppData
        self.categories = loadedAppData.categories.sorted { $0.sortOrder < $1.sortOrder }
        self.stickers = loadedAppData.stickers.filter { $0.isRemovedFromLibrary != true }.sorted { $0.sortOrder < $1.sortOrder }
        self.currentDate = today
        self.followedToday = today
        self.placementMode = .adding
        self.selectedSlotIndex = 0
        self.saveMessage = initialMessage

        self.dailyRecordId = existingRecord?.id ?? UUID()
        self.diaryEntries = (existingRecord?.diaryEntries ?? []).sorted { $0.createdAt > $1.createdAt }

        let usagesBySlot = (existingRecord?.stickerUsages ?? []).reduce(into: [Int: StickerUsage]()) { result, usage in
            result[usage.slotIndex] = usage
        }
        self.slots = (0..<slotCount).map { index in
            let sticker = usagesBySlot[index].flatMap { usage in
                loadedAppData.stickers.first { $0.id == usage.stickerId }
            }
            return StickerSlot(index: index, sticker: sticker)
        }
    }

    var stickerCategoryGroups: [StickerCategoryGroup] {
        categories.map { category in
            let categoryStickers = stickers
                .filter { $0.categoryId == category.id }
                .sorted { $0.sortOrder < $1.sortOrder }
            return StickerCategoryGroup(category: category, stickers: categoryStickers)
        }
        .filter { $0.stickers.isEmpty == false }
    }

    func editLibrary(_ edit: (inout LocalAppData) throws -> Void) throws {
        guard canSaveRecords, !isSavingCustomSticker else { throw CocoaError(.fileWriteUnknown) }
        var updated = appData
        try edit(&updated)
        try store.save(updated)
        appData = updated
        categories = updated.categories.sorted { $0.sortOrder < $1.sortOrder }
        stickers = updated.stickers.filter { $0.isRemovedFromLibrary != true }.sorted { $0.sortOrder < $1.sortOrder }
        for index in slots.indices {
            if let id = slots[index].sticker?.id {
                slots[index].sticker = updated.stickers.first { $0.id == id }
            }
        }
    }

    func selectSlot(_ index: Int) {
        selectedSlotIndex = index
        placementMode = slots.contains { $0.index == index && $0.sticker != nil } ? .replacing : .adding
    }

    func chooseSticker(_ sticker: Sticker) {
        guard !isSavingCustomSticker else { return }
        let targetIndex: Int?
        if placementMode == .replacing,
           slots.contains(where: { $0.index == selectedSlotIndex && $0.sticker != nil }) {
            targetIndex = selectedSlotIndex
        } else {
            targetIndex = firstAppendSlotIndex()
        }

        guard let targetIndex, let slotIndex = slots.firstIndex(where: { $0.index == targetIndex }) else {
            saveMessage = "最多只能贴 \(stickerLimit) 个贴纸"
            return
        }

        guard canPlaceSticker(sticker, at: targetIndex) else {
            return
        }

        slots[slotIndex].sticker = sticker
        if placementMode == .adding {
            selectedSlotIndex = firstAppendSlotIndex() ?? targetIndex
        } else {
            selectedSlotIndex = targetIndex
        }
        saveMessage = nil
        autoSaveTodayRecord()
    }

    func selectNextStickerSlot() {
        guard let emptySlotIndex = firstAppendSlotIndex() else {
            saveMessage = "最多只能贴 \(stickerLimit) 个贴纸"
            return
        }

        placementMode = .adding
        selectedSlotIndex = emptySlotIndex
    }

    func removeStickerUsage(at slotIndex: Int) {
        guard !isSavingCustomSticker else { return }
        guard let slotIndex = slots.firstIndex(where: { $0.index == slotIndex }) else {
            return
        }

        slots[slotIndex].sticker = nil
        compactStickerSlots()
        placementMode = .adding
        selectedSlotIndex = firstAppendSlotIndex() ?? 0
        saveMessage = nil
        autoSaveTodayRecord()
    }

    func moveStickerUsage(from sourceSlotIndex: Int, to targetSlotIndex: Int) {
        guard !isSavingCustomSticker else { return }
        guard sourceSlotIndex != targetSlotIndex,
              let sourceIndex = slots.firstIndex(where: { $0.index == sourceSlotIndex }),
              let targetIndex = slots.firstIndex(where: { $0.index == targetSlotIndex }),
              slots[sourceIndex].sticker != nil,
              slots[targetIndex].sticker != nil else {
            return
        }

        let sourceSticker = slots[sourceIndex].sticker
        slots[sourceIndex].sticker = slots[targetIndex].sticker
        slots[targetIndex].sticker = sourceSticker
        selectedSlotIndex = targetSlotIndex
        placementMode = .replacing
        saveMessage = nil
        autoSaveTodayRecord()
    }

    @discardableResult
    func autoSaveTodayRecord() -> Bool {
        saveTodayRecord(showFeedback: false)
    }

    @discardableResult
    func addDiaryEntry(text: String) -> Bool {
        let trimmedText = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmedText.isEmpty == false else {
            return false
        }

        let now = Date()
        let entry = DiaryEntry(
            dailyRecordId: dailyRecordId,
            text: trimmedText,
            createdAt: now,
            updatedAt: now
        )
        let previousEntries = diaryEntries
        diaryEntries.insert(entry, at: 0)
        guard saveTodayRecord(showFeedback: false) else {
            diaryEntries = previousEntries
            return false
        }
        return true
    }

    @discardableResult
    func updateDiaryEntry(id: UUID, text: String) -> Bool {
        let trimmedText = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmedText.isEmpty == false,
              let entryIndex = diaryEntries.firstIndex(where: { $0.id == id }) else {
            return false
        }

        let previousEntries = diaryEntries
        diaryEntries[entryIndex].text = trimmedText
        diaryEntries[entryIndex].updatedAt = Date()
        diaryEntries.sort { $0.createdAt > $1.createdAt }
        guard saveTodayRecord(showFeedback: false) else {
            diaryEntries = previousEntries
            return false
        }
        return true
    }

    func selectDate(_ date: Date) {
        guard autoSaveTodayRecord() else { return }
        let localDate = LocalDate(date)
        if localDate == LocalDate.today() {
            followedToday = localDate
        }
        loadRecord(for: localDate)
    }

    func selectDateOffsetByDays(_ dayOffset: Int) {
        guard let targetDate = Calendar.current.date(
            byAdding: .day,
            value: dayOffset,
            to: currentDate.dateValue()
        ) else {
            return
        }

        selectDate(targetDate)
    }

    func dismissSaveMessage() {
        saveMessage = nil
    }

    func refreshForNewCalendarDay(now: Date = Date()) {
        guard !isEditingDiary, !isSavingCustomSticker else { return }
        let today = LocalDate(now)
        guard today != followedToday else {
            return
        }

        if currentDate == followedToday {
            guard autoSaveTodayRecord() else { return }
            followedToday = today
            loadRecord(for: today)
        } else {
            followedToday = today
        }
    }

    var selectedDate: Date {
        currentDate.dateValue()
    }

    @discardableResult
    func addCustomSticker(
        pngData: Data,
        name: String,
        destination: CustomStickerDestination = .existing(LocalAppData.customStickerCategoryID),
        writeMetadata: (@Sendable (LocalAppData) throws -> Void)? = nil
    ) async -> Bool {
        guard !isSavingCustomSticker else { return false }
        guard canSaveRecords else {
            saveMessage = "本地记录读取失败，已暂停保存以保护原文件。请保留原文件并检查后重新打开 App。"
            return false
        }
        isSavingCustomSticker = true
        defer { isSavingCustomSticker = false }

        let assetStore = LocalStickerAssetStore(directoryURL: store.fileURL.deletingLastPathComponent()
            .appendingPathComponent("StickerAssets", isDirectory: true))
        var pendingData = appData
        pendingData.upsertDailyRecord(currentRecordSnapshot())
        let trimmedName = String(name.trimmingCharacters(in: .whitespacesAndNewlines).prefix(40))

        do {
            let categoryID: UUID
            switch destination {
            case .existing(let id):
                guard pendingData.categories.contains(where: { $0.id == id }) else {
                    saveMessage = "找不到所选分类，请重新选择。"
                    return false
                }
                categoryID = id
            case .newCategory(let input):
                let categoryName = try CustomStickerDestination.validatedName(input, in: pendingData.categories)
                let sortOrder = (pendingData.categories.map(\.sortOrder).max() ?? 0) + 1
                let category = StickerCategory(name: categoryName, sortOrder: sortOrder)
                pendingData.categories.append(category)
                categoryID = category.id
            }

            let updatedData = try await Self.stickerStorage.save(
                pngData: pngData, name: trimmedName, categoryID: categoryID,
                appData: pendingData, assets: assetStore,
                writeMetadata: writeMetadata ?? { [store] in try store.save($0) }
            )
            appData = updatedData
            categories = updatedData.categories.sorted { $0.sortOrder < $1.sortOrder }
            stickers = updatedData.stickers.filter { $0.isRemovedFromLibrary != true }.sorted { $0.sortOrder < $1.sortOrder }
            saveMessage = nil
            return true
        } catch let error as CustomStickerDestination.NameError {
            saveMessage = error.localizedDescription
            return false
        } catch let error as CustomStickerStorage.CleanupError {
            saveMessage = "贴纸保存失败，且未能清理此次生成的图片：\(error.underlyingError.localizedDescription)"
            return false
        } catch {
            saveMessage = "贴纸保存失败，请重试。"
            return false
        }
    }

    @discardableResult
    private func saveTodayRecord(showFeedback: Bool) -> Bool {
        // The pending sticker transaction already includes the current record.
        guard !isSavingCustomSticker else { return false }
        guard canSaveRecords else {
            saveMessage = "本地记录读取失败，已暂停保存以保护原文件。请保留原文件并检查后重新打开 App。"
            return false
        }
        do {
            var updatedData = appData
            updatedData.upsertDailyRecord(currentRecordSnapshot())
            try store.save(updatedData)
            appData = updatedData
            saveMessage = showFeedback ? "保存成功" : nil
            return true
        } catch {
            saveMessage = "保存失败，当前记录尚未写入设备。请稍后重试。"
            return false
        }
    }

    private func currentRecordSnapshot() -> DailyRecord {
        let now = Date()
        let existingRecord = appData.dailyRecord(for: currentDate)
        let stickerUsages = slots.compactMap { slot -> StickerUsage? in
            guard let sticker = slot.sticker else {
                return nil
            }

            let existingUsage = existingRecord?.stickerUsages.first {
                $0.slotIndex == slot.index && $0.stickerId == sticker.id
            }
            return StickerUsage(
                id: existingUsage?.id ?? UUID(),
                dailyRecordId: dailyRecordId,
                stickerId: sticker.id,
                slotIndex: slot.index,
                createdAt: existingUsage?.createdAt ?? now,
                updatedAt: now
            )
        }

        return DailyRecord(
            id: dailyRecordId,
            date: currentDate,
            stickerUsages: stickerUsages,
            diaryEntries: diaryEntries,
            createdAt: existingRecord?.createdAt ?? now,
            updatedAt: now
        )
    }

    private func firstAppendSlotIndex() -> Int? {
        let stickerCount = slots.filter { $0.sticker != nil }.count
        guard stickerCount < stickerLimit else {
            return nil
        }

        return stickerCount
    }

    private func compactStickerSlots() {
        let compactedStickers = slots.compactMap(\.sticker)
        slots = (0..<slotCount).map { index in
            StickerSlot(
                index: index,
                sticker: index < compactedStickers.count ? compactedStickers[index] : nil
            )
        }
    }

    private func canPlaceSticker(_ sticker: Sticker, at targetIndex: Int) -> Bool {
        let targetSticker = slots.first { $0.index == targetIndex }?.sticker
        if targetSticker == nil, firstAppendSlotIndex() == nil {
            saveMessage = "最多只能贴 \(stickerLimit) 个贴纸"
            return false
        }

        guard let category = categories.first(where: { $0.id == sticker.categoryId }) else {
            return true
        }

        let usedCountInCategory = slots.filter { slot in
            slot.index != targetIndex && slot.sticker?.categoryId == sticker.categoryId
        }.count
        guard let limit = dailyLimit(for: category) else {
            return true
        }

        if usedCountInCategory >= limit {
            saveMessage = "\(category.name)贴纸最多只能贴 \(limit) 个"
            return false
        }

        return true
    }

    private func dailyLimit(for category: StickerCategory) -> Int? {
        switch category.id {
        case DefaultStickerLibrary.moodCategoryId,
             DefaultStickerLibrary.eventCategoryId,
             DefaultStickerLibrary.sportCategoryId:
            return 3
        case DefaultStickerLibrary.sleepCategoryId:
            return 1
        default:
            return nil
        }
    }

    private func loadRecord(for date: LocalDate) {
        let existingRecord = appData.dailyRecord(for: date)
        currentDate = date
        dailyRecordId = existingRecord?.id ?? UUID()
        diaryEntries = (existingRecord?.diaryEntries ?? []).sorted { $0.createdAt > $1.createdAt }
        placementMode = .adding
        selectedSlotIndex = 0
        // Keep a storage error visible when switching dates after an unsuccessful save.

        let usagesBySlot = (existingRecord?.stickerUsages ?? []).reduce(into: [Int: StickerUsage]()) { result, usage in
            result[usage.slotIndex] = usage
        }
        slots = (0..<slotCount).map { index in
            let sticker = usagesBySlot[index].flatMap { usage in
                appData.stickers.first { $0.id == usage.stickerId }
            }
            return StickerSlot(index: index, sticker: sticker)
        }
        compactStickerSlots()
    }
}

private actor CustomStickerStorage {
    struct CleanupError: Error {
        let underlyingError: Error
    }

    func save(
        pngData: Data,
        name: String,
        categoryID: UUID,
        appData: LocalAppData,
        assets: LocalStickerAssetStore,
        writeMetadata: @Sendable (LocalAppData) throws -> Void
    ) throws -> LocalAppData {
        let id = UUID()
        let fileName = try assets.savePNG(pngData, id: id)
        var updatedData = appData
        let sortOrder = (updatedData.stickers.lazy.filter { $0.categoryId == categoryID }.map(\.sortOrder).max() ?? -1) + 1
        updatedData.stickers.append(Sticker(id: id, categoryId: categoryID,
            name: name.isEmpty ? "拍照贴纸" : name, kind: .customImage,
            value: fileName, sortOrder: sortOrder,
            isBuiltIn: false))
        do {
            try writeMetadata(updatedData)
        } catch {
            do {
                try assets.removeNewAsset(fileName: fileName)
            } catch {
                throw CleanupError(underlyingError: error)
            }
            throw error
        }
        return updatedData
    }
}

private extension LocalDate {
    func dateValue(calendar: Calendar = .current) -> Date {
        calendar.date(from: DateComponents(year: year, month: month, day: day)) ?? Date()
    }
}
