import Foundation
import Photos

/// 按天或按月归档的一批照片。只存标识符，点开某一组时才真正加载缩略图
struct TimeBucket: Identifiable, Equatable, Sendable {
    let id: String
    /// 带年份的完整名字，用作图片列表的标题
    let label: String
    /// 上级已经交代了年月，列表行里只显示这一段
    let shortLabel: String
    let count: Int
    let assetIdentifiers: [String]
    /// 上一级的分桶键：天挂在月下面，月挂在年下面
    let parentID: String?

    /// 方块封面取这一组里最新的那张
    var coverIdentifier: String? { assetIdentifiers.first }
}

/// 归档时的中间态。资产是按拍摄时间倒序取出的，所以 key 首次出现的顺序就是从新到旧
private struct BucketAccumulator {
    private var order: [String] = []
    private var labels: [String: (full: String, short: String)] = [:]
    private var parents: [String: String?] = [:]
    private var identifiers: [String: [String]] = [:]

    mutating func add(
        _ identifier: String,
        key: String,
        parentID: String?,
        makeLabels: () -> (String, String)
    ) {
        if identifiers[key] == nil {
            order.append(key)
            labels[key] = makeLabels()
            parents[key] = parentID
        }
        identifiers[key, default: []].append(identifier)
    }

    var buckets: [TimeBucket] {
        order.compactMap { key in
            guard let ids = identifiers[key], let label = labels[key] else { return nil }
            return TimeBucket(
                id: key,
                label: label.full,
                shortLabel: label.short,
                count: ids.count,
                assetIdentifiers: ids,
                parentID: parents[key] ?? nil
            )
        }
    }
}

struct LibraryTimeSnapshot: Sendable {
    let days: [TimeBucket]
    let months: [TimeBucket]
    let years: [TimeBucket]
    let monthKeys: [String: String]
}

/// 后台归档使用独立格式化器，不访问 MainActor 上的图库状态。
enum PhotoLibraryTimeIndex {
    static func build(from assets: PHFetchResult<PHAsset>, locale: Locale) -> LibraryTimeSnapshot {
        var days = BucketAccumulator()
        var months = BucketAccumulator()
        var years = BucketAccumulator()
        var monthKeys: [String: String] = [:]
        monthKeys.reserveCapacity(assets.count)
        let calendar = Calendar.current
        let keyFormatter = DateFormatter()
        keyFormatter.dateFormat = "yyyy-MM-dd"
        var formatters: [String: DateFormatter] = [:]
        func label(_ date: Date, _ template: String) -> String {
            if let formatter = formatters[template] { return formatter.string(from: date) }
            let formatter = DateFormatter()
            formatter.locale = locale
            formatter.setLocalizedDateFormatFromTemplate(template)
            formatters[template] = formatter
            return formatter.string(from: date)
        }
        assets.enumerateObjects { asset, _, stop in
            guard !Task.isCancelled else { stop.pointee = true; return }
            guard let date = asset.creationDate else { return }
            let components = calendar.dateComponents([.year, .month], from: date)
            let monthID = "\(components.year ?? 0)-\(components.month ?? 0)"
            let yearID = "\(components.year ?? 0)"
            let identifier = asset.localIdentifier
            monthKeys[identifier] = monthID
            days.add(identifier, key: keyFormatter.string(from: date), parentID: monthID) {
                (label(date, "yMMMMd"), label(date, "MMMd"))
            }
            months.add(identifier, key: monthID, parentID: yearID) {
                (label(date, "yMMM"), label(date, "MMM"))
            }
            years.add(identifier, key: yearID, parentID: nil) {
                let title = label(date, "y")
                return (title, title)
            }
        }
        return LibraryTimeSnapshot(days: days.buckets, months: months.buckets, years: years.buckets, monthKeys: monthKeys)
    }
}
