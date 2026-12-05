import PhotosUI
import Photos
import StoreKit
import SwiftUI
import UIKit

struct ContentView: View {
    var onShowOnboarding: () -> Void = { }
    var onInitialContentReady: () -> Void = { }
    var allowsDailyBlindBoxNavigation = true
    @Binding var opensDailyBlindBoxFromWidget: Bool

    @EnvironmentObject private var purchaseStore: PurchaseStore
    @EnvironmentObject private var remoteConfig: RemoteConfigStore
    @Environment(\.requestReview) private var requestReview
    /// 回到前台时刷新首页合集：App 挂在后台跨过零点，照片盲盒要换成新一天的
    @Environment(\.scenePhase) private var scenePhase
    @StateObject private var photoLibrary = PhotoLibraryStore()
    @State private var selectedSection: AppSection = .home
    @State private var inbox: [PhotoItem] = []
    @State private var pendingPhotos: [PhotoItem] = []
    @State private var keptCount = 0
    @State private var reviewedCount = 0
    @State private var pendingReviewStart: GroupReviewStart?
    @State private var pendingReviewSelectedIDs: Set<String> = []
    /// 首页点开的分类，进去才看得到这一类下面的具体方案
    @State private var selectedCategoryID: String?
    @State private var selectedGroup: PhotoGroup?
    @State private var showAlbums = false
    @State private var albumSelection: PhotoListSelection?
    /// 正在读取的相簿，用来在那一行上转圈
    @State private var loadingAlbumID: String?
    @State private var timeGranularity: TimeGranularity = .month
    /// 时间页左边一列选中的月或年
    @State private var selectedTimeParentID: String?
    @State private var timeSelection: PhotoListSelection?
    /// 正在读取的时间分组，用来在那一行上转圈
    @State private var loadingBucketID: String?
    @AppStorage(PhotoListLimit.key) private var photoListLimit = PhotoListLimit.defaultValue
    @AppStorage(AppLanguage.storageKey) private var appLanguage = AppLanguage.system.rawValue
    /// 整理动作全部收进独立的整理页，首页只负责展示进度与入口
    @State private var isOrganizing = false
    /// 首页点封面进来的那张：整理页要从它开始，续批换队列时也得把它顶回队首
    @State private var organizeStartPhoto: PhotoItem?
    /// 正在整理的合集，非空时盖一层只整理这个合集的整理页
    @State private var organizingCollection: PhotoCollectionPreview?
    /// 合集整理页的队列，一次定好不续批
    @State private var collectionQueue: [PhotoItem] = []
    /// 队列刚建好时的长度。进度条要拿它当分母，不能用会越整越短的当前队列长度。
    @State private var collectionTotalCount = 0
    /// 首页进度卡点开的每月进度详情
    @State private var showProgressDetail = false
    /// 在进度详情里点的那个月。sheet 还没收起时不能接着弹全屏整理页，等 onDismiss 里再开
    @State private var pendingProgressMonth: MonthProgress?
    /// 这轮整理是从进度详情点月份进来的，关掉整理页后要回到进度详情
    @State private var reopensProgressAfterOrganize = false
    /// 当前这轮整理的埋点汇总，关闭整理页时上报一次
    @State private var organizeSession: OrganizeAnalyticsSession?
    @State private var showSettings = false
    @State private var showPaywall = false
    /// 整理页里弹的付费页。整理页本身就是首页弹出的全屏页，首页不能再叠一个，只能由整理页来弹
    @State private var showOrganizePaywall = false
    @State private var showReviewRewardPrompt = false
    @State private var showQuotaLimitPrompt = false
    @State private var finishOrganizingRequest = 0
    @State private var quotaDeletionRequest: QuotaDeletionRequest?
    @State private var isDeletingPendingPhotos = false
    @State private var isSearchOrganizing = false
    /// 评分弹窗是整理中刚好用满额度弹的（true），还是确认删除时超出额度弹的（false），文案不同
    @State private var isQuotaPromptLimitReached = false
    @State private var showPhotoSearch = false
    @State private var showVideoCompression = false
    @State private var paywallEntryReason = "quota_exceeded"
    @State private var showImportPicker = false
    @State private var pickerItems: [PhotosPickerItem] = []
    @State private var toastMessage: ToastMessage?
    @State private var hasShownResumeBanner = false
    @State private var hasReportedInitialContentReady = false
    @State private var hasFinishedInitialLibraryLoad = false
    @State private var isInitialHeroReady = false

    var body: some View {
        ZStack {
            Color.tidyBackground
            pageContent
            // 下钻页在标签栏之外，所以要压在 pageContent 上面
            detailOverlay
            toastOverlay

            // 整理页开着时弹窗改由整理页自己挂，这里不再重复渲染一份被挡住的
            if !isOrganizePresented {
                quotaPrompts
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.tidyBackground.ignoresSafeArea(.all))
        .animation(.easeInOut(duration: 0.2), value: toastMessage)
        .animation(.spring(response: 0.4, dampingFraction: 0.78), value: showReviewRewardPrompt)
        .animation(.spring(response: 0.4, dampingFraction: 0.78), value: showQuotaLimitPrompt)
        .fullScreenCover(item: $pendingReviewStart, onDismiss: openRequestedDailyBlindBox) { start in
            GroupReviewView(
                start: start,
                selectedPhotoIDs: $pendingReviewSelectedIDs,
                onClose: { finishPendingReview(start) }
            )
        }
        .sheet(isPresented: $showSettings, onDismiss: openRequestedDailyBlindBox) {
            SettingsView {
                showSettings = false
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.28) {
                    onShowOnboarding()
                }
            }
                .presentationDetents([.medium, .large])
                // 调试构建的「重置免费额度」需要读写额度账本
                .environmentObject(photoLibrary)
        }
        .fullScreenCover(isPresented: $showPaywall, onDismiss: openRequestedDailyBlindBox) {
            PaywallView(entryReason: paywallEntryReason)
        }
        .fullScreenCover(isPresented: $showVideoCompression, onDismiss: openRequestedDailyBlindBox) {
            VideoCompressionView(photoLibrary: photoLibrary)
        }
        // 整理页由首页触发，盖满全屏，退出后回到首页
        .fullScreenCover(isPresented: $isOrganizing, onDismiss: openRequestedDailyBlindBox) {
            OrganizeView(
                inbox: $inbox,
                source: .library,
                progressTotalCount: photoLibrary.progressTotalCount,
                reviewedCount: reviewedCount,
                albums: photoLibrary.albums,
                onDecision: { photo, decision in
                    // 指定的起点已经做完决定，续批时就不该再把它顶回队首
                    if photo.id == organizeStartPhoto?.id {
                        organizeStartPhoto = nil
                    }
                    photoLibrary.recordDecision(for: photo, delete: decision == .delete)
                    organizeSession?.decisions[photo.id] = decision == .delete
                    return organizeFreeQuota()
                },
                onUndoDecision: { photo in
                    photoLibrary.undoDecision(for: photo)
                    organizeSession?.decisions[photo.id] = nil
                },
                onLoadNextBatch: {
                    await photoLibrary.loadNextBatch()
                },
                onAddToAlbum: { photo, album in
                    await photoLibrary.addPhoto(photo, to: album)
                },
                onCreateAlbum: { name, photo in
                    await photoLibrary.createAlbum(named: name, initialPhoto: photo)
                },
                onDeleteSession: deleteSessionPhotos,
                onClose: {
                    finishOrganizeSession()
                    isOrganizing = false
                    organizeStartPhoto = nil
                },
                freeQuota: organizeFreeQuota(),
                finishOrganizingRequest: finishOrganizingRequest,
                onReachFreeQuota: handleOrganizeQuotaReached
            )
            .modifier(OrganizeQuotaPrompts(
                showPaywall: $showOrganizePaywall,
                paywallEntryReason: paywallEntryReason,
                prompt: quotaPrompts
            ))
        }
        .sheet(isPresented: $showProgressDetail, onDismiss: {
            openPendingProgressMonth()
            openRequestedDailyBlindBox()
        }) {
            OrganizeProgressDetailView(
                reviewedCount: reviewedCount,
                totalCount: photoLibrary.progressTotalCount,
                yearProgress: photoLibrary.yearProgress,
                onOpenMonth: { month in
                    pendingProgressMonth = month
                    showProgressDetail = false
                }
            )
        }
        // 首页点某个合集：只整理这个合集，整完就结束，不接着捞图库里其他照片。
        // 从进度详情点月份进来的，整理页完全收起后再把进度详情弹回来，用户能接着挑下一个月
        .fullScreenCover(item: $organizingCollection, onDismiss: {
            if reopensProgressAfterOrganize {
                reopensProgressAfterOrganize = false
                showProgressDetail = true
            }
            openRequestedDailyBlindBox()
        }) { collection in
            OrganizeView(
                inbox: $collectionQueue,
                source: .collection(title: L10n.text(collection.kind.title), totalCount: collectionTotalCount),
                progressTotalCount: photoLibrary.progressTotalCount,
                reviewedCount: reviewedCount,
                albums: photoLibrary.albums,
                onDecision: { photo, decision in
                    photoLibrary.recordDecision(
                        for: photo,
                        delete: decision == .delete,
                        countsTowardQuota: !collection.kind.isBlindBox
                    )
                    organizeSession?.decisions[photo.id] = decision == .delete
                    // 图库队列里可能也排着这张，别让它在主队列里再出现一次
                    inbox.removeAll { $0.id == photo.id }
                    return organizeFreeQuota(isBlindBox: collection.kind.isBlindBox)
                },
                onUndoDecision: { photo in
                    photoLibrary.undoDecision(for: photo)
                    organizeSession?.decisions[photo.id] = nil
                },
                // 合集是一次定好的固定队列，没有下一批，返回 0 让整理页直接收尾
                onLoadNextBatch: { 0 },
                onAddToAlbum: { photo, album in
                    await photoLibrary.addPhoto(photo, to: album)
                },
                onCreateAlbum: { name, photo in
                    await photoLibrary.createAlbum(named: name, initialPhoto: photo)
                },
                onDeleteSession: { photos, completion in
                    deleteSessionPhotos(photos, isBlindBox: collection.kind.isBlindBox, completion: completion)
                },
                onClose: {
                    finishOrganizeSession()
                    organizingCollection = nil
                    collectionQueue = []
                    collectionTotalCount = 0
                },
                freeQuota: organizeFreeQuota(isBlindBox: collection.kind.isBlindBox),
                finishOrganizingRequest: finishOrganizingRequest,
                onReachFreeQuota: handleOrganizeQuotaReached
            )
            .modifier(OrganizeQuotaPrompts(
                showPaywall: $showOrganizePaywall,
                paywallEntryReason: paywallEntryReason,
                prompt: quotaPrompts
            ))
        }
        .photosPicker(
            isPresented: $showImportPicker,
            selection: $pickerItems,
            maxSelectionCount: 30,
            matching: .any(of: [.images, .videos]),
            photoLibrary: .shared()
        )
        .onChange(of: pickerItems) { newItems in
            Task { await importPhotos(newItems) }
        }
        .task {
            // 启动后默认停在首页，标签没切换过也要记一次首页曝光
            AnalyticsReporter.shared.track(.screenView(screen: selectedSection.rawValue))
            let startedAt = Date()
            // 极慢的 iCloud 或图库异常也不能让启动页无限等待。
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(4))
                reportInitialContentReady(force: true)
            }
            // 当前队列会优先发布；Vision 扫描等原启动动画完整播放后再开始。
            await photoLibrary.load(scanAfterLoading: false)
            hasFinishedInitialLibraryLoad = true
            if !photoLibrary.isAuthorized || photoLibrary.photos.isEmpty {
                isInitialHeroReady = true
                reportInitialContentReady()
            } else {
                // iCloud 首张封面过慢时允许使用已经准备好的加载状态，不能无限停在启动页。
                Task { @MainActor in
                    try? await Task.sleep(for: .milliseconds(800))
                    isInitialHeroReady = true
                    reportInitialContentReady()
                }
            }
            let remainingDelay = max(2.45 - Date().timeIntervalSince(startedAt), 0)
            if remainingDelay > 0 {
                try? await Task.sleep(for: .seconds(remainingDelay))
            }
            guard !Task.isCancelled else { return }
            await photoLibrary.scanLibraryGroups()
        }
        .onReceive(photoLibrary.$photos) { newPhotos in
            inbox = queue(from: newPhotos)
        }
        .onReceive(photoLibrary.$pendingPhotos) { photos in
            pendingPhotos = photos
        }
        .onReceive(photoLibrary.$keptCount) { keptCount = $0 }
        .onReceive(photoLibrary.$reviewedCount) { reviewedCount = $0 }
        .onChange(of: selectedSection) { section in
            AnalyticsReporter.shared.track(.screenView(screen: section.rawValue))
            if section != .home {
                selectedGroup = nil
                selectedCategoryID = nil
                showAlbums = false
                albumSelection = nil
                showPhotoSearch = false
            }
            if section != .timeline {
                timeSelection = nil
            }
        }
        .onChange(of: appLanguage) { _ in
            photoLibrary.refreshLocalizedContent()
        }
        .onChange(of: scenePhase) { phase in
            // 跨过零点回来，统计页的「今天」和连续天数要重算
            if phase == .active { photoLibrary.refreshActivity() }
            // 整理页开着时不动轮播的数据，关掉整理页时会再刷一次
            guard phase == .active, !isOrganizePresented else { return }
            photoLibrary.refreshHomeCollections()
        }
        .onChange(of: isDailyBlindBoxLinkReady) { ready in
            if ready { openRequestedDailyBlindBox() }
        }
        .onChange(of: isPhotoDetailFlowOpen) { isOpen in
            if !isOpen { openRequestedDailyBlindBox() }
        }
        .onChange(of: showImportPicker || showReviewRewardPrompt || showQuotaLimitPrompt) { isOpen in
            if !isOpen { openRequestedDailyBlindBox() }
        }
        // 由状态统一驱动 toast 自动消失，子视图直接赋值也能生效；重复触发会重置计时
        .task(id: toastMessage) {
            guard toastMessage != nil else { return }
            try? await Task.sleep(nanoseconds: 2_200_000_000)
            guard !Task.isCancelled else { return }
            toastMessage = nil
        }
    }

    private func reportInitialContentReady(force: Bool = false) {
        guard !hasReportedInitialContentReady,
              force || (hasFinishedInitialLibraryLoad && isInitialHeroReady) else { return }
        hasReportedInitialContentReady = true
        onInitialContentReady()
    }

    private func deletePendingPhotos() {
        let photos = pendingPhotos
        guard !isDeletingPendingPhotos, !photos.isEmpty else { return }
        isDeletingPendingPhotos = true
        deletePhotos(photos, source: "pending") { result in
            isDeletingPendingPhotos = false
            switch result {
            case let .success(deletedPhotos):
                if !deletedPhotos.isEmpty {
                    showToast(L10n.format("已将 %lld 项移入最近删除", deletedPhotos.count))
                }
            case .failed:
                showToast("删除失败，请检查照片权限")
            case .quotaExceeded:
                break
            }
        }
    }

    /// 整理结束页只删除这一轮选中的项目，不能把以前积累的待删除项目一起带上。
    private func deleteSessionPhotos(
        _ photos: [PhotoItem],
        completion: @escaping (OrganizeDeletionResult) -> Void
    ) {
        deleteSessionPhotos(photos, isBlindBox: false, completion: completion)
    }

    /// 照片盲盒这一轮不管是不是会员都直接放行，也不占免费额度。
    private func deleteSessionPhotos(
        _ photos: [PhotoItem],
        isBlindBox: Bool,
        completion: @escaping (OrganizeDeletionResult) -> Void
    ) {
        guard !photos.isEmpty else {
            completion(.success(deletedPhotos: []))
            return
        }

        deletePhotos(
            photos,
            source: isBlindBox ? "blind_box" : "session",
            countsTowardQuota: !isBlindBox,
            completion: completion
        )
    }

    private func deletePhotos(
        _ photos: [PhotoItem],
        source: String,
        countsTowardQuota: Bool = true,
        completion: @escaping (OrganizeDeletionResult) -> Void
    ) {
        Task { @MainActor in
            var resolvedPhotos = photos
            if countsTowardQuota, isFreeTier {
                await photoLibrary.resolveOrganizeQuotaStorage()
                // 确认前重新读取实际大小，不能用尚未回填的 0 绕过空间额度。
                let infos = await AssetStorage.infos(forAssetIdentifiers: photos.compactMap(\.assetIdentifier))
                resolvedPhotos = photos.map { photo in
                    var resolved = photo
                    if let identifier = photo.assetIdentifier, let info = infos[identifier] {
                        resolved.byteSize = info.byteSize
                    }
                    return resolved
                }
                if let quota = organizeFreeQuota() {
                    let allowed = quota.allowedItems(from: resolvedPhotos, byteSize: \.byteSize)
                    if allowed.count < resolvedPhotos.count {
                        if photoLibrary.hasClaimedReviewReward {
                            AnalyticsReporter.shared.track(.quotaExceeded(source: source, prompt: "partial_delete"))
                            quotaDeletionRequest = QuotaDeletionRequest(
                                allowedPhotos: allowed,
                                requestedCount: resolvedPhotos.count,
                                source: source,
                                completion: completion
                            )
                        } else {
                            presentQuotaExceededPrompt(source: source)
                            completion(.quotaExceeded)
                        }
                        return
                    }
                }
            }
            performDeletion(resolvedPhotos, source: source, countsTowardQuota: countsTowardQuota, completion: completion)
        }
    }

    private func performDeletion(
        _ photos: [PhotoItem],
        source: String,
        countsTowardQuota: Bool = true,
        completion: @escaping (OrganizeDeletionResult) -> Void
    ) {
        photoLibrary.delete(photos: photos, countsTowardQuota: countsTowardQuota) { result in
            guard case let .success(deletedIdentifiers) = result else {
                completion(.failed)
                return
            }

            let deletedPhotos = photos.filter { photo in
                photo.assetIdentifier.map { deletedIdentifiers.contains($0) } ?? false
            }
            // 删除埋点只上报张数和释放空间，MB 向上取整。
            let bytes = deletedPhotos.reduce(Int64(0)) { $0 + max($1.byteSize, 0) }
            let freedMB = bytes > 0 ? Int((bytes + 1_048_575) / 1_048_576) : 0
            if !deletedPhotos.isEmpty {
                AnalyticsReporter.shared.track(.deleteConfirm(source: source, photoCount: deletedPhotos.count, freedMB: freedMB))
            }
            completion(.success(deletedPhotos: deletedPhotos))
            if !deletedPhotos.isEmpty { requestAppReview(after: .milliseconds(750)) }
        }
    }

    /// 图库、合集和搜索结果的整理页共用同一层额度提示。
    private var isOrganizePresented: Bool {
        isOrganizing || organizingCollection != nil || isSearchOrganizing
    }

    @ViewBuilder
    private var quotaPrompts: some View {
        reviewRewardPrompt
        if showQuotaLimitPrompt {
            RewardQuotaLimitPromptView(
                onUpgrade: { handleOrganizeLimitAction(.upgrade) },
                onContinue: { handleOrganizeLimitAction(.continueOrganizing) },
                onFinish: { handleOrganizeLimitAction(.finishOrganizing) }
            )
            .transition(.scale(scale: 0.9).combined(with: .opacity))
            .zIndex(20)
        }
        if let request = quotaDeletionRequest {
            PartialDeletionPromptView(
                allowedCount: request.allowedPhotos.count,
                remainingCount: request.requestedCount - request.allowedPhotos.count,
                onDelete: { confirmPartialDeletion(request) },
                onUpgrade: {
                    cancelPartialDeletion(request)
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
                        presentPaywall(reason: "quota_exceeded")
                    }
                },
                onCancel: { cancelPartialDeletion(request) }
            )
            .zIndex(21)
        }
    }

    private func cancelPartialDeletion(_ request: QuotaDeletionRequest) {
        guard quotaDeletionRequest?.id == request.id else { return }
        quotaDeletionRequest = nil
        request.completion(.quotaExceeded)
    }

    private func confirmPartialDeletion(_ request: QuotaDeletionRequest) {
        guard quotaDeletionRequest?.id == request.id else { return }
        // 若等待确认期间额度变化，重新展示可删除数量，不能按旧额度执行。
        let allowed = organizeFreeQuota()?.allowedItems(from: request.allowedPhotos, byteSize: \.byteSize)
            ?? request.allowedPhotos
        guard allowed.count == request.allowedPhotos.count else {
            quotaDeletionRequest = QuotaDeletionRequest(
                allowedPhotos: allowed,
                requestedCount: request.requestedCount,
                source: request.source,
                completion: request.completion
            )
            return
        }
        guard !allowed.isEmpty else { return }
        quotaDeletionRequest = nil
        performDeletion(allowed, source: request.source, completion: request.completion)
    }

    /// 已经请求过系统评分时，这里只提供领取奖励，不再要求评分。
    @ViewBuilder
    private var reviewRewardPrompt: some View {
        if showReviewRewardPrompt {
            QuotaExceededPromptView(
                rewardText: FreeQuota.reviewRewardSummaryText,
                isLimitReached: isQuotaPromptLimitReached,
                hasRequestedReview: photoLibrary.hasRequestedReview,
                onRate: {
                    AnalyticsReporter.shared.track(.quotaPromptAction(action: "rate"))
                    requestInAppReviewAndGrantReward()
                },
                onUpgrade: {
                    AnalyticsReporter.shared.track(.quotaPromptAction(action: "upgrade"))
                    dismissReviewRewardPrompt()
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
                        presentPaywall(reason: "quota_exceeded")
                    }
                },
                onCancel: {
                    AnalyticsReporter.shared.track(.quotaPromptAction(action: "dismiss"))
                    dismissReviewRewardPrompt()
                }
            )
            .transition(.scale(scale: 0.9).combined(with: .opacity))
            .zIndex(20)
        }
    }

    /// 整理页开着时从整理页上弹付费页，否则首页已在展示整理页，再弹一个全屏页会被系统直接忽略
    private func presentPaywall(reason: String) {
        paywallEntryReason = reason
        if isOrganizePresented {
            showOrganizePaywall = true
        } else {
            showPaywall = true
        }
    }

    /// source 只用于埋点：pending（待删除页）/ session（整理页、搜索的本次删除）
    private func presentQuotaExceededPrompt(source: String) {
        if photoLibrary.hasClaimedReviewReward {
            AnalyticsReporter.shared.track(.quotaExceeded(source: source, prompt: "paywall"))
            presentPaywall(reason: "quota_exceeded")
        } else {
            AnalyticsReporter.shared.track(.quotaExceeded(source: source, prompt: "offer"))
            isQuotaPromptLimitReached = false
            withAnimation(.spring(response: 0.4, dampingFraction: 0.78)) {
                showReviewRewardPrompt = true
            }
        }
    }

    /// 整理页提醒用的剩余免费额度；会员、照片盲盒（不占额度）时不提醒
    private func organizeFreeQuota(isBlindBox: Bool = false) -> OrganizeFreeQuota? {
        guard isFreeTier, !isBlindBox else { return nil }
        return photoLibrary.remainingOrganizeQuota
    }

    /// 奖励未领时提供额外额度，奖励额度也用满后提示升级，并允许继续或结束本轮整理。
    private func handleOrganizeQuotaReached(exceeded: Bool) -> Bool {
        guard isFreeTier else { return false }
        if photoLibrary.hasClaimedReviewReward {
            AnalyticsReporter.shared.track(.quotaExceeded(source: "organize", prompt: "offer"))
            showQuotaLimitPrompt = true
            return true
        }
        AnalyticsReporter.shared.track(.quotaExceeded(source: "organize", prompt: "offer"))
        isQuotaPromptLimitReached = !exceeded
        withAnimation(.spring(response: 0.4, dampingFraction: 0.78)) {
            showReviewRewardPrompt = true
        }
        return true
    }

    private func handleOrganizeLimitAction(_ action: OrganizeLimitAction) {
        guard showQuotaLimitPrompt else { return }
        showQuotaLimitPrompt = false
        AnalyticsReporter.shared.track(.quotaPromptAction(action: action.rawValue))
        switch action {
        case .upgrade:
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
                presentPaywall(reason: "quota_exceeded")
            }
        case .continueOrganizing:
            break
        case .finishOrganizing:
            finishOrganizingRequest += 1
        }
    }

    /// 首页卡片点了直接拉起 Apple 支付确认，续费价格由系统支付页展示。
    private func startHomeTrial(_ plan: PaywallPlan) {
        guard purchaseStore.isConfigured,
              !purchaseStore.isPro,
              !purchaseStore.isPurchasing else { return }

        AnalyticsReporter.shared.track(.paywallContinue(entryReason: "home_trial"))
        Task {
            let completed = await purchaseStore.purchase(plan)
            if !completed, !purchaseStore.statusMessage.isEmpty {
                showToast(purchaseStore.statusMessage)
            }
        }
    }

    private func requestInAppReviewAndGrantReward() {
        dismissReviewRewardPrompt()
        requestAppReview(after: .milliseconds(300), grantsReward: true)
    }

    /// 唯一的系统评分入口。所有场景都先经过同一份持久化去重，再调用系统。
    private func requestAppReview(after delay: Duration, grantsReward: Bool = false) {
        guard !photoLibrary.hasRequestedReview || grantsReward else { return }
        Task { @MainActor in
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled else { return }
            if photoLibrary.consumeReviewRequest() { requestReview() }
            guard grantsReward, photoLibrary.grantReviewReward() else { return }
            AnalyticsReporter.shared.track(.reviewRewardGranted)
            // 整理页开着时根视图的提示条会被挡住，整理页会在额度变多时自己提示
            if !isOrganizePresented {
                showToast(
                    L10n.format(
                        "奖励已到账：额外获得 %@ 免费清理额度。",
                        FreeQuota.reviewRewardSummaryText
                    )
                )
            }
        }
    }

    private func dismissReviewRewardPrompt() {
        withAnimation(.easeOut(duration: 0.2)) {
            showReviewRewardPrompt = false
        }
    }

    /// 确认是免费用户才做额度限制：会员状态未同步完成前一律按已解锁处理，避免冷启动误拦。
    /// 远程关掉支付入口时也一并放开限制，否则用户既买不了又用不了。
    private var isFreeTier: Bool {
        remoteConfig.config.purchase.paywallEnabled
            && purchaseStore.isConfigured
            && purchaseStore.hasSyncedEntitlements
            && !purchaseStore.isPro
    }

    @ViewBuilder
    private var pageContent: some View {
        ZStack {
            // 首页常驻视图树，切到别的标签只隐藏不销毁：
            // 否则每次切回来轮播状态全丢，预览卡会闪一下并跳回「全部照片」，滚动位置也会重置
            homePage
                .opacity(selectedSection == .home ? 1 : 0)
                .allowsHitTesting(selectedSection == .home)
                .accessibilityHidden(selectedSection != .home)

            switch selectedSection {
            case .home:
                EmptyView()
            case .timeline:
                timePage
            case .pending:
                pendingPage
            case .insights:
                InsightsView(
                    showSettings: $showSettings,
                    progressTotalCount: photoLibrary.progressTotalCount,
                    reviewedCount: reviewedCount,
                    keptCount: photoLibrary.keptCount,
                    pendingCount: photoLibrary.pendingCount,
                    deletedCount: photoLibrary.deletedCount,
                    totalReleasedBytes: photoLibrary.totalReleasedBytes,
                    releasedBytesByKind: photoLibrary.releasedBytesByKind,
                    currentMonthAddedCount: photoLibrary.currentMonthAddedCount,
                    monthlyReleases: photoLibrary.monthlyReleases,
                    activity: photoLibrary.activity,
                    // 进度卡点进每月进度，待删除提醒直接切到待删除标签
                    onOpenProgress: { showProgressDetail = true },
                    onOpenPending: { selectedSection = .pending },
                    onOpenPaywall: { presentPaywall(reason: "insights") }
                )
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            BottomBar(selection: $selectedSection, pendingCount: photoLibrary.pendingCount)
        }
    }

    private var homePage: some View {
        // 首页常驻，下钻页由 detailOverlay 盖在最上层，这样进出后 ScrollView 能保住原来的滚动位置
        HomeView(
                isVisible: selectedSection == .home,
                inbox: inbox,
                collections: photoLibrary.homeCollections,
                showImportPicker: $showImportPicker,
                isLibraryAuthorized: photoLibrary.isAuthorized,
                isLibraryAccessDenied: photoLibrary.isAccessDenied,
                isLibraryLoading: photoLibrary.isLoading,
                progressTotalCount: photoLibrary.progressTotalCount,
                reviewedCount: reviewedCount,
                remainingCount: max(photoLibrary.progressTotalCount - reviewedCount, 0),
                yearProgress: photoLibrary.yearProgress,
                groups: photoLibrary.groups,
                isScanning: photoLibrary.isScanning || photoLibrary.isLoading,
                albumCount: photoLibrary.albums.count,
                hasShownResumeBanner: $hasShownResumeBanner,
                resumeReviewedCount: photoLibrary.resumeReviewedCount,
                resumeRemainingCount: photoLibrary.resumeRemainingCount,
                onOpenSearch: { showPhotoSearch = true },
                onOpenProgress: { showProgressDetail = true },
                onOpenOrganize: beginOrganizing(collection:startingAt:),
                onHeroReady: {
                    isInitialHeroReady = true
                    reportInitialContentReady()
                },
                onOpenPaywall: {
                    paywallEntryReason = "home_offer"
                    showPaywall = true
                },
                onStartTrial: startHomeTrial,
                onOpenCategory: openCategory,
                onOpenAlbums: {
                    showAlbums = true
                    Task { await photoLibrary.loadAlbums() }
                },
                onOpenVideoCompression: { showVideoCompression = true },
            onLoadNextBatch: { Task { await photoLibrary.loadNextBatch() } },
            onRequestAccess: requestLibraryAccess,
            onScan: { Task { await photoLibrary.scanLibraryGroups() } }
        )
    }

    /// 所有下钻页都画在标签栏之外的这一层：进到分类、图片列表、相册里就该占满整屏
    @ViewBuilder
    private var detailOverlay: some View {
        if let category = selectedCategory {
            CategoryDetailView(
                section: category,
                onBack: { selectedCategoryID = nil },
                onOpenGroup: { selectedGroup = $0 }
            )
        }

        if let group = selectedGroup {
            PhotoListView(
                title: group.listTitle,
                photos: group.photos,
                allowsDuplicateRecommendation: group.kind == .exactDuplicates,
                onBack: { selectedGroup = nil },
                onStageForDeletion: { photos in
                    if stageForDeletion(photos, source: "group") {
                        selectedGroup = nil
                    }
                }
            )
        }

        if showAlbums {
            AlbumsView(
                albums: photoLibrary.albums,
                loadingAlbumID: loadingAlbumID,
                onBack: { showAlbums = false },
                onOpenAlbum: openAlbum,
                onCreateAlbum: { name in
                    Task {
                        let success = await photoLibrary.createAlbum(named: name)
                        showToast(success ? L10n.format("已新建「%@」", name) : L10n.text("新建相簿失败"))
                    }
                },
                onDeleteAlbums: { albums in
                    guard await photoLibrary.deleteAlbums(albums) else {
                        showToast(L10n.text("删除相簿失败"))
                        return false
                    }
                    showDeletedAlbumsToast(albums)
                    return true
                },
                onMergeAlbums: photoLibrary.mergeAlbums(_:into:),
                onDeleteMergedSources: { merge in
                    let sources = photoLibrary.albums.filter { merge.sourceAlbumIDs.contains($0.id) }
                    guard await photoLibrary.deleteMergedSourceAlbums(merge) else { return false }
                    showDeletedAlbumsToast(sources)
                    return true
                }
            )
        }

        if let selection = albumSelection {
            PhotoListView(
                title: selection.title,
                notice: selection.notice,
                photos: selection.photos,
                allowsDuplicateRecommendation: false,
                displayLimit: photoListLimit,
                onBack: { albumSelection = nil },
                onStageForDeletion: { photos in
                    guard stageForDeletion(photos, source: "album") else { return }
                    albumSelection = removingStaged(photos, from: albumSelection)
                }
            )
        }

        if let selection = timeSelection {
            PhotoListView(
                title: selection.title,
                notice: selection.notice,
                photos: selection.photos,
                allowsDuplicateRecommendation: false,
                displayLimit: photoListLimit,
                onBack: { timeSelection = nil },
                onStageForDeletion: { photos in
                    guard stageForDeletion(photos, source: "timeline") else { return }
                    timeSelection = removingStaged(photos, from: timeSelection)
                }
            )
        }

        if showPhotoSearch {
            PhotoSearchView(
                photoLibrary: photoLibrary,
                onDecision: { photo, decision in
                    photoLibrary.recordDecision(for: photo, delete: decision == .delete)
                    inbox.removeAll { $0.id == photo.id }
                    return organizeFreeQuota()
                },
                onUndoDecision: { photo in
                    photoLibrary.undoDecision(for: photo)
                    Task { await photoLibrary.loadNextBatch() }
                },
                onDeleteSession: deleteSessionPhotos,
                onBack: { showPhotoSearch = false },
                showsOrganizer: $isSearchOrganizing,
                showPaywall: $showOrganizePaywall,
                paywallEntryReason: paywallEntryReason,
                quotaPrompt: quotaPrompts,
                freeQuota: organizeFreeQuota(),
                finishOrganizingRequest: finishOrganizingRequest,
                onReachFreeQuota: handleOrganizeQuotaReached
            )
        }
    }

    private var isDailyBlindBoxLinkReady: Bool {
        opensDailyBlindBoxFromWidget && allowsDailyBlindBoxNavigation && scenePhase == .active && photoLibrary.hasLoaded
    }

    private var isPhotoDetailFlowOpen: Bool {
        showPhotoSearch || selectedGroup != nil || albumSelection != nil || timeSelection != nil
    }

    private func openRequestedDailyBlindBox() {
        guard isDailyBlindBoxLinkReady else { return }

        if organizingCollection?.kind.isBlindBox == true,
           let startedAt = organizeSession?.startedAt,
           Calendar.autoupdatingCurrent.isDateInToday(startedAt) {
            opensDailyBlindBoxFromWidget = false
            return
        }

        // 有整理或弹窗正在进行时，等它收起后走这条入口。
        guard !isOrganizePresented, !isPhotoDetailFlowOpen, pendingReviewStart == nil,
              !showSettings, !showPaywall, !showVideoCompression, !showProgressDetail,
              !showImportPicker, !showReviewRewardPrompt, !showQuotaLimitPrompt else { return }

        if PHPhotoLibrary.authorizationStatus(for: .readWrite) != photoLibrary.authorization {
            Task { await photoLibrary.load(scanAfterLoading: false) }
            return
        }
        guard photoLibrary.isAuthorized else {
            selectedSection = .home
            showToast("连接相册后打开盲盒")
            return
        }

        opensDailyBlindBoxFromWidget = false
        photoLibrary.refreshHomeCollections()
        guard let collection = photoLibrary.homeCollections.first(where: { $0.kind.isBlindBox }) else {
            showToast("今天的盲盒开完了，明天再来")
            return
        }
        beginOrganizing(collection: collection, startingAt: collection.cover)
    }

    /// 首页点了预览卡：合集卡只整理这个合集，兜底的队列卡接着整理整个图库。
    /// 两种都从卡片当时的封面那张开始。
    private func beginOrganizing(collection: PhotoCollectionPreview?, startingAt photo: PhotoItem) {
        guard let collection else {
            organizeStartPhoto = photo
            inbox = queue(from: inbox)
            startOrganizeSession(source: "library", collection: "all")
            isOrganizing = true
            return
        }

        // 合集是独立队列，不参与图库续批，所以顺序在这里一次定好
        let photos = photoLibrary.photos(in: collection.kind)
        guard !photos.isEmpty else {
            // 盲盒今天这批整理完了卡片还留着，点了要有个交代
            if collection.kind.isBlindBox {
                showToast("今天的盲盒开完了，明天再来")
            }
            return
        }

        collectionQueue = rotated(photos, toStartAt: photo)
        collectionTotalCount = collectionQueue.count
        startOrganizeSession(source: "collection", collection: collection.id)
        organizingCollection = collection
    }

    /// 进度详情收起后接着打开刚才点的那个月：只整理这个月还没做过决定的，从最新一张开始
    private func openPendingProgressMonth() {
        guard let month = pendingProgressMonth else { return }
        pendingProgressMonth = nil

        let kind = PhotoCollectionKind.month(year: month.year, month: month.month)
        let photos = photoLibrary.photos(in: kind)
        guard let first = photos.first else {
            showToast("这个月已经整理完了")
            return
        }

        collectionQueue = photos
        collectionTotalCount = photos.count
        // 埋点只记来源是进度页，不带具体年月，免得 collection 维度被拆成几百个值
        startOrganizeSession(source: "progress", collection: "month")
        reopensProgressAfterOrganize = true
        organizingCollection = PhotoCollectionPreview(kind: kind, cover: first, count: photos.count)
    }

    private func startOrganizeSession(source: String, collection: String) {
        organizeSession = OrganizeAnalyticsSession(source: source, collection: collection)
        AnalyticsReporter.shared.track(.organizeStart(source: source, collection: collection))
    }

    /// 关闭整理页时上报这一轮的汇总；一张都没滑就退出也报，用来看“打开了却没整理”的比例。
    /// 同时刷新首页合集：盲盒和最近新增卡片上的剩余数量要跟上刚做的决定
    private func finishOrganizeSession() {
        photoLibrary.refreshHomeCollections()
        guard let session = organizeSession else { return }
        organizeSession = nil
        let deleteCount = session.decisions.values.filter { $0 }.count
        AnalyticsReporter.shared.track(.organizeEnd(
            source: session.source,
            collection: session.collection,
            reviewedCount: session.decisions.count,
            deleteCount: deleteCount,
            keepCount: session.decisions.count - deleteCount,
            durationSec: max(Int(Date().timeIntervalSince(session.startedAt)), 0)
        ))
    }

    /// 把指定的起点顶到队首。续批会整批替换队列，所以每次收到新队列都要再顶一次。
    private func queue(from photos: [PhotoItem]) -> [PhotoItem] {
        guard let startPhoto = organizeStartPhoto else { return photos }
        return rotated(photos, toStartAt: startPhoto)
    }

    /// 整体旋转而不是只把那张抽到最前，后面照片的相对顺序保持原样；
    /// 不在这批里（比如合集封面来自更早的时间段）就直接插到队首。
    private func rotated(_ photos: [PhotoItem], toStartAt photo: PhotoItem) -> [PhotoItem] {
        guard let index = photos.firstIndex(where: { $0.id == photo.id }) else {
            var result = photos
            result.insert(photo, at: 0)
            return result
        }
        return Array(photos[index...]) + Array(photos[..<index])
    }

    /// 分类里只有一个方案时没必要多一层，直接进图片列表
    private func openCategory(_ section: GroupSection) {
        if section.groups.count == 1, let group = section.groups.first {
            selectedGroup = group
        } else {
            selectedCategoryID = section.id
        }
    }

    /// 分类是按最新的分组数据现算的，删完照片回到分类页时会自然消失
    private var selectedCategory: GroupSection? {
        guard let selectedCategoryID else { return nil }
        return makeGroupSections(from: photoLibrary.groups).first { $0.id == selectedCategoryID }
    }

    private var timePage: some View {
        TimeGroupsView(
            granularity: $timeGranularity,
            parents: timeParents,
            children: timeChildren,
            selectedParentID: $selectedTimeParentID,
            isLibraryAuthorized: photoLibrary.isAuthorized,
            isLibraryAccessDenied: photoLibrary.isAccessDenied,
            isLibraryLoading: photoLibrary.isLoading,
            loadingBucketID: loadingBucketID,
            onOpenBucket: openTimeBucket,
            onRequestAccess: requestLibraryAccess
        )
    }

    /// 左边一列：按月看月份，按年看年份
    private var timeParents: [TimeBucket] {
        timeGranularity == .month ? photoLibrary.monthlyBuckets : photoLibrary.yearBuckets
    }

    /// 右边一列：左边选中的那个月下面的天，或那一年下面的月
    private var timeChildren: [TimeBucket] {
        guard let selectedTimeParentID else { return [] }
        let source = timeGranularity == .month ? photoLibrary.dailyBuckets : photoLibrary.monthlyBuckets
        return source.filter { $0.parentID == selectedTimeParentID }
    }

    private var pendingPage: some View {
        PendingView(
            pendingPhotos: $pendingPhotos,
            totalPendingCount: photoLibrary.pendingCount,
            onConfirmDelete: deletePendingPhotos,
            onRestore: { restorePendingPhotos([$0]) },
            onOpenPhoto: openPendingReview,
            isDeleting: isDeletingPendingPhotos
        )
    }

    private func openPendingReview(_ photo: PhotoItem) {
        guard let index = pendingPhotos.firstIndex(where: { $0.id == photo.id }) else { return }
        pendingReviewSelectedIDs = Set(pendingPhotos.map(\.id))
        pendingReviewStart = GroupReviewStart(photos: pendingPhotos, index: index)
    }

    private func finishPendingReview(_ start: GroupReviewStart) {
        guard pendingReviewStart?.id == start.id else { return }
        // 离开时才恢复选了保留的项目，整理过程中可以撤回决定。
        let restored = start.photos.filter { !pendingReviewSelectedIDs.contains($0.id) }
        pendingReviewStart = nil
        pendingReviewSelectedIDs.removeAll()
        restorePendingPhotos(restored)
    }

    private func restorePendingPhotos(_ photos: [PhotoItem]) {
        let pendingIDs = Set(pendingPhotos.map(\.id))
        let restored = photos.filter { pendingIDs.contains($0.id) }
        guard !restored.isEmpty else { return }

        let restoredIDs = Set(restored.map(\.id))
        pendingPhotos.removeAll { restoredIDs.contains($0.id) }
        inbox.removeAll { restoredIDs.contains($0.id) }
        inbox.insert(contentsOf: restored, at: 0)
        restored.forEach { photoLibrary.undoDecision(for: $0) }
    }

    @ViewBuilder
    private var toastOverlay: some View {
        if let toastMessage {
            VStack {
                Spacer()
                Text(toastMessage.text)
                    .font(.system(size: 14, weight: .semibold, design: .rounded))
                    .foregroundStyle(Color.tidyInk)
                    .padding(.horizontal, 18)
                    .padding(.vertical, 12)
                    // 深色主题下改成抬起一层的深色胶囊，再补一道描边把它从页面底色里分出来
                    .background(Color.tidyElevated, in: Capsule())
                    .overlay(Capsule().stroke(Color.tidyHairline, lineWidth: 1))
                    .padding(.bottom, 104)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
            .allowsHitTesting(false)
        }
    }

    private func importPhotos(_ items: [PhotosPickerItem]) async {
        var imported: [PhotoItem] = []
        var failedCount = 0

        for item in items {
            if let identifier = item.itemIdentifier,
               let media = photoLibrary.item(forAssetIdentifier: identifier) {
                imported.append(media)
                continue
            }
            if item.supportedContentTypes.contains(where: { $0.conforms(to: .movie) }) {
                do {
                    guard let video = try await item.loadTransferable(type: ImportedVideo.self) else {
                        failedCount += 1
                        continue
                    }
                    imported.append(try await video.makeItem())
                } catch {
                    failedCount += 1
                }
                continue
            }
            guard let data = try? await item.loadTransferable(type: Data.self),
                  let image = UIImage(data: data) else {
                failedCount += 1
                continue
            }
            let isAnimated = AnimatedImageSource.isAnimated(data)

            imported.append(
                PhotoItem(
                    title: "刚刚导入",
                    detail: "来自照片图库",
                    pixelWidth: Int(image.size.width * image.scale),
                    pixelHeight: Int(image.size.height * image.scale),
                    byteSize: Int64(data.count),
                    artwork: .imported,
                    image: image,
                    tag: "新导入",
                    assetIdentifier: item.itemIdentifier,
                    motionKind: isAnimated ? .animatedImage : .none,
                    animatedImageData: isAnimated ? data : nil,
                    importedCaptureMetadata: PhotoCaptureMetadata(data: data)
                )
            )
        }

        pickerItems.removeAll()
        guard !imported.isEmpty else {
            if failedCount > 0 { showToast("所选项目暂时无法读取，请检查网络后重试") }
            return
        }
        let importedIDs = Set(imported.map(\.id))
        inbox.removeAll { importedIDs.contains($0.id) }
        inbox.insert(contentsOf: imported, at: 0)
        await photoLibrary.scanLibraryGroups()
        let successMessage = L10n.format("已导入 %lld 项", imported.count)
        let failureMessage = failedCount > 0 ? L10n.format("，%lld 项读取失败", failedCount) : ""
        showToast(successMessage + failureMessage)
    }

    /// 把一批照片加入待删除，返回是否真的加进去了，调用方据此决定要不要关掉当前列表。
    /// source 只用于埋点：group（智能分类）/ album（相簿）/ timeline（时间分组）
    private func stageForDeletion(_ photos: [PhotoItem], source: String) -> Bool {
        let existingIDs = Set(pendingPhotos.map(\.id))
        let candidates = photos.filter { !existingIDs.contains($0.id) }
        guard !candidates.isEmpty else {
            showToast("选中的照片已经处理过了")
            return false
        }

        pendingPhotos.insert(contentsOf: candidates, at: 0)
        let stagedIDs = Set(candidates.map(\.id))
        inbox.removeAll { stagedIDs.contains($0.id) }
        photoLibrary.stageForDeletion(photos: candidates)
        AnalyticsReporter.shared.track(.photosStaged(source: source, photoCount: candidates.count))
        showToast(L10n.format("已将 %lld 项加入待删除", candidates.count))
        return true
    }

    /// 时间分组里的照片是点开时才加载的，读完再弹列表
    private func openTimeBucket(_ bucket: TimeBucket) {
        guard loadingBucketID == nil else { return }
        loadingBucketID = bucket.id

        Task {
            let photos = await photoLibrary.loadPhotos(forBucket: bucket)
            loadingBucketID = nil

            guard !photos.isEmpty else {
                showToast("这一组照片读不出来")
                return
            }

            // 全量元数据交给列表，先筛选类型再应用显示上限，避免漏掉较早的视频。
            let notice = photos.count < bucket.count
                ? "部分项目已不可用或不在当前照片访问范围内"
                : nil

            timeSelection = PhotoListSelection(
                id: bucket.id,
                label: bucket.label,
                notice: notice,
                photos: photos
            )
        }
    }

    /// 相簿里的照片同样是点开时才加载
    private func openAlbum(_ album: PhotoAlbum) {
        guard loadingAlbumID == nil else { return }
        loadingAlbumID = album.id

        Task {
            let photos = await photoLibrary.loadPhotos(forAlbum: album)
            loadingAlbumID = nil

            guard !photos.isEmpty else {
                showToast("这个相簿里没有可显示的照片")
                return
            }

            let notice = photos.count < album.count
                ? "部分项目已不可用或不在当前照片访问范围内"
                : nil

            albumSelection = PhotoListSelection(
                id: album.id,
                label: album.title,
                notice: notice,
                photos: photos
            )
        }
    }

    private func showDeletedAlbumsToast(_ albums: [PhotoAlbum]) {
        if albums.count == 1, let album = albums.first {
            showToast(L10n.format("已删除「%@」", album.title))
        } else {
            showToast(L10n.format("已删除 %lld 个相簿", albums.count))
        }
    }

    /// 暂存之后把这几张从当前列表里去掉：照片还没真删，重新读会把它们又读回来
    private func removingStaged(
        _ photos: [PhotoItem],
        from selection: PhotoListSelection?
    ) -> PhotoListSelection? {
        guard let selection else { return nil }
        let removedIDs = Set(photos.map(\.id))
        let remaining = selection.photos.filter { !removedIDs.contains($0.id) }
        guard remaining.count != selection.photos.count else { return selection }

        return PhotoListSelection(
            id: selection.id,
            label: selection.label,
            notice: selection.notice,
            photos: remaining
        )
    }

    private func requestLibraryAccess() {
        if photoLibrary.isAccessDenied,
           let settingsURL = URL(string: UIApplication.openSettingsURLString) {
            UIApplication.shared.open(settingsURL)
        } else {
            Task { await photoLibrary.requestAccess() }
        }
    }

    private func showToast(_ message: String) {
        toastMessage = ToastMessage(message)
    }
}

/// 挂在整理页上的额度提示：评分奖励弹窗盖在整理页最上层，付费页从整理页再弹一层全屏
struct OrganizeQuotaPrompts<Prompt: View>: ViewModifier {
    @Binding var showPaywall: Bool
    let paywallEntryReason: String
    let prompt: Prompt

    func body(content: Content) -> some View {
        content
            .overlay { prompt }
            .fullScreenCover(isPresented: $showPaywall) {
                PaywallView(entryReason: paywallEntryReason)
            }
    }
}

private enum OrganizeLimitAction: String {
    case upgrade
    case continueOrganizing = "continue"
    case finishOrganizing = "finish"
}

private struct RewardQuotaLimitPromptView: View {
    let onUpgrade: () -> Void
    let onContinue: () -> Void
    let onFinish: () -> Void

    var body: some View {
        ZStack {
            Color.black.opacity(0.72)
                .ignoresSafeArea()

            VStack(spacing: 16) {
                Image(systemName: "crown.fill")
                    .font(.system(size: 40))
                    .foregroundStyle(Color.tidyAmber)
                    .frame(width: 80, height: 80)
                    .background(Color.tidyAmber.opacity(0.12), in: Circle())

                Text("免费额度已用满")
                    .font(.system(size: 25, weight: .heavy, design: .rounded))
                    .foregroundStyle(Color.tidyInk)

                Text("免费额度和奖励额度都已用满。升级后可不限量删除；继续整理时，超出额度的项目会保留在待删除。")
                    .font(.system(size: 14, weight: .medium, design: .rounded))
                    .foregroundStyle(Color.tidyMuted)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)

                Button(action: onUpgrade) {
                    Label("升级 Minus Pro，无限整理", systemImage: "crown.fill")
                        .font(.system(size: 17, weight: .heavy, design: .rounded))
                        .multilineTextAlignment(.center)
                        .lineLimit(2)
                        .minimumScaleFactor(0.8)
                        .foregroundStyle(Color.tidyOnAccent)
                        .frame(maxWidth: .infinity)
                        .frame(height: 54)
                        .background(
                            LinearGradient(
                                colors: [.tidyAccent, .tidyKeep],
                                startPoint: .leading,
                                endPoint: .trailing
                            ),
                            in: RoundedRectangle(cornerRadius: 16, style: .continuous)
                        )
                }
                .buttonStyle(CardPressStyle())
                .padding(.top, 6)

                HStack(spacing: 32) {
                    Button(action: onContinue) {
                        Text("继续整理")
                            .frame(minHeight: 44)
                            .contentShape(Rectangle())
                    }
                    Button(action: onFinish) {
                        Text("结束整理")
                            .frame(minHeight: 44)
                            .contentShape(Rectangle())
                    }
                }
                .font(.system(size: 13, weight: .medium, design: .rounded))
                .foregroundStyle(Color.tidyMuted)
                .buttonStyle(.plain)
            }
            .padding(24)
            .frame(maxWidth: 390)
            .background(Color.tidySurface, in: RoundedRectangle(cornerRadius: 28, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 28).stroke(Color.tidyHairline, lineWidth: 1))
            .padding(.horizontal, 24)
        }
    }
}

private struct QuotaDeletionRequest {
    let id = UUID()
    let allowedPhotos: [PhotoItem]
    let requestedCount: Int
    let source: String
    let completion: (OrganizeDeletionResult) -> Void
}

private struct PartialDeletionPromptView: View {
    let allowedCount: Int
    let remainingCount: Int
    let onDelete: () -> Void
    let onUpgrade: () -> Void
    let onCancel: () -> Void

    var body: some View {
        ZStack {
            Color.black.opacity(0.72)
                .ignoresSafeArea()
                .onTapGesture(perform: onCancel)

            VStack(spacing: 16) {
                Image(systemName: "exclamationmark.circle.fill")
                    .font(.system(size: 42))
                    .foregroundStyle(Color.tidyAmber)

                Text(L10n.text(allowedCount > 0 ? "只能删除部分项目" : "免费额度已用满"))
                    .font(.system(size: 24, weight: .heavy, design: .rounded))
                    .foregroundStyle(Color.tidyInk)

                Text(L10n.format(
                    "当前免费额度可删除 %lld 项，其余 %lld 项会保留在待删除。",
                    allowedCount,
                    remainingCount
                ))
                .font(.system(size: 15, weight: .medium, design: .rounded))
                .foregroundStyle(Color.tidyMuted)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)

                Button(action: onUpgrade) {
                    Text("升级 Minus Pro，删除全部")
                        .font(.system(size: 17, weight: .bold, design: .rounded))
                        .foregroundStyle(Color.tidyOnAccent)
                        .frame(maxWidth: .infinity)
                        .frame(height: 52)
                        .background(Color.tidyAccent, in: Capsule())
                }
                .buttonStyle(.plain)

                if allowedCount > 0 {
                    Button(action: onDelete) {
                        Text(L10n.format("仅删除 %lld 项", allowedCount))
                            .font(.system(size: 16, weight: .bold, design: .rounded))
                            .foregroundStyle(Color.tidyDanger)
                            .frame(maxWidth: .infinity)
                            .frame(height: 46)
                            .background(Color.tidyDanger.opacity(0.12), in: Capsule())
                    }
                    .buttonStyle(.plain)
                }

                Button("暂不删除", action: onCancel)
                    .font(.system(size: 15, weight: .semibold, design: .rounded))
                    .foregroundStyle(Color.tidyMuted)
                    .frame(minHeight: 44)
            }
            .padding(24)
            .frame(maxWidth: 390)
            .background(Color.tidySurface, in: RoundedRectangle(cornerRadius: 28, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 28).stroke(Color.tidyHairline, lineWidth: 1))
            .padding(.horizontal, 24)
        }
    }
}

/// 一轮整理的埋点汇总。只在内存里记每张照片最后的决定（true 表示删除），撤销就移除，
/// 关闭整理页时一次性上报，不逐张发请求
private struct OrganizeAnalyticsSession {
    let source: String
    let collection: String
    let startedAt = Date()
    var decisions: [String: Bool] = [:]
}

/// 免费额度相关的评分弹窗：评个分领一次额外额度是主选项，升级 Pro 退到第二个按钮。
/// 只在还没领过评分奖励时出现（领过的直接进付费页）。两种场合文案不同：
/// - limitReached：整理时这一轮标记删除的正好用满免费额度，提前告诉用户，不等整理完一大堆再拦
/// - 否则：确认删除时发现超出额度
private struct QuotaExceededPromptView: View {
    /// 评分奖励的额度说明，例如「50 张或 200 MB」
    let rewardText: String
    let isLimitReached: Bool
    let hasRequestedReview: Bool
    let onRate: () -> Void
    let onUpgrade: () -> Void
    let onCancel: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isAnimating = false

    var body: some View {
        ZStack {
            Color.black.opacity(0.72)
                .ignoresSafeArea()
                .onTapGesture(perform: onCancel)

            VStack(spacing: 0) {
                HStack {
                    Text(L10n.text(isLimitReached ? "免费额度已用满" : "免费额度不够了"))
                        .font(.system(size: 12, weight: .bold, design: .rounded))
                        .foregroundStyle(Color.tidyAmber)
                        .padding(.horizontal, 11)
                        .padding(.vertical, 6)
                        .background(Color.tidyAmber.opacity(0.14), in: Capsule())

                    Spacer()

                    Button(action: onCancel) {
                        Image(systemName: "xmark")
                            .font(.system(size: 13, weight: .bold))
                            .foregroundStyle(Color.tidyMuted)
                            .frame(width: 32, height: 32)
                            .background(Color.tidyElevated, in: Circle())
                            .frame(width: 44, height: 44)
                            .contentShape(Circle())
                    }
                    .accessibilityLabel(L10n.text("稍后"))
                }

                starArtwork
                    .padding(.top, 4)

                Text(L10n.format(hasRequestedReview ? "再领 %@ 免费额度" : "评个分，再领 %@ 免费额度", rewardText))
                    .font(.system(size: 24, weight: .heavy, design: .rounded))
                    .foregroundStyle(Color.tidyInk)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 14)

                Text(
                    hasRequestedReview
                        ? L10n.text("无需再次评分，领取后即可增加免费额度。超出新额度的项目仍会保留在待删除。")
                        : L10n.text(isLimitReached
                            ? "评分后可增加免费额度，接着整理不用停。超出新额度的项目会保留在待删除。"
                            : "这次删除超出了免费额度。评分领取额外额度后，请再次确认删除。")
                )
                .font(.system(size: 14, weight: .medium, design: .rounded))
                .foregroundStyle(Color.tidyMuted)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 8)

                // 主按钮：App 内系统评分框，不跳出 App
                Button(action: onRate) {
                    HStack(spacing: 9) {
                        Image(systemName: "star.fill")
                        Text(L10n.text(hasRequestedReview ? "领取额外额度" : "评分领取额度"))
                    }
                    .font(.system(size: 17, weight: .heavy, design: .rounded))
                    .foregroundStyle(Color.tidyOnAccent)
                    .frame(maxWidth: .infinity)
                    .frame(height: 54)
                    .background(
                        LinearGradient(
                            colors: [Color.tidyAccent, Color.tidyKeep],
                            startPoint: .leading,
                            endPoint: .trailing
                        ),
                        in: RoundedRectangle(cornerRadius: 16, style: .continuous)
                    )
                    .shadow(color: Color.tidyAccent.opacity(0.26), radius: 14, y: 7)
                }
                .buttonStyle(CardPressStyle())
                .padding(.top, 22)

                // 次要选项：升级会员，无限整理。描边浅色按钮，明显比主按钮弱一级
                Button(action: onUpgrade) {
                    HStack(spacing: 7) {
                        Image(systemName: "crown.fill")
                            .foregroundStyle(Color.tidyAccent)
                        Text(L10n.text("升级 Minus Pro，无限整理"))
                            .foregroundStyle(Color.tidyInk)
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                    }
                    .font(.system(size: 14, weight: .semibold, design: .rounded))
                    .frame(maxWidth: .infinity)
                    .frame(height: 46)
                    .overlay(
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .stroke(Color.tidyHairline, lineWidth: 1)
                    )
                    .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
                .buttonStyle(CardPressStyle())
                .padding(.top, 10)
            }
            .padding(22)
            .frame(maxWidth: 390)
            .background(
                LinearGradient(
                    colors: [Color.tidyElevated, Color.tidySurface],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                ),
                in: RoundedRectangle(cornerRadius: 28, style: .continuous)
            )
            .overlay {
                RoundedRectangle(cornerRadius: 28, style: .continuous)
                    .stroke(Color.white.opacity(0.08), lineWidth: 1)
            }
            .shadow(color: .black.opacity(0.42), radius: 34, y: 18)
            .padding(.horizontal, 24)
        }
        .onAppear {
            guard !reduceMotion else { return }
            withAnimation(.easeInOut(duration: 1.15).repeatForever(autoreverses: true)) {
                isAnimating = true
            }
        }
    }

    /// 顶部的星星：外圈呼吸、星星轻轻摇摆，两颗小星光闪烁
    private var starArtwork: some View {
        ZStack {
            Circle()
                .fill(Color.tidyAmber.opacity(0.10))
                .frame(width: 96, height: 96)
                .scaleEffect(isAnimating ? 1.08 : 0.94)

            Circle()
                .stroke(Color.tidyAmber.opacity(isAnimating ? 0.08 : 0.32), lineWidth: 2)
                .frame(width: 88, height: 88)
                .scaleEffect(isAnimating ? 1.22 : 0.92)

            Image(systemName: "star.fill")
                .font(.system(size: 30, weight: .bold))
                .foregroundStyle(Color.tidyOnAccent)
                .frame(width: 64, height: 64)
                .background(
                    LinearGradient(
                        colors: [Color.tidyAmber, Color.tidyAccent],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ),
                    in: Circle()
                )
                .rotationEffect(.degrees(isAnimating ? 6 : -6))
                .shadow(color: Color.tidyAmber.opacity(0.32), radius: 14)

            Image(systemName: "sparkle")
                .font(.system(size: 18, weight: .bold))
                .foregroundStyle(Color.tidyAmber)
                .offset(x: isAnimating ? 54 : 48, y: isAnimating ? -36 : -29)
                .opacity(isAnimating ? 1 : 0.45)

            Image(systemName: "sparkle")
                .font(.system(size: 12, weight: .bold))
                .foregroundStyle(Color.tidyAccent)
                .offset(x: isAnimating ? -50 : -43, y: isAnimating ? 33 : 27)
                .opacity(isAnimating ? 0.55 : 1)
        }
        .frame(height: 104)
        .accessibilityHidden(true)
    }
}

/// 通用图片列表要展示的一批照片
private struct PhotoListSelection: Identifiable {
    let id: String
    let label: String
    /// 标题下面的一行说明，没有就不显示
    let notice: String?
    let photos: [PhotoItem]

    /// 张数跟着内容走，处理掉几张标题就跟着变
    var title: String {
        L10n.format("%@ · %@ 项", L10n.text(label), photos.count.formatted())
    }
}

/// 带唯一 id，重复触发同一条文案时也能重置自动消失的计时
struct ToastMessage: Equatable, Identifiable {
    let id = UUID()
    let text: String

    init(_ text: String) {
        self.text = L10n.text(text)
    }
}

/// 智能分组已经并进首页，标签栏是首页、按时间、待删除、统计
private enum AppSection: String, CaseIterable, Identifiable {
    case home
    case timeline
    case pending
    case insights

    var id: String { rawValue }

    var title: String {
        switch self {
        case .home: L10n.text("首页")
        case .timeline: L10n.text("时间")
        case .pending: L10n.text("待删除")
        case .insights: L10n.text("统计")
        }
    }

    var symbol: String {
        switch self {
        case .home: "house.fill"
        case .timeline: "calendar"
        case .pending: "trash.fill"
        case .insights: "chart.bar.fill"
        }
    }
}

private struct BottomBar: View {
    @Binding var selection: AppSection
    let pendingCount: Int

    var body: some View {
        HStack(spacing: 4) {
            ForEach(AppSection.allCases) { section in
                Button {
                    selection = section
                } label: {
                    VStack(spacing: 5) {
                        ZStack(alignment: .topTrailing) {
                            Image(systemName: section.symbol)
                                .font(.system(size: 22, weight: .bold))

                            if section == .pending, pendingCount > 0 {
                                Text(pendingCount > 99 ? "99+" : "\(pendingCount)")
                                    .font(.system(size: 10, weight: .bold, design: .rounded))
                                    .foregroundStyle(.white)
                                    .padding(.horizontal, 5)
                                    .padding(.vertical, 3)
                                    .background(Color.tidyDanger, in: Capsule())
                                    .offset(x: 16, y: -12)
                            }
                        }
                        Text(section.title)
                            .font(.system(size: 12, weight: .semibold, design: .rounded))
                    }
                    .foregroundStyle(selection == section ? Color.tidyAccent : Color.tidyInk)
                    .frame(maxWidth: .infinity)
                    .frame(height: 66)
                    .background(
                        selection == section ? Color.tidyAccent.opacity(0.13) : .clear,
                        in: Capsule()
                    )
                }
                .buttonStyle(.plain)
            }
        }
        .padding(6)
        .background(.ultraThinMaterial, in: Capsule())
        .overlay(Capsule().stroke(Color.white.opacity(0.08), lineWidth: 1))
        .shadow(color: Color.black.opacity(0.10), radius: 18, y: 8)
        .padding(.horizontal, 16)
        .padding(.top, 8)
        .padding(.bottom, 2)
    }
}

struct ContentView_Previews: PreviewProvider {
    static var previews: some View {
        ContentView(opensDailyBlindBoxFromWidget: .constant(false))
            .environmentObject(PurchaseStore())
            .environmentObject(RemoteConfigStore())
    }
}
