import SwiftUI

private struct PhotoSearchRequest: Equatable {
    let id = UUID()
    let query: String
    let scope: PhotoSearchScope
}

struct PhotoSearchView<QuotaPrompt: View>: View {
    @ObservedObject var photoLibrary: PhotoLibraryStore
    let onDecision: (PhotoItem, SwipeDecision) -> OrganizeFreeQuota?
    let onUndoDecision: (PhotoItem) -> Void
    let onDeleteSession: ([PhotoItem], @escaping (OrganizeDeletionResult) -> Void) -> Void
    let onBack: () -> Void
    @Binding var showsOrganizer: Bool
    @Binding var showPaywall: Bool
    let paywallEntryReason: String
    let quotaPrompt: QuotaPrompt
    var freeQuota: OrganizeFreeQuota? = nil
    var finishOrganizingRequest = 0
    var onReachFreeQuota: ((_ exceeded: Bool) -> Bool)? = nil
    var onPendingDeletionUsageChange: ((DeletionQuotaUsage.Pending) -> Void)? = nil

    @State private var query = ""
    @State private var request: PhotoSearchRequest?
    @State private var results: [PhotoItem] = []
    @State private var hasSearched = false
    @State private var organizeQueue: [PhotoItem] = []
    @State private var organizeTotalCount = 0
    @State private var handledSearchPhotoIDs: Set<String> = []
    @State private var scope = PhotoSearchScope()
    @State private var showsScopeSettings = false
    @State private var didPrepareScope = false
    @AppStorage("photoSearch.scope.mode") private var storedScopeMode = PhotoSearchScopeMode.recent.rawValue
    @AppStorage("photoSearch.scope.recentLimit") private var storedRecentLimit = 1_000
    @AppStorage("photoSearch.scope.startYear") private var storedStartYear = Calendar.current.component(.year, from: Date())
    @AppStorage("photoSearch.scope.endYear") private var storedEndYear = Calendar.current.component(.year, from: Date())
    @FocusState private var isSearchFocused: Bool

    private let suggestions = ["证件", "水果", "宠物", "美食", "汽车", "截图"]
    private let columns = [
        GridItem(.adaptive(minimum: 136, maximum: 210), spacing: 10)
    ]

    var body: some View {
        VStack(spacing: 0) {
            header
            searchField
            scopeIndicator
            searchContent
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.tidyBackground)
        .fullScreenCover(isPresented: $showsOrganizer) {
            OrganizeView(
                inbox: $organizeQueue,
                source: .search(totalCount: organizeTotalCount),
                progressTotalCount: photoLibrary.progressTotalCount,
                reviewedCount: photoLibrary.reviewedCount,
                albums: photoLibrary.albums,
                onDecision: { photo, decision in
                    handledSearchPhotoIDs.insert(photo.id)
                    return onDecision(photo, decision)
                },
                onUndoDecision: { photo in
                    handledSearchPhotoIDs.remove(photo.id)
                    onUndoDecision(photo)
                },
                onLoadNextBatch: { 0 },
                onAddToAlbum: { photo, album in
                    await photoLibrary.addPhoto(photo, to: album)
                },
                onCreateAlbum: { name, photo in
                    await photoLibrary.createAlbum(named: name, initialPhoto: photo)
                },
                onDeleteSession: onDeleteSession,
                onClose: { showsOrganizer = false },
                freeQuota: freeQuota,
                finishOrganizingRequest: finishOrganizingRequest,
                onReachFreeQuota: onReachFreeQuota,
                onPendingDeletionUsageChange: onPendingDeletionUsageChange
            )
            .modifier(OrganizeQuotaPrompts(
                showPaywall: $showPaywall,
                paywallEntryReason: paywallEntryReason,
                prompt: quotaPrompt
            ))
        }
        .sheet(isPresented: $showsScopeSettings, onDismiss: refreshSearchForScope) {
            PhotoSearchScopeSettingsView(
                scope: $scope,
                totalPhotoCount: photoLibrary.searchablePhotoCount,
                availableYears: availableYears
            )
            .presentationDetents([.medium, .large])
            .presentationDragIndicator(.visible)
        }
        .task(id: request?.id) {
            guard let request else { return }
            hasSearched = false
            results = []
            handledSearchPhotoIDs = []
            let found = await photoLibrary.searchPhotos(matching: request.query, scope: request.scope)
            guard !Task.isCancelled else { return }
            results = found
            hasSearched = true
        }
        .onChange(of: query) { value in
            if value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                results = []
                hasSearched = false
            }
        }
        .onChange(of: scope) { value in
            storedScopeMode = value.mode.rawValue
            storedRecentLimit = value.recentLimit
            storedStartYear = value.startYear
            storedEndYear = value.endYear
        }
        .onAppear {
            prepareInitialScope()
            isSearchFocused = true
        }
    }

    private var header: some View {
        ZStack {
            Text("搜索照片")
                .font(.system(size: 24, weight: .bold, design: .rounded))
                .foregroundStyle(Color.tidyInk)

            HStack {
                Button(action: onBack) {
                    Image(systemName: "chevron.left")
                        .font(.system(size: 23, weight: .bold))
                        .foregroundStyle(Color.tidyInk)
                        .frame(width: 54, height: 54)
                        .background(Color.tidySurface, in: Circle())
                        .shadow(color: Color.black.opacity(0.07), radius: 16, y: 8)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("返回")

                Spacer()

                Button { showsScopeSettings = true } label: {
                    Image(systemName: "slider.horizontal.3")
                        .font(.system(size: 20, weight: .bold))
                        .foregroundStyle(Color.tidyAccent)
                        .frame(width: 54, height: 54)
                        .background(Color.tidySurface, in: Circle())
                        .shadow(color: Color.black.opacity(0.07), radius: 16, y: 8)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("分析范围")
            }
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 10)
    }

    private var searchField: some View {
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(Color.tidyMuted)

            TextField("搜索证件、水果、宠物…", text: $query)
                .font(.system(size: 16, weight: .medium, design: .rounded))
                .foregroundStyle(Color.tidyInk)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .submitLabel(.search)
                .focused($isSearchFocused)
                .onSubmit(submitSearch)

            if !query.isEmpty {
                Button {
                    query = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(Color.tidyMuted)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("清除搜索")
            }

            Button(action: submitSearch) {
                Text("搜索")
                    .font(.system(size: 14, weight: .bold, design: .rounded))
                    .foregroundStyle(Color.tidyOnAccent)
                    .padding(.horizontal, 14)
                    .frame(height: 36)
                    .background(Color.tidyAccent, in: Capsule())
            }
            .buttonStyle(.plain)
            .disabled(query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || photoLibrary.isSearchingPhotos)
            .opacity(query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? 0.45 : 1)
        }
        .padding(.leading, 16)
        .padding(.trailing, 7)
        .frame(height: 52)
        .background(Color.tidySurface, in: Capsule())
        .overlay(Capsule().stroke(Color.tidyHairline, lineWidth: 1))
        .padding(.horizontal, 18)
        .padding(.bottom, 14)
        .frame(maxWidth: 760)
        .frame(maxWidth: .infinity)
    }

    private var scopeIndicator: some View {
        Button { showsScopeSettings = true } label: {
            HStack(spacing: 7) {
                Image(systemName: scope.mode == .recent ? "photo.stack" : "calendar")
                Text(scopeSummary)
                Image(systemName: "chevron.down")
                    .font(.system(size: 10, weight: .bold))
            }
            .font(.system(size: 13, weight: .bold, design: .rounded))
            .foregroundStyle(Color.tidyAccent)
            .padding(.horizontal, 14)
            .frame(height: 34)
            .background(Color.tidyAccent.opacity(0.10), in: Capsule())
        }
        .buttonStyle(.plain)
        .padding(.bottom, 10)
    }

    @ViewBuilder
    private var searchContent: some View {
        if photoLibrary.isSearchingPhotos {
            VStack(spacing: 12) {
                VStack(spacing: 10) {
                    ProgressView(value: photoLibrary.photoSearchProgress?.fraction ?? 0)
                        .tint(Color.tidyAccent)
                        .frame(maxWidth: 320)

                    Text(searchProgressText)
                        .font(.system(size: 14, weight: .medium, design: .rounded))
                        .foregroundStyle(Color.tidyMuted)
                }
                .padding(.horizontal, 24)
                .padding(.vertical, 12)

                if photoLibrary.photoSearchLiveResults.isEmpty {
                    Spacer()
                } else {
                    ScrollView(.vertical, showsIndicators: false) {
                        resultGrid(photoLibrary.photoSearchLiveResults)
                            .padding(.horizontal, 18)
                            .padding(.bottom, 28)
                            .frame(maxWidth: 1_000)
                            .frame(maxWidth: .infinity)
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if hasSearched, visibleResults(results).isEmpty {
            TidyEmptyStateView(
                title: L10n.text(results.isEmpty ? "没有找到相关照片" : "搜索结果已整理完"),
                systemImage: results.isEmpty ? "photo.badge.magnifyingglass" : "checkmark.circle",
                description: L10n.text(
                    results.isEmpty
                        ? "可以换一个更常见的类别试试"
                        : "这些选择已经同步到首页整理进度"
                )
            )
        } else if hasSearched {
            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 12) {
                    Text(L10n.format("找到 %@ 张照片", visibleResults(results).count.formatted()))
                        .font(.system(size: 14, weight: .semibold, design: .rounded))
                        .foregroundStyle(Color.tidyMuted)

                    resultGrid(results)
                }
                .padding(.horizontal, 18)
                .padding(.bottom, 28)
                .frame(maxWidth: 1_000)
                .frame(maxWidth: .infinity)
            }
        } else {
            VStack(spacing: 18) {
                Image(systemName: "photo.on.rectangle.angled")
                    .font(.system(size: 44, weight: .light))
                    .foregroundStyle(Color.tidyAccent)

                VStack(spacing: 6) {
                    Text("用内容查找照片")
                        .font(.system(size: 20, weight: .bold, design: .rounded))
                        .foregroundStyle(Color.tidyInk)
                    Text("识别在本机完成，不会上传照片或保存证件文字")
                        .font(.system(size: 14, weight: .medium, design: .rounded))
                        .foregroundStyle(Color.tidyMuted)
                        .multilineTextAlignment(.center)
                }

                LazyVGrid(
                    columns: [GridItem(.adaptive(minimum: 88, maximum: 128), spacing: 10)],
                    spacing: 10
                ) {
                    ForEach(suggestions, id: \.self) { suggestion in
                        Button {
                            let localizedSuggestion = L10n.text(suggestion)
                            query = localizedSuggestion
                            isSearchFocused = false
                            request = PhotoSearchRequest(query: suggestion, scope: scope)
                        } label: {
                            Text(L10n.text(suggestion))
                                .font(.system(size: 14, weight: .bold, design: .rounded))
                                .foregroundStyle(Color.tidyAccent)
                                .frame(maxWidth: .infinity)
                                .frame(height: 42)
                                .background(Color.tidyAccent.opacity(0.11), in: Capsule())
                        }
                        .buttonStyle(.plain)
                    }
                }
                .frame(maxWidth: 480)
            }
            .padding(24)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private var searchProgressText: String {
        guard let progress = photoLibrary.photoSearchProgress else {
            return L10n.text("正在准备本机照片索引…")
        }
        return L10n.format("正在分析 %@ / %@ 张照片", progress.completed.formatted(), progress.total.formatted())
    }

    private func resultGrid(_ photos: [PhotoItem]) -> some View {
        let visiblePhotos = visibleResults(photos)
        return LazyVGrid(columns: columns, spacing: 10) {
            ForEach(visiblePhotos) { photo in
                PhotoSearchResultCell(photo: photo) {
                    beginOrganizing(at: photo, in: visiblePhotos)
                }
            }
        }
    }

    private func visibleResults(_ photos: [PhotoItem]) -> [PhotoItem] {
        photos.filter {
            !handledSearchPhotoIDs.contains($0.id) && !photoLibrary.isReviewed($0)
        }
    }

    private func beginOrganizing(at selectedPhoto: PhotoItem, in photos: [PhotoItem]) {
        guard let selectedIndex = photos.firstIndex(where: { $0.id == selectedPhoto.id }) else { return }

        organizeQueue = Array(photos[selectedIndex...]) + Array(photos[..<selectedIndex])
        organizeTotalCount = organizeQueue.count
        showsOrganizer = true
    }

    private func submitSearch() {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        isSearchFocused = false
        request = PhotoSearchRequest(query: trimmed, scope: scope)
    }

    private var availableYears: [Int] {
        let years = photoLibrary.yearBuckets.compactMap { Int($0.id) }.sorted()
        return years.isEmpty ? [Calendar.current.component(.year, from: Date())] : years
    }

    private var scopeSummary: String {
        switch scope.mode {
        case .recent:
            return L10n.format("最近 %@ 张", min(scope.recentLimit, max(photoLibrary.searchablePhotoCount, 1)).formatted())
        case .years:
            let start = min(scope.startYear, scope.endYear)
            let end = max(scope.startYear, scope.endYear)
            return start == end
                ? L10n.format("%@ 年", start.formatted(.number.grouping(.never)))
                : L10n.format("%@ 年至 %@ 年", start.formatted(.number.grouping(.never)), end.formatted(.number.grouping(.never)))
        }
    }

    private func prepareInitialScope() {
        guard !didPrepareScope else { return }
        didPrepareScope = true
        let firstYear = availableYears.first ?? scope.startYear
        let lastYear = availableYears.last ?? scope.endYear
        let startYear = min(max(storedStartYear, firstYear), lastYear)
        let endYear = min(max(storedEndYear, startYear), lastYear)
        scope = PhotoSearchScope(
            mode: PhotoSearchScopeMode(rawValue: storedScopeMode) ?? .recent,
            recentLimit: max(min(storedRecentLimit, photoLibrary.searchablePhotoCount), 1),
            startYear: startYear,
            endYear: endYear
        )
    }

    private func refreshSearchForScope() {
        guard request?.scope != scope,
              hasSearched || photoLibrary.isSearchingPhotos else { return }
        submitSearch()
    }
}

private struct PhotoSearchResultCell: View {
    let photo: PhotoItem
    let onOpen: () -> Void

    @State private var resolvedStorage: AssetStorageInfo?

    private var storage: AssetStorageInfo? {
        if photo.byteSize > 0 {
            return AssetStorageInfo(byteSize: photo.byteSize, isInCloud: photo.isInCloud)
        }
        return resolvedStorage
    }

    var body: some View {
        Button(action: onOpen) {
            VStack(alignment: .leading, spacing: 0) {
                ArtworkView(photo: photo)
                    .frame(maxWidth: .infinity)
                    .aspectRatio(1, contentMode: .fit)
                    .clipped()

                VStack(alignment: .leading, spacing: 4) {
                    Text(photo.title)
                        .font(.system(size: 12, weight: .bold, design: .rounded))
                        .foregroundStyle(Color.tidyInk)
                        .lineLimit(1)

                    Text(photo.detail)
                        .font(.system(size: 10, weight: .medium, design: .rounded))
                        .foregroundStyle(Color.tidyMuted)
                        .lineLimit(1)

                    HStack(spacing: 4) {
                        if let storage {
                            if storage.isInCloud {
                                Image(systemName: "icloud")
                                    .font(.system(size: 9, weight: .bold))
                            }
                            Text(ByteSizeText.full(storage.byteSize))
                        } else {
                            Text("读取大小…")
                        }

                        Spacer(minLength: 2)

                        Text(photo.resolutionText)
                            .lineLimit(1)
                    }
                    .font(.system(size: 9, weight: .semibold, design: .rounded))
                    .foregroundStyle(Color.tidyMuted)
                }
                .padding(10)
            }
            .background(Color.tidySurface)
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .stroke(Color.tidyHairline, lineWidth: 1)
            }
            .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(photo.title)，\(photo.detail)，\(storageDescription)，\(photo.resolutionText)")
        .task(id: photo.id) {
            guard photo.byteSize == 0,
                  let identifier = photo.assetIdentifier,
                  let info = await AssetStorage.info(forAssetIdentifier: identifier) else { return }
            resolvedStorage = info
        }
    }

    private var storageDescription: String {
        guard let storage else { return L10n.text("大小读取中") }
        let size = ByteSizeText.full(storage.byteSize)
        return storage.isInCloud ? L10n.format("iCloud · %@", size) : size
    }
}

private struct PhotoSearchScopeSettingsView: View {
    @Binding var scope: PhotoSearchScope
    let totalPhotoCount: Int
    let availableYears: [Int]

    @Environment(\.dismiss) private var dismiss
    @State private var draft: PhotoSearchScope

    init(
        scope: Binding<PhotoSearchScope>,
        totalPhotoCount: Int,
        availableYears: [Int]
    ) {
        _scope = scope
        self.totalPhotoCount = totalPhotoCount
        self.availableYears = availableYears
        _draft = State(initialValue: scope.wrappedValue)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("筛选方式", selection: $draft.mode) {
                        Text("最近张数").tag(PhotoSearchScopeMode.recent)
                        Text("年份范围").tag(PhotoSearchScopeMode.years)
                    }
                    .pickerStyle(.segmented)
                }

                switch draft.mode {
                case .recent:
                    countSection
                case .years:
                    yearSection
                }
            }
            .navigationTitle("分析范围")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") {
                        normalizeDraft()
                        scope = draft
                        dismiss()
                    }
                    .fontWeight(.bold)
                }
            }
        }
    }

    private var countSection: some View {
        Section {
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    Text("最近照片")
                    Spacer()
                    Text(L10n.format("%@ 张", min(draft.recentLimit, effectiveTotal).formatted()))
                        .fontWeight(.bold)
                        .foregroundStyle(Color.tidyAccent)
                }

                Slider(
                    value: Binding(
                        get: { Double(min(max(draft.recentLimit, 1), sliderUpperBound)) },
                        set: { draft.recentLimit = Int($0.rounded()) }
                    ),
                    in: 1...Double(sliderUpperBound),
                    step: 1
                )
                .tint(Color.tidyAccent)
                .disabled(totalPhotoCount <= 1)

                HStack {
                    Text("1")
                    Spacer()
                    Text(L10n.format("共 %@ 张", totalPhotoCount.formatted()))
                }
                .font(.caption)
                .foregroundStyle(.secondary)

                if !quickCounts.isEmpty {
                    HStack(spacing: 8) {
                        ForEach(quickCounts, id: \.self) { count in
                            Button {
                                draft.recentLimit = count
                            } label: {
                                Text(count == effectiveTotal ? L10n.text("全部") : count.formatted())
                                    .frame(maxWidth: .infinity)
                            }
                            .buttonStyle(.bordered)
                            .buttonBorderShape(.capsule)
                            .tint(Color.tidyAccent)
                        }
                    }
                }
            }
            .padding(.vertical, 4)
        } footer: {
            Text("从最新照片开始，只分析选择的张数。")
        }
    }

    private var yearSection: some View {
        Section {
            Picker("开始年份", selection: $draft.startYear) {
                ForEach(normalizedYears, id: \.self) { year in
                    Text(verbatim: year.formatted(.number.grouping(.never))).tag(year)
                }
            }
            .onChange(of: draft.startYear) { value in
                if value > draft.endYear { draft.endYear = value }
            }

            Picker("结束年份", selection: $draft.endYear) {
                ForEach(normalizedYears, id: \.self) { year in
                    Text(verbatim: year.formatted(.number.grouping(.never))).tag(year)
                }
            }
            .onChange(of: draft.endYear) { value in
                if value < draft.startYear { draft.startYear = value }
            }
        } footer: {
            Text("包含开始年份和结束年份内拍摄的照片。")
        }
    }

    private var effectiveTotal: Int { max(totalPhotoCount, 1) }
    private var sliderUpperBound: Int { max(effectiveTotal, 2) }

    private var quickCounts: [Int] {
        guard totalPhotoCount > 0 else { return [] }
        return Array(Set([min(500, totalPhotoCount), min(1_000, totalPhotoCount), totalPhotoCount])).sorted()
    }

    private var normalizedYears: [Int] {
        let years = Array(Set(availableYears)).sorted()
        return years.isEmpty ? [Calendar.current.component(.year, from: Date())] : years
    }

    private func normalizeDraft() {
        draft.recentLimit = min(max(draft.recentLimit, 1), effectiveTotal)
        guard let firstYear = normalizedYears.first, let lastYear = normalizedYears.last else { return }
        draft.startYear = min(max(draft.startYear, firstYear), lastYear)
        draft.endYear = min(max(draft.endYear, draft.startYear), lastYear)
    }
}
