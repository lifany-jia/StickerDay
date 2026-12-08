import Combine
import Foundation
import StickerDayModels

@MainActor
final class StatsViewModel: ObservableObject {
    struct DisplayMonth: Identifiable, Equatable {
        let year: Int
        let month: Int

        var id: String {
            "\(year)-\(month)"
        }

        var title: String {
            "\(year)年\(month)月"
        }
    }

    struct StickerCategoryGroup: Identifiable, Equatable {
        let category: StickerCategory
        let stickers: [Sticker]

        var id: UUID {
            category.id
        }
    }

    struct DayRecordDetail: Identifiable, Equatable {
        let record: DailyRecord
        let stickers: [Sticker]

        var id: String {
            "\(record.date.year)-\(record.date.month)-\(record.date.day)"
        }

        var title: String {
            "\(record.date.year)年\(record.date.month)月\(record.date.day)日"
        }
    }

    @Published private(set) var categories: [StickerCategory] = []
    @Published private(set) var stickers: [Sticker] = []
    @Published private(set) var selectedCategoryID: UUID?
    @Published private(set) var markedDates: Set<LocalDate> = []
    @Published private(set) var stickersByDate: [LocalDate: [Sticker]] = [:]
    @Published private(set) var displayMonths: [DisplayMonth] = []
    @Published private(set) var loadMessage: String?

    private let store: LocalJSONStore
    private var appData = LocalAppData()
    let currentMonth: DisplayMonth

    init(
        store: LocalJSONStore? = try? LocalJSONStore.defaultStore(),
        today: LocalDate = .today()
    ) {
        self.store = store ?? LocalJSONStore(fileURL: FileManager.default.temporaryDirectory.appendingPathComponent("StickerDayData.json"))
        self.currentMonth = DisplayMonth(year: today.year, month: today.month)
        reload()
    }

    var categoryGroups: [StickerCategoryGroup] {
        categories.map { category in
            StickerCategoryGroup(
                category: category,
                stickers: stickers(in: category.id)
            )
        }
    }

    var selectedCategory: StickerCategory? {
        guard let selectedCategoryID else {
            return categories.first
        }

        return categories.first { $0.id == selectedCategoryID }
    }

    var selectedTitle: String {
        if let selectedCategory {
            return selectedCategory.name
        }

        return "贴纸分布"
    }

    var selectedSubtitle: String {
        "这个月出现过的具体贴纸"
    }

    var hasRecords: Bool {
        appData.dailyRecords.contains { $0.stickerUsages.isEmpty == false }
    }

    var hasLibrary: Bool {
        categories.isEmpty == false && stickers.isEmpty == false
    }

    func reload() {
        do {
            var loadedAppData = try store.load()
            loadedAppData.refreshBuiltInStickerLibrary()
            appData = loadedAppData
            categories = loadedAppData.categories.sorted { $0.sortOrder < $1.sortOrder }
            stickers = loadedAppData.stickers.sorted {
                if $0.categoryId == $1.categoryId {
                    return $0.sortOrder < $1.sortOrder
                }
                return $0.name < $1.name
            }
            loadMessage = nil
            refreshDisplayMonths()
            keepValidSelection()
            refreshMarkedDates()
        } catch {
            appData = LocalAppData()
            appData.refreshBuiltInStickerLibrary()
            categories = appData.categories.sorted { $0.sortOrder < $1.sortOrder }
            stickers = appData.stickers.sorted { $0.sortOrder < $1.sortOrder }
            loadMessage = "本地记录读取失败"
            refreshDisplayMonths()
            keepValidSelection()
            refreshMarkedDates()
        }
    }

    func selectCategory(_ category: StickerCategory) {
        selectedCategoryID = category.id
        refreshMarkedDates()
    }

    func stickers(in categoryID: UUID) -> [Sticker] {
        stickers
            .filter { $0.categoryId == categoryID }
            .sorted { $0.sortOrder < $1.sortOrder }
    }

    func isMarked(_ date: LocalDate) -> Bool {
        markedDates.contains(date)
    }

    func stickers(on date: LocalDate) -> [Sticker] {
        stickersByDate[date] ?? []
    }

    func hasDiary(on date: LocalDate) -> Bool {
        appData.dailyRecord(for: date)?.diaryEntries.isEmpty == false
    }

    func recordDetail(on date: LocalDate) -> DayRecordDetail? {
        guard let record = appData.dailyRecord(for: date) else {
            return nil
        }

        let stickersByID = Dictionary(uniqueKeysWithValues: stickers.map { ($0.id, $0) })
        let stickersForRecord = record.stickerUsages
            .sorted { $0.slotIndex < $1.slotIndex }
            .compactMap { stickersByID[$0.stickerId] }

        guard stickersForRecord.isEmpty == false || record.diaryEntries.isEmpty == false else {
            return nil
        }

        return DayRecordDetail(
            record: record,
            stickers: stickersForRecord
        )
    }

    private func keepValidSelection() {
        if let selectedCategoryID,
           categories.contains(where: { $0.id == selectedCategoryID }) {
            return
        }

        selectedCategoryID = categories.first?.id
    }

    private func refreshDisplayMonths() {
        let recordDates = appData.dailyRecords
            .filter { !$0.stickerUsages.isEmpty || !$0.diaryEntries.isEmpty }
            .map(\.date)
            .sorted()

        guard let firstDate = recordDates.first,
              let lastDate = recordDates.last else {
            displayMonths = [currentMonth]
            return
        }

        let endDate = max(lastDate, LocalDate(year: currentMonth.year, month: currentMonth.month, day: 1))
        displayMonths = months(from: firstDate, through: endDate)
    }

    private func months(from startDate: LocalDate, through endDate: LocalDate) -> [DisplayMonth] {
        var year = startDate.year
        var month = startDate.month
        var months: [DisplayMonth] = []

        while year < endDate.year || (year == endDate.year && month <= endDate.month) {
            months.append(DisplayMonth(year: year, month: month))

            if month == 12 {
                year += 1
                month = 1
            } else {
                month += 1
            }
        }

        return months
    }

    private func refreshMarkedDates() {
        guard let selectedCategoryID else {
            markedDates = []
            stickersByDate = [:]
            return
        }

        markedDates = appData.dates(containingCategoryID: selectedCategoryID)
        stickersByDate = appData.stickersByDate(containingCategoryID: selectedCategoryID)
    }
}
