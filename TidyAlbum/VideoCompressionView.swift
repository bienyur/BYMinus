import Photos
import SwiftUI

private struct CompressionSelection: Identifiable {
    let id = UUID()
    let videos: [CompressionVideo]
}

@MainActor
struct VideoCompressionView: View {
    @ObservedObject var photoLibrary: PhotoLibraryStore
    @EnvironmentObject private var purchaseStore: PurchaseStore
    @EnvironmentObject private var remoteConfig: RemoteConfigStore
    @EnvironmentObject private var compressionQuota: VideoCompressionQuota
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @Environment(\.scenePhase) private var scenePhase

    @State private var authorization = PHPhotoLibrary.authorizationStatus(for: .readWrite)
    @State private var videos: [CompressionVideo] = []
    @State private var sizes: [String: Int64] = [:]
    @State private var isLoading = true
    @State private var isReadingSizes = false
    @State private var revision = 0
    @State private var timeScope: VideoCompressionCatalog.TimeScope = .all
    @State private var sizeScope: VideoCompressionCatalog.SizeScope = .all
    @State private var order: VideoCompressionCatalog.Order = .latest
    @State private var selectedIDs: Set<String> = []
    @State private var selection: CompressionSelection?
    @State private var preview: PhotoItem?
    @State private var showsPaywall = false

    private var hasAccess: Bool { authorization == .authorized || authorization == .limited }
    private var needsMembershipSync: Bool {
        remoteConfig.config.purchase.paywallEnabled && !purchaseStore.hasSyncedEntitlements
    }
    private var exceedsFreeQuota: Bool {
        remoteConfig.config.purchase.paywallEnabled && !purchaseStore.isPro
            && selectedIDs.count > compressionQuota.remainingCount
    }

    var body: some View {
        NavigationStack {
            Group {
                if hasAccess {
                    library
                } else {
                    accessPrompt
                }
            }
            .background(Color.tidyBackground.ignoresSafeArea())
            .navigationTitle("视频压缩")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
            }
        }
        .tint(Color.tidyAccent)
        .sheet(item: $selection) { selection in
            CompressionSettingsView(
                selection: selection,
                onFinished: didFinish,
                videoForIdentifier: photoLibrary.item(forAssetIdentifier:),
                sizes: $sizes
            )
        }
        .fullScreenMediaPreview(item: $preview)
        .fullScreenCover(isPresented: $showsPaywall) {
            PaywallView(entryReason: "video_compression_quota")
        }
        .task(id: revision) { await loadCatalog() }
        .task {
            if needsMembershipSync { await purchaseStore.start() }
        }
        .onChange(of: scenePhase) { phase in
            if phase == .active, selection == nil { refreshAccess() }
        }
    }

    private var library: some View {
        let matchesTime = timeScope.predicate(relativeTo: Date())
        let visible = order.sort(videos.filter { matchesTime($0.date) && sizeScope.includes(sizes[$0.id]) }, sizes: sizes)

        return VStack(spacing: 0) {
            filters
            CompressionQuotaNotice { showsPaywall = true }
                .padding(.horizontal, 16)
                .padding(.bottom, 8)
            if isReadingSizes {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("正在读取视频大小…")
                        .font(.caption)
                        .foregroundStyle(Color.tidyMuted)
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 18)
                .padding(.bottom, 6)
            }

            if isLoading {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if visible.isEmpty {
                Text(isReadingSizes ? "正在查找符合条件的视频…" : "没有符合条件的视频")
                    .foregroundStyle(Color.tidyMuted)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                let visibleIDs = Set(visible.map(\.id))
                let allVisibleSelected = visibleIDs.isSubset(of: selectedIDs)

                HStack {
                    Text(L10n.format("%lld 个视频", visible.count))
                        .foregroundStyle(Color.tidyMuted)
                    Spacer()
                    Button(L10n.text(allVisibleSelected ? "取消全选" : "全选")) {
                        if allVisibleSelected {
                            selectedIDs.subtract(visibleIDs)
                        } else {
                            selectedIDs.formUnion(visibleIDs)
                        }
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(Color.tidyAccent)
                }
                .font(.subheadline)
                .padding(.horizontal, 18)
                .padding(.vertical, 6)

                List(visible) { video in
                    videoRow(video)
                        .listRowInsets(EdgeInsets(top: 0, leading: 18, bottom: 0, trailing: 18))
                        .listRowBackground(Color.tidyBackground)
                        .listRowSeparatorTint(Color.tidyHairline)
                }
                .listStyle(.plain)
                .scrollContentBackground(.hidden)
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            selectionBar
        }
    }

    private var filters: some View {
        HStack(spacing: 8) {
            Menu {
                Picker("拍摄时间", selection: $timeScope) {
                    ForEach(VideoCompressionCatalog.TimeScope.allCases) { scope in
                        Text(L10n.text(scope.rawValue)).tag(scope)
                    }
                }
            } label: {
                filterLabel(timeScope.rawValue, icon: "calendar")
            }

            Menu {
                Picker("文件大小", selection: $sizeScope) {
                    ForEach(VideoCompressionCatalog.SizeScope.allCases) { scope in
                        Text(L10n.text(scope.title)).tag(scope)
                    }
                }
            } label: {
                filterLabel(sizeScope.title, icon: "internaldrive")
            }

            Menu {
                Picker("排序方式", selection: $order) {
                    ForEach(VideoCompressionCatalog.Order.allCases) { order in
                        Text(L10n.text(order.rawValue)).tag(order)
                    }
                }
            } label: {
                filterLabel(order.rawValue, icon: "arrow.up.arrow.down")
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
    }

    private func filterLabel(_ title: String, icon: String) -> some View {
        Label(L10n.text(title), systemImage: icon)
            .font(.caption.weight(.semibold))
            .foregroundStyle(Color.tidyInk)
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            .frame(maxWidth: .infinity, minHeight: 36)
            .padding(.horizontal, 5)
            .background(Color.tidySurface, in: RoundedRectangle(cornerRadius: 9))
    }

    private func videoRow(_ video: CompressionVideo) -> some View {
        let isSelected = selectedIDs.contains(video.id)
        let photo = video.photo

        return HStack(spacing: 0) {
            Button {
                preview = photo
            } label: {
                HStack(spacing: 12) {
                    ArtworkView(photo: photo, allowsNetworkAccess: false)
                        .frame(width: 64, height: 48)
                        .clipShape(RoundedRectangle(cornerRadius: 8))
                        .mediaPreviewSource(id: photo.id, cornerRadius: 8)
                        .accessibilityHidden(true)

                    VStack(alignment: .leading, spacing: 3) {
                        Text(photo.title)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(Color.tidyInk)
                        Text("\(photo.durationText) · \(photo.resolutionText)")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(Color.tidyMuted)
                    }
                    Spacer(minLength: 4)
                    Text(sizes[video.id].map(ByteSizeText.full) ?? "—")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(Color.tidyMuted)
                        .fixedSize()
                }
                .padding(.vertical, 8)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityHint(L10n.text("预览视频"))
            .contextMenu {
                Button { preview = photo } label: {
                    Label("预览视频", systemImage: "play.circle")
                }
            }

            Button {
                if isSelected { selectedIDs.remove(video.id) } else { selectedIDs.insert(video.id) }
            } label: {
                Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                    .font(.title3)
                    .foregroundStyle(isSelected ? Color.tidyAccent : Color.tidyMuted)
                    .frame(minWidth: 44, minHeight: 64)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(L10n.text("选择视频"))
            .accessibilityValue(L10n.text(isSelected ? "已选中" : "未选中"))
            .accessibilityAddTraits(isSelected ? .isSelected : [])
        }
    }

    private var selectionBar: some View {
        let total = selectedIDs.compactMap { sizes[$0] }
        let bytes = ByteSizeText.full(total.reduce(0, +))
        let knownSizeText: String
        if total.count == selectedIDs.count {
            knownSizeText = bytes
        } else if total.isEmpty {
            knownSizeText = L10n.text(isReadingSizes ? "正在读取大小…" : "大小未知")
        } else {
            knownSizeText = L10n.format("已知大小 %@", bytes)
        }

        return HStack(spacing: 14) {
            VStack(alignment: .leading, spacing: 3) {
                Text(L10n.format("已选 %lld 个", selectedIDs.count))
                    .font(.subheadline.weight(.semibold))
                Text(knownSizeText)
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(Color.tidyMuted)
            }
            if !selectedIDs.isEmpty {
                Button("清空选择") { selectedIDs.removeAll() }
                    .font(.caption)
                    .foregroundStyle(Color.tidyMuted)
            }
            Spacer(minLength: 0)
            Button {
                guard !needsMembershipSync else { return }
                guard !exceedsFreeQuota else {
                    showsPaywall = true
                    return
                }
                let selected = order.sort(videos.filter { selectedIDs.contains($0.id) }, sizes: sizes)
                selection = CompressionSelection(videos: selected)
            } label: {
                Text(L10n.text(exceedsFreeQuota ? "解锁无限压缩" : "压缩"))
                    .fontWeight(.semibold)
                    .foregroundStyle(Color.tidyOnAccent)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                    .padding(.horizontal, 25)
                    .frame(minHeight: 44)
                    .background(Color.tidyAccent, in: RoundedRectangle(cornerRadius: 12))
                    .opacity(selectedIDs.isEmpty || needsMembershipSync ? 0.4 : 1)
            }
            .buttonStyle(.plain)
            .disabled(selectedIDs.isEmpty || needsMembershipSync)
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 10)
        .background(Color.tidySurface)
    }

    private var accessPrompt: some View {
        VStack(spacing: 16) {
            Text("允许访问照片后即可查看和压缩图库中的视频。")
                .foregroundStyle(Color.tidyMuted)
                .multilineTextAlignment(.center)
            if authorization == .notDetermined {
                Button("允许访问照片") {
                    Task {
                        await photoLibrary.requestAccess()
                        refreshAccess()
                    }
                }
                .buttonStyle(.bordered)
            } else if let url = URL(string: UIApplication.openSettingsURLString) {
                Button("打开设置") { openURL(url) }
                    .buttonStyle(.bordered)
            }
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func refreshAccess() {
        let status = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        if status != authorization || status == .limited {
            authorization = status
            revision += 1
        }
        if status != photoLibrary.authorization {
            Task { await photoLibrary.load() }
        }
    }

    private func loadCatalog() async {
        guard hasAccess else {
            videos = []
            sizes = [:]
            selectedIDs = []
            return
        }
        isLoading = videos.isEmpty
        defer {
            if !Task.isCancelled {
                isLoading = false
                isReadingSizes = false
            }
        }

        for await update in VideoCompressionCatalog.updates() {
            if Task.isCancelled { return }
            switch update {
            case .videos(let loaded):
                videos = loaded
                sizes = [:]
                selectedIDs.formIntersection(loaded.map(\.id))
                isLoading = false
                isReadingSizes = !loaded.isEmpty
            case .sizes(let measured):
                sizes.merge(measured) { _, new in new }
            }
        }
    }

    private func didFinish(_ report: VideoCompression.BatchReport) {
        guard !report.saved.isEmpty else { return }
        selectedIDs.subtract(report.saved.map(\.originalID))
        revision += 1
        Task { await photoLibrary.refreshAfterVideoCompression(report.saved) }
    }
}

@MainActor
private struct CompressionSettingsView: View {
    let selection: CompressionSelection
    let onFinished: (VideoCompression.BatchReport) -> Void
    let videoForIdentifier: (String) -> PhotoItem?
    @Binding var sizes: [String: Int64]

    @EnvironmentObject private var purchaseStore: PurchaseStore
    @EnvironmentObject private var remoteConfig: RemoteConfigStore
    @EnvironmentObject private var compressionQuota: VideoCompressionQuota
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @Environment(\.scenePhase) private var scenePhase
    @State private var authorization = PHPhotoLibrary.authorizationStatus(for: .readWrite)
    @State private var options = VideoCompression.Options()
    @State private var index = 0
    @State private var progress = VideoCompression.Progress.reading(nil)
    @State private var work: Task<Void, Never>?
    @State private var prepared: VideoCompression.PreparedBatch?
    @State private var choices: [String: VideoCompression.RetentionChoice] = [:]
    @State private var comparison: VideoCompression.PreparedVideo?
    @State private var isSaving = false
    @State private var showsDiscardConfirmation = false
    @State private var keptOriginalCount = 0
    @State private var report: VideoCompression.BatchReport?
    @State private var preview: PhotoItem?
    @State private var showsPaywall = false

    private var needsMembershipSync: Bool {
        remoteConfig.config.purchase.paywallEnabled && !purchaseStore.hasSyncedEntitlements
    }
    private var exceedsFreeQuota: Bool {
        remoteConfig.config.purchase.paywallEnabled && !purchaseStore.isPro
            && selection.videos.count > compressionQuota.remainingCount
    }

    var body: some View {
        NavigationStack {
            Group {
                if let report {
                    resultView(report)
                } else if work != nil {
                    progressView
                } else if let prepared {
                    reviewView(prepared)
                } else {
                    parameters
                }
            }
            .background(Color.tidyBackground.ignoresSafeArea())
            .navigationTitle(report != nil ? "压缩结果" : prepared != nil ? "对比并选择" : "压缩参数")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    if isSaving {
                        ProgressView()
                    } else if let work {
                        Button("停止压缩") { work.cancel() }
                            .disabled(progress == .saving)
                    } else if report != nil {
                        Button("完成") { dismiss() }
                    } else if prepared != nil {
                        Button("取消") { showsDiscardConfirmation = true }
                    } else {
                        Button("取消") { dismiss() }
                    }
                }
            }
        }
        .tint(Color.tidyAccent)
        .interactiveDismissDisabled(work != nil || prepared != nil)
        .fullScreenMediaPreview(item: $preview)
        .fullScreenCover(isPresented: $showsPaywall) {
            PaywallView(entryReason: "video_compression_quota")
        }
        .fullScreenCover(item: $comparison) { video in
            if let prepared {
                VideoCompressionComparisonView(
                    videos: prepared.videos,
                    initialID: video.id,
                    choices: $choices
                )
            }
        }
        .confirmationDialog("放弃本次压缩？", isPresented: $showsDiscardConfirmation, titleVisibility: .visible) {
            Button("保留原视频并退出", role: .destructive) {
                prepared?.discard()
                prepared = nil
                dismiss()
            }
        } message: {
            Text("压缩结果将被丢弃，原视频保持不变。")
        }
        .onChange(of: scenePhase) { phase in
            guard phase == .active else { return }
            authorization = PHPhotoLibrary.authorizationStatus(for: .readWrite)
            if work == nil, authorization != .authorized { options.deleteOriginals = false }
        }
    }

    private var parameters: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                CompressionQuotaNotice { showsPaywall = true }
                optionGroup("分辨率", choices: VideoCompression.Resolution.allCases, selection: $options.resolution)
                optionGroup("画质", choices: VideoCompression.Quality.allCases, selection: $options.quality)
                optionGroup("帧率", choices: VideoCompression.FrameRate.allCases, selection: $options.frameRate)
                VStack(alignment: .leading, spacing: 6) {
                    optionGroup("编码", choices: VideoCompression.Codec.allCases, selection: $options.codec)
                    if options.codec == .h264 {
                        Text("H.264 输出为 SDR。")
                            .font(.footnote)
                            .foregroundStyle(Color.tidyMuted)
                    }
                }
                Text("压缩完成后可对比画质，再选择保留原视频或压缩版。")
                    .font(.footnote)
                    .foregroundStyle(Color.tidyMuted)
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 12)
            .frame(maxWidth: 560)
            .frame(maxWidth: .infinity)
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            estimateBar
                .frame(maxWidth: 560)
                .frame(maxWidth: .infinity)
                .background(Color.tidySurface)
        }
    }

    private func optionGroup<Option: RawRepresentable & Identifiable & Equatable>(
        _ title: LocalizedStringKey,
        choices: [Option],
        selection: Binding<Option>
    ) -> some View where Option.RawValue == String {
        let buttons = ForEach(choices) { choice in
            let isSelected = choice == selection.wrappedValue
            Button {
                selection.wrappedValue = choice
            } label: {
                Text(L10n.text(choice.rawValue))
                    .font(.system(.subheadline, design: .rounded).weight(.semibold))
                    .foregroundStyle(isSelected ? Color.tidyOnAccent : Color.tidyInk)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .background(isSelected ? Color.tidyAccent : Color.tidySurface, in: Capsule())
                    .overlay {
                        Capsule().strokeBorder(isSelected ? Color.clear : Color.tidyHairline, lineWidth: 1)
                    }
                    .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(isSelected ? .isSelected : [])
        }

        return VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(Color.tidyInk)
                .accessibilityAddTraits(.isHeader)
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) { buttons }
                    .fixedSize(horizontal: true, vertical: false)
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 104), spacing: 8)], spacing: 8) {
                    buttons
                }
            }
        }
    }

    private var originalVideoOptions: some View {
        VStack(alignment: .leading, spacing: 7) {
            VStack(alignment: .leading, spacing: 8) {
                Toggle("保存后删除对应原视频", isOn: $options.deleteOriginals)
                    .disabled(authorization != .authorized)
                if authorization != .authorized,
                   let url = URL(string: UIApplication.openSettingsURLString) {
                    Button("在设置中允许完全访问") { openURL(url) }
                }
            }
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(Color.tidyInk)
            .padding(12)
            .background(Color.tidySurface, in: RoundedRectangle(cornerRadius: 14))
            .overlay {
                RoundedRectangle(cornerRadius: 14).strokeBorder(Color.tidyHairline, lineWidth: 1)
                    .allowsHitTesting(false)
            }
            Group {
                if authorization != .authorized {
                    Text("替换原视频需要完全访问照片，以保留原相簿。")
                } else if options.deleteOriginals {
                    Text("压缩版保留拍摄时间、位置和原相簿顺序，但会出现在「最近添加」。原视频移入「最近删除」。")
                } else {
                    Text("压缩版原位保存。系统会保留原视频供恢复，原视频仍占图库空间。")
                }
            }
            .font(.footnote)
            .foregroundStyle(Color.tidyMuted)
            .padding(.horizontal, 4)
        }
    }

    private var estimateBar: some View {
        var before: Int64 = 0
        var after: Int64 = 0
        var knownCount = 0
        for video in selection.videos {
            guard let bytes = sizes[video.id] else { continue }
            let estimate = options.estimatedBytes(size: video.dimensions, duration: video.duration)
            before += bytes
            after += estimate > 0 ? min(bytes, estimate) : bytes
            knownCount += 1
        }

        return VStack(alignment: .leading, spacing: 8) {
            LabeledContent {
                if before > 0 {
                    Text(L10n.format("%@ → %@", ByteSizeText.full(before), ByteSizeText.full(after)))
                        .monospacedDigit()
                        .foregroundStyle(Color.tidyMuted)
                }
            } label: {
                if before > 0 {
                    Text(L10n.format("预计减少 %@", ByteSizeText.full(before - after)))
                        .font(.subheadline.weight(.semibold))
                } else {
                    Text("原视频大小未知，暂无法估算")
                        .font(.subheadline)
                }
            }
            if knownCount > 0, knownCount < selection.videos.count {
                Text("估算仅包含大小已知的视频。")
                    .font(.caption)
                    .foregroundStyle(Color.tidyMuted)
            }
            if before > 0, options.frameRate == .original {
                Text("原帧率按 30 fps 估算，实际大小以压缩结果为准。")
                    .font(.caption)
                    .foregroundStyle(Color.tidyMuted)
            }
            Button(action: start) {
                Text(L10n.text(exceedsFreeQuota ? "解锁无限压缩" : "开始压缩"))
                    .fontWeight(.semibold)
                    .foregroundStyle(Color.tidyOnAccent)
                    .frame(maxWidth: .infinity, minHeight: 46)
                    .background(Color.tidyAccent, in: RoundedRectangle(cornerRadius: 12))
            }
            .buttonStyle(.plain)
            .disabled(needsMembershipSync)
            .opacity(needsMembershipSync ? 0.4 : 1)
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 10)
    }

    private var progressView: some View {
        let title: LocalizedStringKey = switch progress {
        case .reading: "正在读取视频…"
        case .compressing: "正在压缩视频…"
        case .saving: "正在保存视频…"
        }
        let fraction: Double? = switch progress {
        case .reading(let value), .compressing(let value): value
        case .saving: nil
        }
        return VStack(spacing: 16) {
            Text(L10n.format(
                "正在处理第 %lld / %lld 个视频", index + 1,
                isSaving ? max(choices.values.filter { $0 == .compressed }.count, 1) : selection.videos.count
            ))
                .font(.headline)
            if let fraction, fraction.isFinite, (0...1).contains(fraction) {
                ProgressView(value: fraction) { Text(title) }
            } else {
                ProgressView { Text(title) }
            }
        }
        .padding(24)
        .frame(maxWidth: 440)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func reviewView(_ batch: VideoCompression.PreparedBatch) -> some View {
        List {
            Section {
                Label(L10n.format("已压缩 %lld 个视频", batch.videos.count), systemImage: "checkmark.circle.fill")
                    .foregroundStyle(Color.tidyAccent)
                LabeledContent("压缩前", value: ByteSizeText.full(batch.videos.reduce(0) { $0 + $1.previousBytes }))
                LabeledContent("压缩后", value: ByteSizeText.full(batch.videos.reduce(0) { $0 + $1.compressedBytes }))
                Text("先对比画质，再选择要保留的版本。确认前不会修改原视频。")
                    .font(.footnote)
                    .foregroundStyle(Color.tidyMuted)
                if batch.cancelled {
                    Text("已停止压缩")
                        .foregroundStyle(Color.tidyMuted)
                }
            }
            Section("对比并选择") {
                ForEach(batch.videos) { video in
                    Button {
                        comparison = video
                    } label: {
                        HStack(spacing: 12) {
                            if let original = selection.videos.first(where: { $0.id == video.id }) {
                                ArtworkView(photo: original.photo, allowsNetworkAccess: false)
                                    .frame(width: 64, height: 48)
                                    .clipShape(RoundedRectangle(cornerRadius: 8))
                                    .accessibilityHidden(true)
                            }
                            VStack(alignment: .leading, spacing: 5) {
                                Text(selection.videos.first { $0.id == video.id }?.photo.title ?? L10n.text("视频"))
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(Color.tidyInk)
                                Text(L10n.format("%@ → %@", ByteSizeText.full(video.previousBytes), ByteSizeText.full(video.compressedBytes)))
                                    .font(.caption.monospacedDigit())
                                    .foregroundStyle(Color.tidyMuted)
                                Text(retentionTitle(choices[video.id]))
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(Color.tidyAccent)
                            }
                            Spacer(minLength: 0)
                            Image(systemName: "chevron.right")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(Color.tidyMuted)
                        }
                        .padding(.vertical, 4)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            if choices.values.contains(.compressed) {
                Section {
                    originalVideoOptions
                        .listRowInsets(EdgeInsets())
                        .listRowBackground(Color.clear)
                }
            }
            failureRows(batch.failures)
        }
        .scrollContentBackground(.hidden)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            reviewBar(batch)
        }
    }

    private func reviewBar(_ batch: VideoCompression.PreparedBatch) -> some View {
        let remaining = batch.videos.filter { choices[$0.id] == nil }
        let compressedCount = choices.values.filter { $0 == .compressed }.count
        let savedBytes = batch.videos.filter { choices[$0.id] == .compressed }
            .reduce(Int64(0)) { $0 + $1.previousBytes - $1.compressedBytes }

        return VStack(alignment: .leading, spacing: 8) {
            if !remaining.isEmpty {
                Text(L10n.format("还有 %lld 个视频待选择", remaining.count))
                    .font(.subheadline.weight(.semibold))
            } else {
                Text(L10n.format("保留原视频 %lld 个 · 保留压缩版 %lld 个", batch.videos.count - compressedCount, compressedCount))
                    .font(.subheadline.weight(.semibold))
                if compressedCount > 0 {
                    Text(L10n.format("所选版本减少 %@", ByteSizeText.full(savedBytes)))
                        .font(.caption)
                        .foregroundStyle(Color.tidyMuted)
                }
            }
            Button {
                if let next = remaining.first {
                    comparison = next
                } else {
                    saveChoices()
                }
            } label: {
                Text(L10n.text(!remaining.isEmpty ? "继续对比" : compressedCount == 0 ? "保留原视频并完成" : "确认保存"))
                    .fontWeight(.semibold)
                    .foregroundStyle(Color.tidyOnAccent)
                    .frame(maxWidth: .infinity, minHeight: 46)
                    .background(Color.tidyAccent, in: RoundedRectangle(cornerRadius: 12))
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 10)
        .frame(maxWidth: 560)
        .frame(maxWidth: .infinity)
        .background(Color.tidySurface)
    }

    private func retentionTitle(_ choice: VideoCompression.RetentionChoice?) -> String {
        switch choice {
        case .original: L10n.text("保留原视频")
        case .compressed: L10n.text("保留压缩版")
        case nil: L10n.text("对比并选择")
        }
    }

    private func failureRows(_ failures: [String: VideoCompression.Failure]) -> some View {
        ForEach(VideoCompression.Failure.allCases, id: \.self) { reason in
            let count = failures.values.filter { $0 == reason }.count
            if count > 0 {
                LabeledContent {
                    Text(L10n.format("%lld 个", count))
                        .foregroundStyle(Color.tidyMuted)
                } label: {
                    Text(failureMessage(reason))
                }
            }
        }
    }

    private func resultView(_ report: VideoCompression.BatchReport) -> some View {
        List {
            Section {
                Label(
                    L10n.format("已保存 %lld 个压缩视频", report.saved.count),
                    systemImage: report.saved.isEmpty ? "film" : "checkmark.circle.fill"
                )
                .foregroundStyle(Color.tidyAccent)
                if !report.saved.isEmpty {
                    LabeledContent("压缩前", value: ByteSizeText.full(report.previousBytes))
                    LabeledContent("压缩后", value: ByteSizeText.full(report.compressedBytes))
                    if options.deleteOriginals {
                        Text("原视频已移入「最近删除」。")
                            .foregroundStyle(Color.tidyMuted)
                    }
                }
                if keptOriginalCount > 0 {
                    Text(L10n.format("已保留 %lld 个原视频", keptOriginalCount))
                        .foregroundStyle(Color.tidyMuted)
                }
                if report.cancelled {
                    Text("未完成保存的视频已保留原版。")
                        .foregroundStyle(Color.tidyMuted)
                }
            }
            failureRows(report.failures)
            if !report.saved.isEmpty {
                Section("压缩后的视频") {
                    ForEach(report.saved, id: \.currentID) { video in
                        Button {
                            preview = videoForIdentifier(video.currentID)
                        } label: {
                            let original = selection.videos.first { $0.id == video.originalID }
                            Label(original?.photo.title ?? L10n.text("预览视频"), systemImage: "play.circle")
                        }
                    }
                }
            }
        }
        .scrollContentBackground(.hidden)
    }

    private func start() {
        guard work == nil, !needsMembershipSync else { return }
        let reservation: UUID?
        if remoteConfig.config.purchase.paywallEnabled, !purchaseStore.isPro {
            guard let available = compressionQuota.reserve(selection.videos.count) else {
                showsPaywall = true
                return
            }
            reservation = available
        } else {
            reservation = nil
        }
        let settings = options
        work = Task {
            defer {
                if let reservation { compressionQuota.release(reservation) }
            }
            let result = await VideoCompression.prepare(
                identifiers: selection.videos.map(\.id),
                options: settings,
                maximumVideoCount: reservation == nil ? nil : selection.videos.count,
                onPrepared: {
                    if let reservation { compressionQuota.recordSuccessfulCompression(for: reservation) }
                }
            ) { current, stage in
                index = current
                progress = stage
            }
            if result.videos.isEmpty {
                keptOriginalCount = selection.videos.count
                report = VideoCompression.BatchReport(failures: result.failures, cancelled: result.cancelled)
                result.discard()
            } else {
                prepared = result
                comparison = result.videos.first
            }
            work = nil
        }
    }

    private func saveChoices() {
        guard work == nil, let prepared,
              prepared.videos.allSatisfy({ choices[$0.id] != nil }) else { return }
        guard choices.values.contains(.compressed) else {
            prepared.discard()
            self.prepared = nil
            dismiss()
            return
        }
        let settings = options
        let accepted = choices
        isSaving = true
        index = 0
        progress = .saving
        work = Task {
            let result = await VideoCompression.save(prepared, choices: accepted, options: settings) { current, stage in
                index = current
                progress = stage
            }
            keptOriginalCount = selection.videos.count - result.saved.count
            report = result
            prepared.discard()
            self.prepared = nil
            work = nil
            isSaving = false
            onFinished(result)
        }
    }

    private func failureMessage(_ failure: VideoCompression.Failure) -> LocalizedStringKey {
        switch failure {
        case .fullAccessRequired: "替换原视频需要完全访问照片"
        case .videoUnavailable: "无法访问视频"
        case .editingUnavailable: "照片图库不允许修改这些视频"
        case .albumUnavailable: "原相簿无法编辑，已保留原视频"
        case .readFailed: "读取视频失败"
        case .sizeUnknown: "原视频大小未知"
        case .exportFailed: "编码失败"
        case .notSmaller: "体积没有减少，已跳过"
        case .sourceChanged: "压缩期间视频发生变化"
        case .saveFailed: "保存失败"
        case .filePreparationFailed: "无法准备临时文件"
        case .freeQuotaExceeded: "视频压缩免费额度不足"
        }
    }
}

@MainActor
private struct CompressionQuotaNotice: View {
    let onUpgrade: () -> Void
    @EnvironmentObject private var purchaseStore: PurchaseStore
    @EnvironmentObject private var remoteConfig: RemoteConfigStore
    @EnvironmentObject private var compressionQuota: VideoCompressionQuota

    var body: some View {
        if remoteConfig.config.purchase.paywallEnabled {
            VStack(alignment: .leading, spacing: 7) {
                if !purchaseStore.hasSyncedEntitlements {
                    HStack(spacing: 8) {
                        if purchaseStore.isLoading {
                            ProgressView().controlSize(.small)
                            Text("正在确认会员状态…")
                        } else {
                            Text("暂时无法确认会员状态，请重试。")
                            Spacer(minLength: 0)
                            Button("重试") {
                                Task { await purchaseStore.start() }
                            }
                        }
                    }
                } else if purchaseStore.isPro {
                    Label("无限视频压缩", systemImage: "crown.fill")
                        .foregroundStyle(Color.tidyAccent)
                } else {
                    HStack(spacing: 10) {
                        Text(L10n.format(
                            "免费压缩剩余 %lld / %lld 条", compressionQuota.remainingCount,
                            VideoCompressionQuota.freeLimit
                        ))
                        Spacer(minLength: 0)
                        Button("解锁无限压缩", action: onUpgrade)
                            .foregroundStyle(Color.tidyAccent)
                    }
                    Text("成功生成压缩版即计入额度，失败或未完成的压缩不扣额度。")
                        .font(.caption)
                        .foregroundStyle(Color.tidyMuted)
                }
            }
            .font(.footnote.weight(.semibold))
            .foregroundStyle(Color.tidyInk)
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.tidySurface, in: RoundedRectangle(cornerRadius: 12))
        }
    }
}
