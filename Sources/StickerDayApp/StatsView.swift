import SwiftUI
import StickerDayModels

struct StatsView: View {
    @StateObject var viewModel: StatsViewModel
    @State private var isSidebarCollapsed = false
    @State private var dateNumberMonthIDs: Set<String> = []
    @State private var didScrollToCurrentMonth = false
    @State private var expandedMonth: StatsViewModel.DisplayMonth?
    @State private var selectedRecordDetail: StatsViewModel.DayRecordDetail?
    @State private var suppressTapUntil = Date.distantPast
    @GestureState private var pressedPreviewDate: LocalDate?

    private let horizontalPadding: CGFloat = 20
    private let contentTopPadding: CGFloat = 74
    private let cardCornerRadius: CGFloat = 22
    private let monthListLeadingOffset: CGFloat = 8
    private let collapsedMonthListLeadingOffset: CGFloat = 0
    private let calendarColumnSpacing: CGFloat = 7
    private let sidebarLayoutWidth: CGFloat = 44
    private let sidebarRailWidth: CGFloat = 60
    private let sidebarButtonSize: CGFloat = 44
    private let toolbarButtonSize: CGFloat = 44

    var body: some View {
        ZStack {
            PaperBackground()

            GeometryReader { proxy in
                HStack(alignment: .top, spacing: isSidebarCollapsed ? 0 : 14) {
                    if isSidebarCollapsed == false {
                        sidebar(maxHeight: proxy.size.height - contentTopPadding - 44)
                            .frame(width: sidebarLayoutWidth)
                            .padding(.top, contentTopPadding)
                            .transition(.move(edge: .leading).combined(with: .opacity))
                    }

                    monthList
                        .frame(maxWidth: .infinity)
                        .padding(.leading, isSidebarCollapsed ? collapsedMonthListLeadingOffset : monthListLeadingOffset)
                }
                .padding(.horizontal, horizontalPadding)
                .padding(.bottom, 20)
            }

        }
        .overlayPreferenceValue(DayCellBoundsPreferenceKey.self) { bounds in
            GeometryReader { proxy in
                pressedStickerPreview(bounds: bounds, proxy: proxy)
            }
            .allowsHitTesting(false)
        }
        .navigationTitle("统计")
        .statsInlineNavigationTitle()
        #if os(iOS)
        .toolbarBackground(.hidden, for: .navigationBar)
        #endif
        .toolbar {
            #if os(iOS)
            ToolbarItem(placement: .navigationBarLeading) {
                sidebarToggleButton
            }
            #else
            ToolbarItem {
                sidebarToggleButton
            }
            #endif
        }
        .onAppear {
            viewModel.reload()
        }
        .sheet(item: $expandedMonth) { month in
            expandedMonthSheet(month)
        }
        .sheet(item: $selectedRecordDetail) { detail in
            dayRecordSheet(detail)
                .statsBottomSheetPresentation()
        }
    }

    private var sidebarToggleButton: some View {
        Button {
            withAnimation(.easeOut(duration: 0.18)) {
                isSidebarCollapsed.toggle()
            }
        } label: {
            Image(systemName: isSidebarCollapsed ? "sidebar.squares.left" : "sidebar.left")
                .font(.headline.weight(.semibold))
                .foregroundStyle(Color.statsPrimaryText)
                .frame(width: toolbarButtonSize, height: toolbarButtonSize)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(isSidebarCollapsed ? "展开分类栏" : "收起分类栏")
    }

    private func sidebar(maxHeight: CGFloat) -> some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .center, spacing: 12) {
                ForEach(viewModel.categoryGroups) { group in
                    categoryButton(group)
                }
            }
            .frame(width: sidebarRailWidth)
            .padding(.vertical, 8)
        }
        .statsTopScrollEdge(hidden: true)
        .frame(width: sidebarRailWidth, height: sidebarHeight(maxHeight: maxHeight), alignment: .top)
        .mask {
            Capsule()
                .frame(width: sidebarButtonSize)
                .padding(.vertical, (sidebarRailWidth - sidebarButtonSize) / 2)
        }
        .background(
            RoundedRectangle(cornerRadius: 28, style: .continuous)
                .fill(Color.statsCardSurface)
                .shadow(color: .statsShadow.opacity(0.12), radius: 16, x: 0, y: 8)
        )
    }

    private func sidebarHeight(maxHeight: CGFloat) -> CGFloat {
        let itemCount = CGFloat(viewModel.categoryGroups.count)
        let contentHeight = itemCount * sidebarButtonSize + max(itemCount - 1, 0) * 12 + 16
        return min(max(contentHeight, 60), maxHeight)
    }

    private func categoryButton(_ group: StatsViewModel.StickerCategoryGroup) -> some View {
        let isSelected = viewModel.selectedCategoryID == group.category.id

        return Button {
            withAnimation(.easeOut(duration: 0.16)) {
                viewModel.selectCategory(group.category)
            }
        } label: {
            ZStack {
                if isSelected {
                    Circle()
                        .fill(Color.statsSelectedSurface)
                }

                categoryCover(group, isSelected: isSelected)
            }
            .frame(width: sidebarButtonSize, height: sidebarButtonSize)
            .overlay {
                if isSelected {
                    Circle()
                        .strokeBorder(Color.statsAccent.opacity(0.38), lineWidth: 1.5)
                }
            }
            .frame(width: sidebarRailWidth, height: sidebarButtonSize)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("查看\(group.category.name)分类分布")
    }

    private var monthList: some View {
        ScrollViewReader { proxy in
            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 14) {
                    ForEach(viewModel.displayMonths) { month in
                        monthCard(month)
                            .id(month.id)
                    }

                    if let emptyText = emptyStateText {
                        Text(emptyText)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(Color.statsSecondaryText)
                            .frame(maxWidth: .infinity, alignment: .center)
                            .padding(.vertical, 12)
                    }
                }
                .padding(.bottom, 88)
                .frame(maxWidth: .infinity)
                .contentShape(Rectangle())
            }
            .contentMargins(.top, contentTopPadding, for: .scrollContent)
            .statsTopScrollEdge(hidden: true)
            .onAppear {
                scrollToCurrentMonth(using: proxy)
            }
            .onChange(of: viewModel.displayMonths) { _, _ in
                scrollToCurrentMonth(using: proxy)
            }
        }
    }

    private func monthCard(_ month: StatsViewModel.DisplayMonth) -> some View {
        let showsDateNumbers = dateNumberMonthIDs.contains(month.id)

        return VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .center) {
                Button {
                    expandedMonth = month
                } label: {
                    Text(month.title)
                        .font(AppFonts.titleFont(size: 16, relativeTo: .headline))
                        .foregroundStyle(Color.statsPrimaryText)
                        .lineLimit(1)
                        .minimumScaleFactor(0.72)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("放大查看\(month.title)")

                Spacer()

                Button {
                    withAnimation(.easeOut(duration: 0.16)) {
                        toggleDateNumbers(for: month)
                    }
                } label: {
                    Image(systemName: showsDateNumbers ? "photo.on.rectangle" : "calendar")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(Color.statsPrimaryText)
                        .frame(width: 36, height: 28)
                        .background(Capsule().fill(Color.statsSelectedSurface))
                }
                .buttonStyle(.plain)
                .accessibilityLabel(showsDateNumbers ? "显示贴纸" : "显示日期数字")
            }

            calendarGrid(for: month, showsDateNumbers: showsDateNumbers)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(
            RoundedRectangle(cornerRadius: cardCornerRadius, style: .continuous)
                .fill(Color.statsCardSurface)
                .shadow(color: .statsShadow.opacity(0.12), radius: 16, x: 0, y: 8)
        )
    }

    private func calendarGrid(
        for month: StatsViewModel.DisplayMonth,
        showsDateNumbers: Bool,
        isExpanded: Bool = false
    ) -> some View {
        let rowSpacing: CGFloat = isExpanded ? 8 : 5

        let cells = monthCells(for: month)
        return VStack(spacing: rowSpacing) {
            ForEach(0..<(cells.count / 7), id: \.self) { week in
                HStack(spacing: calendarColumnSpacing) {
                    ForEach(0..<7, id: \.self) { weekday in
                        Group {
                            if let date = cells[week * 7 + weekday] {
                                dayCell(date, showsDateNumbers: showsDateNumbers, isExpanded: isExpanded)
                            } else {
                                Color.clear.aspectRatio(1, contentMode: .fit)
                            }
                        }
                        .frame(minWidth: 0, maxWidth: .infinity)
                    }
                }
            }
        }
    }

    private func dayCell(_ date: LocalDate, showsDateNumbers: Bool, isExpanded: Bool = false) -> some View {
        let stickers = viewModel.stickers(on: date)
        let displaySticker = stickerToDisplay(from: stickers, on: date)
        let hasStickers = stickers.isEmpty == false
        let hasDiary = viewModel.hasDiary(on: date)
        let isPreviewing = pressedPreviewDate == date

        return ZStack {
            RoundedRectangle(cornerRadius: 13, style: .continuous)
                .fill(hasStickers ? Color.statsMarkedSurface : Color.statsDaySurface.opacity(0.72))

            if showsDateNumbers {
                Text("\(date.day)")
                    .font(.body.weight(.semibold))
                    .foregroundStyle(Color.statsPrimaryText)
                    .monospacedDigit()
            } else if let displaySticker {
                stickerArtwork(displaySticker, size: isExpanded ? 46 : 34)
                    .frame(width: isExpanded ? 52 : 38, height: isExpanded ? 52 : 38)
                    .scaleEffect(isExpanded ? 1 : (isPreviewing ? 1.12 : 1))
            } else if hasDiary {
                Image(systemName: "text.alignleft")
                    .font(.caption)
                    .foregroundStyle(Color.statsSecondaryText)
            }

            if stickers.count > 1 && isPreviewing == false {
                Circle()
                    .fill(Color.statsAccent)
                    .frame(width: 8, height: 8)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
                    .padding(5)
            }

        }
        .aspectRatio(isExpanded ? 1.08 : 1.35, contentMode: .fit)
        .frame(minHeight: displaySticker != nil && !showsDateNumbers ? (isExpanded ? 52 : 38) : nil)
        .contentShape(Rectangle())
        .anchorPreference(key: DayCellBoundsPreferenceKey.self, value: .bounds) { anchor in
            [date: anchor]
        }
        .onTapGesture {
            guard Date() >= suppressTapUntil else {
                return
            }

            selectedRecordDetail = viewModel.recordDetail(on: date)
        }
        .simultaneousGesture(stickers.count > 1 ? previewGesture(for: date) : nil)
        .accessibilityLabel("\(date.month)月\(date.day)日，\(stickers.count)个贴纸\(hasDiary ? "，有日记" : "")")
    }

    @ViewBuilder
    private func pressedStickerPreview(
        bounds: [LocalDate: Anchor<CGRect>],
        proxy: GeometryProxy
    ) -> some View {
        if let pressedPreviewDate,
           let anchor = bounds[pressedPreviewDate] {
            let rect = proxy[anchor]
            let stickers = viewModel.stickers(on: pressedPreviewDate)
            if stickers.count > 1 {
                let estimatedWidth = min(CGFloat(stickers.count) * 70 + 32, proxy.size.width - 40)
                let xPosition = min(
                    max(rect.midX, estimatedWidth / 2 + 20),
                    proxy.size.width - estimatedWidth / 2 - 20
                )
                let yPosition = max(rect.minY - 42, 58)

                multiStickerPreview(stickers)
                    .frame(maxWidth: proxy.size.width - 40)
                    .position(x: xPosition, y: yPosition)
                    .transition(.scale(scale: 0.94).combined(with: .opacity))
                    .zIndex(100)
            }
        }
    }

    private func multiStickerPreview(_ stickers: [Sticker]) -> some View {
        HStack(spacing: 12) {
            ForEach(stickers) { sticker in
                stickerArtwork(sticker, size: 58)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .fixedSize(horizontal: true, vertical: true)
        .background(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .fill(Color.statsCardSurface)
                .shadow(color: .statsShadow.opacity(0.22), radius: 18, x: 0, y: 10)
        )
        .overlay(alignment: .bottom) {
            Triangle()
                .fill(Color.statsCardSurface)
                .frame(width: 16, height: 9)
                .offset(y: 8)
        }
    }

    private func previewGesture(for date: LocalDate) -> some Gesture {
        LongPressGesture(minimumDuration: 0.35, maximumDistance: 8)
            .sequenced(before: LongPressGesture(minimumDuration: .infinity, maximumDistance: 8))
            .updating($pressedPreviewDate) { value, state, transaction in
                if case .second(true, _) = value {
                    transaction.animation = .easeOut(duration: 0.16)
                    state = date
                }
            }
            .onEnded { value in
                guard case .second(true, _) = value else {
                    return
                }

                suppressTapUntil = Date().addingTimeInterval(0.25)
            }
    }

    private func expandedMonthSheet(_ month: StatsViewModel.DisplayMonth) -> some View {
        ZStack {
            PaperBackground()

            VStack(alignment: .leading, spacing: 16) {
                HStack {
                    Text(month.title)
                        .font(AppFonts.titleFont(size: 22))
                        .foregroundStyle(Color.statsPrimaryText)

                    Spacer()

                    Button {
                        expandedMonth = nil
                    } label: {
                        Image(systemName: "xmark")
                            .font(.headline.weight(.semibold))
                            .foregroundStyle(Color.statsPrimaryText)
                            .frame(width: 40, height: 40)
                            .background(Circle().fill(Color.statsCardSurface))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("关闭")
                }

                calendarGrid(
                    for: month,
                    showsDateNumbers: dateNumberMonthIDs.contains(month.id),
                    isExpanded: true
                )

                Spacer(minLength: 0)
            }
            .padding(.horizontal, 22)
            .padding(.top, 24)
        }
    }

    private func dayRecordSheet(_ detail: StatsViewModel.DayRecordDetail) -> some View {
        NavigationStack {
            ZStack {
                PaperBackground()

                ScrollView(.vertical, showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 20) {
                        Text(detail.title)
                            .font(AppFonts.titleFont(size: 22))
                            .foregroundStyle(Color.statsPrimaryText)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.top, 2)
                            .padding(.horizontal, 18)

                        VStack(alignment: .leading, spacing: 10) {
                            Text("贴纸")
                                .font(AppFonts.titleFont(size: 15, relativeTo: .subheadline))
                                .foregroundStyle(Color.statsSecondaryText)
                                .padding(.horizontal, 18)

                            if detail.stickers.isEmpty == false {
                                LazyVGrid(columns: detailStickerColumns, alignment: .leading, spacing: 14) {
                                    ForEach(detail.stickers) { sticker in
                                        stickerDetailItem(sticker)
                                    }
                                }
                            } else {
                                emptyDetailText
                            }
                        }

                        VStack(alignment: .leading, spacing: 10) {
                            Text("日记")
                                .font(AppFonts.titleFont(size: 15, relativeTo: .subheadline))
                                .foregroundStyle(Color.statsSecondaryText)
                                .padding(.horizontal, 18)

                            if detail.record.diaryEntries.isEmpty == false {
                                ForEach(detail.record.diaryEntries.sorted { $0.createdAt < $1.createdAt }) { entry in
                                    NavigationLink(value: entry) {
                                        diaryPreviewItem(entry)
                                    }
                                    .buttonStyle(.plain)
                                }
                            } else {
                                emptyDetailText
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.top, 18)
                    .padding(.bottom, 44)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.statsDaySurface.opacity(0.32))
                .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
                .padding(.horizontal, 18)
                .padding(.top, 12)
                .padding(.bottom, 20)
            }
            .navigationDestination(for: DiaryEntry.self) { entry in
                diaryDetailView(entry, title: detail.title)
            }
        }
    }

    private func stickerDetailItem(_ sticker: Sticker) -> some View {
        VStack(spacing: 6) {
            stickerArtwork(sticker, size: 76)
                .shadow(color: .statsShadow.opacity(0.24), radius: 9, x: 0, y: 6)

            Text(sticker.name)
                .font(.caption2.weight(.semibold))
                .foregroundStyle(Color.statsSecondaryText)
                .multilineTextAlignment(.center)
                .lineLimit(2)
                .minimumScaleFactor(0.78)
        }
        .frame(maxWidth: .infinity, minHeight: 112)
    }

    private func diaryPreviewItem(_ entry: DiaryEntry) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(diaryPreviewText(entry.text))
                .font(.body)
                .foregroundStyle(Color.statsPrimaryText)
                .lineLimit(4)
                .frame(maxWidth: .infinity, alignment: .leading)

            Text("查看完整日记")
                .font(.caption.weight(.semibold))
                .foregroundStyle(Color.statsAccent)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(Color.statsCardSurface)
        )
        .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private func diaryDetailView(_ entry: DiaryEntry, title: String) -> some View {
        ZStack {
            PaperBackground()

            ScrollView(.vertical, showsIndicators: false) {
                Text(entry.text)
                    .font(.body)
                    .foregroundStyle(Color.statsPrimaryText)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(18)
                    .background(
                        RoundedRectangle(cornerRadius: 18, style: .continuous)
                            .fill(Color.statsCardSurface)
                    )
                    .padding(18)
                    .padding(.top, 20)
                    .padding(.bottom, 28)
            }
        }
        .navigationTitle(title)
        .statsInlineNavigationTitle()
    }

    private func diaryPreviewText(_ text: String) -> String {
        let limit = 96
        guard text.count > limit else {
            return text
        }

        let endIndex = text.index(text.startIndex, offsetBy: limit)
        return String(text[..<endIndex]) + "..."
    }

    private var emptyDetailText: some View {
        Text("当天并没有任何记录")
            .font(.footnote)
            .foregroundStyle(Color.statsSecondaryText)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.vertical, 2)
    }

    private var emptyStateText: String? {
        guard viewModel.hasRecords else {
            return "还没有保存过贴纸记录。先在今日页贴一个贴纸吧。"
        }

        return viewModel.markedDates.isEmpty ? "这个分类还没有出现过。" : nil
    }

    private var detailStickerColumns: [GridItem] {
        [
            GridItem(.flexible(), spacing: 12),
            GridItem(.flexible(), spacing: 12),
            GridItem(.flexible(), spacing: 12)
        ]
    }

    private func toggleDateNumbers(for month: StatsViewModel.DisplayMonth) {
        if dateNumberMonthIDs.contains(month.id) {
            dateNumberMonthIDs.remove(month.id)
        } else {
            dateNumberMonthIDs.insert(month.id)
        }
    }

    private func scrollToCurrentMonth(using proxy: ScrollViewProxy) {
        guard didScrollToCurrentMonth == false else {
            return
        }

        didScrollToCurrentMonth = true
        DispatchQueue.main.async {
            withAnimation(.easeOut(duration: 0.24)) {
                proxy.scrollTo(viewModel.currentMonth.id, anchor: .top)
            }
        }
    }

    private func monthCells(for month: StatsViewModel.DisplayMonth) -> [LocalDate?] {
        var calendar = Calendar(identifier: .gregorian)
        calendar.firstWeekday = 2

        guard
            let firstDate = calendar.date(from: DateComponents(year: month.year, month: month.month, day: 1)),
            let dayRange = calendar.range(of: .day, in: .month, for: firstDate)
        else {
            return []
        }

        let weekday = calendar.component(.weekday, from: firstDate)
        let leadingEmptyCount = (weekday - calendar.firstWeekday + 7) % 7
        var cells = Array<LocalDate?>(repeating: nil, count: leadingEmptyCount)
        cells.append(contentsOf: dayRange.map { day in
            LocalDate(year: month.year, month: month.month, day: day)
        })

        while cells.count % 7 != 0 {
            cells.append(nil)
        }

        return cells
    }

    private func stickerToDisplay(from stickers: [Sticker], on date: LocalDate) -> Sticker? {
        guard stickers.isEmpty == false else {
            return nil
        }

        let index = abs(date.year * 372 + date.month * 31 + date.day) % stickers.count
        return stickers[index]
    }

    private func categoryCover(_ group: StatsViewModel.StickerCategoryGroup, isSelected: Bool) -> some View {
        Group {
            if let coverSticker = group.stickers.first {
                stickerArtwork(coverSticker, size: isSelected ? 35 : 32)
            } else {
                Image(systemName: "square.grid.2x2")
                    .font(.headline.weight(.semibold))
                    .foregroundStyle(Color.statsAccent)
            }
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
        case .symbol:
            Image(systemName: sticker.value)
                .font(.system(size: size * 0.62, weight: .semibold))
                .frame(width: size, height: size)
        case .customImage:
            CustomStickerArtwork(sticker: sticker, size: size)
        case .emoji:
            Text(sticker.value)
                .font(.system(size: size * 0.68))
                .frame(width: size, height: size)
        }
    }
}

private struct Triangle: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: rect.midX, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.minX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
        path.closeSubpath()
        return path
    }
}

private struct DayCellBoundsPreferenceKey: PreferenceKey {
    static let defaultValue: [LocalDate: Anchor<CGRect>] = [:]

    static func reduce(value: inout [LocalDate: Anchor<CGRect>], nextValue: () -> [LocalDate: Anchor<CGRect>]) {
        value.merge(nextValue(), uniquingKeysWith: { _, new in new })
    }
}

private extension View {
    @ViewBuilder
    func statsTopScrollEdge(hidden: Bool) -> some View {
        #if os(iOS)
        if #available(iOS 26.0, *) {
            if hidden {
                self.scrollEdgeEffectHidden(true, for: .top)
            } else {
                self.scrollEdgeEffectStyle(.soft, for: .top)
            }
        } else {
            self
        }
        #else
        self
        #endif
    }

    @ViewBuilder
    func statsInlineNavigationTitle() -> some View {
        #if os(iOS)
        self.navigationBarTitleDisplayMode(.inline)
        #else
        self
        #endif
    }

    @ViewBuilder
    func statsBottomSheetPresentation() -> some View {
        #if os(iOS)
        self
            .presentationDetents([.medium, .large])
            .presentationDragIndicator(.visible)
        #else
        self
        #endif
    }
}

private extension Color {
    static let statsPrimaryText = Color(red: 0.22, green: 0.19, blue: 0.16)
    static let statsSecondaryText = Color(red: 0.55, green: 0.49, blue: 0.42)
    static let statsCardSurface = Color(red: 1.0, green: 0.985, blue: 0.955)
    static let statsDaySurface = Color(red: 0.99, green: 0.955, blue: 0.90)
    static let statsMarkedSurface = Color(red: 1.0, green: 0.975, blue: 0.925)
    static let statsSelectedSurface = Color(red: 0.84, green: 0.94, blue: 0.87)
    static let statsAccent = Color(red: 0.92, green: 0.52, blue: 0.40)
    static let statsShadow = Color(red: 0.42, green: 0.30, blue: 0.18)
}
