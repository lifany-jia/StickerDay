#if os(iOS)
import SwiftUI
import AVFoundation
import UIKit
import PhotosUI
import StickerDayModels

@MainActor
final class CameraStickerViewModel: ObservableObject {
    @Published private(set) var photo: UIImage?
    @Published private(set) var candidates: [PhotoSubjectCandidate] = []
    @Published private(set) var selectedSubjectID: Int?
    @Published private(set) var preview: UIImage?
    private(set) var preparedPNG: Data?
    @Published private(set) var isBusy = false
    @Published var message: String?
    @Published var permissionDenied = false

    @Published var editor: StickerEditSession?
    private var appliedMask: CGImage?
    private var automaticResult: (UIImage, Data)?
    private var baseCutout: CGImage?

    private let processor = StickerPhotoProcessor()
    private var task: Task<Void, Never>?
    private var generation = 0

    func analyze(data: Data) {
        cancel()
        clearEdits()
        let token = generation
        photo = nil
        candidates = []
        preview = nil
        preparedPNG = nil
        selectedSubjectID = nil
        message = nil
        isBusy = true
        task = Task {
            do {
                let result = try await processor.analyze(data: data)
                guard token == generation, !Task.isCancelled else { return }
                photo = UIImage(cgImage: result.photo)
                candidates = result.candidates
                isBusy = false
                if candidates.count == 1 { select(subjectID: candidates[0].id) }
            } catch {
                guard token == generation, !Task.isCancelled else { return }
                message = "\(error.localizedDescription) 如果多件物品靠在一起，请拉开距离后重拍。"
                isBusy = false
            }
        }
    }

    func select(at point: CGPoint) {
        // Invalidate older hit tests immediately: the user's latest tap must win.
        cancel()
        let token = generation
        preview = nil
        preparedPNG = nil
        selectedSubjectID = nil
        isBusy = true
        task = Task {
            let id = await processor.subject(at: point)
            guard token == generation, !Task.isCancelled else { return }
            if let id { select(subjectID: id) }
            else {
                message = StickerPhotoError.unavailableSubject.localizedDescription
                isBusy = false
            }
        }
    }

    func select(subjectID: Int) {
        cancel()
        clearEdits()
        let token = generation
        selectedSubjectID = subjectID
        preview = nil
        preparedPNG = nil
        message = nil
        isBusy = true
        task = Task {
            do {
                let result = try await processor.makeSticker(subjectID: subjectID)
                let png = try await processor.encodedPNG(from: result)
                guard token == generation, !Task.isCancelled else { return }
                preparedPNG = png
                preview = UIImage(cgImage: result)
                isBusy = false
            } catch {
                guard token == generation, !Task.isCancelled else { return }
                message = error.localizedDescription
                isBusy = false
            }
        }
    }

    private func clearEdits() {
        editor = nil
        appliedMask = nil
        baseCutout = nil
        automaticResult = nil
    }

    func openEditor() {
        guard let preview, let preparedPNG, !isBusy else { return }
        let token = generation
        isBusy = true
        task = Task {
            defer { if generation == token { isBusy = false } }
            do {
                let base: CGImage
                if let baseCutout { base = baseCutout }
                else if let selectedSubjectID { base = try await processor.editableCutout(subjectID: selectedSubjectID) }
                else { throw StickerEditError.unavailable }
                guard generation == token, !Task.isCancelled else { return }
                let draft = try StickerEditMask(base: base, previous: appliedMask)
                baseCutout = base
                if automaticResult == nil { automaticResult = (preview, preparedPNG) }
                editor = StickerEditSession(base: base, draft: draft)
            } catch {
                if generation == token { message = error.localizedDescription }
            }
        }
    }

    func apply(_ mask: CGImage?, session: StickerEditSession) async throws {
        guard editor?.id == session.id, let automaticResult else { throw CancellationError() }
        let token = generation
        let result: (UIImage, Data)
        if let mask {
            let image = try await processor.editedSticker(base: session.base, mask: mask)
            let png = try await processor.encodedPNG(from: image)
            result = (UIImage(cgImage: image), png)
        } else {
            result = automaticResult
        }
        guard generation == token, editor?.id == session.id else { throw CancellationError() }
        appliedMask = mask
        (preview, preparedPNG) = result
    }

    func prepareSource(data: Data) async throws -> UIImage {
        UIImage(cgImage: try await processor.preparePhoto(data: data))
    }

    #if DEBUG
    func loadConfirmationFixture() async throws {
        guard let image = UIImage(named: "BrandMark")?.cgImage else { throw StickerPhotoError.unreadablePhoto }
        baseCutout = image
        let outlined = try await processor.outlinedSticker(from: image)
        preparedPNG = try await processor.encodedPNG(from: outlined)
        photo = UIImage(cgImage: image)
        preview = UIImage(cgImage: outlined)
    }
    #endif

    func cancel() {
        generation += 1
        task?.cancel()
        task = nil
        isBusy = false
    }
}

struct CameraStickerView: View {
    let categories: [StickerCategory]
    let onSave: (Data, String, CustomStickerDestination) async -> String?
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @StateObject private var model = CameraStickerViewModel()
    @StateObject private var capture = StickerCaptureController()
    @State private var phase: Phase = .capture
    @StateObject private var nameDraft = StickerNameDraft()
    @FocusState private var isNameFocused: Bool
    @State private var destination = CustomStickerDestination.existing(LocalAppData.customStickerCategoryID)
    @State private var isCategoryPickerPresented = false
    @State private var permissionMessage: String?
    @State private var isRequestingPermission = false
    @State private var isPhotoPickerPresented = false
    @State private var libraryItem: PhotosPickerItem?
    @State private var sourceData: Data?
    @State private var sourcePreview: UIImage?
    @State private var isImporting = false
    @State private var sourceError: String?
    @State private var saveError: String?
    @State private var sourceTask: Task<Void, Never>?
    @State private var sourceRevision = 0
    @State private var didStartFlow = false
    @State private var isFlowVisible = false
    @State private var currentScenePhase: ScenePhase = .inactive
    @State private var isSaving = false

    init(categories: [StickerCategory], initialCategoryID: UUID = LocalAppData.customStickerCategoryID,
         onSave: @escaping (Data, String, CustomStickerDestination) async -> String?) {
        self.categories = categories
        self.onSave = onSave
        _destination = State(initialValue: .existing(initialCategoryID))
    }

    private enum Phase { case capture, review, sticker }
    private let ink = Color(red: 0.22, green: 0.17, blue: 0.13)
    private let secondaryInk = Color(red: 0.44, green: 0.36, blue: 0.29)
    private let accent = Color(red: 0.92, green: 0.52, blue: 0.40)

    var body: some View {
        NavigationStack {
            ZStack {
                switch phase {
                case .capture: captureScreen
                case .review: photoReview
                case .sticker: stickerConfirmation
                }
            }
            .disabled(isSaving)
            .tint(accent)
            .navigationTitle("确认贴纸")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar(phase == .sticker ? .visible : .hidden, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消", action: closeFlow)
                        .disabled(isSaving)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(isSaving ? "正在保存…" : "加入贴纸库", action: save)
                        .disabled(model.preview == nil || model.isBusy || isImporting || isSaving)
                }
            }
            .photosPicker(isPresented: $isPhotoPickerPresented, selection: $libraryItem,
                          matching: .images, preferredItemEncoding: .current)
            .sheet(item: $model.editor) { session in
                StickerMaskEditorView(session: session) { mask in
                    try await model.apply(mask, session: session)
                }
                .tint(accent)
            }
            .sheet(isPresented: $isCategoryPickerPresented) {
                StickerCategoryPicker(categories: categories, selection: $destination)
                    .tint(accent)
            }
            .onChange(of: libraryItem) { _, item in
                guard let item else { return }
                loadLibraryItem(item)
            }
            .onChange(of: isPhotoPickerPresented) { _, presented in
                if !presented, phase == .capture, !isImporting {
                    Task { await prepareCamera() }
                }
            }
            .onReceive(capture.photos) { data in
                guard phase == .capture, !isPhotoPickerPresented, !isImporting else { return }
                prepareReview(data: data)
            }
            .onChange(of: scenePhase) { _, state in
                currentScenePhase = state
                if state == .active {
                    Task { await prepareCamera() }
                } else {
                    capture.stop()
                }
            }
            .onAppear {
                isFlowVisible = true
                currentScenePhase = scenePhase
                if didStartFlow { Task { await prepareCamera() } }
            }
            .task {
                guard !didStartFlow else { return }
                didStartFlow = true
                #if DEBUG
                if ProcessInfo.processInfo.arguments.contains("--preview-sticker-confirmation") {
                    do { try await model.loadConfirmationFixture(); phase = .sticker }
                    catch { sourceError = error.localizedDescription }
                    return
                }
                #endif
                await prepareCamera()
            }
            .onDisappear {
                isFlowVisible = false
                capture.stop()
                if !isPhotoPickerPresented {
                    sourceRevision += 1
                    sourceTask?.cancel()
                    model.cancel()
                }
            }
            .interactiveDismissDisabled(isSaving)
            .alert("无法读取照片", isPresented: Binding(
                get: { sourceError != nil }, set: { if !$0 { sourceError = nil } }
            )) {
                Button("确定") { sourceError = nil }
            } message: { Text(sourceError ?? "") }
            .alert("贴纸未能保存", isPresented: Binding(
                get: { saveError != nil }, set: { if !$0 { saveError = nil } }
            )) {
                Button("确定") { saveError = nil }
            } message: { Text(saveError ?? "") }
        }
    }

    private var captureScreen: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            StickerCameraPreview(session: capture.session).ignoresSafeArea()
            GeometryReader { proxy in
                RoundedRectangle(cornerRadius: 24)
                    .stroke(.white.opacity(0.7), style: StrokeStyle(lineWidth: 1.5, dash: [9, 7]))
                    .frame(width: min(proxy.size.width * 0.72, 310), height: min(proxy.size.width * 0.72, 310))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .allowsHitTesting(false)

            VStack(spacing: 20) {
                HStack {
                    Button(action: cancelCapture) {
                        Label("关闭相机", systemImage: "xmark")
                            .labelStyle(.iconOnly)
                            .shadow(radius: 2)
                            .padding(12).frame(minWidth: 44, minHeight: 44)
                    }
                    .buttonStyle(.plain)
                    Spacer()
                }

                Spacer()

                if let message = permissionMessage ?? capture.errorMessage {
                    VStack(spacing: 12) {
                        Text(message).font(.callout).multilineTextAlignment(.center)
                        if model.permissionDenied {
                            Button("打开相机权限设置") {
                                guard let url = URL(string: UIApplication.openSettingsURLString) else { return }
                                UIApplication.shared.open(url)
                            }
                            .buttonStyle(.bordered)
                        }
                    }
                    .padding(16)
                    .background(.black.opacity(0.75), in: RoundedRectangle(cornerRadius: 14))
                }

                if isImporting || capture.isCapturing {
                    ProgressView(isImporting ? "正在读取照片…" : "正在拍摄…")
                        .tint(.white).padding(12).background(.black.opacity(0.65))
                }

                HStack(alignment: .center) {
                    Button(action: openLibrary) {
                        Image(systemName: "photo.on.rectangle")
                            .font(.title2)
                            .frame(width: 58, height: 58)
                            .background(.black.opacity(0.6), in: Circle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("从相册选择照片")
                    .disabled(capture.isCapturing)
                    Spacer()
                    Button {
                        let scene = UIApplication.shared.connectedScenes
                            .compactMap { $0 as? UIWindowScene }.first { $0.activationState == .foregroundActive }
                        capture.capture(rotationAngle: stickerCameraRotation(scene?.interfaceOrientation ?? .portrait))
                    } label: {
                        Circle().fill(.white)
                            .padding(6)
                            .overlay(Circle().stroke(.white, lineWidth: 3))
                            .frame(width: 76, height: 76)
                    }
                    .buttonStyle(.plain)
                    .disabled(!capture.isReady || capture.isCapturing || isImporting || isPhotoPickerPresented)
                    .opacity(capture.isReady ? 1 : 0.4)
                    .accessibilityLabel("拍照")
                    Spacer()
                    Color.clear.frame(width: 58, height: 58).accessibilityHidden(true)
                }
                .disabled(isImporting)
                .padding(.horizontal, 12).padding(.vertical, 16)
            }
            .padding(.horizontal, 20).padding(.vertical, 12)
            .foregroundStyle(.white)
        }
    }

    @ViewBuilder private var photoReview: some View {
        if let sourcePreview, let sourceData {
            PhotoMarkupView(photo: sourcePreview, cancel: returnToCamera) { editedData in
                model.analyze(data: editedData ?? sourceData)
                self.sourceData = nil
                self.sourcePreview = nil
                phase = .sticker
            }
        }
    }

    private var stickerConfirmation: some View {
        ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 24) {
                        if let photo = model.photo, !model.candidates.isEmpty {
                            subjectSelection(photo: photo)
                        }
                        if model.isBusy {
                            ProgressView("正在寻找主体、抠图和描边…")
                                .frame(maxWidth: .infinity, minHeight: 100)
                        }
                        if let message = model.message {
                            Text(message).font(.callout).accessibilityLabel("提示。\(message)")
                        }
                        if let preview = model.preview {
                            VStack(alignment: .leading, spacing: 16) {
                                Text("确认这枚贴纸").font(AppFonts.titleFont(size: 23))
                                Image(uiImage: preview).resizable().scaledToFit()
                                    .shadow(color: .black.opacity(0.16), radius: 5, x: 0, y: 4)
                                    .frame(maxWidth: .infinity)
                                    .frame(height: isNameFocused ? 150 : 230)
                                    .padding(20)
                                    .background(.white.opacity(0.65), in: RoundedRectangle(cornerRadius: 16))
                                    .accessibilityLabel("美式模切白边贴纸预览")
                                Button("手动调整", systemImage: "paintbrush") {
                                    isNameFocused = false
                                    model.openEditor()
                                }
                                .buttonStyle(.bordered)
                                .disabled(model.isBusy)
                            }
                            .id("sticker-preview")
                        }
                        HStack {
                            Button("重新拍摄", systemImage: "camera", action: returnToCamera)
                            Spacer()
                            Button("从相册更换", systemImage: "photo", action: openLibrary)
                        }
                        .buttonStyle(.bordered)
                        .disabled(model.isBusy)
                    }
                    .padding(24)
                }
                .scrollDismissesKeyboard(.interactively)
                .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardDidShowNotification)) { _ in
                    guard isNameFocused else { return }
                    withAnimation(.easeOut(duration: 0.22)) { proxy.scrollTo("sticker-preview", anchor: .bottom) }
                }
        }
        .background { PaperBackground() }
        .foregroundStyle(ink)
        // The system keyboard safe area docks this entire bar to the keyboard top.
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if model.preview != nil { namingBar }
        }
    }

    private var namingBar: some View {
        StickerNamingBar(
            draft: nameDraft, isFocused: $isNameFocused, categoryName: destinationName
        ) {
            isNameFocused = false
            isCategoryPickerPresented = true
        }
    }

    private var destinationName: String {
        switch destination {
        case .existing(let id):
            categories.first { $0.id == id }?.name ?? "选择分类"
        case .newCategory(let name):
            name
        }
    }

    private func subjectSelection(photo: UIImage) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(model.candidates.count > 1 ? "想记录照片中的哪一件？" : "请确认想留下的主体")
                .font(AppFonts.titleFont(size: 23))
            GeometryReader { proxy in
                let factor = min(proxy.size.width / photo.size.width, proxy.size.height / photo.size.height)
                let size = CGSize(width: photo.size.width * factor, height: photo.size.height * factor)
                Image(uiImage: photo).resizable().scaledToFit()
                    .frame(width: size.width, height: size.height)
                    .contentShape(Rectangle())
                    .gesture(SpatialTapGesture().onEnded { tap in
                        model.select(at: CGPoint(x: tap.location.x / size.width, y: tap.location.y / size.height))
                    })
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .frame(height: 280)
            .background(.white.opacity(0.6), in: RoundedRectangle(cornerRadius: 16))
            .accessibilityLabel("原照片，点击想留下的主体；也可使用下方主体按钮")
            ScrollView(.horizontal) {
                HStack(spacing: 12) {
                    ForEach(Array(model.candidates.enumerated()), id: \.element.id) { index, candidate in
                        Button { model.select(subjectID: candidate.id) } label: {
                            VStack(spacing: 6) {
                                Image(uiImage: UIImage(cgImage: candidate.thumbnail))
                                    .resizable().scaledToFit().frame(width: 72, height: 72)
                                Label("主体 \(index + 1)", systemImage: model.selectedSubjectID == candidate.id ? "checkmark.circle.fill" : "circle")
                                    .font(.caption)
                            }
                            .padding(8)
                            .background(.white.opacity(0.75), in: RoundedRectangle(cornerRadius: 12))
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("选择主体 \(index + 1)")
                        .accessibilityAddTraits(model.selectedSubjectID == candidate.id ? .isSelected : [])
                    }
                }
            }
            Text("点照片中的物品或下方缩略图。相邻物品可能被识别为同一主体，可拉开距离重拍。")
                .font(.footnote).foregroundStyle(secondaryInk)
        }
    }

    private var canStartCamera: Bool {
        isFlowVisible && currentScenePhase == .active && phase == .capture
            && !isPhotoPickerPresented && !isImporting
    }

    private func prepareCamera() async {
        guard canStartCamera, !isRequestingPermission, !Task.isCancelled else { return }
        guard AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back) != nil else {
            permissionMessage = "当前设备没有可用相机，请使用左下角的相册。"
            return
        }
        isRequestingPermission = true
        defer { isRequestingPermission = false }
        var authorized = AVCaptureDevice.authorizationStatus(for: .video) == .authorized
        if AVCaptureDevice.authorizationStatus(for: .video) == .notDetermined {
            authorized = await AVCaptureDevice.requestAccess(for: .video)
        }
        guard canStartCamera, !Task.isCancelled else { return }
        model.permissionDenied = !authorized
        if authorized { permissionMessage = nil; capture.start() }
        else { permissionMessage = "未开启相机权限。你可以到设置中开启，或直接从左下角选择相册照片。" }
    }

    private func openLibrary() {
        isNameFocused = false
        capture.stop()
        libraryItem = nil
        isPhotoPickerPresented = true
    }

    private func loadLibraryItem(_ item: PhotosPickerItem) {
        sourceRevision += 1
        let revision = sourceRevision
        sourceTask?.cancel()
        capture.stop()
        isImporting = true
        sourceTask = Task {
            do {
                guard let data = try await item.loadTransferable(type: Data.self) else { throw StickerPhotoError.unreadablePhoto }
                try Task.checkCancellation()
                guard revision == sourceRevision else { return }
                let preview = try await model.prepareSource(data: data)
                try Task.checkCancellation()
                guard revision == sourceRevision else { return }
                sourceData = data
                sourcePreview = preview
                phase = .review
                isImporting = false
                libraryItem = nil
            } catch {
                guard revision == sourceRevision, !Task.isCancelled else { return }
                isImporting = false
                sourceError = "这张照片暂时无法读取，请重新选择。如果照片在 iCloud 中，请先等待下载完成。"
                await prepareCamera()
            }
        }
    }

    private func prepareReview(data: Data) {
        capture.stop()
        sourceRevision += 1
        let revision = sourceRevision
        sourceTask?.cancel()
        isImporting = true
        sourceTask = Task {
            do {
                let preview = try await model.prepareSource(data: data)
                try Task.checkCancellation()
                guard revision == sourceRevision else { return }
                sourceData = data
                sourcePreview = preview
                phase = .review
                isImporting = false
            } catch {
                guard revision == sourceRevision, !Task.isCancelled else { return }
                isImporting = false
                sourceError = "照片未能读取，请重新拍摄或选择相册照片。"
                await prepareCamera()
            }
        }
    }

    private func returnToCamera() {
        isNameFocused = false
        sourceRevision += 1
        sourceTask?.cancel()
        isImporting = false
        sourceData = nil
        sourcePreview = nil
        phase = .capture
        Task { await prepareCamera() }
    }

    private func cancelCapture() {
        sourceRevision += 1
        sourceTask?.cancel()
        isImporting = false
        sourceData = nil
        sourcePreview = nil
        if model.photo != nil { phase = .sticker; capture.stop() }
        else { closeFlow() }
    }

    private func closeFlow() {
        isFlowVisible = false
        capture.stop()
        dismiss()
    }

    private func save() {
        isNameFocused = false
        guard !model.isBusy, !isImporting, !isSaving else { return }
        guard let data = model.preparedPNG else {
            saveError = "贴纸图片未能编码，请重新选择主体后重试。"
            return
        }
        let name = nameDraft.text
        let destination = destination
        isSaving = true
        Task {
            let error = await onSave(data, name, destination)
            isSaving = false
            if let error { saveError = error }
            else { closeFlow() }
        }
    }
}

// Keystrokes update only the small input view, not the photo/subject hierarchy.
// Do not rewrite marked Chinese input on every change; saving limits the name.
private final class StickerNameDraft: ObservableObject {
    var text = ""
}

private struct StickerNamingBar: View {
    let draft: StickerNameDraft
    let isFocused: FocusState<Bool>.Binding
    let categoryName: String
    let selectCategory: () -> Void
    @State private var text = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("贴纸名称").font(.caption.weight(.semibold))
                .foregroundStyle(Color(red: 0.44, green: 0.36, blue: 0.29))
            TextField("给贴纸起个名字", text: $text)
                .textFieldStyle(.roundedBorder)
                .focused(isFocused)
                .submitLabel(.done)
                .onSubmit { isFocused.wrappedValue = false }
                .onChange(of: text) { _, value in draft.text = value }
                .frame(minHeight: 44)
                .onAppear { text = draft.text }
                .task {
                    #if DEBUG
                    if ProcessInfo.processInfo.arguments.contains("--focus-sticker-name") {
                        isFocused.wrappedValue = true
                    }
                    #endif
                }
            Button(action: selectCategory) {
                HStack {
                    Text("保存到")
                    Spacer()
                    Text(categoryName)
                        .lineLimit(2)
                        .multilineTextAlignment(.trailing)
                    Image(systemName: "chevron.right")
                        .font(.caption.weight(.semibold))
                        .accessibilityHidden(true)
                }
                .font(.subheadline)
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("保存到")
            .accessibilityValue(categoryName)
        }
        .padding(.horizontal, 24).padding(.vertical, 12)
        .background(Color(red: 1, green: 0.97, blue: 0.91))
    }
}

private struct StickerCategoryPicker: View {
    let categories: [StickerCategory]
    @Binding var selection: CustomStickerDestination
    @Environment(\.dismiss) private var dismiss
    @State private var newName = ""
    @State private var nameError: String?

    var body: some View {
        NavigationStack {
            List {
                NavigationLink {
                    newCategoryForm
                } label: {
                    Label("新建分类", systemImage: "plus")
                }

                Section {
                    if case .newCategory(let name) = selection {
                        categoryRow(name, destination: selection)
                    }
                    ForEach(categories) { category in
                        categoryRow(category.name, destination: .existing(category.id))
                    }
                }
            }
            .navigationTitle("保存到")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
            }
        }
    }

    private func categoryRow(_ name: String, destination: CustomStickerDestination) -> some View {
        let isSelected = selection == destination
        return Button {
            choose(destination)
        } label: {
            HStack {
                Text(name)
                    .foregroundStyle(.primary)
                Spacer()
                if isSelected {
                    Image(systemName: "checkmark")
                        .accessibilityHidden(true)
                }
            }
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private var newCategoryForm: some View {
        Form {
            Section {
                TextField("分类名称", text: $newName)
                    .submitLabel(.done)
                    .onSubmit(createCategory)
                    .onChange(of: newName) { _, _ in nameError = nil }
            } footer: {
                if let nameError {
                    Text(nameError).foregroundStyle(Color.red)
                }
            }
        }
        .navigationTitle("新建分类")
        .onAppear {
            newName = ""
            nameError = nil
        }
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("创建并选中", action: createCategory)
            }
        }
    }

    private func createCategory() {
        do {
            let name = try CustomStickerDestination.validatedName(newName, in: categories)
            choose(.newCategory(name))
        } catch {
            nameError = error.localizedDescription
        }
    }

    private func choose(_ destination: CustomStickerDestination) {
        selection = destination
        dismiss()
    }
}
#endif
