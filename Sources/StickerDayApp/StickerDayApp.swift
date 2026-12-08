import SwiftUI
import StickerDayModels

#if os(iOS)
import UIKit
#endif

@main
struct StickerDayApp: App {
    init() {
        AppFonts.registerCustomFonts()
    }

    var body: some Scene {
        WindowGroup {
            #if DEBUG && os(iOS)
            if ProcessInfo.processInfo.arguments.contains("--preview-launch-screen") {
                LaunchScreenPreview().ignoresSafeArea()
            } else if ProcessInfo.processInfo.arguments.contains("--validate-photo-stickers") {
                PhotoStickerValidationView()
            } else {
                AppRootView()
            }
            #else
            AppRootView()
            #endif
        }
    }
}

#if DEBUG && os(iOS)
import StickerDayModels

// Deterministic, app-owned fixture. Never reads camera photos or the user's JSON.
private struct PhotoStickerValidationView: View {
    @State private var status = "正在验证设备端贴纸链路…"

    var body: some View {
        VStack(spacing: 20) {
            Text("拍照贴纸 · 开发验证").font(.title2)
            Text(status).font(.body)
        }
        .padding(24)
        .task { await validate() }
    }

    @MainActor
    private func validate() async {
        let manager = FileManager.default
        let reportDirectory = manager.temporaryDirectory.appendingPathComponent("StickerDayPhotoValidation", isDirectory: true)
        let fixtureDirectory = manager.temporaryDirectory.appendingPathComponent("StickerDayPhotoFixture-\(UUID().uuidString)", isDirectory: true)
        let reportURL = reportDirectory.appendingPathComponent("report.json")
        var report: [String: Any] = ["status": "running", "fixture": "two bundled logo illustrations; not a camera photograph"]
        func writeReport() {
            if let data = try? JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys]) {
                try? manager.createDirectory(at: reportDirectory, withIntermediateDirectories: true)
                try? data.write(to: reportURL, options: .atomic)
            }
        }
        writeReport()
        defer { try? manager.removeItem(at: fixtureDirectory) }
        do {
            guard let logo = UIImage(named: "BrandMark") else { throw StickerPhotoError.unreadablePhoto }
            let format = UIGraphicsImageRendererFormat()
            format.scale = 1
            format.opaque = true
            let fixture = UIGraphicsImageRenderer(size: CGSize(width: 800, height: 600), format: format).image { context in
                UIColor(white: 0.9, alpha: 1).setFill()
                context.fill(CGRect(x: 0, y: 0, width: 800, height: 600))
                logo.draw(in: CGRect(x: 80, y: 140, width: 250, height: 250))
                logo.draw(in: CGRect(x: 480, y: 140, width: 250, height: 250))
            }
            guard let source = fixture.jpegData(compressionQuality: 0.9) else { throw StickerPhotoError.unreadablePhoto }
            let processor = StickerPhotoProcessor()
            let analysis = try await processor.analyze(data: source)
            report["candidateCount"] = analysis.candidates.count
            let tappedID = await processor.subject(at: CGPoint(x: 205.0 / 800.0, y: 265.0 / 600.0))
            guard let tappedID, analysis.candidates.contains(where: { $0.id == tappedID }) else {
                throw StickerPhotoError.unavailableSubject
            }
            report["photoTapHit"] = true
            let output = try await processor.makeSticker(subjectID: tappedID)
            guard max(output.width, output.height) <= 768,
                  output.height > 0 else {
                throw StickerPhotoError.renderFailed
            }
            let png = try await processor.encodedPNG(from: output)
            guard UIImage(data: png) != nil else { throw StickerPhotoError.renderFailed }
            report["outputWidth"] = output.width
            report["outputHeight"] = output.height
            report["pngDecoded"] = true
            let store = LocalJSONStore(fileURL: fixtureDirectory.appendingPathComponent("records.json"))
            let today = LocalDate.today()
            let model = TodayRecordViewModel(store: store, today: today)
            guard await model.addCustomSticker(pngData: png, name: "设备端验证贴纸"),
                  let sticker = model.stickers.first(where: { !$0.isBuiltIn }) else {
                throw CocoaError(.fileWriteUnknown)
            }
            model.chooseSticker(sticker)
            let restored = TodayRecordViewModel(store: store, today: today)
            guard restored.slots.first?.sticker?.id == sticker.id else { throw CocoaError(.fileReadCorruptFile) }
            let stats = StatsViewModel(store: store, today: today)
            guard let category = stats.categories.first(where: { $0.id == LocalAppData.customStickerCategoryID }) else {
                throw CocoaError(.fileReadCorruptFile)
            }
            stats.selectCategory(category)
            guard stats.stickers(on: today).first?.id == sticker.id else { throw CocoaError(.fileReadCorruptFile) }
            report["libraryReloaded"] = true
            report["todayRestored"] = true
            report["statsRestored"] = true
            report["status"] = "passed"
            status = "设备端主体识别、点选、PNG 保存及重载通过。实拍效果仍需手动验收。"
        } catch {
            report["status"] = "failed"
            report["error"] = String(describing: error)
            status = "验证失败：\(error.localizedDescription)"
        }
        writeReport()
    }
}

// Preview the actual system storyboard without slowing normal startup.
private struct LaunchScreenPreview: UIViewControllerRepresentable {
    func makeUIViewController(context: Context) -> UIViewController {
        UIStoryboard(name: "LaunchScreen", bundle: .main).instantiateInitialViewController()!
    }

    func updateUIViewController(_ uiViewController: UIViewController, context: Context) {}
}
#endif

private struct AppRootView: View {
    @StateObject private var library = TodayRecordViewModel()
    @State private var selectedTab = 0

    var body: some View {
        TabView(selection: $selectedTab) {
            TodayRecordView(viewModel: library)
                .tabItem {
                    Label("今日", systemImage: "circle.grid.2x2.fill")
                }
                .tag(0)

            NavigationStack {
                StatsView(viewModel: StatsViewModel())
            }
            .tabItem {
                Label("统计", systemImage: "calendar")
            }
            .tag(1)

            DiaryProfileView(library: library) { selectedTab = 0 }
                .tabItem { Label("我的", systemImage: "person.crop.circle") }
                .tag(2)
        }
        .tint(Color(red: 0.92, green: 0.52, blue: 0.40))
        .minimizeTabBarOnScrollDown()
    }
}

struct PaperBackground: View {
    var body: some View {
        Image("PaperBackground")
            .resizable()
            .scaledToFill()
            .overlay(Color(red: 1.0, green: 0.96, blue: 0.88).opacity(0.18))
            .ignoresSafeArea(.all)
            .ignoresSafeArea(.keyboard, edges: .bottom)
    }
}

private extension View {
    @ViewBuilder
    func minimizeTabBarOnScrollDown() -> some View {
        #if os(iOS)
        if #available(iOS 26.0, *) {
            self.tabBarMinimizeBehavior(.onScrollDown)
        } else {
            self
        }
        #else
        self
        #endif
    }
}

private struct DiaryProfileView: View {
    @ObservedObject var library: TodayRecordViewModel
    let openToday: () -> Void
    @State private var data = LocalAppData()
    @AppStorage("profile.name") private var nickname = "贴纸日记家"
    @AppStorage("profile.avatarSticker") private var avatarID = ""
    @AppStorage("diary.largeReadingText") private var largeReadingText = false
    @State private var loadFailed = false

    private struct Page: Identifiable {
        let date: LocalDate
        let entry: DiaryEntry
        var id: UUID { entry.id }
        var month: String { "\(date.year)年\(date.month)月" }
        var dateLabel: String { "\(month)\(date.day)日" }
    }

    private var pages: [Page] {
        data.dailyRecords.flatMap { record in
            record.diaryEntries.map { Page(date: record.date, entry: $0) }
        }.sorted {
            if $0.date != $1.date { return $0.date > $1.date }
            return $0.entry.createdAt > $1.entry.createdAt
        }
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    NavigationLink {
                        ProfileEditor(name: nickname, avatarID: avatarID, data: data) { name, avatar in
                            nickname = name
                            avatarID = avatar
                        }.profileInterior()
                    } label: {
                        HStack(spacing: 16) {
                            ProfileAvatar(sticker: data.stickers.first { $0.id.uuidString == avatarID })
                            VStack(alignment: .leading, spacing: 5) {
                                Text(verbatim: nickname).font(.title2.bold())
                                Text("编辑个人资料").font(.subheadline).foregroundStyle(.secondary)
                            }
                        }
                        .padding(.vertical, 8)
                    }
                }
                Section {
                    NavigationLink {
                        Group {
                            if loadFailed { readError } else { LibraryCategories(model: library) }
                        }.profileInterior()
                    } label: { Label("贴纸库", systemImage: "square.grid.2x2") }
                    NavigationLink {
                        diaryList.profileInterior()
                    } label: { Label("全部日记", systemImage: "book.pages") }
                }
                Section {
                    NavigationLink {
                        Form {
                            Section("日记阅读") {
                                Toggle("放大正文字号", isOn: $largeReadingText)
                            }
                        }
                        .navigationTitle("设置").profileInterior()
                    } label: { Label("设置", systemImage: "gearshape") }
                }
            }
            .scrollContentBackground(.hidden)
            .background { PaperBackground().ignoresSafeArea() }
            #if os(iOS)
            .hideProfileBottomScrollEffect()
            .toolbarBackground(.hidden, for: .tabBar)
            #endif
            .onAppear(perform: reload)
            .navigationTitle("我的")
        }
    }

    private var readError: some View {
        VStack {
            Text("暂时无法读取本机记录")
            Button("重新读取", action: reload)
        }
    }

    private var diaryList: some View {
        let entries = pages
        let groups = Dictionary(grouping: entries, by: \.month)
        let months = entries.reduce(into: [String]()) { months, page in
            if months.last != page.month { months.append(page.month) }
        }
        return List {
            if loadFailed {
                readError
            } else if entries.isEmpty {
                Button("写下第一篇日记", action: openToday)
            } else {
                ForEach(months, id: \.self) { month in
                    Section(month) {
                        ForEach(groups[month] ?? []) { row($0) }
                    }
                }
            }
        }
        .scrollContentBackground(.hidden)
        .background { PaperBackground().ignoresSafeArea() }
        .navigationTitle("全部日记")
    }

    private func row(_ page: Page) -> some View {
        NavigationLink {
            ScrollView {
                Text(verbatim: page.entry.text)
                    .font(largeReadingText ? .title2 : .body)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding()
                    .textSelection(.enabled)
            }
            .background { PaperBackground().ignoresSafeArea() }
            .navigationTitle(page.dateLabel).profileInterior()
        } label: {
            VStack(alignment: .leading, spacing: 6) {
                Text(page.dateLabel).font(.caption).foregroundStyle(.secondary)
                Text(verbatim: page.entry.text).lineLimit(2)
            }
            .padding(.vertical, 4)
        }
    }

    private func reload() {
        do {
            var saved = try LocalJSONStore.defaultStore().load()
            saved.refreshBuiltInStickerLibrary()
            data = saved
            loadFailed = false
        } catch {
            loadFailed = true
        }
    }
}

private struct ProfileAvatar: View {
    let sticker: Sticker?

    var body: some View {
        ZStack {
            Circle().fill(Color.orange.opacity(0.14))
            if let sticker {
                ProfileStickerImage(sticker: sticker)
                    .padding(9)
            } else {
                Image(systemName: "person.fill")
                    .font(.title)
                    .foregroundStyle(.brown)
            }
        }
        .frame(width: 68, height: 68)
        .accessibilityHidden(true)
    }
}

private struct ProfileStickerImage: View {
    let sticker: Sticker

    var body: some View {
        switch sticker.kind {
        case .emoji: Text(sticker.value).font(.largeTitle)
        case .symbol: Image(systemName: sticker.value).resizable().scaledToFit()
        case .builtInAsset: Image(sticker.value).resizable().scaledToFit()
        case .customImage: CustomStickerArtwork(sticker: sticker, size: 48)
        }
    }
}

private struct ProfileEditor: View {
    @Environment(\.dismiss) private var dismiss
    @State var name: String
    @State var avatarID: String
    let data: LocalAppData
    let save: (String, String) -> Void

    var body: some View {
        Form {
            Section {
                NavigationLink {
                    ProfileStickerLibrary(data: data) { sticker in avatarID = sticker.id.uuidString }.profileInterior()
                } label: {
                    HStack {
                        ProfileAvatar(sticker: data.stickers.first { $0.id.uuidString == avatarID })
                        Text("更换头像")
                    }
                }
                LabeledContent("昵称") {
                    TextField("输入昵称", text: $name).multilineTextAlignment(.trailing)
                }
            }
        }
        .navigationTitle("个人资料")
        .toolbar {
            Button("保存") {
                save(name.trimmingCharacters(in: .whitespacesAndNewlines), avatarID)
                dismiss()
            }
            .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }
    }
}

private struct ProfileStickerLibrary: View {
    @Environment(\.dismiss) private var dismiss
    let data: LocalAppData
    var select: ((Sticker) -> Void)? = nil

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 20) {
                ForEach(data.categories.sorted { $0.sortOrder < $1.sortOrder }) { category in
                    let stickers = data.stickers(in: category).filter { $0.isRemovedFromLibrary != true }
                    if !stickers.isEmpty {
                        Text(category.name).font(.headline)
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 80))], spacing: 16) {
                            ForEach(stickers) { sticker in
                                let tile = VStack {
                                    ProfileStickerImage(sticker: sticker).frame(width: 48, height: 48)
                                    Text(sticker.name).font(.caption)
                                }
                                if let select {
                                    Button { select(sticker); dismiss() } label: { tile }
                                        .buttonStyle(.plain)
                                } else {
                                    tile
                                }
                            }
                        }
                    }
                }
            }
            .padding()
        }
        .background { PaperBackground().ignoresSafeArea() }
        .navigationTitle(select == nil ? "贴纸库" : "选择头像")
    }
}

private extension View {
    #if os(iOS)
    @ViewBuilder
    func hideProfileBottomScrollEffect() -> some View {
        if #available(iOS 26.0, *) {
            scrollEdgeEffectHidden(for: .bottom)
        } else {
            self
        }
    }
    #endif

    func profileInterior() -> some View {
        scrollContentBackground(.hidden)
            .background { PaperBackground().ignoresSafeArea() }
            #if os(iOS)
            .hideProfileBottomScrollEffect()
            .toolbar(.hidden, for: .tabBar)
            #endif
    }
}

private struct LibraryCategories: View {
    @ObservedObject var model: TodayRecordViewModel

    var body: some View {
        List(model.categories) { category in
            let stickers = model.stickers.filter { $0.categoryId == category.id }
            NavigationLink {
                CategoryManager(model: model, categoryID: category.id).profileInterior()
            } label: {
                HStack {
                    if let cover = stickers.first(where: { $0.id == category.coverStickerID }) ?? stickers.first {
                        ProfileStickerImage(sticker: cover).frame(width: 44, height: 44)
                    } else {
                        Image(systemName: "square.dashed").frame(width: 44, height: 44)
                    }
                    Text(category.name)
                    Spacer()
                    Text("\(stickers.count)").foregroundStyle(.secondary)
                }
            }
        }
        .navigationTitle("贴纸库")
    }
}

private struct CategoryManager: View {
    @ObservedObject var model: TodayRecordViewModel
    let categoryID: UUID
    @State private var search = ""
    @State private var name = ""
    @State private var renameID: UUID?
    @State private var renaming = false
    @State private var removal: Sticker?
    @State private var adding = false
    @State private var error: String?

    private var category: StickerCategory? { model.categories.first { $0.id == categoryID } }
    private var members: [Sticker] { model.stickers.filter { $0.categoryId == categoryID } }

    var body: some View {
        List {
            ForEach(members.filter { search.isEmpty || $0.name.localizedCaseInsensitiveContains(search) }) { sticker in
                HStack {
                    ProfileStickerImage(sticker: sticker).frame(width: 48, height: 48)
                    Text(sticker.name)
                    Spacer()
                    if sticker.id == (category?.coverStickerID ?? members.first?.id) {
                        Text("主页封面").font(.caption).foregroundStyle(.secondary)
                    }
                    Menu {
                        Button("设为主页封面") {
                            edit { data in
                                if let i = data.categories.firstIndex(where: { $0.id == categoryID }) {
                                    data.categories[i].coverStickerID = sticker.id
                                }
                            }
                        }
                        Button("修改贴纸名称") { beginRename(sticker.name, id: sticker.id) }
                        Button("移除贴纸", role: .destructive) { removal = sticker }
                    } label: { Image(systemName: "ellipsis.circle").padding(6) }
                    .accessibilityLabel("管理" + sticker.name)
                }
            }
            if members.isEmpty { Text("此分类还没有贴纸").foregroundStyle(.secondary) }
        }
        .searchable(text: $search, prompt: "搜索本分类贴纸")
        .navigationTitle(category?.name ?? "贴纸")
        .toolbar {
            Button("分类改名") { beginRename(category?.name ?? "", id: nil) }
            #if os(iOS)
            Button("添加贴纸", systemImage: "plus") { adding = true }
            #endif
        }
        #if os(iOS)
        .fullScreenCover(isPresented: $adding) {
            CameraStickerView(categories: model.categories, initialCategoryID: categoryID) { data, name, destination in
                await model.addCustomSticker(pngData: data, name: name, destination: destination) ? nil : model.saveMessage ?? "保存失败"
            }
        }
        #endif
        .alert(renameID == nil ? "修改分类名称" : "修改贴纸名称", isPresented: $renaming) {
            TextField("名称", text: $name)
            Button("取消", role: .cancel) {}
            Button("保存") { saveName() }.disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }
        .confirmationDialog("从分类移除这张贴纸？历史记录仍会保留。", isPresented: Binding(
            get: { removal != nil }, set: { if !$0 { removal = nil } }
        ), titleVisibility: .visible, presenting: removal) { sticker in
            Button("移除“\(sticker.name)”", role: .destructive) {
                edit { data in
                    if let i = data.stickers.firstIndex(where: { $0.id == sticker.id }) {
                        data.stickers[i].isRemovedFromLibrary = true
                    }
                    if let i = data.categories.firstIndex(where: { $0.coverStickerID == sticker.id }) {
                        data.categories[i].coverStickerID = nil
                    }
                }
            }
        }
        .alert("无法保存", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
            Button("好") {}
        } message: { Text(error ?? "") }
    }

    private func beginRename(_ current: String, id: UUID?) {
        name = current
        renameID = id
        renaming = true
    }

    private func saveName() {
        edit { data in
            if let id = renameID, let i = data.stickers.firstIndex(where: { $0.id == id }) {
                data.stickers[i].name = name.trimmingCharacters(in: .whitespacesAndNewlines)
                data.stickers[i].updatedAt = Date()
            } else if let i = data.categories.firstIndex(where: { $0.id == categoryID }) {
                data.categories[i].name = try CustomStickerDestination.validatedName(name, in: data.categories.filter { $0.id != categoryID })
                data.categories[i].updatedAt = Date()
            }
        }
    }

    private func edit(_ mutation: (inout LocalAppData) throws -> Void) {
        do { try model.editLibrary(mutation) } catch { self.error = error.localizedDescription }
    }
}
