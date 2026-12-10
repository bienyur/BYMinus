import Combine
import CryptoKit
import Photos
import SwiftUI
import UIKit
import Vision
import WidgetKit

/// 用户自己建的相簿。系统智能相簿不能增删照片，所以不收进来
struct PhotoAlbum: Identifiable, Equatable {
    let id: String
    let title: String
    let count: Int
    let previewAssetIdentifiers: [String]
    let canDelete: Bool
    let canAddContent: Bool
}

enum AlbumMergeDestination {
    case existing(PhotoAlbum)
    case newAlbum(name: String)
}

struct AlbumMergeResult {
    let targetID: String
    let targetTitle: String
    let sourceAlbumIDs: Set<String>
}

enum AlbumMergeError: Error {
    case fullPhotoAccessRequired
    case mergeFailed
    case sourceDeletionFailed
}

/// 某个自然月（按拍摄时间）的整理进度。总数把这个月已经删掉的也算进去，
/// 否则删得越多分母越小，进度反而看不出变化。
struct MonthProgress: Identifiable, Equatable {
    /// 与 store 里的 monthKey 同一格式，例如 "2026-3"
    let id: String
    let year: Int
    let month: Int
    let totalCount: Int
    let reviewedCount: Int

    var remainingCount: Int { max(totalCount - reviewedCount, 0) }
    var isComplete: Bool { totalCount > 0 && reviewedCount >= totalCount }

    var fraction: Double {
        guard totalCount > 0 else { return 0 }
        return min(max(Double(reviewedCount) / Double(totalCount), 0), 1)
    }
}

/// 一年的整理进度，只收有照片的月份，按 1 月到 12 月排好
struct YearProgress: Identifiable, Equatable {
    let year: Int
    let months: [MonthProgress]

    var id: Int { year }
    var totalCount: Int { months.reduce(0) { $0 + $1.totalCount } }
    var reviewedCount: Int { months.reduce(0) { $0 + $1.reviewedCount } }
    var remainingCount: Int { max(totalCount - reviewedCount, 0) }
    var isComplete: Bool { totalCount > 0 && reviewedCount >= totalCount }

    var fraction: Double {
        guard totalCount > 0 else { return 0 }
        return min(max(Double(reviewedCount) / Double(totalCount), 0), 1)
    }
}

enum ReleasedMediaKind: String, CaseIterable, Identifiable {
    case photo
    case video
    case motion
    case other

    var id: Self { self }
}

/// 某个自然月里通过确认删除释放掉的空间，按媒体类型保留明细。
struct MonthlyRelease: Identifiable, Equatable {
    let id: String
    let label: String
    let deletedCount: Int
    let photoBytes: Int64
    let videoBytes: Int64
    let motionBytes: Int64
    /// 升级前只保存了总数的历史记录，以及以后无法识别的媒体类型。
    let otherBytes: Int64

    var bytes: Int64 { photoBytes + videoBytes + motionBytes + otherBytes }

    func bytes(for kind: ReleasedMediaKind) -> Int64 {
        switch kind {
        case .photo: photoBytes
        case .video: videoBytes
        case .motion: motionBytes
        case .other: otherBytes
        }
    }
}

/// 统计页「整理习惯」的数据：按天的整理张数、连续天数和几个汇总数
struct OrganizeActivity: Equatable {
    struct Day: Identifiable, Equatable {
        /// yyyy-MM-dd
        let id: String
        let date: Date
        let count: Int
        /// 本周里今天之后的日子，热力图上画成空位
        let isFuture: Bool
    }

    /// 热力图画多少周，最后一列是本周
    static let weekCount = 17

    /// 按周排好，长度固定 weekCount * 7，每 7 个是一列（一周），周起始跟随系统设置
    let days: [Day]
    /// 截止今天的连续整理天数；今天还没整理时从昨天往前数，连续纪录不会在早上就断掉
    let streak: Int
    let todayCount: Int
    /// 最近 7 天（含今天）
    let lastSevenDaysCount: Int
    let bestDayCount: Int
    let activeDayCount: Int

    static let empty = OrganizeActivity(
        days: [], streak: 0, todayCount: 0, lastSevenDaysCount: 0, bestDayCount: 0, activeDayCount: 0
    )
}

struct PhotoSearchProgress: Equatable {
    let completed: Int
    let total: Int

    var fraction: Double {
        guard total > 0 else { return 0 }
        return min(max(Double(completed) / Double(total), 0), 1)
    }
}

enum PhotoSearchScopeMode: String, CaseIterable, Identifiable, Sendable {
    case recent
    case years

    var id: Self { self }
}

struct PhotoSearchScope: Equatable, Sendable {
    var mode: PhotoSearchScopeMode = .recent
    var recentLimit = 1_000
    var startYear = Calendar.current.component(.year, from: Date())
    var endYear = Calendar.current.component(.year, from: Date())
}

private struct PhotoSearchIndexEntry: Codable, Sendable {
    var modificationTime: TimeInterval? = nil
    var labels: Set<String> = []
    var didClassify = false
    var didInspectDocument = false
}

private struct PhotoSearchImageInput: @unchecked Sendable {
    let cgImage: CGImage
}

private struct PhotoSearchJob: Sendable {
    let order: Int
    let identifier: String
    let modificationTime: TimeInterval?
    let shouldClassify: Bool
    let shouldInspectDocument: Bool
}

private struct PhotoSearchAnalysisOutcome: Sendable {
    let job: PhotoSearchJob
    let analysis: PhotoSemanticSearchAnalyzer.Result?
}

private struct InitialLibrarySnapshot: @unchecked Sendable {
    let assets: PHFetchResult<PHAsset>
    let visibleIdentifiers: Set<String>
    let missingDecisionIdentifiers: Set<String>
    let searchablePhotoCount: Int
    let currentMonthAddedCount: Int
    let photos: [PhotoItem]
    let pendingPhotos: [PhotoItem]
    let homeCollections: [PhotoCollectionPreview]
    let blindBoxIdentifiers: [String]
}

private struct ReleaseBreakdown {
    var photo = 0
    var video = 0
    var motion = 0
    var other = 0

    var total: Int { photo + video + motion + other }
}

enum ByteSizeText {
    /// 柱状图标签用，每根柱子横向只有 40pt 左右，必须尽量短
    static func compact(_ bytes: Int64) -> String {
        guard bytes > 0 else { return "0" }

        let kilobytes = Double(bytes) / 1_024
        if kilobytes < 1_024 {
            return String(format: "%.0fK", max(kilobytes, 1))
        }

        let megabytes = kilobytes / 1_024
        if megabytes < 1_024 {
            return String(format: megabytes < 10 ? "%.1fM" : "%.0fM", megabytes)
        }

        return String(format: "%.1fG", megabytes / 1_024)
    }

    /// 卡片正文用的完整体积文案
    static func full(_ bytes: Int64) -> String {
        let kilobytes = Double(bytes) / 1_024
        if kilobytes < 1_024 {
            return String(format: "%.0f KB", kilobytes.rounded())
        }

        let megabytes = kilobytes / 1_024
        if megabytes < 1_024 {
            return String(format: "%.1f MB", megabytes)
        }

        return String(format: "%.2f GB", megabytes / 1_024)
    }
}

@MainActor
final class PhotoLibraryStore: ObservableObject {
    enum DeletionResult {
        case success(deletedAssetIdentifiers: Set<String>)
        case failed
    }

    @Published private(set) var authorization: PHAuthorizationStatus = .notDetermined
    @Published private(set) var photos: [PhotoItem] = []
    @Published private(set) var homeCollections: [PhotoCollectionPreview] = []
    @Published private(set) var pendingPhotos: [PhotoItem] = []
    @Published private(set) var groups: [PhotoGroup] = []
    @Published private(set) var dailyBuckets: [TimeBucket] = []
    @Published private(set) var monthlyBuckets: [TimeBucket] = []
    @Published private(set) var yearBuckets: [TimeBucket] = []
    /// 每年每月的整理进度，年份从新到旧。首页进度卡和进度详情页共用
    @Published private(set) var yearProgress: [YearProgress] = []
    @Published private(set) var albums: [PhotoAlbum] = []
    @Published private(set) var monthlyReleases: [MonthlyRelease] = []
    @Published private(set) var totalReleasedBytes: Int64 = 0
    /// 全部历史按媒体类型累计的释放量，统计页的空间构成条用；和 totalReleasedBytes 总数一致
    @Published private(set) var releasedBytesByKind: [ReleasedMediaKind: Int64] = [:]
    @Published private(set) var activity: OrganizeActivity = .empty
    @Published private(set) var currentMonthAddedCount = 0
    @Published private(set) var libraryCount = 0
    @Published private(set) var searchablePhotoCount = 0
    @Published private(set) var reviewedCount = 0
    @Published private(set) var resumeReviewedCount = 0
    @Published private(set) var resumeRemainingCount = 0
    @Published private(set) var keptCount = 0
    @Published private(set) var pendingCount = 0
    @Published private(set) var deletedCount = 0
    /// 免费额度账本：与展示用的 deletedCount / totalReleasedBytes 分开维护。
    /// 刻意只存在本地 UserDefaults，卸载重装即归零，额度随之恢复。
    @Published private(set) var quotaDeletedCount = 0
    @Published private(set) var quotaReleasedBytes: Int64 = 0
    @Published private var freeQuotaLimits = FreeQuotaLimits.standard
    @Published private(set) var hasRequestedReview = false
    @Published private(set) var isLoading = false
    @Published private(set) var isScanning = false
    @Published private(set) var hasLoaded = false
    @Published private(set) var isSearchingPhotos = false
    @Published private(set) var photoSearchProgress: PhotoSearchProgress?
    @Published private(set) var photoSearchLiveResults: [PhotoItem] = []
    @Published private(set) var cacheSizeBytes: Int64 = 0
    @Published private(set) var isClearingCache = false

    private lazy var imageManager = PHCachingImageManager()
    private let defaults = UserDefaults.standard
    private let reviewRequestGate = ReviewRequestGate()
    private let batchSize = 120
    /// 封面从合集最前面这么多张里随机挑，免得每次打开都是同一张
    private let coverCandidateLimit = 8
    /// 最近一周少于这个数就把范围放宽到一个月，卡片上不至于只有两三张
    private let recentWideningThreshold = 6
    /// 照片盲盒每天抽多少张。免费和会员一样，这一批的删除不占免费额度
    nonisolated static let blindBoxSize = 20
    /// 当天的盲盒：抽签那天的日期 key 和抽中的标识，换天就重抽
    private let blindBoxDayKey = "tidyAlbum.blindBox.day"
    private let blindBoxIdentifiersKey = "tidyAlbum.blindBox.identifiers"
    /// 点合集进整理页时最多建多少条队列，几千条元数据一次性建出来没必要
    private let collectionQueueLimit = 300
    /// 进度页点某个月进整理页时的队列上限，只建元数据，一千条也很快
    private let monthQueueLimit = 1_000
    private let scanSampleSize = 600
    private let keptKey = "tidyAlbum.keptAssetIdentifiers"
    private let pendingKey = "tidyAlbum.pendingAssetIdentifiers"
    private let deletedCountKey = "tidyAlbum.deletedAssetCount"
    private let releasedBytesKey = "tidyAlbum.releasedBytesByMonth"
    private let releasedBreakdownKey = "tidyAlbum.releasedBytesByMonthAndType"
    private let releasedCountKey = "tidyAlbum.deletedCountByMonth"
    /// 按拍摄月份记的删除数。releasedCountKey 是按删除发生的月份记的，算不了某个月的整理进度
    private let deletedByCreationMonthKey = "tidyAlbum.deletedCountByCreationMonth"
    /// 每天新整理的张数（保留或加入待删除，同一张改判不重复算），只存最近一年多
    private let decisionCountByDayKey = "tidyAlbum.decisionCountByDay"
    private let quotaDeletedCountKey = "tidyAlbum.quota.deletedCount"
    private let quotaReleasedBytesKey = "tidyAlbum.quota.releasedBytes"

    private var keptIdentifiers: Set<String> = []
    private var pendingIdentifiers: Set<String> = []
    private var visibleAssetIdentifiers: Set<String> = []
    private var systemGroups: [PhotoGroup] = []
    private var photoSearchIndex: [String: PhotoSearchIndexEntry] = [:]
    private var hasLoadedPhotoSearchIndex = false
    /// 部分照片权限的选择结果可能晚于首次 fetch 到达，需要保留结果并监听可见范围变化。
    private var observedLibraryAssets: PHFetchResult<PHAsset>?
    private var libraryChangeObserver: PhotoLibraryChangeObserver?
    private var libraryRefreshTask: Task<Void, Never>?
    private var needsLibraryRefresh = false
    private var libraryGeneration = 0
    /// 月份 key -> 该月累计释放的字节数
    private var releasedBytesByMonth: [String: Int] = [:]
    private var releasedBreakdownByMonth: [String: [String: Int]] = [:]
    private var releasedCountByMonth: [String: Int] = [:]
    /// 拍摄月份 key -> 这个月已经真正删掉的张数
    private var deletedCountByCreationMonth: [String: Int] = [:]
    /// yyyy-MM-dd -> 这一天新整理的张数
    private var decisionCountByDay: [String: Int] = [:]
    /// 资产标识 -> 拍摄月份 key，归档时顺手建好，算每月进度时不用再去查 PHAsset
    private var monthKeyByIdentifier: [String: String] = [:]

    var isAuthorized: Bool {
        authorization == .authorized || authorization == .limited
    }

    var isAccessDenied: Bool {
        authorization == .denied || authorization == .restricted
    }

    var progressTotalCount: Int {
        libraryCount + deletedCount
    }

    var quotaDeletionLimit: Int {
        freeQuotaLimits.count
    }

    var quotaReleasedBytesLimit: Int64 {
        freeQuotaLimits.bytes
    }

    var remainingOrganizeQuota: OrganizeFreeQuota {
        OrganizeFreeQuota.remaining(
            countLimit: quotaDeletionLimit,
            bytesLimit: quotaReleasedBytesLimit,
            deletedCount: quotaDeletedCount,
            deletedBytes: quotaReleasedBytes
        )
    }

    func load(scanAfterLoading: Bool = true, updatesWidget: Bool = true) async {
        guard !isLoading else { return }
        isLoading = true
        hasLoaded = false
        libraryGeneration += 1
        let generation = libraryGeneration

        // 首次权限由前置过渡页主动发起，这里只读取授权状态。
        authorization = PHPhotoLibrary.authorizationStatus(for: .readWrite)

        // 清理记录只依赖本地存档，未授权时也要能显示历史战绩
        restoreDecisionState()
        updateReleaseStats()

        guard isAuthorized else {
            photos = []
            homeCollections = []
            if updatesWidget { publishBlindBoxWidget(remainingCount: nil) }
            pendingPhotos = []
            groups = []
            dailyBuckets = []
            monthlyBuckets = []
            yearBuckets = []
            monthKeyByIdentifier = [:]
            albums = []
            currentMonthAddedCount = 0
            libraryCount = 0
            searchablePhotoCount = 0
            visibleAssetIdentifiers = []
            updateProgressCounts()
            resumeRemainingCount = 0
            resumeReviewedCount = 0
            isLoading = false
            hasLoaded = true
            scheduleLibraryRefreshIfNeeded()
            return
        }

        observeLibraryChangesIfNeeded()
        let recorded = PhotoDecisionState(kept: keptIdentifiers, pending: pendingIdentifiers)
        let authorizationAtStart = authorization
        let today = Self.dayKeyFormatter.string(from: Date())
        let cachedBlindBox = defaults.string(forKey: blindBoxDayKey) == today
            ? defaults.stringArray(forKey: blindBoxIdentifiersKey) : nil
        let limit = batchSize
        let work = Task.detached(priority: .userInitiated) {
            self.makeInitialSnapshot(recorded: recorded, authorization: authorizationAtStart,
                                     batchLimit: limit, cachedBlindBox: cachedBlindBox)
        }
        let snapshot = await withTaskCancellationHandler { await work.value } onCancel: { work.cancel() }
        guard !Task.isCancelled, generation == libraryGeneration else {
            isLoading = false
            scheduleLibraryRefreshIfNeeded()
            return
        }
        guard PHPhotoLibrary.authorizationStatus(for: .readWrite) == authorizationAtStart else {
            isLoading = false
            needsLibraryRefresh = true
            scheduleLibraryRefreshIfNeeded()
            return
        }

        observedLibraryAssets = snapshot.assets
        libraryCount = snapshot.assets.count
        searchablePhotoCount = snapshot.searchablePhotoCount
        visibleAssetIdentifiers = snapshot.visibleIdentifiers
        // 只清理完整授权时确认已不存在的旧记录；不覆盖等待期间新做的决定。
        keptIdentifiers.subtract(snapshot.missingDecisionIdentifiers)
        pendingIdentifiers.subtract(snapshot.missingDecisionIdentifiers)
        persistDecisionState()
        updateProgressCounts()
        resumeRemainingCount = max(progressTotalCount - reviewedCount, 0)
        resumeReviewedCount = reviewedCount

        let decided = keptIdentifiers.union(pendingIdentifiers)
        photos = snapshot.photos.filter { !decided.contains($0.id) }
        let newPending = pendingPhotos.filter {
            pendingIdentifiers.contains($0.id) && !recorded.pending.contains($0.id)
                && visibleAssetIdentifiers.contains($0.id)
        }
        pendingPhotos = Array((newPending + snapshot.pendingPhotos.filter { pendingIdentifiers.contains($0.id) }).prefix(300))
        homeCollections = snapshot.homeCollections
        defaults.set(today, forKey: blindBoxDayKey)
        defaults.set(snapshot.blindBoxIdentifiers, forKey: blindBoxIdentifiersKey)
        currentMonthAddedCount = snapshot.currentMonthAddedCount

        await rebuildTimeBuckets(from: snapshot.assets)
        guard !Task.isCancelled else { isLoading = false; return }
        let system = await Task.detached(priority: .utility) {
            self.makeSystemGroups(from: snapshot.assets)
        }.value
        guard !Task.isCancelled, generation == libraryGeneration else {
            isLoading = false
            return
        }
        systemGroups = system
        groups = system
        await loadAlbums()

        isLoading = false
        hasLoaded = true
        scheduleLibraryRefreshIfNeeded()
        if updatesWidget { refreshBlindBoxWidget() }

        // Vision 扫描较慢，放在最后，让界面先可用
        if scanAfterLoading { await scanLibraryGroups() }
    }

    private nonisolated func makeInitialSnapshot(
        recorded: PhotoDecisionState, authorization: PHAuthorizationStatus,
        batchLimit: Int, cachedBlindBox: [String]?
    ) -> InitialLibrarySnapshot {
        let assets = PHAsset.fetchAssets(with: mediaFetchOptions())
        let decided = recorded.kept.union(recorded.pending)
        let month = Calendar.current.dateInterval(of: .month, for: Date())
        var visible: Set<String> = []
        visible.reserveCapacity(assets.count)
        var queue: [PhotoItem] = []
        var pending: [PhotoItem] = []
        var currentMonthCount = 0
        assets.enumerateObjects { asset, _, stop in
            guard !Task.isCancelled else { stop.pointee = true; return }
            let identifier = asset.localIdentifier
            visible.insert(identifier)
            if queue.count < batchLimit, !decided.contains(identifier) {
                queue.append(self.makePhotoItem(asset: asset, image: nil))
            }
            if pending.count < 300, recorded.pending.contains(identifier) {
                pending.append(self.makePhotoItem(asset: asset, image: nil))
            }
            if let date = asset.creationDate, let month, month.contains(date), date < month.end {
                currentMonthCount += 1
            }
        }

        var missing: Set<String> = []
        if authorization == .authorized, !decided.isEmpty, !Task.isCancelled {
            let options = PHFetchOptions()
            options.includeHiddenAssets = true
            options.includeAllBurstAssets = true
            let recordedAssets = PHAsset.fetchAssets(withLocalIdentifiers: Array(decided), options: options)
            let existing = self.identifiers(in: recordedAssets)
            if PHPhotoLibrary.authorizationStatus(for: .readWrite) == .authorized {
                let retained = recorded.reconciled(existingIdentifiers: existing)
                missing = decided.subtracting(retained.kept.union(retained.pending))
            }
        }

        var blindIDs = cachedBlindBox ?? []
        if cachedBlindBox == nil, !Task.isCancelled {
            var tried: Set<Int> = []
            while blindIDs.count < Self.blindBoxSize, tried.count < min(assets.count, Self.blindBoxSize * 10) {
                let index = Int.random(in: 0..<assets.count)
                guard tried.insert(index).inserted else { continue }
                let identifier = assets.object(at: index).localIdentifier
                if !decided.contains(identifier) { blindIDs.append(identifier) }
            }
            if blindIDs.count < Self.blindBoxSize {
                let selected = Set(blindIDs)
                var remaining: [String] = []
                assets.enumerateObjects { asset, _, stop in
                    guard !Task.isCancelled else { stop.pointee = true; return }
                    let identifier = asset.localIdentifier
                    if !decided.contains(identifier), !selected.contains(identifier) { remaining.append(identifier) }
                }
                blindIDs += remaining.shuffled().prefix(Self.blindBoxSize - blindIDs.count)
            }
        }

        func preview(_ kind: PhotoCollectionKind, keepEmpty: Bool = false) -> PhotoCollectionPreview? {
            guard !Task.isCancelled, let result = kind.fetchAssets(), result.count > 0 else { return nil }
            var count = 0
            var covers: [PHAsset] = []
            result.enumerateObjects { asset, _, stop in
                guard !Task.isCancelled else { stop.pointee = true; return }
                guard !decided.contains(asset.localIdentifier) else { return }
                count += 1
                if covers.count < 8 { covers.append(asset) }
            }
            guard let cover = covers.randomElement() ?? (keepEmpty ? result.firstObject : nil) else { return nil }
            return PhotoCollectionPreview(kind: kind, cover: makePhotoItem(asset: cover, image: nil), count: count)
        }
        let blind = preview(.blindBox(identifiers: blindIDs), keepEmpty: true)
        let week = preview(.recentlyAdded(days: 7))
        let recent = (week?.count ?? 0) >= 6 ? week : preview(.recentlyAdded(days: 30))
        return InitialLibrarySnapshot(
            assets: assets, visibleIdentifiers: visible, missingDecisionIdentifiers: missing,
            searchablePhotoCount: PHAsset.fetchAssets(with: .image, options: nil).count,
            currentMonthAddedCount: currentMonthCount, photos: queue, pendingPhotos: pending,
            homeCollections: [blind, recent].compactMap { $0 }, blindBoxIdentifiers: blindIDs
        )
    }

    /// 从系统设置返回时，权限级别不变也可能换了一批所选照片。
    func refreshLibraryAccessIfNeeded() {
        let status = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        if status != authorization {
            needsLibraryRefresh = true
        } else if status == .limited, let previousAssets = observedLibraryAssets {
            let currentAssets = PHAsset.fetchAssets(with: mediaFetchOptions())
            if identifiers(in: currentAssets) != identifiers(in: previousAssets) {
                needsLibraryRefresh = true
            }
        }
        scheduleLibraryRefreshIfNeeded()
    }

    private func observeLibraryChangesIfNeeded() {
        guard libraryChangeObserver == nil else { return }
        libraryChangeObserver = PhotoLibraryChangeObserver { [weak self] change in
            Task { @MainActor [weak self] in
                guard let self,
                      self.authorization == .limited,
                      let assets = self.observedLibraryAssets,
                      let details = change.changeDetails(for: assets) else { return }
                self.observedLibraryAssets = details.fetchResultAfterChanges
                guard !details.hasIncrementalChanges
                        || !details.insertedObjects.isEmpty
                        || !details.removedObjects.isEmpty else { return }
                self.needsLibraryRefresh = true
                self.scheduleLibraryRefreshIfNeeded()
            }
        }
    }

    private func scheduleLibraryRefreshIfNeeded() {
        guard needsLibraryRefresh, !isLoading else { return }
        libraryRefreshTask?.cancel()
        libraryRefreshTask = Task { @MainActor [weak self] in
            // 合并系统选择器连续发来的变化；正在加载时保留标记，加载完成后再补一次。
            try? await Task.sleep(for: .milliseconds(150))
            guard !Task.isCancelled, let self else { return }
            self.libraryRefreshTask = nil
            guard !self.isLoading else { return }
            self.needsLibraryRefresh = false
            await self.load(scanAfterLoading: false)
        }
    }

    /// 语言切换时只重建轻量的日期和月度文案，不重新读取缩略图或执行 Vision 扫描。
    func refreshLocalizedContent() {
        guard isAuthorized else {
            publishBlindBoxWidget(remainingCount: nil)
            return
        }
        let allAssets = PHAsset.fetchAssets(with: mediaFetchOptions())
        homeCollections = makeHomeCollections()
        Task { await rebuildTimeBuckets(from: allAssets) }
        updateReleaseStats()
    }

    /// 用户点击连接相册后再请求权限，授权完成立即加载真实图库。
    func requestAccess() async {
        let currentStatus = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        authorization = currentStatus == .notDetermined
            ? await PHPhotoLibrary.requestAuthorization(for: .readWrite)
            : currentStatus
        await load()
    }

    /// 滑动整理用的队列只先装元数据，大图由当前卡片自己按需读取。
    /// 返回这次可用的照片数，整理页用它判断整个图库是否已处理完。
    @discardableResult
    func loadNextBatch() async -> Int {
        guard isAuthorized else { return 0 }
        let managesLoadingState = !isLoading
        if managesLoadingState { isLoading = true }

        let allAssets = PHAsset.fetchAssets(with: mediaFetchOptions())
        let count = publishNextBatch(from: allAssets)
        if managesLoadingState { isLoading = false }
        scheduleLibraryRefreshIfNeeded()
        return count
    }

    @discardableResult
    private func publishNextBatch(from allAssets: PHFetchResult<PHAsset>) -> Int {
        var assetsToLoad: [PHAsset] = []
        assetsToLoad.reserveCapacity(batchSize)

        allAssets.enumerateObjects { asset, _, stop in
            let identifier = asset.localIdentifier
            guard !self.keptIdentifiers.contains(identifier),
                  !self.pendingIdentifiers.contains(identifier) else { return }
            assetsToLoad.append(asset)
            if assetsToLoad.count == self.batchSize {
                stop.pointee = true
            }
        }

        // 不在这里串行下载 120 张缩略图；ArtworkView / FullScreenArtwork
        // 会对屏幕上真正可见的照片按需加载，因此续批可以瞬时完成。
        let decidedIdentifiers = keptIdentifiers.union(pendingIdentifiers)
        photos = assetsToLoad
            .filter { !decidedIdentifiers.contains($0.localIdentifier) }
            .map { makePhotoItem(asset: $0, image: nil) }
        return photos.count
    }

    /// 只读元数据把整个图库按天、按月、按年归档：这一步不取图，所以几千张也能秒出
    private func rebuildTimeBuckets(from assets: PHFetchResult<PHAsset>) async {
        let generation = libraryGeneration
        let locale = L10n.locale
        let work = Task.detached(priority: .utility) {
            PhotoLibraryTimeIndex.build(from: assets, locale: locale)
        }
        let snapshot = await withTaskCancellationHandler { await work.value } onCancel: { work.cancel() }
        guard !Task.isCancelled, generation == libraryGeneration,
              locale.identifier == L10n.locale.identifier else { return }
        dailyBuckets = snapshot.days
        monthlyBuckets = snapshot.months
        yearBuckets = snapshot.years
        monthKeyByIdentifier = snapshot.monthKeys
        rebuildYearProgress()
    }

    /// 每月进度 = 这个月已做过决定的（保留 + 待删除）+ 已经删掉的，分母再加上删掉的那部分。
    /// 每次做决定都会重算一遍，只遍历已决定的标识，几万张的图库也只要几毫秒。
    private func rebuildYearProgress() {
        guard isAuthorized else {
            yearProgress = []
            return
        }

        var reviewedByMonth: [String: Int] = [:]
        for identifier in keptIdentifiers.union(pendingIdentifiers) {
            guard let key = monthKeyByIdentifier[identifier] else { continue }
            reviewedByMonth[key, default: 0] += 1
        }

        var inLibraryByMonth: [String: Int] = [:]
        for bucket in monthlyBuckets {
            inLibraryByMonth[bucket.id, default: 0] += bucket.count
        }

        // 整月都删光的月份在 monthlyBuckets 里已经没了，但它是实打实整理完的，要照样列出来
        let monthKeys = Set(inLibraryByMonth.keys).union(deletedCountByCreationMonth.keys)
        let months: [MonthProgress] = monthKeys.compactMap { key in
            let parts = key.split(separator: "-").compactMap { Int($0) }
            guard parts.count == 2, parts[0] > 0 else { return nil }
            let deleted = deletedCountByCreationMonth[key] ?? 0
            let total = (inLibraryByMonth[key] ?? 0) + deleted
            guard total > 0 else { return nil }
            return MonthProgress(
                id: key,
                year: parts[0],
                month: parts[1],
                totalCount: total,
                reviewedCount: min((reviewedByMonth[key] ?? 0) + deleted, total)
            )
        }

        yearProgress = Dictionary(grouping: months, by: \.year)
            .map { year, months in
                YearProgress(year: year, months: months.sorted { $0.month < $1.month })
            }
            .sorted { $0.year > $1.year }
    }

    /// 列表持有全量轻量元数据，缩略图由可见单元按需读取，显示上限在类型筛选之后应用。
    func loadPhotos(forBucket bucket: TimeBucket) async -> [PhotoItem] {
        guard isAuthorized else { return [] }

        let assets = PHAsset.fetchAssets(withLocalIdentifiers: bucket.assetIdentifiers, options: mediaFetchOptions())
        return (0..<assets.count).map { makePhotoItem(asset: assets.object(at: $0), image: nil) }
    }

    /// 相簿列表。只取用户自己建的：系统智能相簿（最近项目、个人收藏等）不允许增删照片
    func loadAlbums() async {
        guard isAuthorized else { albums = []; return }
        let generation = libraryGeneration
        let result = await Task.detached(priority: .utility) { self.fetchAlbums() }.value
        guard !Task.isCancelled, generation == libraryGeneration, isAuthorized else { return }
        albums = result
    }

    private nonisolated func fetchAlbums() -> [PhotoAlbum] {
        let collections = PHAssetCollection.fetchAssetCollections(
            with: .album,
            subtype: .albumRegular,
            options: nil
        )

        var result: [PhotoAlbum] = []
        let options = mediaFetchOptions()
        collections.enumerateObjects { collection, _, _ in
            let assets = PHAsset.fetchAssets(in: collection, options: options)
            let count = assets.count
            let previewAssetIdentifiers = (0..<min(3, count)).map {
                assets.object(at: $0).localIdentifier
            }
            result.append(
                PhotoAlbum(
                    id: collection.localIdentifier,
                    title: collection.localizedTitle ?? L10n.text("未命名相簿"),
                    count: count,
                    previewAssetIdentifiers: previewAssetIdentifiers,
                    canDelete: collection.canPerform(.delete),
                    canAddContent: collection.canPerform(.addContent)
                )
            )
        }
        return result.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
    }

    /// 与时间分组一致，先读取元数据，图片按可见区域加载。
    func loadPhotos(forAlbum album: PhotoAlbum) async -> [PhotoItem] {
        guard isAuthorized,
              let collection = fetchCollection(with: album.id) else { return [] }

        let assets = PHAsset.fetchAssets(in: collection, options: mediaFetchOptions())
        return (0..<assets.count).map { makePhotoItem(asset: assets.object(at: $0), image: nil) }
    }

    /// 把照片加进相簿。相簿里已经有这张时直接算成功，不重复添加
    func addPhoto(_ photo: PhotoItem, to album: PhotoAlbum) async -> Bool {
        guard let identifier = photo.assetIdentifier,
              let collection = fetchCollection(with: album.id),
              let asset = PHAsset.fetchAssets(withLocalIdentifiers: [identifier], options: nil).firstObject
        else { return false }

        let options = PHFetchOptions()
        options.predicate = NSPredicate(format: "localIdentifier = %@", identifier)
        if PHAsset.fetchAssets(in: collection, options: options).count > 0 {
            return true
        }

        let success = await performLibraryChanges {
            PHAssetCollectionChangeRequest(for: collection)?.addAssets([asset] as NSArray)
        }
        if success { await loadAlbums() }
        return success
    }

    /// 新建相簿，可以顺手把一张照片放进去
    func createAlbum(named name: String, initialPhoto: PhotoItem? = nil) async -> Bool {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard isAuthorized, !trimmed.isEmpty else { return false }

        var asset: PHAsset?
        if let identifier = initialPhoto?.assetIdentifier {
            asset = PHAsset.fetchAssets(withLocalIdentifiers: [identifier], options: nil).firstObject
        }

        let success = await performLibraryChanges {
            let request = PHAssetCollectionChangeRequest.creationRequestForAssetCollection(withTitle: trimmed)
            if let asset {
                request.addAssets([asset] as NSArray)
            }
        }
        if success { await loadAlbums() }
        return success
    }

    /// 把来源相簿的图库项目加入同一相簿，保留来源相簿供用户选择。
    func mergeAlbums(_ albums: [PhotoAlbum], into destination: AlbumMergeDestination) async throws -> AlbumMergeResult {
        guard PHPhotoLibrary.authorizationStatus(for: .readWrite) == .authorized else {
            throw AlbumMergeError.fullPhotoAccessRequired
        }
        let selectedIDs = Set(albums.map(\.id))
        guard selectedIDs.count >= 2 else { throw AlbumMergeError.mergeFailed }

        let existingAlbum: PhotoAlbum?
        let title: String
        switch destination {
        case .existing(let album):
            existingAlbum = album
            title = album.title
        case .newAlbum(let name):
            existingAlbum = nil
            title = name.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !title.isEmpty else { throw AlbumMergeError.mergeFailed }
        }

        var sourceIDs = selectedIDs
        if let existingAlbum { sourceIDs.remove(existingAlbum.id) }
        let sourceAlbumIDs = sourceIDs
        var merge: AlbumMergeResult?
        var alreadyMerged = false

        let success = await performLibraryChanges {
            guard PHPhotoLibrary.authorizationStatus(for: .readWrite) == .authorized else { return }
            let sources = Self.fetchAlbumCollections(with: sourceAlbumIDs)
            guard sources.count == sourceAlbumIDs.count else { return }

            let target = existingAlbum.flatMap { Self.fetchAlbumCollections(with: [$0.id]).first }
            if existingAlbum != nil, target?.canPerform(.addContent) != true { return }

            let options = Self.albumMembershipFetchOptions()
            let targetAssets = target.map { PHAsset.fetchAssets(in: $0, options: options) }
            let additions = Self.assetsToAdd(from: sources, excluding: targetAssets, options: options)
            guard additions.allSatisfy({ $0.sourceType.isDisjoint(with: [.typeCloudShared, .typeiTunesSynced]) }) else {
                return
            }

            let targetID: String
            if let target, let targetAssets {
                if additions.isEmpty {
                    alreadyMerged = true
                } else {
                    guard let request = PHAssetCollectionChangeRequest(for: target, assets: targetAssets) else { return }
                    request.addAssets(additions as NSArray)
                }
                targetID = target.localIdentifier
            } else {
                let request = PHAssetCollectionChangeRequest.creationRequestForAssetCollection(withTitle: title)
                if !additions.isEmpty { request.addAssets(additions as NSArray) }
                targetID = request.placeholderForCreatedAssetCollection.localIdentifier
            }
            merge = AlbumMergeResult(
                targetID: targetID,
                targetTitle: target?.localizedTitle ?? title,
                sourceAlbumIDs: sourceAlbumIDs
            )
        }
        await loadAlbums()
        guard success || alreadyMerged, let merge else {
            throw AlbumMergeError.mergeFailed
        }
        return merge
    }

    /// 删除前重新检查完整成员关系，来源有新项目或目标缺失时保留原相簿。
    func deleteMergedSourceAlbums(_ merge: AlbumMergeResult) async -> Bool {
        guard PHPhotoLibrary.authorizationStatus(for: .readWrite) == .authorized,
              !merge.sourceAlbumIDs.isEmpty,
              !merge.sourceAlbumIDs.contains(merge.targetID) else { return false }

        var submitted = false
        let success = await performLibraryChanges {
            guard PHPhotoLibrary.authorizationStatus(for: .readWrite) == .authorized,
                  let target = Self.fetchAlbumCollections(with: [merge.targetID]).first else { return }

            let sources = Self.fetchAlbumCollections(with: merge.sourceAlbumIDs)
            guard sources.count == merge.sourceAlbumIDs.count,
                  sources.allSatisfy({ $0.canPerform(.delete) }) else { return }

            let options = Self.albumMembershipFetchOptions()
            let targetAssets = PHAsset.fetchAssets(in: target, options: options)
            guard Self.assetsToAdd(from: sources, excluding: targetAssets, options: options).isEmpty else { return }

            PHAssetCollectionChangeRequest.deleteAssetCollections(sources as NSArray)
            submitted = true
        }
        await loadAlbums()
        return success && submitted
    }

    private nonisolated static func albumMembershipFetchOptions() -> PHFetchOptions {
        let options = PHFetchOptions()
        options.includeHiddenAssets = true
        options.includeAllBurstAssets = true
        options.includeAssetSourceTypes = [.typeUserLibrary, .typeCloudShared, .typeiTunesSynced]
        return options
    }

    private nonisolated static func assetsToAdd(
        from sources: [PHAssetCollection],
        excluding targetAssets: PHFetchResult<PHAsset>?,
        options: PHFetchOptions
    ) -> [PHAsset] {
        var knownIDs = Set<String>()
        targetAssets?.enumerateObjects { asset, _, _ in
            knownIDs.insert(asset.localIdentifier)
        }

        var additions: [PHAsset] = []
        for source in sources {
            PHAsset.fetchAssets(in: source, options: options).enumerateObjects { asset, _, _ in
                if knownIDs.insert(asset.localIdentifier).inserted {
                    additions.append(asset)
                }
            }
        }
        return additions
    }

    /// 一次提交要删除的相簿，保留图库中的照片和视频
    func deleteAlbums(_ albums: [PhotoAlbum]) async -> Bool {
        let identifiers = Set(albums.map(\.id))
        guard isAuthorized, !identifiers.isEmpty else { return false }

        let collections = Self.fetchAlbumCollections(with: identifiers)
        guard collections.count == identifiers.count,
              collections.allSatisfy({ $0.canPerform(.delete) }) else {
            await loadAlbums()
            return false
        }

        let success = await performLibraryChanges {
            PHAssetCollectionChangeRequest.deleteAssetCollections(collections as NSArray)
        }
        await loadAlbums()
        return success
    }

    private nonisolated static func fetchAlbumCollections(with identifiers: Set<String>) -> [PHAssetCollection] {
        let matches = PHAssetCollection.fetchAssetCollections(withLocalIdentifiers: Array(identifiers), options: nil)
        return (0..<matches.count).map { matches.object(at: $0) }.filter { $0.assetCollectionSubtype == .albumRegular }
    }

    private func fetchCollection(with identifier: String) -> PHAssetCollection? {
        PHAssetCollection.fetchAssetCollections(
            withLocalIdentifiers: [identifier],
            options: nil
        ).firstObject
    }

    /// 首页轮播的合集。数组顺序就是轮播顺序，排在首页「上次整理」那屏后面：先盲盒，再最近新增。
    private func makeHomeCollections() -> [PhotoCollectionPreview] {
        guard isAuthorized else { return [] }

        let now = Date()
        let blindBox = blindBoxPreview(on: now)
        publishBlindBoxWidget(remainingCount: blindBox?.count ?? 0, on: now)
        return [blindBox, recentPreview()].compactMap { $0 }
    }

    /// 整理页关掉、App 回到前台时调用：数量要跟上刚做的决定，过了零点盲盒也要换成新的一天
    func refreshHomeCollections() {
        guard isAuthorized, hasLoaded else { return }
        homeCollections = makeHomeCollections()
    }

    /// 今天的盲盒。整理完了也留着这张卡（数量为 0），封面用今天抽到、还在图库里的一张
    private func blindBoxPreview(on date: Date) -> PhotoCollectionPreview? {
        let identifiers = blindBoxIdentifiers(on: date)
        guard !identifiers.isEmpty else { return nil }

        let kind = PhotoCollectionKind.blindBox(identifiers: identifiers)
        if let preview = makePreview(for: kind) { return preview }

        guard let asset = kind.fetchAssets()?.firstObject else { return nil }
        return PhotoCollectionPreview(kind: kind, cover: makePhotoItem(asset: asset, image: nil), count: 0)
    }

    /// 同一天里反复打开拿到的是同一批，换天才重抽。抽不到（全都整理过了）也记下来，当天不再反复遍历图库
    private func blindBoxIdentifiers(on date: Date) -> [String] {
        let today = Self.dayKeyFormatter.string(from: date)
        if defaults.string(forKey: blindBoxDayKey) == today,
           let stored = defaults.stringArray(forKey: blindBoxIdentifiersKey) {
            return stored
        }

        let drawn = drawBlindBox()
        defaults.set(today, forKey: blindBoxDayKey)
        defaults.set(drawn, forKey: blindBoxIdentifiersKey)
        return drawn
    }

    private func refreshBlindBoxWidgetAfterDecision(for identifier: String) {
        let now = Date()
        guard isAuthorized,
              defaults.string(forKey: blindBoxDayKey) == Self.dayKeyFormatter.string(from: now),
              defaults.stringArray(forKey: blindBoxIdentifiersKey)?.contains(identifier) == true else { return }

        publishBlindBoxWidget(remainingCount: blindBoxPreview(on: now)?.count ?? 0, on: now)
    }

    /// 首次启动在遮罩淡出后同步小组件；后续图库刷新直接发布新数量。
    func refreshBlindBoxWidget() {
        guard hasLoaded else { return }
        let count = homeCollections.first { $0.kind.isBlindBox }?.count ?? 0
        publishBlindBoxWidget(remainingCount: isAuthorized ? count : nil)
    }

    private func publishBlindBoxWidget(remainingCount: Int?, on date: Date = .now) {
        let snapshot = DailyBlindBoxWidgetSnapshot(date: date, remainingCount: remainingCount, language: AppLanguage.selected.rawValue)
        if snapshot.writeIfChanged() {
            WidgetCenter.shared.reloadTimelines(ofKind: DailyBlindBoxWidgetSnapshot.kind)
        }
    }

    /// 从没整理过的照片里随机抽一批。先随机撞下标，没整理过的占多数时几十次就够；
    /// 图库大部分都整理过时下标很难撞上，再退回把没整理过的全列出来洗牌
    private func drawBlindBox() -> [String] {
        let assets = PHAsset.fetchAssets(with: mediaFetchOptions())
        guard assets.count > 0 else { return [] }

        let size = Self.blindBoxSize
        let decided = keptIdentifiers.union(pendingIdentifiers)
        var picked: [String] = []
        var triedIndexes: Set<Int> = []

        while picked.count < size, triedIndexes.count < min(assets.count, size * 10) {
            let index = Int.random(in: 0..<assets.count)
            guard triedIndexes.insert(index).inserted else { continue }
            let identifier = assets.object(at: index).localIdentifier
            if !decided.contains(identifier) { picked.append(identifier) }
        }

        if picked.count < size {
            let alreadyPicked = Set(picked)
            var candidates: [String] = []
            assets.enumerateObjects { asset, _, _ in
                let identifier = asset.localIdentifier
                guard !decided.contains(identifier), !alreadyPicked.contains(identifier) else { return }
                candidates.append(identifier)
            }
            picked += candidates.shuffled().prefix(size - picked.count)
        }
        return picked
    }

    /// 最近一周太少就放宽到一个月
    private func recentPreview() -> PhotoCollectionPreview? {
        if let week = makePreview(for: .recentlyAdded(days: 7)), week.count >= recentWideningThreshold {
            return week
        }
        return makePreview(for: .recentlyAdded(days: 30))
    }

    /// 一次遍历同时数出还没整理的数量、并留下前几张做封面候选。
    /// 数量只算没做过决定的，点进去的队列才和卡片上写的数对得上。
    private func makePreview(for kind: PhotoCollectionKind) -> PhotoCollectionPreview? {
        guard let assets = kind.fetchAssets(), assets.count > 0 else { return nil }

        let decidedIdentifiers = keptIdentifiers.union(pendingIdentifiers)
        var remainingCount = 0
        var coverCandidates: [PHAsset] = []

        assets.enumerateObjects { asset, _, _ in
            guard !decidedIdentifiers.contains(asset.localIdentifier) else { return }
            remainingCount += 1
            if coverCandidates.count < self.coverCandidateLimit {
                coverCandidates.append(asset)
            }
        }

        guard remainingCount > 0,
              let cover = coverCandidates.randomElement() else { return nil }

        return PhotoCollectionPreview(
            kind: kind,
            cover: makePhotoItem(asset: cover, image: nil),
            count: remainingCount
        )
    }

    /// 点了首页某个合集：取它还没整理的照片当整理队列
    func photos(in kind: PhotoCollectionKind) -> [PhotoItem] {
        guard let assets = kind.fetchAssets() else { return [] }

        // 从进度页点进来的月份是想一口气把这个月整完，上限放宽，免得几百张就提前收尾
        let limit: Int
        if case .month = kind {
            limit = monthQueueLimit
        } else {
            limit = collectionQueueLimit
        }

        let decidedIdentifiers = keptIdentifiers.union(pendingIdentifiers)
        var result: [PhotoItem] = []
        assets.enumerateObjects { asset, _, stop in
            guard !decidedIdentifiers.contains(asset.localIdentifier) else { return }
            result.append(self.makePhotoItem(asset: asset, image: nil))
            if result.count == limit { stop.pointee = true }
        }

        // 按标识取回来的顺序不保证，盲盒要按抽签顺序来，才是真的随机，而不是又按时间排
        if case let .blindBox(identifiers) = kind {
            let order = Dictionary(identifiers.enumerated().map { ($1, $0) }, uniquingKeysWith: { first, _ in first })
            result.sort { (order[$0.assetIdentifier ?? ""] ?? .max) < (order[$1.assetIdentifier ?? ""] ?? .max) }
        }
        return result
    }

    private nonisolated func mediaFetchOptions() -> PHFetchOptions {
        let options = sortedFetchOptions()
        options.predicate = NSPredicate(
            format: "mediaType IN %@",
            [PHAssetMediaType.image.rawValue, PHAssetMediaType.video.rawValue]
        )
        return options
    }

    /// 系统选择器选中的资产优先使用原始标识符，视频无需整段下载即可加入整理队列。
    func item(forAssetIdentifier identifier: String) -> PhotoItem? {
        guard let asset = PHAsset.fetchAssets(withLocalIdentifiers: [identifier], options: nil).firstObject,
              asset.mediaType == .image || asset.mediaType == .video else { return nil }
        return makePhotoItem(asset: asset, image: nil)
    }

    /// 使用 Vision 在本机建立分类索引。PhotoKit 不提供系统“照片”App 的语义搜索结果，
    /// 所以这里只保存资产标识符和类别标签，不保存图片或证件 OCR 原文。
    func searchPhotos(matching rawQuery: String, scope: PhotoSearchScope) async -> [PhotoItem] {
        let query = PhotoSearchVocabulary.normalized(rawQuery)
        guard isAuthorized, !query.isEmpty else { return [] }

        isSearchingPhotos = true
        defer {
            isSearchingPhotos = false
            photoSearchProgress = nil
        }

        await loadPhotoSearchIndexIfNeeded()

        let options = sortedFetchOptions()
        switch scope.mode {
        case .recent:
            options.fetchLimit = max(scope.recentLimit, 1)
        case .years:
            let calendar = Calendar.current
            if let startDate = calendar.date(
                from: DateComponents(year: min(scope.startYear, scope.endYear), month: 1, day: 1)
            ), let endDate = calendar.date(
                from: DateComponents(year: max(scope.startYear, scope.endYear) + 1, month: 1, day: 1)
            ) {
                options.predicate = NSPredicate(
                    format: "creationDate >= %@ AND creationDate < %@",
                    startDate as NSDate,
                    endDate as NSDate
                )
            }
        }
        let assets = PHAsset.fetchAssets(with: .image, options: options)
        let total = assets.count
        let terms = PhotoSearchVocabulary.terms(for: query)
        let needsDocumentAnalysis = PhotoSearchVocabulary.needsDocumentAnalysis(query)
        let needsClassification = !PhotoSearchVocabulary.isMetadataOnly(query)
        var matchedPhotos: [Int: PhotoItem] = [:]
        var jobs: [PhotoSearchJob] = []
        jobs.reserveCapacity(total)
        var didChangeIndex = false

        photoSearchLiveResults = []
        photoSearchProgress = PhotoSearchProgress(completed: 0, total: total)

        for index in 0..<total {
            guard !Task.isCancelled else { break }

            let asset = assets.object(at: index)
            let identifier = asset.localIdentifier
            var entry = photoSearchIndex[identifier] ?? PhotoSearchIndexEntry()
            let modificationTime = asset.modificationDate?.timeIntervalSinceReferenceDate
            if entry.modificationTime != modificationTime {
                entry = PhotoSearchIndexEntry(modificationTime: modificationTime)
                didChangeIndex = true
            }
            let previousLabelCount = entry.labels.count

            if asset.mediaSubtypes.contains(.photoScreenshot) {
                entry.labels.formUnion(["screenshot", "screen capture"])
            }

            if entry.labels.count != previousLabelCount {
                didChangeIndex = true
            }

            photoSearchIndex[identifier] = entry

            let shouldClassify = needsClassification && !entry.didClassify
            let shouldInspectDocument = needsDocumentAnalysis && !entry.didInspectDocument
            if shouldClassify || shouldInspectDocument {
                jobs.append(
                    PhotoSearchJob(
                        order: index,
                        identifier: identifier,
                        modificationTime: modificationTime,
                        shouldClassify: shouldClassify,
                        shouldInspectDocument: shouldInspectDocument
                    )
                )
                continue
            }

            if PhotoSearchVocabulary.matches(labels: entry.labels, terms: terms) {
                matchedPhotos[index] = makePhotoItem(asset: asset, image: nil)
            }
        }

        var completed = total - jobs.count
        photoSearchProgress = PhotoSearchProgress(completed: completed, total: total)
        photoSearchLiveResults = matchedPhotos.keys.sorted().compactMap { matchedPhotos[$0] }

        // Vision 分类本身较重；并行数跟随设备核心数但封顶为 6，避免大图库搜索时内存突增。
        let parallelism = min(max(ProcessInfo.processInfo.activeProcessorCount / 2, 2), 6)
        for batchStart in stride(from: 0, to: jobs.count, by: parallelism) {
            guard !Task.isCancelled else { break }
            let batchEnd = min(batchStart + parallelism, jobs.count)
            let batch = Array(jobs[batchStart..<batchEnd])
            let targetDimension: CGFloat = needsDocumentAnalysis ? 768 : 256

            let outcomes = await withTaskGroup(
                of: PhotoSearchAnalysisOutcome.self,
                returning: [PhotoSearchAnalysisOutcome].self
            ) { group in
                for job in batch {
                    group.addTask {
                        await PhotoSearchWorker.analyze(job, targetDimension: targetDimension)
                    }
                }

                var values: [PhotoSearchAnalysisOutcome] = []
                values.reserveCapacity(batch.count)
                for await outcome in group { values.append(outcome) }
                return values
            }

            for outcome in outcomes {
                completed += 1
                guard let analysis = outcome.analysis else { continue }

                let job = outcome.job
                var entry = photoSearchIndex[job.identifier]
                    ?? PhotoSearchIndexEntry(modificationTime: job.modificationTime)
                entry.labels.formUnion(analysis.labels)
                if job.shouldClassify { entry.didClassify = analysis.didClassify }
                if job.shouldInspectDocument { entry.didInspectDocument = analysis.didInspectDocument }
                photoSearchIndex[job.identifier] = entry
                didChangeIndex = true

                if PhotoSearchVocabulary.matches(labels: entry.labels, terms: terms) {
                    let asset = assets.object(at: job.order)
                    matchedPhotos[job.order] = makePhotoItem(asset: asset, image: nil)
                }
            }

            photoSearchProgress = PhotoSearchProgress(completed: completed, total: total)
            photoSearchLiveResults = matchedPhotos.keys.sorted().compactMap { matchedPhotos[$0] }
        }

        if didChangeIndex { await persistPhotoSearchIndex() }
        return matchedPhotos.keys.sorted().compactMap { matchedPhotos[$0] }
    }

    private var photoSearchIndexURL: URL {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("photo-search-index-v1.json")
    }

    func refreshCacheSize() async {
        let directory = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        cacheSizeBytes = await Task.detached(priority: .utility) {
            Self.directorySize(at: directory)
        }.value
    }

    func clearCache() async {
        guard !isClearingCache else { return }
        isClearingCache = true

        photoSearchIndex = [:]
        hasLoadedPhotoSearchIndex = true
        imageManager.stopCachingImagesForAllAssets()
        URLCache.shared.removeAllCachedResponses()

        let directory = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        await Task.detached(priority: .utility) {
            let fileManager = FileManager.default
            let contents = (try? fileManager.contentsOfDirectory(
                at: directory,
                includingPropertiesForKeys: nil,
                options: []
            )) ?? []
            for url in contents {
                try? fileManager.removeItem(at: url)
            }
        }.value

        await refreshCacheSize()
        isClearingCache = false
    }

    private nonisolated static func directorySize(at directory: URL) -> Int64 {
        let fileManager = FileManager.default
        let keys: Set<URLResourceKey> = [
            .isRegularFileKey,
            .totalFileAllocatedSizeKey,
            .fileAllocatedSizeKey
        ]
        guard let enumerator = fileManager.enumerator(
            at: directory,
            includingPropertiesForKeys: Array(keys),
            options: [],
            errorHandler: nil
        ) else { return 0 }

        var total: Int64 = 0
        for case let fileURL as URL in enumerator {
            guard let values = try? fileURL.resourceValues(forKeys: keys),
                  values.isRegularFile == true else { continue }
            total += Int64(values.totalFileAllocatedSize ?? values.fileAllocatedSize ?? 0)
        }
        return total
    }

    private func loadPhotoSearchIndexIfNeeded() async {
        guard !hasLoadedPhotoSearchIndex else { return }
        hasLoadedPhotoSearchIndex = true
        let url = photoSearchIndexURL
        photoSearchIndex = await Task.detached(priority: .utility) {
            guard let data = try? Data(contentsOf: url),
                  let index = try? JSONDecoder().decode([String: PhotoSearchIndexEntry].self, from: data) else {
                return [:]
            }
            return index
        }.value
    }

    private func persistPhotoSearchIndex() async {
        let snapshot = photoSearchIndex
        let url = photoSearchIndexURL
        await Task.detached(priority: .utility) {
            guard let data = try? JSONEncoder().encode(snapshot) else { return }
            try? data.write(to: url, options: .atomic)
        }.value
    }

    private func performLibraryChanges(_ changes: @escaping () -> Void) async -> Bool {
        await withCheckedContinuation { continuation in
            PHPhotoLibrary.shared().performChanges(changes) { success, _ in
                continuation.resume(returning: success)
            }
        }
    }

    /// 分组扫描必须独立于滑动批次：滑动一次只加载 120 张，拿它做分组会漏掉绝大部分照片
    func scanLibraryGroups() async {
        guard isAuthorized, !isScanning else { return }
        isScanning = true
        let generation = libraryGeneration

        let candidates = await loadScanCandidates(from: assetsForScan(limit: scanSampleSize))
        guard generation == libraryGeneration else {
            isScanning = false
            return
        }
        let visionGroups = await VisionGroupDetector.detect(from: candidates)
        isScanning = false
        guard generation == libraryGeneration else { return }
        groups = systemGroups + visionGroups

        await annotateGroupStorage()
    }

    /// 后台统计只读资源元数据。探测每张原片会对云端资源持续触发 3164，
    /// 未知大小留到用户查看或删除时再核实。
    private func annotateGroupStorage() async {
        let identifiers = Array(Set(groups.flatMap { $0.photos.compactMap(\.assetIdentifier) }))
        let infos = await AssetStorage.infos(forAssetIdentifiers: identifiers, mode: .metadataOnly)
        guard !infos.isEmpty else { return }

        groups = groups.map { group in
            var updated = group
            updated.photos = group.photos.map { photo in
                guard let identifier = photo.assetIdentifier,
                      let info = infos[identifier] else { return photo }
                var item = photo
                item.byteSize = info.byteSize
                item.isInCloud = info.isInCloud
                return item
            }
            return updated
        }
    }

    func recordDecision(for photo: PhotoItem, delete: Bool) {
        guard let identifier = photo.assetIdentifier else { return }
        // 保留改成删除这类改判不算新的一张，整理习惯里只数第一次处理
        let wasReviewed = keptIdentifiers.contains(identifier) || pendingIdentifiers.contains(identifier)

        if delete {
            keptIdentifiers.remove(identifier)
            pendingIdentifiers.insert(identifier)
            if !pendingPhotos.contains(where: { $0.assetIdentifier == identifier }) {
                pendingPhotos.insert(photo, at: 0)
            }
        } else {
            pendingIdentifiers.remove(identifier)
            keptIdentifiers.insert(identifier)
            pendingPhotos.removeAll { $0.assetIdentifier == identifier }
        }

        if !wasReviewed { adjustTodayDecisionCount(by: 1) }
        persistDecisionState()
        updateProgressCounts()
        refreshBlindBoxWidgetAfterDecision(for: identifier)
    }

    func isReviewed(_ photo: PhotoItem) -> Bool {
        guard let identifier = photo.assetIdentifier else { return false }
        return keptIdentifiers.contains(identifier) || pendingIdentifiers.contains(identifier)
    }

    func refreshAfterVideoCompression(_ videos: [VideoCompression.SavedVideo]) async {
        let replacements = videos.filter { $0.originalID != $0.currentID }
        guard !replacements.isEmpty else {
            await loadNextBatch()
            return
        }

        for video in replacements {
            if keptIdentifiers.remove(video.originalID) != nil {
                keptIdentifiers.insert(video.currentID)
            }
            pendingIdentifiers.remove(video.originalID)
        }
        persistDecisionState()
        await load()
    }

    /// 从分组方案里批量加入待删除：记录决定的同时同步清理分组，避免返回列表后残留已处理完的方案
    func stageForDeletion(photos: [PhotoItem]) {
        photos.forEach { recordDecision(for: $0, delete: true) }
        pruneGroups(removingIdentifiers: Set(photos.compactMap(\.assetIdentifier)))
    }

    func undoDecision(for photo: PhotoItem) {
        guard let identifier = photo.assetIdentifier else { return }
        // 撤回通常就发生在刚才，从今天的计数里扣掉；扣到 0 为止
        if keptIdentifiers.contains(identifier) || pendingIdentifiers.contains(identifier) {
            adjustTodayDecisionCount(by: -1)
        }
        keptIdentifiers.remove(identifier)
        pendingIdentifiers.remove(identifier)
        pendingPhotos.removeAll { $0.assetIdentifier == identifier }
        persistDecisionState()
        updateProgressCounts()
        refreshBlindBoxWidgetAfterDecision(for: identifier)
    }

    /// countsTowardQuota 为 false 时（照片盲盒）这批删除不记进免费额度账本，展示用的累计战绩照常算
    func delete(
        photos: [PhotoItem],
        countsTowardQuota: Bool = true,
        completion: @escaping (DeletionResult) -> Void
    ) {
        let identifiers = photos.compactMap(\.assetIdentifier)
        guard !identifiers.isEmpty else {
            completion(.success(deletedAssetIdentifiers: []))
            return
        }

        Task { @MainActor [self] in
            let assets = PHAsset.fetchAssets(withLocalIdentifiers: identifiers, options: nil)
            guard assets.count > 0 else {
                completion(.success(deletedAssetIdentifiers: []))
                return
            }

            let assetArray = (0..<assets.count).map { assets.object(at: $0) }
            // 沿用确认额度时已核实的大小，避免二次读取失败导致成功删除后少记额度。
            let knownSizes = Dictionary(photos.compactMap { photo -> (String, Int64)? in
                guard let identifier = photo.assetIdentifier, photo.byteSize > 0 else { return nil }
                return (identifier, photo.byteSize)
            }, uniquingKeysWith: max)
            let unresolvedIDs = assetArray.map(\.localIdentifier).filter { knownSizes[$0] == nil }
            // 必须在真正删除前统计；只访问本机资源，不隐式下载云端原片。
            let storage = await AssetStorage.infos(forAssetIdentifiers: unresolvedIDs)
            var releaseBreakdown = ReleaseBreakdown()
            for asset in assetArray {
                let bytes = Int(max(knownSizes[asset.localIdentifier] ?? storage[asset.localIdentifier]?.byteSize ?? 0, 0))
                switch releaseKind(for: asset) {
                case .photo: releaseBreakdown.photo += bytes
                case .video: releaseBreakdown.video += bytes
                case .motion: releaseBreakdown.motion += bytes
                case .other: releaseBreakdown.other += bytes
                }
            }
            let freedBytes = Int64(releaseBreakdown.total)
            // 删掉之后就读不到拍摄时间了，先按拍摄月份记下来，每月进度要靠它把删掉的算成已整理
            var deletedByCreationMonth: [String: Int] = [:]
            for asset in assetArray {
                guard let date = asset.creationDate else { continue }
                deletedByCreationMonth[monthKey(for: date), default: 0] += 1
            }

            PHPhotoLibrary.shared().performChanges({
                PHAssetChangeRequest.deleteAssets(assetArray as NSArray)
            }) { [weak self] success, _ in
                Task { @MainActor in
                    guard success else {
                        completion(.failed)
                        return
                    }

                    guard let self else {
                        completion(.success(deletedAssetIdentifiers: []))
                        return
                    }

                    let deletedIDs = Set(assetArray.map(\.localIdentifier))
                    self.keptIdentifiers.subtract(deletedIDs)
                    self.pendingIdentifiers.subtract(deletedIDs)
                    self.visibleAssetIdentifiers.subtract(deletedIDs)
                    self.deletedCount += deletedIDs.count
                    self.deletedCountByCreationMonth.merge(deletedByCreationMonth, uniquingKeysWith: +)
                    self.pendingPhotos.removeAll { photo in
                        guard let identifier = photo.assetIdentifier else { return false }
                        return deletedIDs.contains(identifier)
                    }
                    self.pruneGroups(removingIdentifiers: deletedIDs)
                    self.pruneTimeBuckets(removingIdentifiers: deletedIDs)
                    self.recordRelease(releaseBreakdown, deletedCount: deletedIDs.count)
                    if countsTowardQuota {
                        self.quotaDeletedCount += deletedIDs.count
                        self.quotaReleasedBytes += max(freedBytes, 0)
                    }
                    self.persistQuotaLedger()
                    self.persistDecisionState()
                    self.updateProgressCounts()

                    if self.pendingPhotos.isEmpty, !self.pendingIdentifiers.isEmpty {
                        self.pendingPhotos = await self.loadPhotos(
                            from: PHAsset.fetchAssets(
                                withLocalIdentifiers: Array(self.pendingIdentifiers.intersection(self.visibleAssetIdentifiers)),
                                options: self.sortedFetchOptions()
                            ),
                            limit: 300
                        )
                    }

                    let updatedAssets = PHAsset.fetchAssets(with: self.mediaFetchOptions())
                    self.libraryCount = updatedAssets.count
                    self.homeCollections = self.makeHomeCollections()
                    self.currentMonthAddedCount = self.countAddedInCurrentMonth(from: updatedAssets)
                    completion(.success(deletedAssetIdentifiers: deletedIDs))
                }
            }
        }
    }

    /// 真正删除之后同步时间归档：整组被删空就把这一天／这个月／这一年去掉
    private func pruneTimeBuckets(removingIdentifiers identifiers: Set<String>) {
        guard !identifiers.isEmpty else { return }

        func prune(_ buckets: [TimeBucket]) -> [TimeBucket] {
            buckets.compactMap { bucket in
                let remaining = bucket.assetIdentifiers.filter { !identifiers.contains($0) }
                guard remaining.count != bucket.assetIdentifiers.count else { return bucket }
                guard !remaining.isEmpty else { return nil }
                return TimeBucket(
                    id: bucket.id,
                    label: bucket.label,
                    shortLabel: bucket.shortLabel,
                    count: remaining.count,
                    assetIdentifiers: remaining,
                    parentID: bucket.parentID
                )
            }
        }

        dailyBuckets = prune(dailyBuckets)
        monthlyBuckets = prune(monthlyBuckets)
        yearBuckets = prune(yearBuckets)
    }

    /// 把指定照片从所有分组里剔除，剩余数量不足以成组的方案整个丢弃
    private func pruneGroups(removingIdentifiers identifiers: Set<String>) {
        guard !identifiers.isEmpty else { return }

        groups = groups.compactMap { group in
            let remainingPhotos = group.photos.filter { photo in
                guard let identifier = photo.assetIdentifier else { return true }
                return !identifiers.contains(identifier)
            }

            guard remainingPhotos.count != group.photos.count else { return group }
            guard remainingPhotos.count >= group.kind.minimumPhotoCount else { return nil }

            return PhotoGroup(
                title: group.title,
                groupCount: group.groupCount,
                photoCount: remainingPhotos.count,
                symbol: group.symbol,
                tint: group.tint,
                kind: group.kind,
                photos: remainingPhotos
            )
        }
    }

    /// 这些分组只靠 PHAsset 的元数据判断，覆盖整个相册且几乎没有开销
    private nonisolated func makeSystemGroups(from allAssets: PHFetchResult<PHAsset>) -> [PhotoGroup] {
        var screenshots: [PHAsset] = []
        var bursts: [PHAsset] = []
        var livePhotos: [PHAsset] = []
        var panoramas: [PHAsset] = []
        var hdrPhotos: [PHAsset] = []
        var videos: [PHAsset] = []
        var burstIdentifiers: Set<String> = []

        allAssets.enumerateObjects { asset, _, _ in
            if asset.mediaType == .video {
                videos.append(asset)
                return
            }
            let subtypes = asset.mediaSubtypes
            if subtypes.contains(.photoScreenshot) {
                screenshots.append(asset)
            }
            if subtypes.contains(.photoLive) {
                livePhotos.append(asset)
            }
            if subtypes.contains(.photoPanorama) {
                panoramas.append(asset)
            }
            if subtypes.contains(.photoHDR) {
                hdrPhotos.append(asset)
            }
            if let burstIdentifier = asset.burstIdentifier {
                burstIdentifiers.insert(burstIdentifier)
                bursts.append(asset)
            }
        }

        var result: [PhotoGroup] = []

        func appendGroup(
            _ assets: [PHAsset],
            title: String,
            symbol: String,
            tint: Color,
            kind: PhotoGroupKind,
            groupCount: Int = 1
        ) {
            guard !assets.isEmpty else { return }
            let sorted = assets.sorted {
                ($0.creationDate ?? .distantPast) > ($1.creationDate ?? .distantPast)
            }
            result.append(
                PhotoGroup(
                    title: title,
                    groupCount: groupCount,
                    photoCount: sorted.count,
                    symbol: symbol,
                    tint: tint,
                    kind: kind,
                    photos: sorted.map { makePhotoItem(asset: $0, image: nil) }
                )
            )
        }

        appendGroup(
            videos,
            title: "视频",
            symbol: "video.fill",
            tint: .tidyCyan,
            kind: .mediaKind
        )
        appendGroup(
            screenshots,
            title: "截图",
            symbol: "doc.on.doc.fill",
            tint: .tidyViolet,
            kind: .screenshots
        )
        appendGroup(
            bursts,
            title: "连续抓拍",
            symbol: "square.stack.3d.up.fill",
            tint: .tidyAmber,
            kind: .bursts,
            groupCount: burstIdentifiers.count
        )
        appendGroup(
            livePhotos,
            title: "实况照片",
            symbol: "livephoto",
            tint: .tidyCyan,
            kind: .mediaKind
        )
        appendGroup(
            panoramas,
            title: "全景照片",
            symbol: "pano.fill",
            tint: .tidyKeep,
            kind: .mediaKind
        )
        appendGroup(
            hdrPhotos,
            title: "HDR 照片",
            symbol: "camera.filters",
            tint: .tidyViolet,
            kind: .mediaKind
        )

        return result
    }

    private func assetsForScan(limit: Int) -> [PHAsset] {
        let fetchResult = PHAsset.fetchAssets(with: .image, options: sortedFetchOptions())
        let count = min(fetchResult.count, limit)
        return (0..<count).map { fetchResult.object(at: $0) }
    }

    private func loadScanCandidates(from assets: [PHAsset]) async -> [PhotoItem] {
        var candidates: [PhotoItem] = []
        candidates.reserveCapacity(assets.count)

        for asset in assets {
            guard let image = await requestScanImage(for: asset) else { continue }
            candidates.append(makePhotoItem(asset: asset, image: image))
        }
        return candidates
    }

    /// 扫描只需要能做比对的小图，且不走网络，避免为了分组去下载 iCloud 原图
    private func requestScanImage(for asset: PHAsset) async -> UIImage? {
        await withCheckedContinuation { continuation in
            let options = PHImageRequestOptions()
            options.deliveryMode = .highQualityFormat
            options.resizeMode = .fast
            options.isNetworkAccessAllowed = false

            imageManager.requestImage(
                for: asset,
                targetSize: CGSize(width: 256, height: 256),
                contentMode: .aspectFill,
                options: options
            ) { image, _ in
                continuation.resume(returning: image)
            }
        }
    }

    private func loadPhotos(from fetchResult: PHFetchResult<PHAsset>, limit: Int) async -> [PhotoItem] {
        var assets: [PHAsset] = []
        let count = min(fetchResult.count, limit)
        assets.reserveCapacity(count)
        for index in 0..<count {
            assets.append(fetchResult.object(at: index))
        }
        return await loadPhotos(from: assets)
    }

    private func loadPhotos(from assets: [PHAsset]) async -> [PhotoItem] {
        var loadedPhotos: [PhotoItem] = []
        loadedPhotos.reserveCapacity(assets.count)

        for asset in assets {
            let image = await requestThumbnail(for: asset)
            loadedPhotos.append(makePhotoItem(asset: asset, image: image))
        }
        return loadedPhotos
    }

    private func requestThumbnail(for asset: PHAsset) async -> UIImage? {
        await withCheckedContinuation { continuation in
            let options = PHImageRequestOptions()
            options.deliveryMode = .highQualityFormat
            options.resizeMode = .fast
            options.isNetworkAccessAllowed = true

            imageManager.requestImage(
                for: asset,
                targetSize: CGSize(width: 720, height: 720),
                contentMode: .aspectFill,
                options: options
            ) { image, _ in
                continuation.resume(returning: image)
            }
        }
    }

    private nonisolated func makePhotoItem(asset: PHAsset, image: UIImage?) -> PhotoItem {
        let date = asset.creationDate ?? Date()
        // kind 直接参与拼接展示，这里就要取到译文；tag 仍存中文 key，由展示层再查表
        let kind: String
        let tag: String
        if asset.mediaType == .video {
            kind = L10n.format("视频 · %@", VideoDuration.text(asset.duration))
            tag = "视频"
        } else if asset.mediaSubtypes.contains(.photoScreenshot) {
            kind = L10n.text("截图")
            tag = "截图"
        } else if asset.mediaSubtypes.contains(.photoLive) {
            kind = L10n.text("实况照片")
            tag = "实况照片"
        } else if asset.playbackStyle == .imageAnimated {
            kind = L10n.text("动态图")
            tag = "动态图"
        } else if asset.burstIdentifier != nil {
            kind = L10n.text("连拍")
            tag = "连续抓拍"
        } else {
            kind = L10n.text("照片")
            tag = "相册照片"
        }

        return PhotoItem(
            title: asset.creationDate == nil ? L10n.date(date, template: "yMMMMd") : "",
            detail: asset.creationDate == nil ? L10n.format("%@ · %@", L10n.time(date), kind) : "",
            pixelWidth: asset.pixelWidth,
            pixelHeight: asset.pixelHeight,
            artwork: .imported,
            image: image,
            tag: tag,
            assetIdentifier: asset.localIdentifier,
            capturedAt: asset.creationDate,
            mediaType: asset.mediaType,
            duration: asset.duration,
            motionKind: asset.mediaSubtypes.contains(.photoLive) ? .livePhoto
                : (asset.playbackStyle == .imageAnimated ? .animatedImage : .none)
        )
    }

    /// 把本次释放的空间计入当前自然月
    private func recordRelease(_ breakdown: ReleaseBreakdown, deletedCount: Int) {
        guard deletedCount > 0 else { return }
        let key = monthKey(for: Date())
        releasedBytesByMonth[key, default: 0] += breakdown.total
        releasedCountByMonth[key, default: 0] += deletedCount
        var stored = releasedBreakdownByMonth[key] ?? [:]
        stored[ReleasedMediaKind.photo.rawValue, default: 0] += breakdown.photo
        stored[ReleasedMediaKind.video.rawValue, default: 0] += breakdown.video
        stored[ReleasedMediaKind.motion.rawValue, default: 0] += breakdown.motion
        stored[ReleasedMediaKind.other.rawValue, default: 0] += breakdown.other
        releasedBreakdownByMonth[key] = stored
        updateReleaseStats()
    }

    private func releaseKind(for asset: PHAsset) -> ReleasedMediaKind {
        if asset.mediaType == .video { return .video }
        if asset.mediaType == .image {
            if asset.mediaSubtypes.contains(.photoLive) || asset.playbackStyle == .imageAnimated {
                return .motion
            }
            return .photo
        }
        return .other
    }

    private func updateReleaseStats() {
        monthlyReleases = makeMonthlyReleases()
        totalReleasedBytes = Int64(releasedBytesByMonth.values.reduce(0, +))
        releasedBytesByKind = makeReleasedBytesByKind()
    }

    /// 所有月份的分类型释放量相加；旧版本只记了总数的月份，差额归到「其他」，保证加起来等于累计释放
    private func makeReleasedBytesByKind() -> [ReleasedMediaKind: Int64] {
        var totals: [ReleasedMediaKind: Int64] = [:]
        for (key, total) in releasedBytesByMonth {
            let stored = releasedBreakdownByMonth[key] ?? [:]
            var known: Int64 = 0
            for kind in ReleasedMediaKind.allCases {
                let value = Int64(stored[kind.rawValue] ?? 0)
                totals[kind, default: 0] += value
                known += value
            }
            totals[.other, default: 0] += max(Int64(total) - known, 0)
        }
        return totals
    }

    // MARK: - 整理习惯

    private func adjustTodayDecisionCount(by delta: Int) {
        let key = Self.dayKeyFormatter.string(from: Date())
        decisionCountByDay[key] = max((decisionCountByDay[key] ?? 0) + delta, 0)
        pruneDecisionCountByDay()
        defaults.set(decisionCountByDay, forKey: decisionCountByDayKey)
        activity = makeActivity()
    }

    /// 只留最近 400 天，热力图和连续天数都用不到更早的；key 是 yyyy-MM-dd，按字符串比较就是按日期比较
    private func pruneDecisionCountByDay() {
        guard decisionCountByDay.count > 400,
              let cutoff = Calendar.current.date(byAdding: .day, value: -400, to: Date()) else { return }
        let cutoffKey = Self.dayKeyFormatter.string(from: cutoff)
        decisionCountByDay = decisionCountByDay.filter { $0.key >= cutoffKey }
    }

    private func makeActivity() -> OrganizeActivity {
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: Date())
        let count: (Date) -> Int = { self.decisionCountByDay[Self.dayKeyFormatter.string(from: $0)] ?? 0 }

        // 热力图从 (weekCount - 1) 周前那一周的第一天开始，铺满到本周最后一天
        let weekStart = calendar.dateInterval(of: .weekOfYear, for: today)?.start ?? today
        let firstDay = calendar.date(byAdding: .day, value: -(OrganizeActivity.weekCount - 1) * 7, to: weekStart) ?? weekStart
        let days: [OrganizeActivity.Day] = (0..<(OrganizeActivity.weekCount * 7)).compactMap { offset in
            guard let date = calendar.date(byAdding: .day, value: offset, to: firstDay) else { return nil }
            let isFuture = date > today
            return OrganizeActivity.Day(
                id: Self.dayKeyFormatter.string(from: date),
                date: date,
                count: isFuture ? 0 : count(date),
                isFuture: isFuture
            )
        }

        var streak = 0
        var cursor = count(today) > 0 ? today : (calendar.date(byAdding: .day, value: -1, to: today) ?? today)
        while count(cursor) > 0 {
            streak += 1
            guard let previous = calendar.date(byAdding: .day, value: -1, to: cursor) else { break }
            cursor = previous
        }

        let lastSeven = (0..<7).reduce(0) { sum, offset in
            sum + (calendar.date(byAdding: .day, value: -offset, to: today).map(count) ?? 0)
        }

        return OrganizeActivity(
            days: days,
            streak: streak,
            todayCount: count(today),
            lastSevenDaysCount: lastSeven,
            bestDayCount: decisionCountByDay.values.max() ?? 0,
            activeDayCount: decisionCountByDay.values.filter { $0 > 0 }.count
        )
    }

    /// 跨过零点后连续天数和「今天」要重算，App 回到前台时调一下
    func refreshActivity() {
        activity = makeActivity()
    }

    /// 最近六个月的释放量，数据来自每次确认删除时累计的真实文件大小
    private func makeMonthlyReleases() -> [MonthlyRelease] {
        let calendar = Calendar.current
        guard let currentMonth = calendar.date(
            from: calendar.dateComponents([.year, .month], from: Date())
        ) else { return [] }

        return (0..<6).reversed().compactMap { offset -> MonthlyRelease? in
            guard let date = calendar.date(byAdding: .month, value: -offset, to: currentMonth) else {
                return nil
            }
            let key = monthKey(for: date)
            let stored = releasedBreakdownByMonth[key] ?? [:]
            let photo = Int64(stored[ReleasedMediaKind.photo.rawValue] ?? 0)
            let video = Int64(stored[ReleasedMediaKind.video.rawValue] ?? 0)
            let motion = Int64(stored[ReleasedMediaKind.motion.rawValue] ?? 0)
            let recordedOther = Int64(stored[ReleasedMediaKind.other.rawValue] ?? 0)
            // 旧版本只有总数，差额保留在“其他”里，保证柱高与累计释放数一致。
            let legacyTotal = Int64(releasedBytesByMonth[key] ?? 0)
            let other = recordedOther + max(legacyTotal - photo - video - motion - recordedOther, 0)
            return MonthlyRelease(
                id: key,
                label: L10n.date(date, template: "MMM"),
                deletedCount: releasedCountByMonth[key] ?? 0,
                photoBytes: photo,
                videoBytes: video,
                motionBytes: motion,
                otherBytes: other
            )
        }
    }

    private func countAddedInCurrentMonth(from assets: PHFetchResult<PHAsset>) -> Int {
        let currentKey = monthKey(for: Date())
        var count = 0
        assets.enumerateObjects { asset, _, _ in
            guard let date = asset.creationDate else { return }
            if self.monthKey(for: date) == currentKey {
                count += 1
            }
        }
        return count
    }

    private func monthKey(for date: Date) -> String {
        let components = Calendar.current.dateComponents([.year, .month], from: date)
        return "\(components.year ?? 0)-\(components.month ?? 0)"
    }

    private func yearKey(for date: Date) -> String {
        "\(Calendar.current.component(.year, from: date))"
    }

    private nonisolated func identifiers(in assets: PHFetchResult<PHAsset>) -> Set<String> {
        var result: Set<String> = []
        result.reserveCapacity(assets.count)
        assets.enumerateObjects { asset, _, _ in
            result.insert(asset.localIdentifier)
        }
        return result
    }

    private nonisolated func sortedFetchOptions() -> PHFetchOptions {
        let options = PHFetchOptions()
        options.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]
        return options
    }

    private func restoreDecisionState() {
        keptIdentifiers = Set(defaults.stringArray(forKey: keptKey) ?? [])
        pendingIdentifiers = Set(defaults.stringArray(forKey: pendingKey) ?? [])
        deletedCount = defaults.integer(forKey: deletedCountKey)
        AppIconMilestones(defaults: defaults).record(
            organizedCount: keptIdentifiers.union(pendingIdentifiers).count + deletedCount
        )
        releasedBytesByMonth = defaults.dictionary(forKey: releasedBytesKey) as? [String: Int] ?? [:]
        releasedBreakdownByMonth = defaults.dictionary(forKey: releasedBreakdownKey) as? [String: [String: Int]] ?? [:]
        releasedCountByMonth = defaults.dictionary(forKey: releasedCountKey) as? [String: Int] ?? [:]
        deletedCountByCreationMonth = defaults.dictionary(forKey: deletedByCreationMonthKey) as? [String: Int] ?? [:]
        decisionCountByDay = defaults.dictionary(forKey: decisionCountByDayKey) as? [String: Int] ?? [:]
        activity = makeActivity()
        restoreQuotaLedger()
    }

    private func restoreQuotaLedger() {
        quotaDeletedCount = defaults.integer(forKey: quotaDeletedCountKey)
        quotaReleasedBytes = Int64(defaults.integer(forKey: quotaReleasedBytesKey))
        // 旧版保留计费记录已废弃，历史保留项目不再占用额度；保留状态仍单独保存。
        defaults.removeObject(forKey: "tidyAlbum.quota.keptBytesByIdentifier")
        hasRequestedReview = reviewRequestGate.hasRequestedReview
        freeQuotaLimits = FreeQuotaLimits.restored(defaults: defaults)
    }

    private func persistQuotaLedger() {
        defaults.set(quotaDeletedCount, forKey: quotaDeletedCountKey)
        defaults.set(Int(quotaReleasedBytes), forKey: quotaReleasedBytesKey)
    }

    /// 唯一的评分资格入口，由主线程在实际调用系统评分前消费。
    func consumeReviewRequest() -> Bool {
        guard reviewRequestGate.consumeRequest() else { return false }
        hasRequestedReview = true
        return true
    }

#if DEBUG
    /// 调试用：仅清除系统评分请求记录。
    func resetReviewState() {
        reviewRequestGate.reset()
        hasRequestedReview = false
    }

    /// 调试时不用卸载重装也能把额度归零。
    func resetQuotaLedger() {
        quotaDeletedCount = 0
        quotaReleasedBytes = 0
        FreeQuotaLimits.reset(defaults: defaults)
        freeQuotaLimits = .standard
        persistQuotaLedger()
    }
#endif

    private func persistDecisionState() {
        defaults.set(Array(keptIdentifiers), forKey: keptKey)
        defaults.set(Array(pendingIdentifiers), forKey: pendingKey)
        defaults.set(deletedCount, forKey: deletedCountKey)
        defaults.set(releasedBytesByMonth, forKey: releasedBytesKey)
        defaults.set(releasedBreakdownByMonth, forKey: releasedBreakdownKey)
        defaults.set(releasedCountByMonth, forKey: releasedCountKey)
        defaults.set(deletedCountByCreationMonth, forKey: deletedByCreationMonthKey)
    }

    private func updateProgressCounts() {
        let decisions = PhotoDecisionState(kept: keptIdentifiers, pending: pendingIdentifiers)
        let visible = decisions.visible(in: visibleAssetIdentifiers)
        keptCount = visible.kept.count
        pendingCount = visible.pending.count
        reviewedCount = visible.reviewedCount + deletedCount
        AppIconMilestones(defaults: defaults).record(organizedCount: decisions.reviewedCount + deletedCount)
        rebuildYearProgress()
    }

    /// 按天归档的分桶键，只用来聚合，不展示，所以固定用与语言无关的数字格式。
    /// 展示用的日期文案统一走 L10n.date(_:template:)，会跟着 App 内语言设置切换。
    private static let dayKeyFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter
    }()
}

/// PhotoKit 在后台队列发送通知，具体的状态更新由调用方切回 MainActor。
private final class PhotoLibraryChangeObserver: NSObject, PHPhotoLibraryChangeObserver {
    private let onChange: (PHChange) -> Void

    init(onChange: @escaping (PHChange) -> Void) {
        self.onChange = onChange
        super.init()
        PHPhotoLibrary.shared().register(self)
    }

    deinit {
        PHPhotoLibrary.shared().unregisterChangeObserver(self)
    }

    func photoLibraryDidChange(_ changeInstance: PHChange) {
        onChange(changeInstance)
    }
}

private enum PhotoSearchVocabulary {
    private static let screenshotQueries = [
        "截图", "screenshot", "screenshots", "screen capture", "скриншот", "скриншоты", "снимок экрана",
        "スクリーンショット", "スクショ", "画面キャプチャ", "스크린샷", "화면 캡처"
    ]

    private static let documentGroups: [[String]] = [
        [
            "票据", "收据", "发票", "receipt", "invoice", "чек", "квитанция",
            "領収書", "レシート", "請求書", "영수증", "청구서"
        ],
        [
            "文档", "文件", "document", "paper", "документ", "документы",
            "書類", "文書", "문서", "서류"
        ],
        [
            "证件", "身份证", "护照", "驾照", "驾驶证", "id", "ids",
            "identity card", "identification card", "id card", "passport", "driver license", "driving licence",
            "удостоверения", "удостоверение", "удостоверение личности", "паспорт", "водительское удостоверение",
            "身分証", "身分証明書", "パスポート", "運転免許証", "신분증", "여권", "운전면허증"
        ]
    ]

    private static let groups: [[String]] = [
        [
            "水果", "苹果", "香蕉", "橙子", "梨", "桃", "葡萄", "西瓜", "草莓", "菠萝", "芒果", "猕猴桃", "樱桃",
            "fruit", "apple", "banana", "orange", "citrus", "pear", "peach", "grape", "watermelon",
            "strawberry", "pineapple", "mango", "kiwi", "cherry", "berry",
            "фрукты", "фрукт", "яблоко", "банан", "果物", "フルーツ", "りんご", "バナナ", "과일", "사과", "바나나"
        ],
        [
            "宠物", "动物", "猫", "狗", "兔子", "鸟", "pet", "animal", "cat", "dog", "kitten", "puppy", "rabbit", "hamster", "bird",
            "питомцы", "питомец", "животные", "кошка", "кот", "собака",
            "ペット", "動物", "猫", "犬", "반려동물", "동물", "고양이", "강아지"
        ],
        [
            "美食", "食物", "早餐", "午餐", "晚餐", "甜点", "蛋糕", "面包",
            "food", "meal", "dish", "cuisine", "breakfast", "lunch", "dinner", "dessert", "cake", "bread",
            "еда", "блюдо", "десерт", "料理", "食べ物", "デザート", "음식", "요리", "디저트"
        ],
        [
            "汽车", "车辆", "轿车", "卡车", "car", "automobile", "vehicle", "truck", "suv", "sedan",
            "авто", "машина", "автомобиль", "車", "自動車", "자동차", "차량"
        ],
        ["花", "鲜花", "flower", "flowers", "plant", "blossom", "цветы", "цветок", "꽃"],
        [
            "风景", "景色", "landscape", "scenery", "mountain", "lake", "beach", "ocean", "forest",
            "пейзаж", "природа", "風景", "풍경", "자연"
        ],
        ["人物", "人像", "人", "person", "people", "portrait", "human", "люди", "портрет", "ポートレート", "사람", "인물"],
        screenshotQueries,
        ["二维码", "qr code", "barcode", "qr код", "штрихкод", "QRコード", "バーコード", "QR 코드", "바코드"]
    ] + documentGroups

    private static let documentQueries = Set(documentGroups.joined().map(normalized))

    static func normalized(_ value: String) -> String {
        value
            .folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current)
            .replacingOccurrences(of: "_", with: " ")
            .replacingOccurrences(of: "-", with: " ")
            .replacingOccurrences(of: ",", with: " ")
            .replacingOccurrences(of: "/", with: " ")
            .replacingOccurrences(of: "(", with: " ")
            .replacingOccurrences(of: ")", with: " ")
            .split(whereSeparator: \.isWhitespace)
            .joined(separator: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
    }

    static func terms(for query: String) -> Set<String> {
        var result: Set<String> = [query]
        result.formUnion(query.split(whereSeparator: \.isWhitespace).map(String.init))

        for group in groups {
            let normalizedGroup = Set(group.map { normalized($0) })
            if normalizedGroup.contains(query) {
                result.formUnion(normalizedGroup)
            }
        }
        return result
    }

    static func needsDocumentAnalysis(_ query: String) -> Bool {
        documentQueries.contains(query)
    }

    static func isMetadataOnly(_ query: String) -> Bool {
        screenshotQueries.contains { normalized($0) == query }
    }

    static func matches(labels: Set<String>, terms: Set<String>) -> Bool {
        labels.contains { rawLabel in
            let label = normalized(rawLabel)
            return terms.contains { term in
                label == term
                    || label.hasPrefix(term + " ")
                    || label.hasSuffix(" " + term)
                    || label.contains(" " + term + " ")
            }
        }
    }
}

private enum PhotoSemanticSearchAnalyzer {
    struct Result: Sendable {
        let labels: Set<String>
        let didClassify: Bool
        let didInspectDocument: Bool
    }

    static func analyze(
        _ input: PhotoSearchImageInput,
        classify: Bool,
        inspectDocument: Bool
    ) -> Result {
        var labels: Set<String> = []
        var didClassify = false
        var didInspectDocument = false

        if classify {
            let request = VNClassifyImageRequest()
            let handler = VNImageRequestHandler(cgImage: input.cgImage, options: [:])
            if (try? handler.perform([request])) != nil {
                didClassify = true
                let classifications = request.results ?? []
                for observation in classifications.prefix(16) where observation.confidence >= 0.08 {
                    labels.insert(PhotoSearchVocabulary.normalized(observation.identifier))
                }
            }
        }

        if inspectDocument {
            let documentRequest = VNDetectDocumentSegmentationRequest()
            let handler = VNImageRequestHandler(cgImage: input.cgImage, options: [:])
            if (try? handler.perform([documentRequest])) != nil {
                didInspectDocument = true
            }

            guard documentRequest.results?.isEmpty == false else {
                return Result(
                    labels: labels,
                    didClassify: didClassify,
                    didInspectDocument: didInspectDocument
                )
            }

            labels.insert("document")
            let textRequest = VNRecognizeTextRequest()
            textRequest.recognitionLevel = .accurate
            textRequest.automaticallyDetectsLanguage = true
            textRequest.usesLanguageCorrection = false

            let textHandler = VNImageRequestHandler(cgImage: input.cgImage, options: [:])
            if (try? textHandler.perform([textRequest])) != nil {
                let recognizedText = (textRequest.results ?? [])
                    .compactMap { $0.topCandidates(1).first?.string }
                    .joined(separator: " ")
                    .lowercased()

                addDocumentLabels(from: recognizedText, to: &labels)
            }
        }

        return Result(
            labels: labels,
            didClassify: didClassify,
            didInspectDocument: didInspectDocument
        )
    }

    private static func addDocumentLabels(from text: String, to labels: inout Set<String>) {
        if containsAny(text, ["居民身份证", "公民身份号码", "identity card", "identification card"]) {
            labels.formUnion(["identity card", "id card"])
        }
        if containsAny(text, ["护照", "passport"]) {
            labels.insert("passport")
        }
        if containsAny(text, ["机动车驾驶证", "驾驶证", "driver license", "driving licence"]) {
            labels.formUnion(["driver license", "driving licence"])
        }
        if containsAny(text, ["发票", "invoice"]) {
            labels.insert("invoice")
        }
        if containsAny(text, ["收据", "receipt"]) {
            labels.insert("receipt")
        }
    }

    private static func containsAny(_ text: String, _ candidates: [String]) -> Bool {
        candidates.contains { text.localizedCaseInsensitiveContains($0) }
    }
}

private enum PhotoSearchWorker {
    static func analyze(
        _ job: PhotoSearchJob,
        targetDimension: CGFloat
    ) async -> PhotoSearchAnalysisOutcome {
        guard !Task.isCancelled,
              let image = await requestImage(
                forAssetIdentifier: job.identifier,
                targetDimension: targetDimension
              ),
              let cgImage = image.cgImage else {
            return PhotoSearchAnalysisOutcome(job: job, analysis: nil)
        }

        let analysis = PhotoSemanticSearchAnalyzer.analyze(
            PhotoSearchImageInput(cgImage: cgImage),
            classify: job.shouldClassify,
            inspectDocument: job.shouldInspectDocument
        )
        return PhotoSearchAnalysisOutcome(job: job, analysis: analysis)
    }

    private static func requestImage(
        forAssetIdentifier identifier: String,
        targetDimension: CGFloat
    ) async -> UIImage? {
        let assets = PHAsset.fetchAssets(withLocalIdentifiers: [identifier], options: nil)
        guard let asset = assets.firstObject else { return nil }

        return await withCheckedContinuation { continuation in
            let options = PHImageRequestOptions()
            options.deliveryMode = .fastFormat
            options.resizeMode = .fast
            // 搜索分析不主动下载 iCloud 原图，避免首次建立索引时消耗大量流量。
            options.isNetworkAccessAllowed = false

            PHImageManager.default().requestImage(
                for: asset,
                targetSize: CGSize(width: targetDimension, height: targetDimension),
                contentMode: .aspectFit,
                options: options
            ) { image, info in
                let isDegraded = info?[PHImageResultIsDegradedKey] as? Bool ?? false
                guard !isDegraded else { return }
                continuation.resume(returning: image)
            }
        }
    }
}

private enum VisionGroupDetector {
    /// VNFeaturePrintObservation 的距离阈值。0.18 过严，同场景连拍大多落在 0.2~0.35
    private static let similarityThreshold: Float = 0.32

    private struct Input: @unchecked Sendable {
        let photo: PhotoItem
        let cgImage: CGImage
    }

    static func detect(from photos: [PhotoItem]) async -> [PhotoGroup] {
        let inputs = photos.compactMap { photo -> Input? in
            guard !photo.isVideo, let cgImage = photo.image?.cgImage else { return nil }
            return Input(photo: photo, cgImage: cgImage)
        }

        guard inputs.count > 1 else { return [] }
        return await Task.detached(priority: .utility) {
            detectSynchronously(inputs)
        }.value
    }

    private static func detectSynchronously(_ inputs: [Input]) -> [PhotoGroup] {
        var exactBuckets: [Data: [Input]] = [:]
        for input in inputs {
            guard let signature = exactSignature(for: input) else { continue }
            exactBuckets[signature, default: []].append(input)
        }

        let duplicateBuckets = exactBuckets.values
            .filter { $0.count > 1 }
            .sorted { $0.count > $1.count }
        let duplicateIDs = Set(duplicateBuckets.flatMap { $0.map(\.photo.id) })
        let exactGroups = duplicateBuckets.map { bucket in
            let items = bucket.map(\.photo)
            return PhotoGroup(
                title: "完全相同",
                groupCount: 1,
                photoCount: items.count,
                symbol: "square.on.square.fill",
                tint: .tidyCyan,
                kind: .exactDuplicates,
                photos: items
            )
        }

        let blurryItems = inputs
            .filter {
                !duplicateIDs.contains($0.photo.id)
                    && $0.photo.tag != "截图"
                    && isLikelyBlurry($0.cgImage)
            }
            .map(\.photo)
        let blurryIDs = Set(blurryItems.map(\.id))
        let blurryGroups = blurryItems.isEmpty ? [] : [
            PhotoGroup(
                title: "可能模糊",
                groupCount: 1,
                photoCount: blurryItems.count,
                symbol: "camera.metering.unknown",
                tint: .tidyAmber,
                kind: .blurry,
                photos: blurryItems
            )
        ]

        var observations: [(Input, VNFeaturePrintObservation)] = []
        observations.reserveCapacity(inputs.count)

        for input in inputs where !duplicateIDs.contains(input.photo.id) && !blurryIDs.contains(input.photo.id) {
            let request = VNGenerateImageFeaturePrintRequest()
            let handler = VNImageRequestHandler(cgImage: input.cgImage, options: [:])
            guard (try? handler.perform([request])) != nil,
                  let observation = request.results?.first as? VNFeaturePrintObservation else {
                continue
            }
            observations.append((input, observation))
        }

        var buckets: [[Int]] = []
        for index in observations.indices {
            var matchedBucket: Int?

            for bucketIndex in buckets.indices {
                guard let representativeIndex = buckets[bucketIndex].first else { continue }
                var distance: Float = 0
                try? observations[index].1.computeDistance(
                    &distance,
                    to: observations[representativeIndex].1
                )

                if distance < similarityThreshold {
                    matchedBucket = bucketIndex
                    break
                }
            }

            if let matchedBucket {
                buckets[matchedBucket].append(index)
            } else {
                buckets.append([index])
            }
        }

        let similarGroups = buckets
            .filter { $0.count > 1 }
            .map { indexes in
                let items = indexes.map { observations[$0].0.photo }
                return PhotoGroup(
                    title: "视觉相似",
                    groupCount: 1,
                    photoCount: items.count,
                    symbol: "viewfinder.circle.fill",
                    tint: .tidyAccent,
                    kind: .similar,
                    photos: items
                )
            }

        return exactGroups + blurryGroups + similarGroups
    }

    private static func exactSignature(for input: Input) -> Data? {
        guard let providerData = input.cgImage.dataProvider?.data else { return nil }

        var width = UInt64(input.cgImage.width).bigEndian
        var height = UInt64(input.cgImage.height).bigEndian
        var hasher = SHA256()
        withUnsafeBytes(of: &width) { hasher.update(bufferPointer: $0) }
        withUnsafeBytes(of: &height) { hasher.update(bufferPointer: $0) }
        hasher.update(data: providerData as Data)
        return Data(hasher.finalize())
    }

    private static func isLikelyBlurry(_ image: CGImage) -> Bool {
        let width = 64
        let height = 64
        var pixels = [UInt8](repeating: 0, count: width * height)
        let rendered = pixels.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(
                data: buffer.baseAddress,
                width: width,
                height: height,
                bitsPerComponent: 8,
                bytesPerRow: width,
                space: CGColorSpaceCreateDeviceGray(),
                bitmapInfo: CGImageAlphaInfo.none.rawValue
            ) else { return false }

            context.interpolationQuality = .medium
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        guard rendered else { return false }

        var sum = 0.0
        var squaredSum = 0.0
        var sampleCount = 0.0
        for y in 1..<(height - 1) {
            for x in 1..<(width - 1) {
                let center = Int(pixels[y * width + x])
                let neighborSum = Int(pixels[(y - 1) * width + x])
                    + Int(pixels[(y + 1) * width + x])
                    + Int(pixels[y * width + x - 1])
                    + Int(pixels[y * width + x + 1])
                let laplacian = Double(neighborSum - center * 4)
                sum += laplacian
                squaredSum += laplacian * laplacian
                sampleCount += 1
            }
        }

        guard sampleCount > 0 else { return false }
        let mean = sum / sampleCount
        let variance = squaredSum / sampleCount - mean * mean
        return variance < 120
    }
}
