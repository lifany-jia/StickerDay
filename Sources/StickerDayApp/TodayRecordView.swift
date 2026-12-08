import Combine
import SwiftUI
import StickerDayModels

#if os(iOS)
import UIKit
#endif

struct TodayRecordView: View {
    @StateObject var viewModel: TodayRecordViewModel
    @Environment(\.scenePhase) private var scenePhase
    @State private var isDatePickerPresented = false
    #if DEBUG
    @State private var isCameraStickerPresented = ProcessInfo.processInfo.arguments.contains("--preview-camera-sticker")
    #else
    @State private var isCameraStickerPresented = false
    #endif
    @State private var pendingDate = Date()
    @State private var draggingStickerSlotIndex: Int?
    @State private var isTrashTargeted = false
    @State private var expandedStickerGroup: TodayRecordViewModel.StickerCategoryGroup?
    @State private var didPrepareCurrentStickerDrag = false
    @State private var stickerDragSessionID = 0
    @State private var pendingStickerPressSlotIndex: Int?
    @State private var stickerDragOffset = CGSize.zero
    @State private var trashTargetFrame = CGRect.zero
    @State private var stickerSlotFrames: [Int: CGRect] = [:]
    @State private var stickerPickerFrame = CGRect.zero
    @State private var dateSwipeDirection = -1
    @State private var swapTargetSlotIndex: Int?
    @State private var selectedStickerStyleByCategoryID: [UUID: String] = [:]
    @State private var didSelectAddStickerSlot = false
    @State private var stickerSearchText = ""
    @State private var stickerSearchQuery = ""
    @State private var isStickerSearchFocused = false
    @Namespace private var stickerMotionNamespace
    private let horizontalPadding: CGFloat = 20
    private let cardSpacing: CGFloat = 16
    private let cardPadding: CGFloat = 18
    private let cardCornerRadius: CGFloat = 24
    private let stickerLibraryPageItemLimit = 16

    var body: some View {
        NavigationStack {
            ZStack {
                PaperBackground()

                ScrollView(.vertical, showsIndicators: false) {
                    VStack(alignment: .leading, spacing: cardSpacing) {
                        pageTitle
                        stickerSlotsCard
                        stickerPickerCard
                        diaryListCard
                    }
                    .id(viewModel.currentDate)
                    .transition(dateSwipeTransition)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, horizontalPadding)
                    .padding(.top, 50)
                    .padding(.bottom, 98)
                }
                .keyboardDismissMode()
                .ignoresSafeArea(.container, edges: .bottom)
                .simultaneousGesture(daySwipeGesture)

                if let expandedStickerGroup {
                    stickerMenuOverlay(for: expandedStickerGroup)
                        .transition(.opacity.combined(with: .scale(scale: 0.96, anchor: .center)))
                        .zIndex(2)
                }
            }
            .coordinateSpace(name: TodayCoordinateSpace.page)
            .navigationTitle("")
            .inlineNavigationTitleStyle()
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button {
                        pendingDate = viewModel.selectedDate
                        isDatePickerPresented = true
                    } label: {
                        Image(systemName: "calendar")
                    }
                    .accessibilityLabel("选择日期")
                }
            }
            .sheet(isPresented: $isDatePickerPresented) {
                datePickerSheet
            }
            .onAppear {
                viewModel.refreshForNewCalendarDay()
            }
            .onDisappear {
                viewModel.autoSaveTodayRecord()
            }
            .onChange(of: scenePhase) { _, newPhase in
                if newPhase == .active {
                    viewModel.refreshForNewCalendarDay()
                } else if newPhase == .background {
                    viewModel.autoSaveTodayRecord()
                }
            }
            .onChange(of: expandedStickerGroup) { _, group in
                guard let group else {
                    return
                }

                selectedStickerStyleByCategoryID[group.category.id] = selectedStyleName(for: group)
            }
            .onPreferenceChange(StickerPickerFramePreferenceKey.self) { frame in
                stickerPickerFrame = frame
            }
            .cameraStickerPresentation(isPresented: $isCameraStickerPresented) {
                #if os(iOS)
                CameraStickerView(categories: viewModel.categories) { data, name, destination in
                    if await viewModel.addCustomSticker(pngData: data, name: name, destination: destination) { return nil }
                    let message = viewModel.saveMessage ?? "贴纸保存失败，请重试。"
                    viewModel.dismissSaveMessage()
                    return message
                }
                #else
                Text("请在 iPhone 上拍照添加贴纸。")
                    .padding()
                #endif
            }
            .alert(
                viewModel.saveMessage ?? "",
                isPresented: Binding(
                    get: { viewModel.saveMessage != nil },
                    set: { isPresented in
                        if isPresented == false {
                            viewModel.dismissSaveMessage()
                        }
                    }
                )
            ) {
                Button("确认") {
                    viewModel.dismissSaveMessage()
                }
            }
        }
    }

    private var pageTitle: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("今日记录")
                .font(.custom(AppFonts.siyinSongName, size: 46, relativeTo: .largeTitle))
                .foregroundStyle(Color.primaryText)
                .lineLimit(1)
                .minimumScaleFactor(0.72)

            Text(currentDateText)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(Color.secondaryText)
        }
        .padding(.top, 8)
        .padding(.bottom, 14)
    }

    private var datePickerSheet: some View {
        NavigationStack {
            VStack {
                DatePicker("选择日期", selection: $pendingDate, displayedComponents: .date)
                    .datePickerStyle(.graphical)
                    .padding()
                Spacer()
            }
            .background(Color.cardSurface.ignoresSafeArea())
            .navigationTitle("选择日期")
            .inlineNavigationTitleStyle()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") {
                        isDatePickerPresented = false
                    }
                }

                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") {
                        viewModel.selectDate(pendingDate)
                        isDatePickerPresented = false
                    }
                }
            }
        }
    }

    private var stickerSlotsCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            LazyVGrid(
                columns: stickerSlotColumns,
                alignment: .center,
                spacing: 10
            ) {
                ForEach(filledStickerSlots) { slot in
                    stickerSlotButton(slot)
                }

                if viewModel.slots.contains(where: { $0.sticker == nil }) {
                    addStickerSlotButton
                }
            }
            .animation(.easeOut(duration: 0.18), value: filledStickerSlots)
            .zIndex(2)

            if isTrashDropVisible {
                trashDropTarget
                    .transition(.move(edge: .top).combined(with: .opacity))
                    .zIndex(0)
            }
        }
        .padding(.vertical, 2)
    }

    private var filledStickerSlots: [TodayRecordViewModel.StickerSlot] {
        viewModel.slots.filter { $0.sticker != nil }
    }

    private var stickerSlotColumns: [GridItem] {
        Array(repeating: GridItem(.flexible(), spacing: 10, alignment: .center), count: 5)
    }

    private var isTrashDropVisible: Bool {
        guard let draggingStickerSlotIndex else {
            return false
        }

        return viewModel.slots.contains { slot in
            slot.index == draggingStickerSlotIndex && slot.sticker != nil
        }
    }

    private var addStickerSlotButton: some View {
        let isSelected = isAddStickerSlotSelected

        return Button {
            withAnimation(.spring(response: 0.22, dampingFraction: 0.82)) {
                didSelectAddStickerSlot = true
                viewModel.selectNextStickerSlot()
            }
        } label: {
            Circle()
                .fill(isSelected ? Color.accentWarm.opacity(0.14) : Color.cardSurface.opacity(0.62))
                .frame(width: 62, height: 62)
                .overlay {
                    Circle()
                        .strokeBorder(
                            isSelected ? Color.accentWarm.opacity(0.76) : Color.secondaryText.opacity(0.55),
                            style: StrokeStyle(lineWidth: isSelected ? 2 : 1.5, dash: isSelected ? [] : [5, 4])
                        )
                }
                .overlay {
                    Image(systemName: "plus")
                        .font(.title3.weight(.semibold))
                        .foregroundStyle(isSelected ? Color.accentWarm : Color.secondaryText.opacity(0.8))
                }
        }
        .buttonStyle(AddStickerSlotButtonStyle())
        .accessibilityLabel("继续添加贴纸")
        .animation(.easeOut(duration: 0.16), value: isSelected)
    }

    private var isAddStickerSlotSelected: Bool {
        didSelectAddStickerSlot
            && viewModel.slots.contains { slot in
                slot.index == viewModel.selectedSlotIndex && slot.sticker == nil
            }
    }

    private var trashDropTarget: some View {
        HStack(spacing: 10) {
            Image(systemName: isTrashTargeted ? "trash.fill" : "trash")
                .font(.headline.weight(.semibold))

            Text("拖到这里删除")
                .font(.caption.weight(.semibold))
        }
        .foregroundStyle(isTrashTargeted ? Color.white : Color.accentWarm)
        .frame(maxWidth: .infinity)
        .frame(height: 48)
        .background(
            Capsule()
                .fill(isTrashTargeted ? Color.accentWarm : Color.cardSurface.opacity(0.86))
                .shadow(color: .shadowWarm.opacity(0.12), radius: 12, x: 0, y: 6)
        )
        .background {
            GeometryReader { proxy in
                Color.clear.preference(
                    key: TrashTargetFramePreferenceKey.self,
                    value: proxy.frame(in: .named(TodayCoordinateSpace.page))
                )
            }
        }
        .onPreferenceChange(TrashTargetFramePreferenceKey.self) { frame in
            trashTargetFrame = frame
        }
    }

    private var stickerPickerCard: some View {
        CardContainer(cardPadding: cardPadding, cardCornerRadius: cardCornerRadius) {
            VStack(alignment: .leading, spacing: 16) {
                HStack(alignment: .center) {
                    Text("贴纸库")
                        .font(AppFonts.titleFont(size: 22))
                        .foregroundStyle(Color.primaryText)

                    Spacer()

                    stickerSearchField
                }

                stickerLibraryContent
            }
        }
        .background {
            GeometryReader { proxy in
                Color.clear.preference(
                    key: StickerPickerFramePreferenceKey.self,
                    value: proxy.frame(in: .named(TodayCoordinateSpace.page))
                )
            }
        }
    }

    private var stickerSearchField: some View {
        HStack(spacing: 7) {
            Image(systemName: "magnifyingglass")
                .font(.caption.weight(.bold))
                .foregroundStyle(isStickerSearchFocused ? Color.accentWarm : Color.secondaryText)

            StickerSearchTextField(
                text: $stickerSearchText,
                isFocused: $isStickerSearchFocused,
                placeholder: "搜索"
            )
            .frame(width: 74, height: 22, alignment: .leading)

            Button {
                withAnimation(.easeOut(duration: 0.16)) {
                    stickerSearchText = ""
                    stickerSearchQuery = ""
                }
            } label: {
                Image(systemName: "xmark.circle.fill")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(Color.secondaryText.opacity(0.72))
                    .opacity(stickerSearchText.isEmpty ? 0 : 1)
            }
            .buttonStyle(.plain)
            .disabled(stickerSearchText.isEmpty)
            .accessibilityHidden(stickerSearchText.isEmpty)
            .accessibilityLabel("清空贴纸搜索")
        }
        .frame(width: 132, height: 34)
        .padding(.horizontal, 10)
        .background(
            Capsule()
                .fill(Color.diaryField.opacity(isStickerSearchFocused ? 1 : 0.82))
        )
        .overlay(
            Capsule()
                .stroke(Color.accentWarm.opacity(isStickerSearchFocused ? 0.46 : 0), lineWidth: 1)
        )
        .contentShape(Capsule())
        .animation(.easeOut(duration: 0.16), value: isStickerSearchFocused)
        .accessibilityLabel("搜索贴纸")
        .onTapGesture {
            focusStickerSearchField()
        }
        .onChange(of: stickerSearchText) { _, newValue in
            stickerSearchQuery = newValue
        }
    }

    @ViewBuilder
    private var stickerLibraryContent: some View {
        if isSearchingStickers {
            stickerSearchResults
        } else {
            stickerCategoryLibrary
        }
    }

    private var stickerCategoryLibrary: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(alignment: .top, spacing: 18) {
                ForEach(stickerLibraryPages.indices, id: \.self) { pageIndex in
                    LazyVGrid(columns: stickerLibraryColumns, alignment: .center, spacing: 14) {
                        ForEach(stickerLibraryPages[pageIndex]) { item in
                            stickerLibraryItem(item)
                        }
                    }
                    .frame(width: stickerLibraryPageWidth, alignment: .leading)
                }
            }
            .padding(.vertical, 4)
            .contentShape(Rectangle())
            .onTapGesture {
                dismissStickerSearchKeyboard()
            }
        }
    }

    @ViewBuilder
    private var stickerSearchResults: some View {
        if searchedStickers.isEmpty {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .font(.caption.weight(.bold))

                Text("没有找到贴纸")
                    .font(.caption.weight(.semibold))
            }
            .foregroundStyle(Color.secondaryText)
            .frame(maxWidth: .infinity)
            .frame(height: 96)
        } else {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(alignment: .top, spacing: 18) {
                    ForEach(stickerSearchResultPages.indices, id: \.self) { pageIndex in
                        LazyVGrid(columns: stickerLibraryColumns, alignment: .center, spacing: 14) {
                            ForEach(stickerSearchResultPages[pageIndex]) { sticker in
                                stickerSearchResultItem(sticker)
                            }
                        }
                        .frame(width: stickerLibraryPageWidth, alignment: .leading)
                    }
                }
                .padding(.vertical, 4)
                .contentShape(Rectangle())
                .onTapGesture {
                    dismissStickerSearchKeyboard()
                }
            }
        }
    }

    private var stickerLibraryColumns: [GridItem] {
        Array(repeating: GridItem(.flexible(), spacing: 10, alignment: .center), count: 4)
    }

    private var stickerLibraryPages: [[StickerLibraryItem]] {
        let items = viewModel.stickerCategoryGroups.map(StickerLibraryItem.category) + [.addPlaceholder]
        return items.chunked(into: stickerLibraryPageItemLimit)
    }

    private var stickerSearchResultPages: [[Sticker]] {
        searchedStickers.chunked(into: stickerLibraryPageItemLimit)
    }

    private var stickerLibraryPageWidth: CGFloat {
        #if os(iOS)
        UIScreen.main.bounds.width - horizontalPadding * 2 - cardPadding * 2
        #else
        320
        #endif
    }

    private var isSearchingStickers: Bool {
        trimmedStickerSearchQuery.isEmpty == false
    }

    private var trimmedStickerSearchText: String {
        stickerSearchText.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var trimmedStickerSearchQuery: String {
        stickerSearchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var searchedStickers: [Sticker] {
        let query = normalizedStickerSearchQuery
        guard query.isEmpty == false else {
            return []
        }

        return viewModel.stickers.filter { sticker in
            stickerMatchesSearch(sticker, query: query)
        }
    }

    private var normalizedStickerSearchQuery: String {
        trimmedStickerSearchQuery
            .localizedLowercase
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func focusStickerSearchField() {
        guard isStickerSearchFocused == false else {
            return
        }

        isStickerSearchFocused = true
    }

    private func dismissStickerSearchKeyboard() {
        guard isStickerSearchFocused else {
            return
        }

        isStickerSearchFocused = false
        #if os(iOS)
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
        #endif
    }

    private func dismissStickerSearchKeyboardForStickerPress() {
        guard isStickerSearchFocused else {
            return
        }

        isStickerSearchFocused = false
        #if os(iOS)
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
        #endif
    }

    private func stickerMenuOverlay(for group: TodayRecordViewModel.StickerCategoryGroup) -> some View {
        ZStack(alignment: .center) {
            Color.black.opacity(0.08)
                .ignoresSafeArea()
                .onTapGesture {
                    withAnimation(.easeOut(duration: 0.16)) {
                        expandedStickerGroup = nil
                    }
                }

            CardContainer(cardPadding: cardPadding, cardCornerRadius: cardCornerRadius) {
                VStack(alignment: .leading, spacing: 16) {
                    HStack {
                        Text(group.category.name)
                            .font(AppFonts.titleFont(size: 22))
                            .foregroundStyle(Color.primaryText)

                        Spacer()

                        Button {
                            withAnimation(.easeOut(duration: 0.16)) {
                                expandedStickerGroup = nil
                            }
                        } label: {
                            Image(systemName: "xmark")
                                .font(.caption.weight(.bold))
                                .foregroundStyle(Color.secondaryText)
                                .frame(width: 30, height: 30)
                                .background(Circle().fill(Color.diaryField))
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("关闭贴纸库")
                    }

                    let styleGroups = stickerStyleGroups(for: group)
                    if styleGroups.count > 1 {
                        stickerStyleTabs(styleGroups, selectedStyleName: selectedStyleName(for: group)) { styleName in
                            selectedStickerStyleByCategoryID[group.category.id] = styleName
                        }
                    }

                    ScrollView(.vertical, showsIndicators: false) {
                        LazyVGrid(columns: stickerMenuColumns, alignment: .center, spacing: 18) {
                            ForEach(stickersInSelectedStyle(for: group)) { sticker in
                                stickerMenuItem(sticker)
                            }
                        }
                        .padding(.vertical, 2)
                    }
                    .frame(maxHeight: 372)
                }
            }
            .padding(.horizontal, horizontalPadding)
            .padding(.horizontal, 18)
            .shadow(color: .shadowWarm.opacity(0.18), radius: 26, x: 0, y: 16)
        }
    }

    private var stickerMenuColumns: [GridItem] {
        Array(repeating: GridItem(.flexible(), spacing: 12, alignment: .center), count: 3)
    }

    private var diaryListCard: some View {
        CardContainer(cardPadding: cardPadding, cardCornerRadius: cardCornerRadius) {
            VStack(alignment: .leading, spacing: 16) {
                cardHeader(title: "今天的日记")

                NavigationLink {
                    DiaryComposerView(viewModel: viewModel)
                } label: {
                    emptyDiaryPrompt
                }
                .buttonStyle(.plain)

                ForEach(viewModel.diaryEntries) { entry in
                    NavigationLink {
                        DiaryComposerView(viewModel: viewModel, entry: entry)
                    } label: {
                        diaryEntryPreview(entry)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private var emptyDiaryPrompt: some View {
        HStack(spacing: 12) {
            Image(systemName: "square.and.pencil")
                .font(.title3.weight(.semibold))
                .foregroundStyle(Color.accentWarm)

            Text("写下今天的一点点...")
                .font(.body.weight(.medium))
                .foregroundStyle(Color.placeholderText)

            Spacer()
        }
        .padding(16)
        .frame(minHeight: 86)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(Color.diaryField)
        )
    }

    private func diaryEntryPreview(_ entry: DiaryEntry) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(entry.text)
                .font(.body)
                .foregroundStyle(Color.primaryText)
                .lineLimit(4)
                .fixedSize(horizontal: false, vertical: true)

            Text(entry.updatedAt.formatted(date: .omitted, time: .shortened))
                .font(.caption.weight(.medium))
                .foregroundStyle(Color.secondaryText)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(Color.diaryField.opacity(0.74))
        )
    }

    private var filledSlotCount: Int {
        viewModel.slots.filter { $0.sticker != nil }.count
    }

    private var currentDateText: String {
        "\(viewModel.currentDate.year)年\(viewModel.currentDate.month)月\(viewModel.currentDate.day)日"
    }

    private var dateSwipeTransition: AnyTransition {
        if dateSwipeDirection < 0 {
            return .asymmetric(
                insertion: .move(edge: .trailing).combined(with: .opacity),
                removal: .move(edge: .leading).combined(with: .opacity)
            )
        }

        return .asymmetric(
            insertion: .move(edge: .leading).combined(with: .opacity),
            removal: .move(edge: .trailing).combined(with: .opacity)
        )
    }

    private var daySwipeGesture: some Gesture {
        DragGesture(minimumDistance: 32, coordinateSpace: .named(TodayCoordinateSpace.page))
            .onEnded { drag in
                handleDaySwipe(drag)
            }
    }

    private func handleDaySwipe(_ drag: DragGesture.Value) {
        guard expandedStickerGroup == nil,
              draggingStickerSlotIndex == nil,
              stickerPickerFrame.contains(drag.startLocation) == false else {
            return
        }

        let horizontalDistance = drag.translation.width
        let verticalDistance = drag.translation.height
        guard abs(horizontalDistance) > 96,
              abs(horizontalDistance) > abs(verticalDistance) * 1.45 else {
            return
        }

        dateSwipeDirection = horizontalDistance < 0 ? -1 : 1
        withAnimation(.spring(response: 0.34, dampingFraction: 0.86)) {
            viewModel.selectDateOffsetByDays(horizontalDistance < 0 ? 1 : -1)
        }
    }
}

private struct DiaryComposerView: View {
    @ObservedObject var viewModel: TodayRecordViewModel
    @Environment(\.dismiss) private var dismiss
    private let editingEntry: DiaryEntry?
    private let originalText: String
    @State private var text = ""
    @State private var isEditorFocused = false
    @State private var keyboardHeight: CGFloat = 0
    @State private var isDiscardAlertPresented = false
    @State private var didSave = false
    @State private var saveFailureMessage: String?
    private let horizontalPadding: CGFloat = 20
    private let topPadding: CGFloat = 40
    private let bottomPadding: CGFloat = 28
    private let keyboardBufferHeight: CGFloat = 28

    init(viewModel: TodayRecordViewModel, entry: DiaryEntry? = nil) {
        self.viewModel = viewModel
        self.editingEntry = entry
        self.originalText = entry?.text ?? ""
        self._text = State(initialValue: entry?.text ?? "")
    }

    var body: some View {
        GeometryReader { rootProxy in
            ZStack {
                PaperBackground()

                VStack(spacing: 0) {
                    diaryTextEditor(availableHeight: rootProxy.size.height)
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, horizontalPadding)
                .padding(.top, topPadding)
                .padding(.bottom, bottomPadding)
            }
            .contentShape(Rectangle())
            .onTapGesture {
                isEditorFocused = false
            }
        }
        .navigationTitle("日记")
        .inlineNavigationTitleStyle()
        .navigationBarBackButtonHidden(true)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button {
                    requestClose()
                } label: {
                    Image(systemName: "chevron.left")
                }
                .accessibilityLabel("返回")
            }

            ToolbarItem(placement: .confirmationAction) {
                Button {
                    saveAndDismiss()
                } label: {
                    Image(systemName: "checkmark")
                }
                .disabled(trimmedText.isEmpty)
                .accessibilityLabel("保存")
            }
        }
        .hideTabBarInComposer()
        .onAppear { viewModel.isEditingDiary = true }
        .onDisappear {
            viewModel.isEditingDiary = false
            viewModel.refreshForNewCalendarDay()
        }
        .safeAreaInset(edge: .bottom) {
            if let saveFailureMessage {
                Text(saveFailureMessage)
                    .font(.callout)
                    .foregroundStyle(Color.primaryText)
                    .padding()
                    .frame(maxWidth: .infinity)
                    .background(Color.cardSurface)
                    .accessibilityLabel("保存失败。\(saveFailureMessage)")
            }
        }
        .onReceive(KeyboardObserver.heightPublisher) { height in
            keyboardHeight = height
        }
        .ignoresSafeArea(.keyboard, edges: .bottom)
        .alert("日记还没有保存", isPresented: $isDiscardAlertPresented) {
            Button("离开", role: .destructive) {
                didSave = true
                dismiss()
            }

            Button("保存并离开") {
                saveAndDismiss()
            }
            .disabled(trimmedText.isEmpty)

            Button("继续编辑", role: .cancel) {}
        } message: {
            Text("离开后，这次写下的内容不会保存。")
        }
    }

    private func requestClose() {
        if hasUnsavedContent {
            isDiscardAlertPresented = true
        } else {
            dismiss()
        }
    }

    private func saveAndDismiss() {
        guard trimmedText.isEmpty == false else {
            return
        }

        let saved: Bool
        if let editingEntry {
            saved = viewModel.updateDiaryEntry(id: editingEntry.id, text: trimmedText)
        } else {
            saved = viewModel.addDiaryEntry(text: trimmedText)
        }
        guard saved else {
            saveFailureMessage = viewModel.saveMessage ?? "请稍后重试。正文已保留在编辑框中。"
            viewModel.dismissSaveMessage()
            return
        }
        didSave = true
        dismiss()
    }

    private var hasUnsavedContent: Bool {
        didSave == false && trimmedText != originalText.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var trimmedText: String {
        text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func diaryTextEditor(availableHeight: CGFloat) -> some View {
        ZStack(alignment: .topLeading) {
            DiaryTextEditingView(
                text: $text,
                isFocused: $isEditorFocused,
                keyboardHeight: keyboardHeight,
                keyboardBufferHeight: keyboardBufferHeight
            )
            .padding(14)

            if text.isEmpty {
                Text("写下今天的一点点...")
                    .font(.body)
                    .foregroundStyle(Color.placeholderText)
                    .padding(.horizontal, 20)
                    .padding(.vertical, 22)
                    .allowsHitTesting(false)
            }
        }
        .frame(maxWidth: .infinity)
        .frame(height: editorHeight(availableHeight: availableHeight))
        .background(
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .fill(Color.diaryField)
                .shadow(color: .shadowWarm.opacity(0.10), radius: 14, x: 0, y: 8)
        )
    }

    private func editorHeight(availableHeight: CGFloat) -> CGFloat {
        max(360, availableHeight - topPadding - bottomPadding)
    }
}

private struct DiaryTextEditingView: View {
    @Binding var text: String
    @Binding var isFocused: Bool
    let keyboardHeight: CGFloat
    let keyboardBufferHeight: CGFloat

    var body: some View {
        #if os(iOS)
        DiaryUITextView(
            text: $text,
            isFocused: $isFocused,
            keyboardHeight: keyboardHeight,
            keyboardBufferHeight: keyboardBufferHeight
        )
        #else
        TextEditor(text: $text)
        #endif
    }
}

#if os(iOS)
private struct DiaryUITextView: UIViewRepresentable {
    @Binding var text: String
    @Binding var isFocused: Bool
    let keyboardHeight: CGFloat
    let keyboardBufferHeight: CGFloat

    func makeCoordinator() -> Coordinator {
        Coordinator(text: $text, isFocused: $isFocused)
    }

    func makeUIView(context: Context) -> UITextView {
        let textView = UITextView()
        textView.delegate = context.coordinator
        textView.backgroundColor = .clear
        textView.font = UIFont.preferredFont(forTextStyle: .body)
        textView.adjustsFontForContentSizeCategory = true
        textView.textColor = UIColor(Color.primaryText)
        textView.keyboardDismissMode = .onDrag
        textView.alwaysBounceVertical = true
        textView.showsVerticalScrollIndicator = false
        textView.textContainerInset = UIEdgeInsets(top: 2, left: 0, bottom: 2, right: 0)
        textView.textContainer.lineFragmentPadding = 0
        textView.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return textView
    }

    func updateUIView(_ textView: UITextView, context: Context) {
        context.coordinator.text = $text
        context.coordinator.isFocused = $isFocused

        if textView.text != text {
            textView.text = text
        }

        let bottomInset = keyboardHeight > 0 ? keyboardHeight + keyboardBufferHeight : 0
        let insets = UIEdgeInsets(top: 2, left: 0, bottom: bottomInset, right: 0)
        if textView.contentInset != insets {
            textView.contentInset = insets
            textView.scrollIndicatorInsets = insets
        }

        if isFocused, textView.isFirstResponder == false {
            textView.becomeFirstResponder()
        } else if isFocused == false, textView.isFirstResponder {
            textView.resignFirstResponder()
        }

        if isFocused, keyboardHeight > 0 {
            textView.scrollRangeToVisible(textView.selectedRange)
        }
    }

    final class Coordinator: NSObject, UITextViewDelegate {
        var text: Binding<String>
        var isFocused: Binding<Bool>

        init(text: Binding<String>, isFocused: Binding<Bool>) {
            self.text = text
            self.isFocused = isFocused
        }

        func textViewDidChange(_ textView: UITextView) {
            text.wrappedValue = textView.text
            textView.scrollRangeToVisible(textView.selectedRange)
        }

        func textViewDidBeginEditing(_ textView: UITextView) {
            isFocused.wrappedValue = true
        }

        func textViewDidEndEditing(_ textView: UITextView) {
            isFocused.wrappedValue = false
        }
    }
}
#endif

private extension LocalDate {
    func dateValue(calendar: Calendar = .current) -> Date {
        calendar.date(from: DateComponents(year: year, month: month, day: day)) ?? Date()
    }
}

private extension Array {
    func chunked(into size: Int) -> [[Element]] {
        stride(from: 0, to: count, by: size).map { startIndex in
            Array(self[startIndex..<Swift.min(startIndex + size, count)])
        }
    }
}

private extension View {
    @ViewBuilder
    func cameraStickerPresentation<Content: View>(isPresented: Binding<Bool>, @ViewBuilder content: @escaping () -> Content) -> some View {
        #if os(iOS)
        fullScreenCover(isPresented: isPresented, content: content)
        #else
        sheet(isPresented: isPresented, content: content)
        #endif
    }

    @ViewBuilder
    func hideTabBarInComposer() -> some View {
        #if os(iOS)
        self.toolbar(.hidden, for: .tabBar)
        #else
        self
        #endif
    }
}

private enum KeyboardObserver {
    static var heightPublisher: AnyPublisher<CGFloat, Never> {
        #if os(iOS)
        let showPublisher = NotificationCenter.default.publisher(for: UIResponder.keyboardWillChangeFrameNotification)
            .map { notification -> CGFloat in
                guard let frame = notification.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect else {
                    return 0
                }

                return max(UIScreen.main.bounds.maxY - frame.minY, 0)
            }

        let hidePublisher = NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)
            .map { _ in CGFloat(0) }

        return showPublisher
            .merge(with: hidePublisher)
            .eraseToAnyPublisher()
        #else
        return Just(CGFloat(0)).eraseToAnyPublisher()
        #endif
    }
}

private enum TodayCoordinateSpace {
    static let page = "today-record-page"
}

private struct TrashTargetFramePreferenceKey: PreferenceKey {
    static let defaultValue: CGRect = .zero

    static func reduce(value: inout CGRect, nextValue: () -> CGRect) {
        value = nextValue()
    }
}

private struct StickerSlotFramePreferenceKey: PreferenceKey {
    static let defaultValue: [Int: CGRect] = [:]

    static func reduce(value: inout [Int: CGRect], nextValue: () -> [Int: CGRect]) {
        value.merge(nextValue()) { _, newValue in newValue }
    }
}

private struct StickerPickerFramePreferenceKey: PreferenceKey {
    static let defaultValue: CGRect = .zero

    static func reduce(value: inout CGRect, nextValue: () -> CGRect) {
        value = nextValue()
    }
}

private struct StickerStyleGroup: Identifiable, Equatable {
    let name: String
    let displayName: String
    let stickers: [Sticker]

    var id: String {
        name
    }
}

private enum StickerLibraryItem: Identifiable {
    case category(TodayRecordViewModel.StickerCategoryGroup)
    case addPlaceholder

    var id: String {
        switch self {
        case .category(let group):
            return group.category.id.uuidString
        case .addPlaceholder:
            return "add-placeholder"
        }
    }
}

#if os(iOS)
private struct StickerSearchTextField: UIViewRepresentable {
    @Binding var text: String
    @Binding var isFocused: Bool
    let placeholder: String

    func makeUIView(context: Context) -> UITextField {
        let textField = UITextField(frame: .zero)
        textField.delegate = context.coordinator
        textField.placeholder = placeholder
        textField.borderStyle = .none
        textField.backgroundColor = .clear
        textField.clearButtonMode = .never
        textField.autocorrectionType = .no
        textField.autocapitalizationType = .none
        textField.returnKeyType = .search
        textField.font = UIFont.preferredFont(forTextStyle: .caption1)
        textField.textColor = UIColor(Color.primaryText)
        textField.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        textField.addTarget(context.coordinator, action: #selector(Coordinator.textDidChange(_:)), for: .editingChanged)
        return textField
    }

    func updateUIView(_ textField: UITextField, context: Context) {
        if textField.text != text {
            textField.text = text
        }

        if isFocused, textField.isFirstResponder == false {
            textField.becomeFirstResponder()
        } else if isFocused == false, textField.isFirstResponder {
            textField.resignFirstResponder()
        }
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(text: $text, isFocused: $isFocused)
    }

    final class Coordinator: NSObject, UITextFieldDelegate {
        @Binding private var text: String
        @Binding private var isFocused: Bool

        init(text: Binding<String>, isFocused: Binding<Bool>) {
            self._text = text
            self._isFocused = isFocused
        }

        @objc
        func textDidChange(_ textField: UITextField) {
            text = textField.text ?? ""
        }

        func textFieldDidBeginEditing(_ textField: UITextField) {
            isFocused = true
        }

        func textFieldDidEndEditing(_ textField: UITextField) {
            isFocused = false
        }

        func textFieldShouldReturn(_ textField: UITextField) -> Bool {
            textField.resignFirstResponder()
            return true
        }
    }
}
#else
private struct StickerSearchTextField: View {
    @Binding var text: String
    @Binding var isFocused: Bool
    let placeholder: String

    var body: some View {
        TextField(placeholder, text: $text) { editing in
            isFocused = editing
        }
        .textFieldStyle(.plain)
    }
}
#endif

private extension TodayRecordView {
    private func stickerSlotButton(_ slot: TodayRecordViewModel.StickerSlot) -> some View {
        let isDragging = draggingStickerSlotIndex == slot.index
        let isSwapTarget = swapTargetSlotIndex == slot.index

        return ZStack {
            if let sticker = slot.sticker {
                stickerArtwork(sticker, size: 58)
                    .frame(width: 62, height: 62)
                    .shadow(color: .shadowWarm.opacity(0.34), radius: 12, x: 0, y: 8)
                    .shadow(color: .shadowWarm.opacity(0.16), radius: 3, x: 0, y: 2)
                    .matchedGeometryEffect(id: "\(slot.index)-\(sticker.id)", in: stickerMotionNamespace)
            }

            if slot.index == viewModel.selectedSlotIndex, isSwapTarget == false {
                Circle()
                    .stroke(Color.accentWarm.opacity(0.55), lineWidth: 1.5)
                    .frame(width: 62, height: 62)
            }
        }
        .frame(width: 62, height: 62)
        .scaleEffect(isDragging ? 1.16 : (isSwapTarget ? 0.96 : 1))
        .offset(stickerSlotOffset(for: slot, isDragging: isDragging, isSwapTarget: isSwapTarget))
        .zIndex(isDragging ? 4 : (isSwapTarget ? 1 : 0))
        .contentShape(Circle())
        .background {
            GeometryReader { proxy in
                Color.clear.preference(
                    key: StickerSlotFramePreferenceKey.self,
                    value: [slot.index: proxy.frame(in: .named(TodayCoordinateSpace.page))]
                )
            }
        }
        .onPreferenceChange(StickerSlotFramePreferenceKey.self) { frames in
            stickerSlotFrames.merge(frames) { _, newValue in newValue }
        }
        .gesture(stickerPressGesture(for: slot))
        .animation(.spring(response: 0.22, dampingFraction: 0.78), value: draggingStickerSlotIndex)
        .animation(.spring(response: 0.20, dampingFraction: 0.82), value: swapTargetSlotIndex)
        .accessibilityLabel(slot.sticker?.name ?? "今日贴纸 \(slot.index + 1)")
    }

    private func stickerPressGesture(for slot: TodayRecordViewModel.StickerSlot) -> some Gesture {
        DragGesture(minimumDistance: 0, coordinateSpace: .named(TodayCoordinateSpace.page))
            .onChanged { value in
                guard slot.sticker != nil else {
                    resetStickerDragState()
                    return
                }

                if draggingStickerSlotIndex == slot.index {
                    updateActiveStickerDrag(value, for: slot.index)
                    return
                }

                if pendingStickerPressSlotIndex == nil {
                    dismissStickerSearchKeyboardForStickerPress()
                    beginPendingStickerPress(slotIndex: slot.index)
                }

                if pendingStickerPressSlotIndex == slot.index,
                   dragDistance(value.translation) > 12 {
                    cancelPendingStickerPress()
                }
            }
            .onEnded { value in
                guard slot.sticker != nil else {
                    resetStickerDragState()
                    return
                }

                if draggingStickerSlotIndex == slot.index {
                    finishActiveStickerDrag(value, for: slot.index)
                    resetStickerDragState()
                    return
                }

                if pendingStickerPressSlotIndex == slot.index,
                   dragDistance(value.translation) <= 12 {
                    viewModel.selectSlot(slot.index)
                }
                resetStickerDragState()
            }
    }

    private func beginPendingStickerPress(slotIndex: Int) {
        pendingStickerPressSlotIndex = slotIndex
        let sessionID = stickerDragSessionID + 1
        stickerDragSessionID = sessionID

        DispatchQueue.main.asyncAfter(deadline: .now() + 0.48) {
            guard pendingStickerPressSlotIndex == slotIndex,
                  draggingStickerSlotIndex == nil,
                  stickerDragSessionID == sessionID else {
                return
            }

            prepareStickerDragIfNeeded(slotIndex: slotIndex)
        }
    }

    private func updateActiveStickerDrag(_ drag: DragGesture.Value, for slotIndex: Int) {
        stickerDragOffset = drag.translation
        isTrashTargeted = trashTargetFrame.contains(drag.location)
        updateSwapTarget(at: drag.location, excluding: slotIndex)
    }

    private func finishActiveStickerDrag(_ drag: DragGesture.Value, for slotIndex: Int) {
        if trashTargetFrame.contains(drag.location) {
            withAnimation(.spring(response: 0.24, dampingFraction: 0.82)) {
                viewModel.removeStickerUsage(at: slotIndex)
            }
        } else if let targetSlotIndex = targetSlotIndex(at: drag.location, excluding: slotIndex) {
            withAnimation(.spring(response: 0.28, dampingFraction: 0.78)) {
                viewModel.moveStickerUsage(from: slotIndex, to: targetSlotIndex)
            }
        }
    }

    private func cancelPendingStickerPress() {
        pendingStickerPressSlotIndex = nil
        stickerDragSessionID += 1
    }

    private func dragDistance(_ translation: CGSize) -> CGFloat {
        sqrt(translation.width * translation.width + translation.height * translation.height)
    }

    private func stickerSlotOffset(
        for slot: TodayRecordViewModel.StickerSlot,
        isDragging: Bool,
        isSwapTarget: Bool
    ) -> CGSize {
        if isDragging {
            return stickerDragOffset
        }

        guard isSwapTarget,
              let sourceSlotIndex = draggingStickerSlotIndex,
              let sourceFrame = stickerSlotFrames[sourceSlotIndex],
              let targetFrame = stickerSlotFrames[slot.index] else {
            return .zero
        }

        return CGSize(
            width: clampedDisplacement(sourceFrame.midX - targetFrame.midX),
            height: clampedDisplacement(sourceFrame.midY - targetFrame.midY)
        )
    }

    private func clampedDisplacement(_ value: CGFloat) -> CGFloat {
        let previewDistance = value * 0.72
        return min(max(previewDistance, -48), 48)
    }

    private func prepareStickerDragIfNeeded(slotIndex: Int, allowsHaptic: Bool = true) {
        guard viewModel.slots.contains(where: { $0.index == slotIndex && $0.sticker != nil }) else {
            resetStickerDragState()
            return
        }

        let startsNewSession = draggingStickerSlotIndex != slotIndex || didPrepareCurrentStickerDrag == false
        if startsNewSession {
            didPrepareCurrentStickerDrag = false
            stickerDragSessionID += 1
            stickerDragOffset = .zero
        }

        draggingStickerSlotIndex = slotIndex

        if allowsHaptic, didPrepareCurrentStickerDrag == false {
            triggerStickerDragFeedback()
        }
        didPrepareCurrentStickerDrag = true
    }

    private func resetStickerDragState() {
        draggingStickerSlotIndex = nil
        pendingStickerPressSlotIndex = nil
        isTrashTargeted = false
        swapTargetSlotIndex = nil
        didPrepareCurrentStickerDrag = false
        stickerDragOffset = .zero
        stickerDragSessionID += 1
    }

    private func triggerStickerDragFeedback() {
        #if os(iOS)
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        #endif
    }

    private func targetSlotIndex(at location: CGPoint, excluding sourceSlotIndex: Int) -> Int? {
        let filledSlotIndices = Set(filledStickerSlots.map(\.index))

        return stickerSlotFrames
            .filter { slotIndex, frame in
                filledSlotIndices.contains(slotIndex)
                    && slotIndex != sourceSlotIndex
                    && frame.contains(location)
            }
            .map { $0.key }
            .first
    }

    private func updateSwapTarget(at location: CGPoint, excluding sourceSlotIndex: Int) {
        let nextTarget = isTrashTargeted ? nil : targetSlotIndex(at: location, excluding: sourceSlotIndex)
        guard nextTarget != swapTargetSlotIndex else {
            return
        }

        swapTargetSlotIndex = nextTarget
        if nextTarget != nil {
            triggerSwapTargetFeedback()
        }
    }

    private func triggerSwapTargetFeedback() {
        #if os(iOS)
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        #endif
    }

    @ViewBuilder
    private func stickerLibraryItem(_ item: StickerLibraryItem) -> some View {
        switch item {
        case .category(let group):
            stickerCategoryButton(group)
        case .addPlaceholder:
            stickerLibraryAddPlaceholder
        }
    }

    private func stickerStyleTabs(
        _ styleGroups: [StickerStyleGroup],
        selectedStyleName: String,
        onSelect: @escaping (String) -> Void
    ) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(styleGroups) { styleGroup in
                    Button {
                        onSelect(styleGroup.name)
                    } label: {
                        Text(styleGroup.displayName)
                            .font(.caption.weight(.bold))
                            .foregroundStyle(styleGroup.name == selectedStyleName ? Color.white : Color.primaryText)
                            .padding(.horizontal, 12)
                            .frame(height: 32)
                            .background(
                                Capsule()
                                    .fill(styleGroup.name == selectedStyleName ? Color.accentWarm : Color.diaryField)
                            )
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("查看\(styleGroup.displayName)风格贴纸")
                }
            }
            .padding(.vertical, 2)
        }
    }

    private func stickersInSelectedStyle(for group: TodayRecordViewModel.StickerCategoryGroup) -> [Sticker] {
        let styleGroups = stickerStyleGroups(for: group)
        guard styleGroups.count > 1 else {
            return group.stickers
        }

        let selectedStyleName = selectedStyleName(for: group)
        return styleGroups.first { $0.name == selectedStyleName }?.stickers ?? styleGroups[0].stickers
    }

    private func selectedStyleName(for group: TodayRecordViewModel.StickerCategoryGroup) -> String {
        let styleGroups = stickerStyleGroups(for: group)
        guard let firstStyleName = styleGroups.first?.name else {
            return ""
        }

        return selectedStickerStyleByCategoryID[group.category.id] ?? firstStyleName
    }

    private func stickerStyleGroups(for group: TodayRecordViewModel.StickerCategoryGroup) -> [StickerStyleGroup] {
        let groupedStickers = Dictionary(grouping: group.stickers, by: stickerStyleName(for:))
        return groupedStickers
            .map { styleName, stickers in
                StickerStyleGroup(
                    name: styleName,
                    displayName: stickerStyleDisplayName(styleName),
                    stickers: stickers.sorted { $0.sortOrder < $1.sortOrder }
                )
            }
            .sorted { lhs, rhs in
                if stickerStyleSortOrder(lhs.name) != stickerStyleSortOrder(rhs.name) {
                    return stickerStyleSortOrder(lhs.name) < stickerStyleSortOrder(rhs.name)
                }

                return lhs.displayName < rhs.displayName
            }
    }

    private func stickerStyleName(for sticker: Sticker) -> String {
        let value = sticker.value

        if value.hasPrefix("EventClassic") {
            return "Classic"
        }

        if value.hasPrefix("EventMinimal") {
            return "Minimal"
        }

        if value.hasPrefix("Event") {
            return "Illustrated"
        }

        if value.hasPrefix("MoodCrayon") {
            return "Crayon"
        }

        if value.hasPrefix("MoodGlossy") {
            return "Glossy"
        }

        if value.hasPrefix("SleepCartoon") || value.hasPrefix("DigestionCartoon") {
            return "Cartoon"
        }

        if value.hasPrefix("SportNoPeople") {
            return "NoPeople"
        }

        if value.hasPrefix("Sport") {
            return "People"
        }

        return "Default"
    }

    private func stickerStyleDisplayName(_ styleName: String) -> String {
        switch styleName {
        case "Classic":
            return "Classic"
        case "Illustrated":
            return "Illustrated"
        case "Minimal":
            return "Minimal"
        case "Crayon":
            return "Crayon"
        case "Glossy":
            return "Glossy"
        case "Cartoon":
            return "Cartoon"
        case "People":
            return "人物"
        case "NoPeople":
            return "无人物"
        default:
            return "Default"
        }
    }

    private func stickerStyleSortOrder(_ styleName: String) -> Int {
        switch styleName {
        case "Classic":
            return 0
        case "Illustrated":
            return 1
        case "Minimal":
            return 2
        case "Glossy":
            return 3
        case "Crayon":
            return 4
        case "Cartoon":
            return 5
        case "People":
            return 6
        case "NoPeople":
            return 7
        default:
            return 9
        }
    }

    @ViewBuilder
    private func stickerCategoryButton(_ group: TodayRecordViewModel.StickerCategoryGroup) -> some View {
        if group.usesMenu {
            Button {
                withAnimation(.easeOut(duration: 0.16)) {
                    expandedStickerGroup = group
                }
            } label: {
                stickerCategoryCover(group)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("打开\(group.category.name)贴纸")
        } else if let sticker = group.coverSticker {
            Button {
                viewModel.chooseSticker(sticker)
            } label: {
                stickerCategoryCover(group)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("选择\(group.category.name)贴纸")
        }
    }

    private func stickerCategoryCover(_ group: TodayRecordViewModel.StickerCategoryGroup) -> some View {
        VStack(spacing: 8) {
            if let coverSticker = group.coverSticker {
                stickerLibraryArtworkTile {
                    stickerArtwork(coverSticker, size: 44)
                }
            }

            Text(group.category.name)
                .font(.caption.weight(.bold))
                .foregroundStyle(Color.primaryText)
                .lineLimit(1)
                .minimumScaleFactor(0.78)
        }
        .frame(width: 62, height: 86)
    }

    private var stickerLibraryAddPlaceholder: some View {
        Button {
            dismissStickerSearchKeyboard()
            isCameraStickerPresented = true
        } label: {
        VStack(spacing: 8) {
            stickerLibraryArtworkTile {
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .strokeBorder(Color.secondaryText.opacity(0.48), style: StrokeStyle(lineWidth: 1.5, dash: [5, 4]))
                    .overlay {
                        Image(systemName: "plus")
                            .font(.title3.weight(.semibold))
                            .foregroundStyle(Color.secondaryText.opacity(0.78))
                    }
            }

            Text("添加")
                .font(.caption.weight(.bold))
                .foregroundStyle(Color.secondaryText)
        }
        .frame(width: 62, height: 86)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("拍照添加贴纸")
    }

    private func stickerMenuItem(_ sticker: Sticker) -> some View {
        Button {
            viewModel.chooseSticker(sticker)
            withAnimation(.easeOut(duration: 0.16)) {
                expandedStickerGroup = nil
            }
        } label: {
            VStack(spacing: 7) {
                stickerArtwork(sticker, size: 76)
                    .frame(width: 80, height: 80)

                Text(sticker.name)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Color.primaryText)
                    .lineLimit(1)
                    .minimumScaleFactor(0.68)
            }
            .frame(width: 82, height: 108)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("选择贴纸 \(sticker.name)")
    }

    private func stickerSearchResultItem(_ sticker: Sticker) -> some View {
        Button {
            viewModel.chooseSticker(sticker)
        } label: {
            VStack(spacing: 7) {
                stickerArtwork(sticker, size: 58)
                    .frame(width: 62, height: 62)

                Text(sticker.name)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Color.primaryText)
                    .lineLimit(1)
                    .minimumScaleFactor(0.68)
            }
            .frame(width: 62, height: 86)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("选择贴纸 \(sticker.name)")
    }

    private func stickerMatchesSearch(_ sticker: Sticker, query: String) -> Bool {
        let categoryName = viewModel.categories.first { $0.id == sticker.categoryId }?.name ?? ""
        let keywords = [sticker.name, categoryName].filter { $0.isEmpty == false }

        if keywords.contains(where: { $0.localizedLowercase.contains(query) }) {
            return true
        }

        return keywords.contains { keyword in
            let pinyin = normalizedPinyin(keyword)
            let initials = pinyinInitials(keyword)

            if query.count == 1 {
                return initials.hasPrefix(query)
            }

            return pinyin.contains(query) || initials.contains(query)
        }
    }

    private func normalizedPinyin(_ text: String) -> String {
        let pinyin = text
            .applyingTransform(.mandarinToLatin, reverse: false)?
            .applyingTransform(.stripDiacritics, reverse: false) ?? text

        return pinyin
            .localizedLowercase
            .components(separatedBy: .whitespacesAndNewlines)
            .joined()
    }

    private func pinyinInitials(_ text: String) -> String {
        let pinyin = text
            .applyingTransform(.mandarinToLatin, reverse: false)?
            .applyingTransform(.stripDiacritics, reverse: false) ?? text

        return pinyin
            .localizedLowercase
            .components(separatedBy: .whitespacesAndNewlines)
            .compactMap(\.first)
            .map(String.init)
            .joined()
    }

    private func stickerLibraryArtworkTile<Content: View>(
        size: CGFloat = 58,
        cornerRadius: CGFloat = 18,
        @ViewBuilder content: () -> Content
    ) -> some View {
        RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
            .fill(Color.white.opacity(0.92))
            .frame(width: size, height: size)
            .overlay {
                content()
                    .frame(width: size - 8, height: size - 8)
            }
    }

    @ViewBuilder
    private func stickerArtwork(_ sticker: Sticker, size: CGFloat) -> some View {
        switch sticker.kind {
        case .builtInAsset:
            Image(sticker.value)
                .resizable()
                .scaledToFit()
                .frame(width: size, height: size)
                .shadow(color: .shadowWarm.opacity(0.24), radius: 5, x: 0, y: 3)
        case .symbol:
            Image(systemName: sticker.value)
                .font(.system(size: size * 0.64, weight: .semibold))
                .frame(width: size, height: size)
                .shadow(color: .shadowWarm.opacity(0.20), radius: 4, x: 0, y: 2)
        case .customImage:
            CustomStickerArtwork(sticker: sticker, size: size)
                .shadow(color: .shadowWarm.opacity(0.18), radius: 4, x: 0, y: 2)
        case .emoji:
            Text(sticker.value)
                .font(.system(size: size * 0.68))
                .frame(width: size, height: size)
                .shadow(color: .shadowWarm.opacity(0.18), radius: 4, x: 0, y: 2)
        }
    }

    private func cardHeader(title: String) -> some View {
        HStack(alignment: .center) {
            Text(title)
                .font(AppFonts.titleFont(size: 22))
                .foregroundStyle(Color.primaryText)

            Spacer()
        }
    }
}

private struct AddStickerSlotButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.93 : 1)
            .shadow(
                color: .shadowWarm.opacity(configuration.isPressed ? 0.12 : 0.06),
                radius: configuration.isPressed ? 6 : 3,
                x: 0,
                y: configuration.isPressed ? 3 : 1
            )
            .animation(.spring(response: 0.2, dampingFraction: 0.72), value: configuration.isPressed)
    }
}

private struct CardContainer<Content: View>: View {
    let cardPadding: CGFloat
    let cardCornerRadius: CGFloat
    var fill: Color = Color.cardSurface
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            content
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(cardPadding)
        .background(
            RoundedRectangle(cornerRadius: cardCornerRadius, style: .continuous)
                .fill(fill)
                .shadow(color: .shadowWarm.opacity(0.17), radius: 20, x: 0, y: 11)
                .shadow(color: .shadowWarm.opacity(0.06), radius: 4, x: 0, y: 2)
        )
    }
}

private extension View {
    @ViewBuilder
    func keyboardDismissMode() -> some View {
        #if os(iOS)
        self.scrollDismissesKeyboard(.interactively)
        #else
        self
        #endif
    }

    @ViewBuilder
    func inlineNavigationTitleStyle() -> some View {
        #if os(iOS)
        self.navigationBarTitleDisplayMode(.inline)
        #else
        self
        #endif
    }
}

private extension Color {
    static let primaryText = Color(red: 0.22, green: 0.19, blue: 0.16)
    static let secondaryText = Color(red: 0.55, green: 0.49, blue: 0.42)
    static let placeholderText = Color(red: 0.66, green: 0.58, blue: 0.50)
    static let cardSurface = Color(red: 1.0, green: 0.985, blue: 0.955)
    static let peachCard = Color(red: 1.0, green: 0.925, blue: 0.875)
    static let diaryField = Color(red: 0.99, green: 0.955, blue: 0.90)
    static let cardStroke = Color(red: 0.88, green: 0.79, blue: 0.69)
    static let shadowWarm = Color(red: 0.42, green: 0.30, blue: 0.18)
    static let mintInk = Color(red: 0.30, green: 0.55, blue: 0.42)
    static let mintSoft = Color(red: 0.84, green: 0.94, blue: 0.87)
    static let futurePurple = Color(red: 0.62, green: 0.42, blue: 0.66)
    static let accentWarm = Color(red: 0.92, green: 0.52, blue: 0.40)

    static func slotTint(for index: Int) -> Color {
        let palette = [
            Color(red: 0.78, green: 0.90, blue: 1.0),
            Color(red: 1.0, green: 0.82, blue: 0.86),
            Color(red: 0.80, green: 0.92, blue: 0.72),
            Color(red: 1.0, green: 0.84, blue: 0.66),
            Color(red: 0.86, green: 0.90, blue: 1.0),
            Color(red: 0.87, green: 0.95, blue: 0.90)
        ]
        return palette[index % palette.count]
    }

    static func stickerTint(for name: String) -> Color {
        switch name {
        case "心情":
            return Color(red: 1.0, green: 0.84, blue: 0.88)
        case "睡眠":
            return Color(red: 0.78, green: 0.90, blue: 1.0)
        case "事件":
            return Color(red: 1.0, green: 0.86, blue: 0.68)
        case "运动":
            return Color(red: 0.82, green: 0.94, blue: 0.86)
        case "排便":
            return Color(red: 0.88, green: 0.82, blue: 0.72)
        default:
            return Color(red: 0.90, green: 0.86, blue: 0.96)
        }
    }
}
