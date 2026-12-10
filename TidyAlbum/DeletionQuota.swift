import Foundation

/// 新用户使用固定免费上限；已发放的历史额度仅在本地迁移一次。
struct FreeQuotaLimits: Equatable {
    let count: Int
    let bytes: Int64

    static let standard = Self(count: 20, bytes: 100 * 1_024 * 1_024)
    private static let preserved = Self(count: 70, bytes: 300 * 1_024 * 1_024)
    private static let preservedKey = "tidyAlbum.quota.preservedAllowance"
    private static let legacyKey = "tidyAlbum.quota.reviewRewardClaimed"

    static func restored(defaults: UserDefaults = .standard) -> Self {
        // 只保留升级前已经发放的额度，迁移后删除旧标记；当前版本没有发放入口。
        if defaults.bool(forKey: legacyKey) {
            defaults.set(true, forKey: preservedKey)
            defaults.removeObject(forKey: legacyKey)
        }
        return defaults.bool(forKey: preservedKey) ? preserved : standard
    }

#if DEBUG
    static func reset(defaults: UserDefaults = .standard) {
        defaults.removeObject(forKey: legacyKey)
        defaults.removeObject(forKey: preservedKey)
    }
#endif
}

/// 提示中的已用额度来自成功删除账本，待确认项目只单独展示。
struct DeletionQuotaUsage: Equatable {
    struct Pending: Equatable {
        let count: Int
        /// 体积尚未全部读取时为 nil，不能把未知大小显示成 0。
        let bytes: Int64?

        static let empty = Pending(count: 0, bytes: 0)
    }

    let countLimit: Int
    let bytesLimit: Int64
    let usedCount: Int
    let usedBytes: Int64
    var pending: Pending = .empty

    var hasReachedCountLimit: Bool { usedCount >= countLimit }
    var hasReachedBytesLimit: Bool { usedBytes >= bytesLimit }
    var isExhausted: Bool { hasReachedCountLimit || hasReachedBytesLimit }
}

/// 张数和体积必须同时落在剩余额度内。无法确定大小的项目暂留在待删除。
struct OrganizeFreeQuota: Equatable {
    let remainingCount: Int
    let remainingBytes: Int64

    enum DeletionNotice: Equatable {
        case limitReached(exceeded: Bool)
        case remainingCount(Int)
    }

    /// 只扣除已成功确认删除的项目；保留和未确认的待删除都不写入消耗账本。
    static func remaining(countLimit: Int, bytesLimit: Int64, deletedCount: Int, deletedBytes: Int64) -> Self {
        Self(
            remainingCount: max(countLimit - max(deletedCount, 0), 0),
            remainingBytes: max(bytesLimit - max(deletedBytes, 0), 0)
        )
    }

    /// 本轮待删除只用于提前提示。没有待删除项目时，额度耗尽也不影响保留操作。
    func noticeForStagedDeletion(count: Int, bytes: Int64, justMarkedDeletion: Bool) -> DeletionNotice? {
        guard count > 0 else { return nil }
        if count >= remainingCount || bytes >= remainingBytes {
            return .limitReached(exceeded: count > remainingCount || bytes > remainingBytes)
        }
        let left = remainingCount - count
        return justMarkedDeletion && left <= 3 ? .remainingCount(left) : nil
    }

    func allowedItems<Item>(from items: [Item], byteSize: (Item) -> Int64) -> [Item] {
        var countLeft = max(remainingCount, 0)
        var bytesLeft = max(remainingBytes, 0)
        var allowed: [Item] = []
        for item in items {
            guard countLeft > 0, bytesLeft > 0 else { break }
            let bytes = byteSize(item)
            guard bytes > 0, bytes <= bytesLeft else { continue }
            allowed.append(item)
            countLeft -= 1
            bytesLeft -= bytes
        }
        return allowed
    }
}
