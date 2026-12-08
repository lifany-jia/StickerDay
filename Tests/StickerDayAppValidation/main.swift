import Foundation
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers
import StickerDayModels
import os

// Compile alongside TodayRecordViewModel.swift and StatsViewModel.swift.
@main
struct ViewModelChecks {
    @MainActor
    static func main() async throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("StickerDayValidation-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        let date = LocalDate(year: 2026, month: 11, day: 3)
        let store = LocalJSONStore(fileURL: directory.appendingPathComponent("records.json"))
        let model = TodayRecordViewModel(store: store, today: date)
        let sticker = model.stickers[0]
        model.chooseSticker(sticker)
        model.addDiaryEntry(text: "本地保存验证")
        let restored = TodayRecordViewModel(store: store, today: date)
        try check(restored.slots[0].sticker?.id == sticker.id, "贴纸应在重新打开后恢复")
        try check(restored.diaryEntries.first?.text == "本地保存验证", "日记应在重新打开后恢复")
        let beforeSave = try store.load().dailyRecord(for: date)!
        restored.autoSaveTodayRecord()
        let afterSave = try store.load().dailyRecord(for: date)!
        try check(afterSave.createdAt == beforeSave.createdAt, "再次保存应保留记录创建时间")
        try check(afterSave.stickerUsages.first?.id == beforeSave.stickerUsages.first?.id, "未改变的贴纸使用 ID 应稳定")
        let stats = StatsViewModel(store: store, today: date)
        stats.selectCategory(stats.categories.first { $0.id == sticker.categoryId }!)
        try check(stats.isMarked(date), "统计页应回显保存日期")
        try check(stats.recordDetail(on: date)?.record.diaryEntries.count == 1, "日期详情应包含日记")
        var diaryData = try store.load()
        let historicalDate = LocalDate(year: 2026, month: 9, day: 12)
        let historicalID = UUID()
        diaryData.upsertDailyRecord(DailyRecord(id: historicalID, date: historicalDate,
            diaryEntries: [DiaryEntry(dailyRecordId: historicalID, text: "只有日记的历史月份")]))
        try store.save(diaryData)
        stats.reload()
        try check(stats.displayMonths.contains { $0.year == 2026 && $0.month == 9 }, "纯日记历史月份应可访问")
        try check(stats.hasDiary(on: historicalDate), "纯日记日期应有标记")
        restored.isEditingDiary = true
        let nextDay = Calendar.current.date(from: DateComponents(year: 2026, month: 11, day: 4))!
        restored.refreshForNewCalendarDay(now: nextDay)
        try check(restored.currentDate == date, "编辑期间跨午夜不应切换日记所属日期")
        restored.isEditingDiary = false
        restored.refreshForNewCalendarDay(now: nextDay)
        try check(restored.currentDate.day == 4, "退出编辑后可正常跟随新日期")

        let libraryStore = LocalJSONStore(fileURL: directory.appendingPathComponent("library.json"))
        let library = TodayRecordViewModel(store: libraryStore, today: date)
        let group = library.stickerCategoryGroups[0]
        let used = group.stickers[0]
        let cover = group.stickers[1]
        library.chooseSticker(used)
        try library.editLibrary { data in
            let categoryIndex = data.categories.firstIndex { $0.id == group.id }!
            data.categories[categoryIndex].name = "日常心情"
            data.categories[categoryIndex].coverStickerID = cover.id
            let stickerIndex = data.stickers.firstIndex { $0.id == used.id }!
            data.stickers[stickerIndex].isRemovedFromLibrary = true
        }
        let reopened = TodayRecordViewModel(store: libraryStore, today: date)
        let edited = reopened.stickerCategoryGroups.first { $0.id == group.id }
        try check(edited?.category.name == "日常心情" && edited?.coverSticker?.id == cover.id, "重启应保留分类名和主页封面")
        try check(!reopened.stickers.contains { $0.id == used.id }, "已移除贴纸应退出选择库")
        try check(reopened.slots[0].sticker?.id == used.id, "历史记录应保留已移除贴纸")

        let corruptStore = LocalJSONStore(fileURL: directory.appendingPathComponent("corrupt.json"))
        let original = Data("{ damaged json".utf8)
        try original.write(to: corruptStore.fileURL)
        let corruptModel = TodayRecordViewModel(store: corruptStore, today: date)
        try check(try Data(contentsOf: corruptStore.fileURL) == original, "读取失败不应覆盖原文件")
        try check(corruptModel.saveMessage != nil, "读取失败应提示用户")
        corruptModel.dismissSaveMessage()
        corruptModel.addDiaryEntry(text: "不应覆盖原文件")
        corruptModel.selectDateOffsetByDays(-1)
        corruptModel.autoSaveTodayRecord()
        try check(corruptModel.currentDate == date, "保存受保护时不应切换日期而丢弃编辑状态")
        try check(try Data(contentsOf: corruptStore.fileURL) == original, "读取失败后自动保存仍不应覆盖原文件")
        try check(corruptModel.saveMessage != nil, "写入受保护时应提示用户")

        let blockedStore = LocalJSONStore(fileURL: directory.appendingPathComponent("blocked.json"))
        let blockedModel = TodayRecordViewModel(store: blockedStore, today: date)
        try FileManager.default.removeItem(at: blockedStore.fileURL)
        try FileManager.default.createDirectory(at: blockedStore.fileURL, withIntermediateDirectories: false)
        try check(!blockedModel.addDiaryEntry(text: "失败后重试"), "写入失败必须返回失败结果")
        try check(blockedModel.saveMessage != nil, "自动保存失败应提示用户")
        try check(blockedModel.diaryEntries.isEmpty, "失败的新增不应伪装成已保存条目")
        blockedModel.selectDateOffsetByDays(-1)
        try check(blockedModel.currentDate == date, "写入失败时不应切换日期")
        try FileManager.default.removeItem(at: blockedStore.fileURL)
        try check(blockedModel.addDiaryEntry(text: "失败后重试"), "存储恢复后应能重试保存")
        try check(blockedModel.diaryEntries.count == 1, "重试保存不应产生重复日记")
        let savedEntry = blockedModel.diaryEntries[0]
        try FileManager.default.removeItem(at: blockedStore.fileURL)
        try FileManager.default.createDirectory(at: blockedStore.fileURL, withIntermediateDirectories: false)
        try check(!blockedModel.updateDiaryEntry(id: savedEntry.id, text: "未保存的修改"), "编辑保存失败应返回失败")
        try check(blockedModel.diaryEntries[0].text == savedEntry.text, "失败的修改不应覆盖已保存正文")

        let labels = SubjectSelectionMap(width: 3, height: 2, labels: [1, 0, 2, 1, 2, 2])
        try check(labels.instanceID(normalizedX: 0, normalizedY: 0) == 1, "照片左上应对应标签左上")
        try check(labels.instanceID(normalizedX: 1, normalizedY: 1) == 2, "右下边界不能越界")
        try check(labels.instanceID(normalizedX: 0.5, normalizedY: 0.1) == nil, "背景不应选中全部主体")
        try check(labels.instanceID(normalizedX: -0.1, normalizedY: 0.5) == nil, "留白区域不能命中主体")
        try check(labels.instanceID(normalizedX: .nan, normalizedY: 0.5) == nil, "非法坐标不能命中主体")
        try check(SubjectSelectionMap(width: 3, height: 2, labels: [1]).instanceID(normalizedX: 0, normalizedY: 0) == nil,
                  "错误尺寸的标签图不能越界")

        let png = Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+aJ1sAAAAASUVORK5CYII=")!
        let customStore = LocalJSONStore(fileURL: directory.appendingPathComponent("custom.json"))
        let customModel = TodayRecordViewModel(store: customStore, today: date)
        try check(!(await customModel.addCustomSticker(pngData: Data("invalid".utf8), name: "无效图片")), "无效图片不能入库")
        try check(await customModel.addCustomSticker(pngData: png, name: " 开心 "), "自定义贴纸应能保存")
        let custom = customModel.stickers.first { !$0.isBuiltIn }!
        try check(custom.name == "开心" && custom.kind == .customImage, "名字应清理空白，类型应为自定义图片")
        try check(custom.categoryId == LocalAppData.customStickerCategoryID, "默认保存应归入我的贴纸")
        let assets = LocalStickerAssetStore(directoryURL: directory.appendingPathComponent("StickerAssets"))
        try check(assets.fileURL(for: "../records.json") == nil, "不能通过图片路径越过资产目录")
        try check(assets.fileURL(for: "/tmp/\(custom.value)") == nil, "不能接受绝对路径")
        try check(try Data(contentsOf: assets.fileURL(for: custom.value)!) == png, "PNG 应保存为独立本地文件")
        customModel.chooseSticker(custom)
        customModel.addDiaryEntry(text: "旧版日记")
        // The previous version stored only built-in categories and the fixed custom category.
        let legacyData = try customStore.load()
        let customReload = TodayRecordViewModel(store: customStore, today: date)
        try check(customReload.stickers.filter { !$0.isBuiltIn }.count == 1, "刷新内置库不能覆盖或复制用户贴纸")
        try check(customReload.slots[0].sticker?.id == custom.id, "与内置贴纸同名时也不能错误迁移用户贴纸")
        try check(try customStore.load().dailyRecord(for: date) == legacyData.dailyRecord(for: date),
                  "重载旧数据应保留日记和贴纸引用")
        let customStats = StatsViewModel(store: customStore, today: date)
        customStats.selectCategory(customStats.categories.first { $0.id == LocalAppData.customStickerCategoryID }!)
        try check(customStats.stickers(on: date).first?.id == custom.id, "统计页应能回显用户贴纸")
        let beforeFailure = customReload.stickers.count
        let originalJSON = try Data(contentsOf: customStore.fileURL)
        let originalRecord = try customStore.load().dailyRecord(for: date)
        let writeAttempts = OSAllocatedUnfairLock(initialState: 0)
        let newCategory = CustomStickerDestination.newCategory("  Weekend  ")
        let failedSave = await customReload.addCustomSticker(
            pngData: png, name: "周末", destination: newCategory
        ) { pendingData in
            // Fail the JSON writer only after verifying that the new PNG is on disk.
            guard let newSticker = pendingData.stickers.last(where: { !$0.isBuiltIn && $0.id != custom.id }),
                  let newPNG = assets.fileURL(for: newSticker.value) else {
                preconditionFailure("待写入的 JSON 应包含新贴纸及其 PNG 文件名")
            }
            do {
                try check(try Data(contentsOf: newPNG) == png, "写入 JSON 前，新 PNG 应已落盘")
                try check(pendingData.dailyRecord(for: date)?.stickerUsages.first?.stickerId == custom.id,
                          "同一次提交应包含当前记录")
                try check(pendingData.categories.contains { $0.id == newSticker.categoryId && $0.name == "Weekend" },
                          "新分类和贴纸应在同一次 JSON 写入中提交")
            } catch {
                preconditionFailure("回滚测试未到达预期的写入阶段：\(error.localizedDescription)")
            }
            writeAttempts.withLock { $0 += 1 }
            throw CocoaError(.fileWriteNoPermission)
        }
        try check(writeAttempts.withLock { $0 } == 1, "PNG 落盘后应尝试一次 JSON 写入")
        try check(!failedSave, "存储失败应阻止贴纸入库")
        try check(customReload.stickers.count == beforeFailure, "入库失败不能残留伪成功条目")
        try check(!customReload.categories.contains { $0.name == "Weekend" }, "入库失败不能留下新分类")
        try check(customReload.saveMessage == "贴纸保存失败，请重试。", "回滚成功应提供可重试提示")
        try check(try FileManager.default.contentsOfDirectory(atPath: assets.directoryURL.path) == [custom.value],
                  "回滚应只删除新 PNG")
        try check(try Data(contentsOf: customStore.fileURL) == originalJSON, "失败后原 JSON 应逐字节保留")
        let dataAfterFailure = try customStore.load()
        try check(dataAfterFailure.dailyRecord(for: date) == originalRecord, "失败后记录及其时间应保持原样")
        try check(dataAfterFailure.stickers.contains { $0.id == custom.id && $0.value == custom.value },
                  "原 JSON 中的已有贴纸应仍可读取")
        try check(try Data(contentsOf: assets.fileURL(for: custom.value)!) == png, "已有贴纸 PNG 应仍可读取")

        try check(await customReload.addCustomSticker(pngData: png, name: "周末", destination: newCategory),
                  "写入失败后应能重试并提交新分类")
        let weekend = customReload.categories.first { $0.name == "Weekend" }!
        let weekendSticker = customReload.stickers.first { $0.categoryId == weekend.id }!
        try check(weekendSticker.kind == .customImage && !weekendSticker.isBuiltIn, "新分类中的图片应保留自定义类型")
        customStats.reload()
        try check(customStats.categories.contains { $0.id == weekend.id && $0.name == weekend.name },
                  "统计页重新载入后应能选择新分类")
        customStats.selectCategory(weekend)
        try check(!customStats.isMarked(date), "从未使用的新分类不应标记日期")
        customReload.chooseSticker(weekendSticker)
        customStats.reload()
        try check(customStats.stickers(on: date).map(\.id) == [weekendSticker.id], "统计应按新分类回显贴纸")

        let categoryReload = TodayRecordViewModel(store: customStore, today: date)
        try check(categoryReload.categories.filter { $0.name == "Weekend" }.map(\.id) == [weekend.id],
                  "重载应保留唯一的新分类 ID")
        try check(categoryReload.slots.contains { $0.sticker?.id == weekendSticker.id }, "重载应恢复新分类贴纸")
        try check(try Data(contentsOf: assets.fileURL(for: weekendSticker.value)!) == png, "重载后新贴纸 PNG 应可读取")
        let beforeInvalid = try Data(contentsOf: customStore.fileURL)
        for invalidName in ["  \n ", " 心情 ", "我的贴纸", " weekend "] {
            try check(!(await categoryReload.addCustomSticker(
                pngData: png, name: "无效分类", destination: .newCategory(invalidName)
            )), "空白或重复分类名不应保存")
        }
        try check(try Data(contentsOf: customStore.fileURL) == beforeInvalid, "校验失败不能改写数据")
        try check(await categoryReload.addCustomSticker(
            pngData: png, name: "第二枚周末贴纸", destination: .existing(weekend.id)
        ), "应能选择已有自建分类")
        let sleepCategoryID = DefaultStickerLibrary.sleepCategoryId
        try check(await categoryReload.addCustomSticker(
            pngData: png, name: "自定义睡眠", destination: .existing(sleepCategoryID)
        ), "应能选择内置分类")
        let finalData = try customStore.load()
        try check(finalData.stickers(inCategoryID: weekend.id).count == 2, "已有自建分类应能保存多枚贴纸")
        try check(finalData.stickers(inCategoryID: sleepCategoryID).last?.kind == .customImage,
                  "内置分类应能回显新增的图片贴纸")
        let namingModel = TodayRecordViewModel(store: LocalJSONStore(fileURL: directory
            .appendingPathComponent("names/records.json")), today: date)
        try check(await namingModel.addCustomSticker(pngData: png, name: String(repeating: "中文🙂", count: 20)),
                  "中文长名称应能在确认后保存")
        try check(namingModel.stickers.last(where: { !$0.isBuiltIn })?.name.count == 40,
                  "名称只在保存时限制长度，不干预键盘组词")
        try check(await namingModel.addCustomSticker(pngData: png, name: "  \n "), "空白名称仍应允许保存")
        try check(namingModel.stickers.last(where: { !$0.isBuiltIn })?.name == "拍照贴纸",
                  "空白名称应使用默认值")
        let context = CGContext(data: nil, width: 80, height: 60, bitsPerComponent: 8, bytesPerRow: 80 * 4,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.setFillColor(CGColor(red: 0.9, green: 0.1, blue: 0.1, alpha: 1))
        context.fill(CGRect(x: 20, y: 15, width: 40, height: 30))
        let processor = StickerPhotoProcessor()
        try await verifyManualEdit(processor: processor, directory: directory, date: date)
        let orientationData = NSMutableData()
        let destination = CGImageDestinationCreateWithData(orientationData, UTType.tiff.identifier as CFString, 1, nil)!
        CGImageDestinationAddImage(destination, context.makeImage()!, [kCGImagePropertyOrientation: 6] as CFDictionary)
        try check(CGImageDestinationFinalize(destination), "方向测试图片应能编码")
        let normalizedPhoto = try await processor.preparePhoto(data: orientationData as Data)
        try check(normalizedPhoto.width == 60 && normalizedPhoto.height == 80,
                  "相册照片的 EXIF 方向必须在预览和识别前统一修正")
        let outlined = try await processor.outlinedSticker(from: context.makeImage()!)
        let preparedPNG = try await processor.encodedPNG(from: outlined)
        let pngSource = CGImageSourceCreateWithData(preparedPNG as CFData, nil)
        try check(pngSource.flatMap { CGImageSourceCreateImageAtIndex($0, 0, nil) }?.width == outlined.width,
                  "后台预编码 PNG 必须能直接解码保存，按钮无需再次压缩图片")
        let outputContext = CGContext(data: nil, width: outlined.width, height: outlined.height,
            bitsPerComponent: 8, bytesPerRow: outlined.width * 4, space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        outputContext.draw(outlined, in: CGRect(x: 0, y: 0, width: outlined.width, height: outlined.height))
        let outputBytes = outputContext.data!.assumingMemoryBound(to: UInt8.self)
        try check(outputBytes[3] == 0, "描边后的角落必须保持透明，不能变成白色矩形")
        var hasWhiteEdge = false
        var hasOriginalSubject = false
        var whitePixelCount = 0
        var hasInkEdge = false
        for pixel in 0..<(outlined.width * outlined.height) {
            let offset = pixel * 4
            if outputBytes[offset + 3] > 240 {
                if outputBytes[offset] > 240 && outputBytes[offset + 1] > 240 && outputBytes[offset + 2] > 240 {
                    hasWhiteEdge = true
                    whitePixelCount += 1
                }
                if outputBytes[offset] > 150 && outputBytes[offset + 1] < 80 { hasOriginalSubject = true }
            }
            if outputBytes[offset + 3] > 40 && outputBytes[offset] < 150,
               outputBytes[offset + 1] > 15,
               outputBytes[offset] > outputBytes[offset + 1], outputBytes[offset + 1] > outputBytes[offset + 2] {
                hasInkEdge = true
            }
        }
        try check(hasWhiteEdge && hasOriginalSubject, "白边与原始主体像素都应保留")
        try check(whitePixelCount > 250, "模切白边应明显加粗，不能退回细白线")
        try check(hasInkEdge, "白边外围应保留细深色边缘")
        try check(max(outlined.width, outlined.height) <= 768, "贴纸尺寸应有上限")
        print("StickerDay view model validation passed")
    }

    @MainActor
    private static func verifyManualEdit(processor: StickerPhotoProcessor, directory: URL, date: LocalDate) async throws {
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let rgba = CGImageAlphaInfo.premultipliedLast.rawValue
        let source = CGContext(data: nil, width: 40, height: 80, bitsPerComponent: 8, bytesPerRow: 160,
                               space: colorSpace, bitmapInfo: rgba)!
        source.setFillColor(CGColor(red: 1, green: 0, blue: 0, alpha: 1))
        source.fill(CGRect(x: 8, y: 52, width: 24, height: 18))
        source.setFillColor(CGColor(red: 0, green: 0, blue: 1, alpha: 1))
        source.fill(CGRect(x: 8, y: 8, width: 24, height: 18))
        let base = source.makeImage()!
        let draft = try StickerEditMask(base: base, previous: nil)
        let top = CGPoint(x: 20, y: 18)
        draft.paint(from: top, to: top, diameter: 46, restore: false)
        let accepted = try draft.snapshot()
        let edited = try await processor.editedSticker(base: base, mask: accepted)
        try check(edited.height < 40, "擦除上方主体后应按剩余主体裁边")
        let pixel = CGContext(data: nil, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                              space: colorSpace, bitmapInfo: rgba)!
        pixel.draw(edited, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        let channels = pixel.data!.assumingMemoryBound(to: UInt8.self)
        try check(channels[2] > channels[0], "屏幕上方的笔迹应擦掉红色并留下下方蓝色")

        let reopened = try StickerEditMask(base: base, previous: accepted)
        reopened.paint(from: top, to: top, diameter: 46, restore: true)
        let restored = try await processor.editedSticker(base: base, mask: reopened.snapshot())
        try check(restored.height > edited.height, "恢复应找回第一次擦掉的主体")
        try check(try await processor.editedSticker(base: base, mask: accepted).height == edited.height,
                  "取消编辑草稿不能污染已采用的遮罩")
        reopened.paint(from: .zero, to: CGPoint(x: 40, y: 80), diameter: 200, restore: false)
        do {
            _ = try await processor.editedSticker(base: base, mask: reopened.snapshot())
            try check(false, "全透明贴纸不应允许完成")
        } catch StickerEditError.empty {}
        reopened.reset()
        try check(reopened.isAutomatic, "重置后应采用原自动预览和 PNG")

        let png = try await processor.encodedPNG(from: edited)
        let store = LocalJSONStore(fileURL: directory.appendingPathComponent("edited/records.json"))
        let model = TodayRecordViewModel(store: store, today: date)
        try check(await model.addCustomSticker(pngData: png, name: "手动修整"), "修整成品应可保存")
        let reload = TodayRecordViewModel(store: store, today: date)
        let sticker = reload.stickers.first { $0.name == "手动修整" }!
        let file = store.fileURL.deletingLastPathComponent().appendingPathComponent("StickerAssets")
            .appendingPathComponent(sticker.value)
        try check(try Data(contentsOf: file) == png, "重新加载应找到同一份修整后的 PNG")
    }

    private static func check(_ condition: Bool, _ message: String) throws {
        if !condition {
            throw NSError(domain: "StickerDayValidation", code: 1,
                          userInfo: [NSLocalizedDescriptionKey: message])
        }
    }
}
