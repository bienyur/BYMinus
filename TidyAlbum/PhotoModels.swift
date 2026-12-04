import Photos
import SwiftUI
import UIKit

struct PhotoItem: Identifiable {
    let id: String
    /// 拍摄日期
    private let originalTitle: String
    /// 拍摄时间 + 类型
    private let originalDetail: String
    let pixelWidth: Int
    let pixelHeight: Int
    /// 0 表示还未知，需要时再按 assetIdentifier 异步读取
    var byteSize: Int64
    /// 由后台的存储信息回填；导入的照片本来就在本机
    var isInCloud = false
    let artwork: ArtworkKind
    var image: UIImage?
    let tag: String
    let assetIdentifier: String?
    /// 拍摄时间，按天或按月归档时用它排序
    let capturedAt: Date?
    let mediaType: PHAssetMediaType
    let duration: TimeInterval
    /// 通过系统选择器导入、但尚未获图库访问的影片使用本地副本播放。
    let localVideoURL: URL?
    let motionKind: MotionPhotoKind
    /// 未获得整个图库访问时，保留选择器导入的原始动图，不能只存首帧 UIImage。
    let animatedImageData: Data?
    /// 选择器导入的照片离开导入流程后，可能只剩缩略图可用。
    let importedCaptureMetadata: PhotoCaptureMetadata?

    var isVideo: Bool { mediaType == .video }
    var durationText: String { VideoDuration.text(duration) }

    var title: String {
        guard let capturedAt else { return L10n.text(originalTitle) }
        return L10n.date(capturedAt, template: "yMMMMd")
    }

    var detail: String {
        guard let capturedAt else {
            if isVideo { return L10n.format("视频 · %@", durationText) }
            return L10n.text(originalDetail)
        }
        let kind = isVideo
            ? L10n.format("视频 · %@", durationText)
            : L10n.text(tag == "相册照片" ? "照片" : tag)
        return L10n.format("%@ · %@", L10n.time(capturedAt), kind)
    }

    var resolutionText: String {
        guard pixelWidth > 0, pixelHeight > 0 else { return "—" }
        return "\(pixelWidth) × \(pixelHeight)"
    }

    var pixelArea: Int {
        pixelWidth * pixelHeight
    }

    /// aspectFit 后画面的真实宽高比；尺寸未知时返回 nil
    var displayAspectRatio: CGFloat? {
        guard pixelWidth > 0, pixelHeight > 0 else { return nil }
        return CGFloat(pixelWidth) / CGFloat(pixelHeight)
    }

    init(
        title: String,
        detail: String,
        pixelWidth: Int,
        pixelHeight: Int,
        byteSize: Int64 = 0,
        artwork: ArtworkKind,
        image: UIImage? = nil,
        tag: String = "待整理",
        assetIdentifier: String? = nil,
        capturedAt: Date? = nil,
        mediaType: PHAssetMediaType = .image,
        duration: TimeInterval = 0,
        localVideoURL: URL? = nil,
        motionKind: MotionPhotoKind = .none,
        animatedImageData: Data? = nil,
        importedCaptureMetadata: PhotoCaptureMetadata? = nil
    ) {
        self.id = assetIdentifier ?? UUID().uuidString
        self.originalTitle = title
        self.originalDetail = detail
        self.pixelWidth = pixelWidth
        self.pixelHeight = pixelHeight
        self.byteSize = byteSize
        self.artwork = artwork
        self.image = image
        self.tag = tag
        self.assetIdentifier = assetIdentifier
        self.capturedAt = capturedAt
        self.mediaType = mediaType
        self.duration = duration
        self.localVideoURL = localVideoURL
        self.motionKind = motionKind
        self.animatedImageData = animatedImageData
        self.importedCaptureMetadata = importedCaptureMetadata
    }
}

enum ArtworkKind: CaseIterable {
    case bedroom
    case mountain
    case cafe
    case plant
    case city
    case food
    case screenshot
    case car
    case game
    case shipping
    case imported
}

enum PhotoGroupKind: Equatable {
    case screenshots
    case exactDuplicates
    case similar
    case bursts
    case blurry
    /// 按 PhotoKit 元数据划分的照片类型（实况、全景、HDR 等）
    case mediaKind

    /// 重复、相似、连拍这类方案要成组才有清理价值，只剩一张时应整组丢弃
    var minimumPhotoCount: Int {
        switch self {
        case .exactDuplicates, .similar, .bursts: 2
        case .screenshots, .blurry, .mediaKind: 1
        }
    }
}

struct PhotoGroup: Identifiable {
    let id = UUID()
    let title: String
    let groupCount: Int
    let photoCount: Int
    let symbol: String
    let tint: Color
    let kind: PhotoGroupKind
    var photos: [PhotoItem]

    /// 分组占用空间，逐张累加；照片大小尚未回填时为 0
    var byteSize: Int64 {
        photos.reduce(0) { $0 + $1.byteSize }
    }

    var hasCloudPhotos: Bool {
        photos.contains { $0.isInCloud }
    }

    /// 打开通用图片列表时的标题
    var listTitle: String {
        if kind == .exactDuplicates {
            return L10n.format("完全相同 · %@ 张", photoCount.formatted())
        }
        let unit = photos.allSatisfy(\.isVideo) ? L10n.text("段") : L10n.text("项")
        return "\(L10n.text(title)) \(photoCount.formatted()) \(unit)"
    }

    init(
        title: String,
        groupCount: Int,
        photoCount: Int,
        symbol: String,
        tint: Color,
        kind: PhotoGroupKind = .similar,
        photos: [PhotoItem]
    ) {
        self.title = title
        self.groupCount = groupCount
        self.photoCount = photoCount
        self.symbol = symbol
        self.tint = tint
        self.kind = kind
        self.photos = photos
    }
}
