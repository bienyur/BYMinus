import Photos
import SwiftUI

/// 首页预览轮播的合集类型。取图条件、标题和范围文案都由各自的 case 自己给出，
/// 首页只负责轮播，不需要知道每种合集是怎么筛出来的。
/// 首页只轮播「上次整理」（整个图库的队列，不在这里）、照片盲盒和最近新增三屏。
enum PhotoCollectionKind: Hashable {
    /// 照片盲盒：每天从没整理过的照片里随机抽一批，抽中的标识由 store 按天存好
    case blindBox(identifiers: [String])
    /// 最近 N 天新增
    case recentlyAdded(days: Int)
    /// 指定的某年某月，从整理进度页点月份进来。不参与首页轮播
    case month(year: Int, month: Int)

    /// 盲盒的 id 不带当天抽到的标识：首页轮播靠 id 认屏，换天重抽也还是同一屏
    var id: String {
        switch self {
        case .blindBox: "blindBox"
        case let .recentlyAdded(days): "recent-\(days)"
        case let .month(year, month): "month-\(year)-\(month)"
        }
    }

    /// 工程用中文原文当本地化 key，取用时仍需显式走 L10n。
    /// 指定月份直接给格式化好的日期，查表不命中会原样返回，同样能走 L10n
    var title: String {
        switch self {
        case .blindBox: "照片盲盒"
        case .recentlyAdded: "最近新增"
        case let .month(year, month): Self.monthTitle(year: year, month: month)
        }
    }

    var symbol: String {
        switch self {
        case .blindBox: "gift.fill"
        case .recentlyAdded: "clock.badge.checkmark"
        case .month: "calendar"
        }
    }

    /// 标题下那行范围说明。含日期，所以这里直接返回已经本地化好的成品文案。
    var scopeText: String {
        switch self {
        case .blindBox:
            return L10n.format("每天随机 %lld 张", PhotoLibraryStore.blindBoxSize)
        case let .recentlyAdded(days):
            return days <= 7 ? L10n.text("最近一周") : L10n.format("最近 %lld 天", days)
        case .month:
            return L10n.text("按拍摄时间")
        }
    }

    /// 是盲盒就不受免费额度限制：不管是不是会员，每天这一批都能整理、能删
    var isBlindBox: Bool {
        if case .blindBox = self { return true }
        return false
    }

    /// 这个合集的全部资产。盲盒按标识取，顺序由 store 按抽签顺序重排；其余按拍摄时间从新到旧。
    func fetchAssets() -> PHFetchResult<PHAsset>? {
        switch self {
        case let .blindBox(identifiers):
            guard !identifiers.isEmpty else { return nil }
            let options = PHFetchOptions()
            options.predicate = Self.mediaPredicate
            return PHAsset.fetchAssets(withLocalIdentifiers: identifiers, options: options)

        case let .recentlyAdded(days):
            guard let cutoff = Calendar.current.date(byAdding: .day, value: -days, to: Date()) else { return nil }
            return Self.fetch(matching: NSPredicate(format: "creationDate >= %@", cutoff as NSDate))

        case let .month(year, month):
            guard let start = Self.monthStart(year: year, month: month),
                  let range = Calendar.current.dateInterval(of: .month, for: start) else { return nil }
            return Self.fetch(matching: Self.predicate(in: range))
        }
    }

    // MARK: - 取图

    private static func baseOptions() -> PHFetchOptions {
        let options = PHFetchOptions()
        options.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]
        return options
    }

    /// 只要照片和视频，整理页处理不了其他类型
    private static var mediaPredicate: NSPredicate {
        NSPredicate(
            format: "mediaType IN %@",
            [PHAssetMediaType.image.rawValue, PHAssetMediaType.video.rawValue]
        )
    }

    private static func fetch(matching predicate: NSPredicate) -> PHFetchResult<PHAsset> {
        let options = baseOptions()
        options.predicate = NSCompoundPredicate(andPredicateWithSubpredicates: [mediaPredicate, predicate])
        return PHAsset.fetchAssets(with: options)
    }

    /// 和 store 归档月份用的是同一个 Calendar.current，进度页上的月份和这里取出来的照片对得上
    private static func monthStart(year: Int, month: Int) -> Date? {
        Calendar.current.date(from: DateComponents(year: year, month: month, day: 1))
    }

    private static func monthTitle(year: Int, month: Int) -> String {
        guard let date = monthStart(year: year, month: month) else { return "\(year)-\(month)" }
        return L10n.date(date, template: "yMMMM")
    }

    private static func predicate(in range: DateInterval) -> NSPredicate {
        NSPredicate(
            format: "creationDate >= %@ AND creationDate < %@",
            range.start as NSDate,
            range.end as NSDate
        )
    }
}

/// 首页一张预览卡的全部内容。`count` 只算还没做过决定的，和点进去的整理队列对得上。
/// 盲盒当天整理完时 count 为 0，卡片仍保留，告诉用户明天再来。
struct PhotoCollectionPreview: Identifiable {
    let kind: PhotoCollectionKind
    /// 卡片封面，从合集最前面几张里随机挑一张
    let cover: PhotoItem
    let count: Int

    var id: String { kind.id }
}
