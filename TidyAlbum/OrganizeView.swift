import SwiftUI
import UIKit

/// 整理页里的一次决定，撤回时从栈顶逐条回退，所以可以连续撤
private struct OrganizeDecision {
    let photo: PhotoItem
    let wasDelete: Bool
}

enum OrganizeQueueSource {
    case library
    case search(totalCount: Int)
    /// 首页某个合集，标题直接用来拼进度文案，所以传的是已经本地化好的合集名
    case collection(title: String, totalCount: Int)

    var allowsLoadingMore: Bool {
        if case .library = self { return true }
        return false
    }

    var completionTitle: String {
        switch self {
        case .library:
            return L10n.text("全部整理完成")
        case .search:
            return L10n.text("搜索结果已整理完")
        case .collection:
            return L10n.text("这个合集整理完成")
        }
    }
}

enum OrganizeDeletionResult {
    case success(deletedPhotos: [PhotoItem])
    case failed
    case quotaExceeded
}

/// 统一的整理页：顶部是这张照片的信息，中间是图片，底部是撤回、删除、保留、添加
struct OrganizeView: View {
    @Binding var inbox: [PhotoItem]
    let source: OrganizeQueueSource
    let progressTotalCount: Int
    let reviewedCount: Int
    let albums: [PhotoAlbum]
    /// 返回落账后的最新额度，让最后一张也能立即触发额度提示。
    let onDecision: (PhotoItem, SwipeDecision) -> OrganizeFreeQuota?
    let onUndoDecision: (PhotoItem) -> Void
    /// 队列即将用完时在当前页内续批，返回新队列的照片数。
    let onLoadNextBatch: () async -> Int
    /// 把当前这张加进已有相簿，返回是否成功
    let onAddToAlbum: (PhotoItem, PhotoAlbum) async -> Bool
    /// 新建相簿并把当前这张放进去，返回是否成功
    let onCreateAlbum: (String, PhotoItem) async -> Bool
    /// 只确认删除这一轮标记的项目，历史待删除项目不在这个范围里。
    let onDeleteSession: ([PhotoItem], @escaping (OrganizeDeletionResult) -> Void) -> Void
    let onClose: () -> Void
    /// 免费用户剩余的整理额度（已扣除保留和确认删除）；会员、照片盲盒时为 nil。
    var freeQuota: OrganizeFreeQuota? = nil
    var finishOrganizingRequest = 0
    /// 保留和标记删除合计用满免费额度时调用，参数表示是否已经超出。
    /// 返回 true 表示上层弹出了奖励或升级提示；返回 false 或没传时，整理页自己弹一条轻提示。
    var onReachFreeQuota: ((_ exceeded: Bool) -> Bool)? = nil

    @State private var dragOffset: CGSize = .zero
    @State private var isAnimatingOut = false
    @State private var shouldFinishOrganizing = false
    /// 已做过的决定，越靠后越新
    @State private var history: [OrganizeDecision] = []
    @State private var isAlbumPickerPresented = false
    @State private var isLoadingMore = false
    /// 整理页盖在根视图之上，根视图的 toast 会被挡住，这里自己弹一个
    @State private var hint: ToastMessage?
    /// 本次打开整理页的独立统计；不能用全局累计数据，否则总结会把以前整理过的项目也算进去。
    @State private var sessionKeptCount = 0
    @State private var sessionDeletedPhotoIDs: Set<String> = []
    @State private var sessionDeletedPhotos: [PhotoItem] = []
    @State private var sessionDeleteBytes: [String: Int64] = [:]
    @State private var sessionStartedAt = Date()
    @State private var deletionReviewFinishedQueue: Bool?
    @State private var isDeletingSession = false
    @State private var summary: OrganizeSessionSummary?
    /// 这一轮已经提醒过「额度用满」，避免之后每滑一张都弹；额度变多（领到评分奖励）后重新计
    @State private var hasNotifiedFreeQuota = false
    /// 第一次进整理页先讲一遍手势，看过之后不再打扰；设置里可以重看
    @AppStorage(OrganizeGuidePreference.seenKey) private var hasSeenGuide = false

    /// 卡片飞出的距离，取一个大于任何机型宽高的值，保证上下左右都能完全离开屏幕
    private static let exitDistance: CGFloat = 900
    /// 撤回栈的上限：每条都攥着一张缩略图，无限攒下去会吃内存
    private static let undoLimit = 30
    /// 提前续批，给用户留出足够的继续操作时间。
    private static let prefetchThreshold = 40

    /// 顶部进度条的数据：文案照旧，额外给出完成比例让进度条能画出来
    private var progress: SwipeProgress? {
        switch source {
        case .library:
            guard progressTotalCount > 0 else { return nil }
            return SwipeProgress(
                text: L10n.format("已整理 %@ / %@", reviewedCount.formatted(), progressTotalCount.formatted()),
                fraction: Double(reviewedCount) / Double(progressTotalCount)
            )
        case let .search(totalCount):
            let completedCount = min(max(totalCount - inbox.count, 0), totalCount)
            return SwipeProgress(
                text: L10n.format("搜索结果 · 已整理 %@ / %@", completedCount.formatted(), totalCount.formatted()),
                fraction: totalCount > 0 ? Double(completedCount) / Double(totalCount) : 0
            )
        case let .collection(title, totalCount):
            let completedCount = min(max(totalCount - inbox.count, 0), totalCount)
            return SwipeProgress(
                text: L10n.format("%@ · 已整理 %@ / %@", title, completedCount.formatted(), totalCount.formatted()),
                fraction: totalCount > 0 ? Double(completedCount) / Double(totalCount) : 0
            )
        }
    }

    var body: some View {
        ZStack {
            if let summary {
                OrganizeSummaryView(
                    summary: summary,
                    canContinue: !summary.finishedQueue && !inbox.isEmpty,
                    onContinue: continueOrganizing,
                    onDone: onClose
                )
                .transition(.asymmetric(
                    insertion: .opacity.combined(with: .scale(scale: 0.96)),
                    removal: .opacity
                ))
                .zIndex(2)
            } else if let finishedQueue = deletionReviewFinishedQueue {
                OrganizeDeletionReviewView(
                    photos: sessionDeletedPhotos,
                    pendingBytes: sessionDeleteBytes.values.reduce(0, +),
                    quotaNotice: deletionQuotaNotice,
                    isDeleting: isDeletingSession,
                    onRestore: restoreFromDeletionReview,
                    onDelete: { deleteReviewedSession(finishedQueue: finishedQueue) },
                    onLater: { presentSummary(finishedQueue: finishedQueue) }
                )
                .transition(.asymmetric(
                    insertion: .opacity.combined(with: .move(edge: .trailing)),
                    removal: .opacity
                ))
                .zIndex(1)
            } else {
                FullScreenSwipeView(
                    photos: Array(inbox.prefix(OrganizeImagePrefetcher.windowSize)),
                    progress: progress,
                    dragOffset: $dragOffset,
                    isAnimatingOut: isAnimatingOut,
                    canUndo: !history.isEmpty,
                    isLoadingPhotos: isLoadingMore,
                    closesWhenEmpty: false,
                    onDelete: { finishSwipe(.delete, exitDirection: $0) },
                    onKeep: { finishSwipe(.keep, exitDirection: $0) },
                    onUndo: undoLast,
                    onAdd: inbox.isEmpty ? nil : { isAlbumPickerPresented = true },
                    onClose: { presentCompletion(finishedQueue: false) },
                    onShareFailure: { hint = ToastMessage("分享失败，请重试") },
                    albums: albums,
                    onAddToAlbum: { addCurrentPhoto(to: $0) }
                )
                .transition(.opacity)
            }

            if let hint {
                VStack {
                    Spacer()
                    Text(hint.text)
                        .font(.system(size: 14, weight: .semibold, design: .rounded))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 18)
                        .padding(.vertical, 11)
                        .background(.ultraThinMaterial, in: Capsule())
                        .overlay(Capsule().strokeBorder(.white.opacity(0.1), lineWidth: 1))
                        .shadow(color: .black.opacity(0.3), radius: 12, y: 6)
                        // 浮在底部操作栏正上方，不压住按钮
                        .padding(.bottom, 120)
                        .transition(.opacity.combined(with: .move(edge: .bottom)))
                }
                .allowsHitTesting(false)
            }

        }
        .animation(.easeInOut(duration: 0.2), value: hint)
        .task {
            await loadMoreIfNeeded(force: inbox.isEmpty)
        }
        .sheet(isPresented: $isAlbumPickerPresented) {
            AlbumPickerView(
                albums: albums,
                onPick: { album in addCurrentPhoto(to: album) },
                onCreate: { name in createAlbumWithCurrentPhoto(named: name) }
            )
            .presentationDetents([.medium, .large])
        }
        // 第一次进来自动弹半屏指引；往下拖走也算看过了，不会反复弹
        .sheet(isPresented: Binding(
            get: { !hasSeenGuide },
            set: { if !$0 { hasSeenGuide = true } }
        )) {
            OrganizeGuideView { hasSeenGuide = true }
        }
        .task(id: hint) {
            guard hint != nil else { return }
            try? await Task.sleep(nanoseconds: 1_800_000_000)
            guard !Task.isCancelled else { return }
            hint = nil
        }
        .onChange(of: sessionDeleteBytes) { [previous = sessionDeleteBytes] values in
            // 体积是后台补齐的，补齐后可能刚好碰到字节上限
            checkFreeQuota(freeQuota, justReviewed: values.count > previous.count)
            guard var updated = summary else { return }
            updated.pendingBytes = updated.pendingPhotoIDs.reduce(0) { $0 + max(values[$1] ?? 0, 0) }
            summary = updated
        }
        .onChange(of: freeQuota) { [previous = freeQuota] quota in
            guard let quota, let previous else { return }
            if (quota.countLimit ?? 0) > (previous.countLimit ?? 0) {
                guard hasNotifiedFreeQuota else { return }
                hasNotifiedFreeQuota = false
                hint = ToastMessage(L10n.text("额度已到账，可以接着整理了"))
            } else if quota.remainingCount < previous.remainingCount || quota.remainingBytes < previous.remainingBytes {
                // 保留已经写入全局账本；这里只叠加本轮尚未确认删除的项目，不能重复扣保留。
                checkFreeQuota(quota, justReviewed: true)
            }
        }
        .onChange(of: finishOrganizingRequest) { _ in
            shouldFinishOrganizing = true
            finishOrganizingIfReady()
        }
        .onChange(of: isAnimatingOut) { animating in
            if !animating { finishOrganizingIfReady() }
        }
    }

    private func finishOrganizingIfReady() {
        guard shouldFinishOrganizing, !isAnimatingOut else { return }
        shouldFinishOrganizing = false
        hint = nil
        presentCompletion(finishedQueue: inbox.isEmpty)
    }

    private var deletionQuotaNotice: String? {
        guard let freeQuota else { return nil }
        let allowed = freeQuota.allowedItems(from: sessionDeletedPhotos) { photo in
            sessionDeleteBytes[photo.id] ?? photo.byteSize
        }
        guard allowed.count < sessionDeletedPhotos.count else { return nil }
        return L10n.format(
            "当前免费额度可删除 %lld 项，其余 %lld 项会保留在待删除。",
            allowed.count,
            sessionDeletedPhotos.count - allowed.count
        )
    }

    /// 保留或标记删除都会检查额度；保留体积异步补齐后也会重新检查。
    private func checkFreeQuota(_ freeQuota: OrganizeFreeQuota?, justReviewed: Bool) {
        guard let freeQuota, summary == nil, deletionReviewFinishedQueue == nil else { return }
        let stagedCount = sessionDeletedPhotos.count
        let stagedBytes = sessionDeleteBytes.values.reduce(0, +)
        let reachedCount = stagedCount >= freeQuota.remainingCount
        let reachedBytes = stagedBytes >= freeQuota.remainingBytes

        if reachedCount || reachedBytes {
            guard !hasNotifiedFreeQuota else { return }
            hasNotifiedFreeQuota = true
            let exceeded = stagedCount > freeQuota.remainingCount || stagedBytes > freeQuota.remainingBytes
            UINotificationFeedbackGenerator().notificationOccurred(.warning)
            if onReachFreeQuota?(exceeded) != true {
                hint = ToastMessage(L10n.text("免费额度已用满，再标记的会先留在待删除"))
            }
        } else if justReviewed {
            let left = freeQuota.remainingCount - stagedCount
            if left <= 3 {
                hint = ToastMessage(L10n.format("免费额度还剩 %lld 张", left))
            }
        }
    }

    /// exitDirection 决定卡片往哪飞，由滑动的实际方向或按钮绑定的方向给出
    private func finishSwipe(_ decision: SwipeDecision, exitDirection: SwipeDirection) {
        guard !isAnimatingOut, !inbox.isEmpty else { return }
        isAnimatingOut = true

        let feedback = UIImpactFeedbackGenerator(style: .medium)
        feedback.prepare()

        withAnimation(.easeOut(duration: 0.32)) {
            dragOffset = exitDirection.exitOffset(distance: Self.exitDistance, from: dragOffset)
        }

        DispatchQueue.main.asyncAfter(deadline: .now() + 0.32) {
            guard !inbox.isEmpty else {
                var transaction = Transaction()
                transaction.animation = nil
                withTransaction(transaction) {
                    dragOffset = .zero
                    isAnimatingOut = false
                }
                return
            }

            var removedPhoto: PhotoItem?
            var transaction = Transaction()
            transaction.animation = nil
            withTransaction(transaction) {
                let removed = inbox.removeFirst()
                removedPhoto = removed
                history.append(OrganizeDecision(photo: removed, wasDelete: decision == .delete))
                if history.count > Self.undoLimit {
                    history.removeFirst(history.count - Self.undoLimit)
                }
                if decision == .delete {
                    sessionDeletedPhotoIDs.insert(removed.id)
                    sessionDeletedPhotos.append(removed)
                    sessionDeleteBytes[removed.id] = max(removed.byteSize, 0)
                    resolveSessionStorageIfNeeded(for: removed)
                } else {
                    sessionKeptCount += 1
                }
                dragOffset = .zero
                isAnimatingOut = false
            }

            if let removedPhoto {
                let updatedQuota = onDecision(removedPhoto, decision)
                feedback.impactOccurred(intensity: decision == .delete ? 0.9 : 0.7)
                checkFreeQuota(updatedQuota, justReviewed: true)

                // 不等当前批次见底才加载；用户继续滑动时后台已经把下一批接上。
                Task { await loadMoreIfNeeded() }
            }
        }
    }

    /// 一次退一张，栈里有多少就能连着撤多少
    private func undoLast() {
        guard !isAnimatingOut, let last = history.popLast() else {
            hint = ToastMessage("已经回到最开始了")
            return
        }

        if last.wasDelete {
            sessionDeletedPhotoIDs.remove(last.photo.id)
            sessionDeletedPhotos.removeAll { $0.id == last.photo.id }
            sessionDeleteBytes.removeValue(forKey: last.photo.id)
        } else {
            sessionKeptCount = max(0, sessionKeptCount - 1)
        }
        inbox.insert(last.photo, at: 0)
        onUndoDecision(last.photo)
        hint = ToastMessage(
            history.isEmpty
                ? L10n.text("已撤回上一张")
                : L10n.format("已撤回上一张 · 还能再撤 %lld 张", history.count)
        )
    }

    /// 只在还有未装入队列的照片时续批。加载期间不关闭整理页，队列为空时会原地显示准备状态。
    @MainActor
    private func loadMoreIfNeeded(force: Bool = false) async {
        guard !isLoadingMore else { return }

        guard source.allowsLoadingMore else {
            if inbox.isEmpty {
                presentCompletion(finishedQueue: true)
            }
            return
        }

        let remainingCount = max(progressTotalCount - reviewedCount, 0)
        let needsMorePhotos = force
            || (inbox.count <= Self.prefetchThreshold && remainingCount > inbox.count)

        guard needsMorePhotos else {
            if inbox.isEmpty, remainingCount == 0 {
                presentCompletion(finishedQueue: true)
            }
            return
        }

        isLoadingMore = true
        let loadedCount = await onLoadNextBatch()
        isLoadingMore = false

        // 只有图库真的没有任何未处理照片才结束，续批过程中永远留在整理页。
        if inbox.isEmpty, loadedCount == 0 {
            presentCompletion(finishedQueue: true)
        }
    }

    private func resolveSessionStorageIfNeeded(for photo: PhotoItem) {
        guard photo.byteSize <= 0, let identifier = photo.assetIdentifier else { return }
        Task {
            guard let info = await AssetStorage.info(forAssetIdentifier: identifier),
                  sessionDeletedPhotoIDs.contains(photo.id) else { return }
            sessionDeleteBytes[photo.id] = info.byteSize
        }
    }

    private func presentCompletion(finishedQueue: Bool) {
        guard !isAnimatingOut, summary == nil, deletionReviewFinishedQueue == nil else { return }
        isAlbumPickerPresented = false
        let reviewed = sessionKeptCount + sessionDeletedPhotoIDs.count

        // 一张都没处理就主动退出时没什么可总结的，直接回上一页；
        // 队列已经整理完（finishedQueue）仍要给出反馈，否则用户不知道是没有更多了。
        if reviewed == 0, !finishedQueue {
            onClose()
            return
        }

        guard !sessionDeletedPhotos.isEmpty else {
            presentSummary(finishedQueue: finishedQueue)
            return
        }

        withAnimation(.easeInOut(duration: 0.24)) {
            deletionReviewFinishedQueue = finishedQueue
        }
    }

    private func presentSummary(finishedQueue: Bool, deletedPhotos: [PhotoItem] = []) {
        let reviewed = sessionKeptCount + sessionDeletedPhotoIDs.count
        let deletedIDs = Set(deletedPhotos.map(\.id))
        let remainingPhotos = sessionDeletedPhotos.filter { !deletedIDs.contains($0.id) }

        let value = OrganizeSessionSummary(
            reviewedCount: reviewed,
            keptCount: sessionKeptCount,
            pendingCount: remainingPhotos.count,
            pendingPhotoIDs: Set(remainingPhotos.map(\.id)),
            pendingBytes: remainingPhotos.reduce(0) { $0 + (sessionDeleteBytes[$1.id] ?? $1.byteSize) },
            deletedCount: deletedPhotos.count,
            deletedBytes: deletedPhotos.reduce(0) { $0 + max($1.byteSize, 0) },
            elapsedSeconds: max(Date().timeIntervalSince(sessionStartedAt), 1),
            finishedQueue: finishedQueue,
            completionTitle: finishedQueue ? source.completionTitle : nil
        )
        withAnimation(.spring(response: 0.48, dampingFraction: 0.86)) {
            deletionReviewFinishedQueue = nil
            summary = value
        }
        if reviewed > 0 {
            UINotificationFeedbackGenerator().notificationOccurred(.success)
        } else {
            UIImpactFeedbackGenerator(style: .light).impactOccurred(intensity: 0.35)
        }
    }

    private func restoreFromDeletionReview(_ photo: PhotoItem) {
        guard !isDeletingSession, sessionDeletedPhotoIDs.contains(photo.id) else { return }
        // 撤回后队列重新出现待处理项目，不能再把这一轮标记为“全部完成”。
        deletionReviewFinishedQueue = false
        sessionDeletedPhotoIDs.remove(photo.id)
        sessionDeletedPhotos.removeAll { $0.id == photo.id }
        sessionDeleteBytes.removeValue(forKey: photo.id)
        history.removeAll { $0.photo.id == photo.id }
        inbox.insert(photo, at: 0)
        onUndoDecision(photo)

        if sessionDeletedPhotos.isEmpty {
            presentSummary(finishedQueue: false)
        }
    }

    private func deleteReviewedSession(finishedQueue: Bool) {
        guard !isDeletingSession, !sessionDeletedPhotos.isEmpty else { return }
        isDeletingSession = true
        let photos = sessionDeletedPhotos
        onDeleteSession(photos) { result in
            isDeletingSession = false
            switch result {
            case let .success(deletedPhotos):
                presentSummary(finishedQueue: finishedQueue, deletedPhotos: deletedPhotos)
            case .failed:
                hint = ToastMessage("删除失败，请检查照片权限")
            case .quotaExceeded:
                // 额度相关提示由上层展示；取消或领取奖励后留在确认页。
                break
            }
        }
    }

    private func continueOrganizing() {
        hasNotifiedFreeQuota = false
        history.removeAll()
        sessionKeptCount = 0
        sessionDeletedPhotoIDs.removeAll()
        sessionDeletedPhotos.removeAll()
        sessionDeleteBytes.removeAll()
        sessionStartedAt = Date()
        withAnimation(.easeInOut(duration: 0.24)) { summary = nil }
    }

    private func addCurrentPhoto(to album: PhotoAlbum) {
        guard let photo = inbox.first else { return }
        Task {
            let success = await onAddToAlbum(photo, album)
            hint = ToastMessage(success ? L10n.format("已加入「%@」", album.title) : L10n.text("加入相簿失败"))
        }
    }

    private func createAlbumWithCurrentPhoto(named name: String) {
        guard let photo = inbox.first else { return }
        Task {
            let success = await onCreateAlbum(name, photo)
            hint = ToastMessage(success ? L10n.format("已新建「%@」并加入这张", name) : L10n.text("新建相簿失败"))
        }
    }
}

private struct OrganizeSessionSummary: Equatable {
    let reviewedCount: Int
    let keptCount: Int
    let pendingCount: Int
    let pendingPhotoIDs: Set<String>
    var pendingBytes: Int64
    let deletedCount: Int
    let deletedBytes: Int64
    let elapsedSeconds: TimeInterval
    let finishedQueue: Bool
    let completionTitle: String?

    var elapsedText: String {
        let seconds = max(Int(elapsedSeconds.rounded()), 1)
        if seconds < 60 { return L10n.format("%lld 秒", seconds) }
        let minutes = seconds / 60
        let remainder = seconds % 60
        return remainder == 0
            ? L10n.format("%lld 分钟", minutes)
            : L10n.format("%lld 分 %lld 秒", minutes, remainder)
    }
}

/// 滑动结束后的最后检查，只展示本轮标记删除的项目，不混入历史待删除内容。
private struct OrganizeDeletionReviewView: View {
    let photos: [PhotoItem]
    let pendingBytes: Int64
    let quotaNotice: String?
    let isDeleting: Bool
    let onRestore: (PhotoItem) -> Void
    let onDelete: () -> Void
    let onLater: () -> Void

    @State private var selectedPhoto: PhotoItem?

    private let columns = [
        GridItem(.flexible(minimum: 0), spacing: 10),
        GridItem(.flexible(minimum: 0), spacing: 10),
        GridItem(.flexible(minimum: 0), spacing: 10)
    ]

    var body: some View {
        VStack(spacing: 0) {
            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 18) {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("确认本次删除")
                            .font(.system(size: 32, weight: .black, design: .rounded))
                            .foregroundStyle(Color.tidyInk)
                        Text("以下是本次整理中标记删除的项目。点左下角可撤回，确认后会统一移入系统“最近删除”。")
                            .font(.system(size: 14, weight: .medium, design: .rounded))
                            .foregroundStyle(Color.tidyMuted)
                            .fixedSize(horizontal: false, vertical: true)
                    }

                    HStack(spacing: 10) {
                        Label(L10n.format("%@ 项", photos.count.formatted()), systemImage: "photo.stack")
                        if pendingBytes > 0 {
                            Label(ByteSizeText.full(pendingBytes), systemImage: "externaldrive")
                        }
                    }
                    .font(.system(size: 14, weight: .bold, design: .rounded))
                    .foregroundStyle(Color.tidyAccent)

                    if let quotaNotice {
                        Label(quotaNotice, systemImage: "exclamationmark.circle")
                            .font(.system(size: 14, weight: .semibold, design: .rounded))
                            .foregroundStyle(Color.tidyAmber)
                            .fixedSize(horizontal: false, vertical: true)
                    }

                    LazyVGrid(columns: columns, spacing: 10) {
                        ForEach(photos) { photo in
                            PendingPhotoCell(photo: photo) {
                                onRestore(photo)
                            } onOpen: {
                                selectedPhoto = photo
                            }
                            .id(photo.id)
                        }
                    }
                }
                .padding(.horizontal, 18)
                .padding(.top, 24)
                .padding(.bottom, 20)
                .frame(maxWidth: 760)
                .frame(maxWidth: .infinity)
            }

            VStack(spacing: 10) {
                Button(action: onDelete) {
                    HStack(spacing: 10) {
                        if isDeleting {
                            ProgressView()
                                .tint(.white)
                        } else {
                            Image(systemName: "trash.fill")
                        }
                        Text(L10n.format("删除本次 %lld 项", photos.count))
                    }
                    .font(.system(size: 17, weight: .bold, design: .rounded))
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity)
                    .frame(height: 54)
                    .background(Color.tidyDanger, in: Capsule())
                }
                .buttonStyle(.plain)
                .disabled(isDeleting || photos.isEmpty)
                .opacity(isDeleting || photos.isEmpty ? 0.6 : 1)

                Button("稍后再删", action: onLater)
                    .font(.system(size: 15, weight: .bold, design: .rounded))
                    .foregroundStyle(Color.tidyMuted)
                    .frame(height: 40)
                    .disabled(isDeleting)
            }
            .padding(.horizontal, 18)
            .padding(.top, 12)
            .padding(.bottom, 12)
            .background(.ultraThinMaterial)
        }
        .background(Color.tidyBackground.ignoresSafeArea())
        .fullScreenMediaPreview(item: $selectedPhoto)
    }
}

/// 退出整理页前的会话总结。动画只播放一次，结束后保持静止，避免页面常驻时持续耗电。
private struct OrganizeSummaryView: View {
    let summary: OrganizeSessionSummary
    let canContinue: Bool
    let onContinue: () -> Void
    let onDone: () -> Void

    @State private var revealRing = false
    @State private var revealContent = false
    @State private var burstParticles = false
    @State private var displayedReviewedCount = 0

    private let confettiColors: [Color] = [.tidyAccent, .tidyKeep, .tidyDanger, .tidyCyan, .tidyAmber]

    var body: some View {
        ZStack {
            LinearGradient(
                colors: [Color.tidyBackground, Color.tidyAccent.opacity(0.10), Color.tidyBackground],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            .ignoresSafeArea()

            GeometryReader { proxy in
                ZStack {
                    ForEach(0..<20, id: \.self) { index in
                        let angle = Double(index) / 20 * Double.pi * 2
                        let distance = min(proxy.size.width, proxy.size.height) * (0.28 + Double(index % 4) * 0.025)
                        Capsule()
                            .fill(confettiColors[index % confettiColors.count])
                            .frame(width: index.isMultiple(of: 3) ? 7 : 5, height: index.isMultiple(of: 3) ? 18 : 12)
                            .rotationEffect(.degrees(burstParticles ? Double(index * 57) : 0))
                            .offset(
                                x: burstParticles ? cos(angle) * distance : 0,
                                y: burstParticles ? sin(angle) * distance : 0
                            )
                            .opacity(burstParticles ? 0 : 0.9)
                    }
                }
                .position(x: proxy.size.width / 2, y: min(proxy.size.height * 0.27, 260))
                .allowsHitTesting(false)
            }

            ScrollView(.vertical, showsIndicators: false) {
                VStack(spacing: 22) {
                    Spacer(minLength: 30)

                    ZStack {
                        Circle()
                            .stroke(Color.tidyAccent.opacity(0.15), lineWidth: 12)
                        Circle()
                            .trim(from: 0, to: revealRing ? 1 : 0.02)
                            .stroke(
                                AngularGradient(colors: [.tidyAccent, .tidyKeep, .tidyAccent], center: .center),
                                style: StrokeStyle(lineWidth: 12, lineCap: .round)
                            )
                            .rotationEffect(.degrees(-90))
                        Image(systemName: "checkmark")
                            .font(.system(size: 48, weight: .black))
                            .foregroundStyle(Color.tidyKeep)
                            .scaleEffect(revealRing ? 1 : 0.2)
                            .opacity(revealRing ? 1 : 0)
                    }
                    .frame(width: 126, height: 126)

                    VStack(spacing: 8) {
                        Text(summary.reviewedCount == 0
                             ? L10n.text("暂未整理项目")
                             : (summary.completionTitle ?? L10n.text("本次整理完成")))
                            .font(.system(size: 30, weight: .black, design: .rounded))
                            .foregroundStyle(Color.tidyInk)
                        Text(L10n.format("用时 %@ · 每一次选择都已保存", summary.elapsedText))
                            .font(.system(size: 15, weight: .medium, design: .rounded))
                            .foregroundStyle(Color.tidyMuted)
                    }
                    .opacity(revealContent ? 1 : 0)
                    .offset(y: revealContent ? 0 : 12)

                    VStack(spacing: 16) {
                        VStack(spacing: 4) {
                            Text(displayedReviewedCount.formatted())
                                .font(.system(size: 58, weight: .black, design: .rounded))
                                .foregroundStyle(Color.tidyAccent)
                                .contentTransition(.numericText())
                            Text("本次整理项目")
                                .font(.system(size: 16, weight: .bold, design: .rounded))
                                .foregroundStyle(Color.tidyMuted)
                        }

                        HStack(spacing: 12) {
                            summaryMetric(
                                symbol: "checkmark.circle.fill",
                                value: summary.keptCount.formatted(),
                                label: "已保留",
                                tint: .tidyKeep
                            )
                            if summary.deletedCount > 0 {
                                summaryMetric(
                                    symbol: "trash.circle.fill",
                                    value: summary.deletedCount.formatted(),
                                    label: "已删除",
                                    tint: .tidyDanger
                                )
                            }
                            if summary.pendingCount > 0 || summary.deletedCount == 0 {
                                summaryMetric(
                                    symbol: "tray.full.fill",
                                    value: summary.pendingCount.formatted(),
                                    label: "待删除",
                                    tint: .tidyAmber
                                )
                            }
                        }

                        HStack(spacing: 12) {
                            Image(systemName: "externaldrive.fill.badge.minus")
                                .font(.system(size: 24, weight: .bold))
                                .foregroundStyle(Color.tidyAccent)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(storageSummaryTitle)
                                    .font(.system(size: 18, weight: .bold, design: .rounded))
                                    .foregroundStyle(Color.tidyInk)
                                    .contentTransition(.numericText())
                                Text(storageSummaryDetail)
                                    .font(.system(size: 13, weight: .medium, design: .rounded))
                                    .foregroundStyle(Color.tidyMuted)
                            }
                            Spacer(minLength: 0)
                        }
                        .padding(16)
                        .background(Color.tidySurface, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 20).stroke(Color.tidyHairline, lineWidth: 1))
                    }
                    .frame(maxWidth: 520)
                    .opacity(revealContent ? 1 : 0)
                    .offset(y: revealContent ? 0 : 20)

                    VStack(spacing: 10) {
                        Button(action: onDone) {
                            Text("完成")
                                .font(.system(size: 18, weight: .bold, design: .rounded))
                                .foregroundStyle(.black)
                                .frame(maxWidth: .infinity)
                                .frame(height: 56)
                                .background(Color.tidyAccent, in: Capsule())
                        }
                        .buttonStyle(.plain)

                        if canContinue {
                            Button("继续整理", action: onContinue)
                                .font(.system(size: 16, weight: .bold, design: .rounded))
                                .foregroundStyle(Color.tidyInk)
                                .frame(maxWidth: .infinity)
                                .frame(height: 48)
                                .background(Color.tidySurface, in: Capsule())
                                .overlay(Capsule().stroke(Color.tidyHairline, lineWidth: 1))
            .buttonStyle(.plain)
        }
    }

                    .frame(maxWidth: 520)
                    .opacity(revealContent ? 1 : 0)
                    .padding(.bottom, 28)
                }
                .padding(.horizontal, 22)
                .frame(maxWidth: .infinity, minHeight: 650)
            }
        }
        .task {
            withAnimation(.spring(response: 0.65, dampingFraction: 0.72)) { revealRing = true }
            withAnimation(.easeOut(duration: 0.85)) { burstParticles = true }
            try? await Task.sleep(for: .milliseconds(220))
            guard !Task.isCancelled else { return }
            withAnimation(.spring(response: 0.52, dampingFraction: 0.86)) {
                revealContent = true
                displayedReviewedCount = summary.reviewedCount
            }
        }
    }

    private var storageSummaryTitle: String {
        if summary.deletedCount > 0 {
            return summary.deletedBytes > 0
                ? L10n.format("已释放 %@", ByteSizeText.full(summary.deletedBytes))
                : L10n.text("已完成删除")
        }
        if summary.pendingCount == 0 { return L10n.text("没有待删除项目") }
        if summary.pendingBytes == 0 {
            return L10n.text("正在计算预计空间…")
        }
        return L10n.format("预计可释放 %@", ByteSizeText.full(summary.pendingBytes))
    }

    private var storageSummaryDetail: String {
        if summary.deletedCount > 0, summary.pendingCount > 0 {
            return L10n.format("其余 %lld 项已保留在待删除，升级后可继续删除", summary.pendingCount)
        }
        if summary.deletedCount > 0 { return L10n.text("已移入最近删除，可在系统相册恢复") }
        return L10n.text(summary.pendingCount == 0 ? "这次全部选择了保留" : "前往待删除页确认后才会清理")
    }

    private func summaryMetric(symbol: String, value: String, label: String, tint: Color) -> some View {
        VStack(spacing: 8) {
            Image(systemName: symbol)
                .font(.system(size: 25, weight: .bold))
                .foregroundStyle(tint)
            Text(value)
                .font(.system(size: 27, weight: .black, design: .rounded))
                .foregroundStyle(Color.tidyInk)
                .contentTransition(.numericText())
            // label 是纯 String，不会自动查表，必须显式走 L10n
            Text(L10n.text(label))
                .font(.system(size: 13, weight: .bold, design: .rounded))
                .foregroundStyle(Color.tidyMuted)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 18)
        .background(Color.tidySurface, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 20).stroke(Color.tidyHairline, lineWidth: 1))
    }
}

/// 首页合集大图：照片铺满，左上角合集图标 + 范围，右上角数量，右下角一颗“开始整理”圆钮。
/// 左下角的大标题不在这里画，由首页统一叠加，好做上下滚动切换
struct PhotoCard: View {
    /// “开始整理”圆钮的直径，首页叠标题时要按它让出右侧空间
    static let startButtonSize: CGFloat = 54

    let photo: PhotoItem
    /// 已经本地化好的范围说明，例如「最近一周」「2024年10月」
    let scopeText: String
    let count: Int
    let symbol: String
    let isActive: Bool
    let cardHeight: CGFloat
    var onArtworkReady: () -> Void = { }
    var onMediaReady: (String) -> Void = { _ in }

    @StateObject private var videoPlayback = VideoPlaybackModel()
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        ZStack(alignment: .topLeading) {
            ArtworkView(photo: photo) {
                onArtworkReady()
                if !photo.isVideo { onMediaReady(photo.id) }
            }

            // 视频未准备好时继续显示已经预载的封面，不把“正在加载”盖到首页上。
            if photo.isVideo,
               videoPlayback.activePhotoID == photo.id,
               videoPlayback.isReady,
               videoPlayback.errorMessage == nil {
                InlineVideoContent(playback: videoPlayback, fillsBounds: true)
            }

            // 顶部轻压托住两颗标签，底部重压托住大标题，中间留给照片本身
            LinearGradient(
                stops: [
                    .init(color: .black.opacity(0.38), location: 0),
                    .init(color: .clear, location: 0.26),
                    .init(color: .clear, location: 0.46),
                    .init(color: .black.opacity(0.82), location: 1)
                ],
                startPoint: .top,
                endPoint: .bottom
            )

            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 8) {
                    Label(scopeText, systemImage: symbol)
                        .font(.system(size: 12, weight: .bold, design: .rounded))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                        .padding(.horizontal, 11)
                        .padding(.vertical, 7)
                        .background(.ultraThinMaterial, in: Capsule())
                        .overlay(Capsule().strokeBorder(.white.opacity(0.12), lineWidth: 1))

                    Spacer(minLength: 0)

                    Text(L10n.format("%@ 项", count.formatted()))
                        .font(.system(size: 12, weight: .heavy, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(Color.tidyOnAccent)
                        .lineLimit(1)
                        .padding(.horizontal, 11)
                        .padding(.vertical, 7)
                        .background(Color.tidyAccent, in: Capsule())
                }

                Spacer(minLength: 0)

                // 左下角的分类栏和日期由首页叠在上层（要做分类切换），这里只留右下角的圆钮
                HStack {
                    Spacer(minLength: 0)

                    // 只放箭头的圆钮，英文长标题时也不会和标题抢宽度；文字含义交给整卡的无障碍提示
                    Image(systemName: "arrow.right")
                        .font(.system(size: 20, weight: .black))
                        .foregroundStyle(Color.tidyOnAccent)
                        .frame(width: Self.startButtonSize, height: Self.startButtonSize)
                        .background(Color.tidyAccent, in: Circle())
                        .shadow(color: Color.tidyAccent.opacity(0.35), radius: 12, y: 4)
                }
            }
            .padding(18)
        }
        .frame(maxWidth: .infinity)
        .frame(height: cardHeight)
        .clipShape(RoundedRectangle(cornerRadius: 30, style: .continuous))
        .shadow(color: Color.black.opacity(0.18), radius: 20, y: 12)
        .contentShape(RoundedRectangle(cornerRadius: 30, style: .continuous))
        .task(id: photo.id) {
            if photo.isVideo {
                videoPlayback.load(photo, muted: true, autoplay: isActive)
            } else {
                videoPlayback.stop()
            }
        }
        .onChange(of: videoPlayback.isReady) { isReady in
            if isReady { onMediaReady(photo.id) }
        }
        .onChange(of: videoPlayback.errorMessage) { error in
            // 视频不可用时以封面作为降级结果，也不能让轮播永远卡在上一项。
            if error != nil { onMediaReady(photo.id) }
        }
        .onChange(of: isActive) { active in
            guard photo.isVideo else { return }
            if active {
                if videoPlayback.activePhotoID != photo.id || videoPlayback.errorMessage != nil {
                    videoPlayback.load(photo, muted: true, autoplay: true)
                } else if videoPlayback.isReady, !videoPlayback.isPlaying {
                    videoPlayback.togglePlayback()
                }
            } else {
                videoPlayback.pause()
            }
        }
        .onChange(of: scenePhase) { phase in
            if phase != .active {
                videoPlayback.pause()
            } else if isActive, photo.isVideo, videoPlayback.activePhotoID == photo.id,
                      videoPlayback.isReady, !videoPlayback.isPlaying {
                videoPlayback.togglePlayback()
            }
        }
        .onDisappear { videoPlayback.stop() }
    }
}
