import Photos

struct CompressionVideo: Identifiable, Sendable {
    let id: String
    let date: Date?
    let pixelWidth: Int
    let pixelHeight: Int
    let duration: TimeInterval

    var photo: PhotoItem {
        PhotoItem(
            title: "视频",
            detail: "",
            pixelWidth: pixelWidth,
            pixelHeight: pixelHeight,
            artwork: .imported,
            assetIdentifier: id,
            capturedAt: date,
            mediaType: .video,
            duration: duration
        )
    }

    var dimensions: CGSize { CGSize(width: pixelWidth, height: pixelHeight) }
}

enum VideoCompressionCatalog {
    enum TimeScope: String, CaseIterable, Identifiable {
        case all = "全部时间"
        case month = "最近一个月"
        case year = "最近一年"
        case older = "一年以前"

        var id: Self { self }

        func predicate(relativeTo now: Date, calendar: Calendar = .current) -> (Date?) -> Bool {
            switch self {
            case .all: return { _ in true }
            case .month, .year, .older:
                let component: Calendar.Component = self == .month ? .month : .year
                let cutoff = calendar.date(byAdding: component, value: -1, to: now) ?? now
                let before = self == .older
                return { date in date.map { before ? $0 < cutoff : $0 >= cutoff } ?? false }
            }
        }
    }

    enum SizeScope: Int64, CaseIterable, Identifiable {
        case all = 0
        case mb100 = 104_857_600
        case mb500 = 524_288_000
        case gb1 = 1_073_741_824

        var id: Self { self }
        var title: String {
            switch self {
            case .all: "全部大小"
            case .mb100: "100 MB 及以上"
            case .mb500: "500 MB 及以上"
            case .gb1: "1 GB 及以上"
            }
        }

        func includes(_ bytes: Int64?) -> Bool { self == .all || (bytes ?? 0) >= rawValue }
    }

    enum Order: String, CaseIterable, Identifiable {
        case latest = "最新优先"
        case oldest = "最早优先"
        case largest = "从大到小"
        case smallest = "从小到大"

        var id: Self { self }

        func sort(_ videos: [CompressionVideo], sizes: [String: Int64]) -> [CompressionVideo] {
            if self == .latest { return videos }
            return videos.sorted {
                let left = $0.date ?? .distantPast
                let right = $1.date ?? .distantPast
                switch self {
                case .largest, .smallest:
                    let unknown: Int64 = self == .largest ? -1 : .max
                    let first = sizes[$0.id] ?? unknown
                    let second = sizes[$1.id] ?? unknown
                    if first != second { return self == .largest ? first > second : first < second }
                    if left != right { return left > right }
                case .oldest:
                    if left != right {
                        return ($0.date ?? .distantFuture) < ($1.date ?? .distantFuture)
                    }
                case .latest:
                    if left != right { return left > right }
                }
                return $0.id < $1.id
            }
        }
    }

    enum Update: Sendable {
        case videos([CompressionVideo])
        case sizes([String: Int64])
    }

    static func updates() -> AsyncStream<Update> {
        AsyncStream { continuation in
            let work = Task.detached(priority: .userInitiated) {
                defer { continuation.finish() }
                let options = PHFetchOptions()
                options.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]
                let assets = PHAsset.fetchAssets(with: .video, options: options)
                let videos = (0..<assets.count).map { index in
                    let asset = assets.object(at: index)
                    return CompressionVideo(
                        id: asset.localIdentifier, date: asset.creationDate,
                        pixelWidth: asset.pixelWidth, pixelHeight: asset.pixelHeight, duration: asset.duration
                    )
                }
                continuation.yield(.videos(videos))

                var sizes: [String: Int64] = [:]
                for (index, video) in videos.enumerated() {
                    if Task.isCancelled { return }
                    sizes[video.id] = autoreleasepool {
                        AssetStorage.videoRenditionSize(of: assets.object(at: index))
                    }
                    if (index + 1).isMultiple(of: 128) {
                        continuation.yield(.sizes(sizes))
                        sizes.removeAll(keepingCapacity: true)
                    }
                }
                if !sizes.isEmpty { continuation.yield(.sizes(sizes)) }
            }
            continuation.onTermination = { _ in work.cancel() }
        }
    }
}
