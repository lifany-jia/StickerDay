import Foundation
import StickerDayModels

func expect(_ condition: @autoclosure () -> Bool, _ message: String) {
    precondition(condition(), message)
}

func verifyLocalDateUsesCalendarDay() {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(secondsFromGMT: 8 * 60 * 60)!

    guard let date = calendar.date(from: DateComponents(year: 2026, month: 8, day: 25, hour: 21)) else {
        preconditionFailure("Failed to create test date")
    }

    let localDate = LocalDate(date, calendar: calendar)

    expect(localDate.year == 2026, "LocalDate should preserve year")
    expect(localDate.month == 8, "LocalDate should preserve month")
    expect(localDate.day == 25, "LocalDate should preserve day")
}

func verifyDailyRecordCodableRoundTrip() throws {
    let recordId = UUID()
    let stickerId = UUID()
    let usage = StickerUsage(
        dailyRecordId: recordId,
        stickerId: stickerId,
        slotIndex: 2,
        note: "morning"
    )
    let entry = DiaryEntry(
        dailyRecordId: recordId,
        text: "今天用贴纸记录了一天。"
    )
    let record = DailyRecord(
        id: recordId,
        date: LocalDate(year: 2026, month: 8, day: 25),
        stickerUsages: [usage],
        diaryEntries: [entry]
    )

    let data = try JSONEncoder().encode(record)
    let decoded = try JSONDecoder().decode(DailyRecord.self, from: data)

    expect(decoded.id == recordId, "DailyRecord id should round-trip")
    expect(decoded.date == LocalDate(year: 2026, month: 8, day: 25), "DailyRecord date should round-trip")
    expect(decoded.stickerUsages.first?.stickerId == stickerId, "StickerUsage stickerId should round-trip")
    expect(decoded.stickerUsages.first?.slotIndex == 2, "StickerUsage slotIndex should round-trip")
    expect(decoded.diaryEntries.first?.text == "今天用贴纸记录了一天。", "DiaryEntry text should round-trip")
}

func verifyDefaultStickerLibraryReferences() {
    let categoryIds = Set(DefaultStickerLibrary.categories.map(\.id))

    expect(DefaultStickerLibrary.categories.isEmpty == false, "Default categories should not be empty")
    expect(DefaultStickerLibrary.stickers.isEmpty == false, "Default stickers should not be empty")
    expect(
        DefaultStickerLibrary.stickers.allSatisfy { categoryIds.contains($0.categoryId) },
        "Default stickers should reference known categories"
    )
    expect(DefaultStickerLibrary.stickers.allSatisfy(\.isBuiltIn), "Default stickers should be built-in")
}

func verifyFutureBackendFieldsStayOptional() {
    let category = StickerCategory(name: "心情", sortOrder: 0)
    let sticker = Sticker(categoryId: category.id, name: "开心", kind: .emoji, value: "😊", sortOrder: 0)

    expect(category.remoteId == nil, "StickerCategory remoteId should default to nil")
    expect(category.syncStatus == .localOnly, "StickerCategory syncStatus should default to localOnly")
    expect(sticker.remoteId == nil, "Sticker remoteId should default to nil")
    expect(sticker.syncStatus == .localOnly, "Sticker syncStatus should default to localOnly")
}

func verifyLocalJSONStoreRestoresTodayRecord() throws {
    let fileURL = FileManager.default.temporaryDirectory.appendingPathComponent("StickerDayModelSmokeTests.json")
    try? FileManager.default.removeItem(at: fileURL)

    let store = LocalJSONStore(fileURL: fileURL)
    var appData = LocalAppData()
    let recordId = UUID()
    let sticker = appData.stickers[0]
    let usage = StickerUsage(dailyRecordId: recordId, stickerId: sticker.id, slotIndex: 0)
    let entry = DiaryEntry(dailyRecordId: recordId, text: "保存后还能恢复。")
    let record = DailyRecord(
        id: recordId,
        date: LocalDate(year: 2026, month: 8, day: 25),
        stickerUsages: [usage],
        diaryEntries: [entry]
    )

    appData.upsertDailyRecord(record)
    try store.save(appData)

    let restored = try store.load()
    let restoredRecord = restored.dailyRecord(for: LocalDate(year: 2026, month: 8, day: 25))

    expect(restoredRecord?.id == recordId, "LocalJSONStore should restore today's record")
    expect(restoredRecord?.stickerUsages.first?.slotIndex == 0, "LocalJSONStore should restore sticker slot")
    expect(restoredRecord?.diaryEntries.first?.text == "保存后还能恢复。", "LocalJSONStore should restore diary text")

    try? FileManager.default.removeItem(at: fileURL)
}

func verifyStickerDistributionQueriesUseLocalDates() {
    var appData = LocalAppData()
    let moodStickers = appData.stickers.filter { $0.categoryId == DefaultStickerLibrary.moodCategoryId }
    let moodSticker = moodStickers[0]
    let secondMoodSticker = moodStickers[1]
    let sleepSticker = appData.stickers.first { $0.categoryId == DefaultStickerLibrary.sleepCategoryId }!
    let firstRecordId = UUID()
    let secondRecordId = UUID()
    let thirdRecordId = UUID()
    let moodDate = LocalDate(year: 2026, month: 8, day: 25)
    let mixedDate = LocalDate(year: 2026, month: 8, day: 26)
    let emptyDate = LocalDate(year: 2026, month: 8, day: 27)

    appData.upsertDailyRecord(
        DailyRecord(
            id: firstRecordId,
            date: moodDate,
            stickerUsages: [
                StickerUsage(dailyRecordId: firstRecordId, stickerId: moodSticker.id, slotIndex: 0),
                StickerUsage(dailyRecordId: firstRecordId, stickerId: moodSticker.id, slotIndex: 1)
            ]
        )
    )
    appData.upsertDailyRecord(
        DailyRecord(
            id: secondRecordId,
            date: mixedDate,
            stickerUsages: [
                StickerUsage(dailyRecordId: secondRecordId, stickerId: moodSticker.id, slotIndex: 0),
                StickerUsage(dailyRecordId: secondRecordId, stickerId: secondMoodSticker.id, slotIndex: 1),
                StickerUsage(dailyRecordId: secondRecordId, stickerId: sleepSticker.id, slotIndex: 1)
            ]
        )
    )
    appData.upsertDailyRecord(
        DailyRecord(
            id: thirdRecordId,
            date: emptyDate,
            stickerUsages: []
        )
    )

    expect(
        appData.dates(containingStickerID: moodSticker.id) == Set([moodDate, mixedDate]),
        "Sticker query should return each matching LocalDate once"
    )
    expect(
        appData.dates(containingCategoryID: DefaultStickerLibrary.moodCategoryId) == Set([moodDate, mixedDate]),
        "Category query should include dates for all stickers in the category"
    )
    expect(
        appData.dates(containingCategoryID: DefaultStickerLibrary.sleepCategoryId) == Set([mixedDate]),
        "Category query should not include dates from other categories"
    )
    expect(
        appData.dates(containingStickerID: UUID()).isEmpty,
        "Unknown sticker query should return no dates"
    )

    let moodStickersByDate = appData.stickersByDate(containingCategoryID: DefaultStickerLibrary.moodCategoryId)
    expect(
        moodStickersByDate[moodDate] == [moodSticker, moodSticker],
        "Category sticker lookup should keep same-category usages for the date"
    )
    expect(
        moodStickersByDate[mixedDate] == [moodSticker, secondMoodSticker],
        "Category sticker lookup should keep same-category stickers in slot order"
    )
    expect(
        moodStickersByDate[emptyDate] == nil,
        "Category sticker lookup should skip dates without matching stickers"
    )
}

func verifyTodayStickerSearchKeepsOriginalInlineDesign() throws {
    let sourceURL = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
        .appendingPathComponent("Sources/StickerDayApp/TodayRecordView.swift")
    let source = try String(contentsOf: sourceURL, encoding: .utf8)

    guard let cardRange = source.range(of: "private var stickerPickerCard: some View"),
          let nextRange = source.range(of: "private var stickerSearch", range: cardRange.upperBound..<source.endIndex) else {
        preconditionFailure("TodayRecordView should expose stickerPickerCard and sticker search code")
    }

    let cardSource = source[cardRange.lowerBound..<nextRange.lowerBound]
    expect(
        cardSource.contains("stickerSearchField"),
        "Today sticker picker card should keep the search field inline in the original design"
    )
    expect(
        source.contains("isStickerSearchPresented") == false && source.contains("stickerSearchSheet") == false,
        "Today sticker search should not open a sheet"
    )
    expect(
        source.contains("private var stickerSearchButton") == false,
        "Today sticker search should not be a popup button"
    )
    expect(
        source.contains("stickerSlotsCard\n                            .onTapGesture") == false,
        "Sticker search keyboard dismissal should not attach tap gestures to the placed-sticker area"
    )
}

func verifyTodayStickerSearchInteractionGuards() throws {
    let sourceURL = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
        .appendingPathComponent("Sources/StickerDayApp/TodayRecordView.swift")
    let source = try String(contentsOf: sourceURL, encoding: .utf8)

    guard let searchFieldRange = source.range(of: "private var stickerSearchField: some View"),
          let contentRange = source.range(of: "@ViewBuilder\n    private var stickerLibraryContent", range: searchFieldRange.upperBound..<source.endIndex),
          let textFieldRange = source.range(of: "private struct StickerSearchTextField: UIViewRepresentable"),
          let fallbackRange = source.range(of: "#else\nprivate struct StickerSearchTextField: View", range: textFieldRange.upperBound..<source.endIndex),
          let todayViewRange = source.range(of: "struct TodayRecordView: View"),
          let diaryComposerRange = source.range(of: "private struct DiaryComposerView: View", range: todayViewRange.upperBound..<source.endIndex) else {
        preconditionFailure("TodayRecordView should expose the sticker search field and text field wrapper")
    }

    let todayViewSource = source[todayViewRange.lowerBound..<diaryComposerRange.lowerBound]
    let searchFieldSource = source[searchFieldRange.lowerBound..<contentRange.lowerBound]
    let textFieldSource = source[textFieldRange.lowerBound..<fallbackRange.lowerBound]

    expect(
        todayViewSource.contains(".ignoresSafeArea(.keyboard, edges: .bottom)") == false,
        "Today page should let the keyboard move content upward instead of opting out of keyboard avoidance"
    )
    expect(
        searchFieldSource.contains(".contentShape(Capsule())") && searchFieldSource.contains("focusStickerSearchField()"),
        "Tapping the visible sticker search capsule should focus the text field immediately"
    )
    expect(
        source.contains("scheduleStickerSearchUpdate") == false && source.contains("asyncAfter(deadline: .now() + 0.12)") == false,
        "Sticker search text should update results without an artificial delay"
    )
    expect(
        textFieldSource.contains("DispatchQueue.main.async") == false,
        "Sticker search focus should not be deferred to a later main-queue turn"
    )
    expect(
        source.contains("dismissStickerSearchKeyboardForStickerPress()"),
        "Placed sticker press handling should clear search focus before starting long-press drag"
    )
}

func verifyTodayStickerLibraryUsesFourByFourPagedGrid() throws {
    let sourceURL = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
        .appendingPathComponent("Sources/StickerDayApp/TodayRecordView.swift")
    let source = try String(contentsOf: sourceURL, encoding: .utf8)

    guard let categoryLibraryRange = source.range(of: "private var stickerCategoryLibrary: some View"),
          let searchResultsRange = source.range(of: "@ViewBuilder\n    private var stickerSearchResults", range: categoryLibraryRange.upperBound..<source.endIndex),
          let columnsRange = source.range(of: "private var stickerLibraryColumns: [GridItem]"),
          let searchStateRange = source.range(of: "private var isSearchingStickers", range: columnsRange.upperBound..<source.endIndex) else {
        preconditionFailure("TodayRecordView should expose sticker library grid sections")
    }

    let categoryLibrarySource = source[categoryLibraryRange.lowerBound..<searchResultsRange.lowerBound]
    let gridConfigSource = source[columnsRange.lowerBound..<searchStateRange.lowerBound]

    expect(
        source.contains("private let stickerLibraryPageItemLimit = 16"),
        "Sticker library should keep at most four rows of four items per page"
    )
    expect(
        gridConfigSource.contains("count: 4"),
        "Sticker library grid should display four items per row"
    )
    expect(
        gridConfigSource.contains("chunked(into: stickerLibraryPageItemLimit)"),
        "Sticker library overflow should continue into horizontally scrollable pages"
    )
    expect(
        categoryLibrarySource.contains("LazyVGrid(columns: stickerLibraryColumns"),
        "Sticker category library should use the four-column paged grid"
    )
    expect(
        source.contains("stickerSearchResultPages") && source.contains("LazyVGrid(columns: stickerLibraryColumns"),
        "Sticker search results should keep the same four-column paged grid"
    )
}

do {
    verifyLocalDateUsesCalendarDay()
    try verifyDailyRecordCodableRoundTrip()
    verifyDefaultStickerLibraryReferences()
    verifyFutureBackendFieldsStayOptional()
    try verifyLocalJSONStoreRestoresTodayRecord()
    verifyStickerDistributionQueriesUseLocalDates()
    try verifyTodayStickerSearchKeepsOriginalInlineDesign()
    try verifyTodayStickerSearchInteractionGuards()
    try verifyTodayStickerLibraryUsesFourByFourPagedGrid()
    print("StickerDayModelSmokeTests passed")
} catch {
    fatalError("StickerDayModelSmokeTests failed: \(error)")
}
