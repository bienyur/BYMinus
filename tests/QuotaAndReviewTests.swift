// 独立运行：swiftc TidyAlbum/DeletionQuota.swift TidyAlbum/ReviewRequestGate.swift tests/QuotaAndReviewTests.swift -o /tmp/minus-quota-tests
import Foundation

@main
enum QuotaAndReviewTests {
    private struct Item {
        let id: Int
        let bytes: Int64
    }

    static func main() {
        checkDeletionOnlyQuota()
        checkLocalAllowanceMigration()
        checkQuotaUsageSummary()
        checkDeletionNotices()
        let items = (0..<80).map { Item(id: $0, bytes: 1_048_576) }
        let partialQuota = OrganizeFreeQuota(remainingCount: 70, remainingBytes: 300 * 1_048_576)
        let allowed = partialQuota.allowedItems(from: items, byteSize: \.bytes)
        precondition(allowed.map(\.id) == Array(0..<70))
        precondition(items.filter { item in !allowed.contains { $0.id == item.id } }.count == 10)

        // 以前已经删除的部分仍然占额度，部分删除不重置账本。
        precondition(OrganizeFreeQuota(remainingCount: 50, remainingBytes: 250 * 1_048_576)
            .allowedItems(from: items, byteSize: \.bytes).count == 50)

        let mixed = [Item(id: 0, bytes: 200), Item(id: 1, bytes: 60), Item(id: 2, bytes: 40), Item(id: 3, bytes: 1)]
        precondition(OrganizeFreeQuota(remainingCount: 3, remainingBytes: 100)
            .allowedItems(from: mixed, byteSize: \.bytes).map(\.id) == [1, 2])
        precondition(OrganizeFreeQuota(remainingCount: 1, remainingBytes: 1_000)
            .allowedItems(from: mixed, byteSize: \.bytes).map(\.id) == [0])
        for quota in [OrganizeFreeQuota(remainingCount: 0, remainingBytes: 100),
                      OrganizeFreeQuota(remainingCount: 10, remainingBytes: 0)] {
            precondition(quota.allowedItems(from: mixed, byteSize: \.bytes).isEmpty)
        }
        precondition(OrganizeFreeQuota(remainingCount: 3, remainingBytes: 100)
            .allowedItems(from: [Int64(0), -1, 100], byteSize: { $0 }) == [100])
        precondition(OrganizeFreeQuota(remainingCount: 2, remainingBytes: .max)
            .allowedItems(from: [Int64.max, 1], byteSize: { $0 }) == [.max])

        for seed in 0..<1_000 {
            let quota = OrganizeFreeQuota(remainingCount: seed % 21, remainingBytes: Int64(seed % 317))
            let candidates: [Item] = (0..<30).map { index in
                let value: Int = (seed * 31 + index * 17) % 401 - 2
                return Item(id: index, bytes: Int64(value))
            }
            let selected = quota.allowedItems(from: candidates, byteSize: \.bytes)
            precondition(selected.count <= quota.remainingCount)
            precondition(selected.allSatisfy { $0.bytes > 0 })
            precondition(selected.reduce(Int64(0)) { $0 + $1.bytes } <= quota.remainingBytes)
            precondition(selected.map(\.id) == selected.map(\.id).sorted())
        }

        let defaults = MemoryDefaults()
        let gate = ReviewRequestGate(defaults: defaults)
        precondition(!gate.hasRequestedReview)
        precondition(gate.consumeRequest())
        // 删除、盲盒和延迟任务重复到达，共用同一份资格；重建对象也不会再请求。
        for _ in 0..<8 {
            precondition(!gate.consumeRequest())
            precondition(!ReviewRequestGate(defaults: defaults).consumeRequest())
        }
        gate.reset()
        precondition(!gate.hasRequestedReview)
        precondition(gate.consumeRequest())

        for key in ["tidyAlbum.firstDeletionReviewScheduled", "tidyAlbum.blindBox.reviewRequested",
                    "tidyAlbum.quota.reviewRewardClaimed"] {
            let legacy = MemoryDefaults()
            legacy.set(true, forKey: key)
            let migrated = ReviewRequestGate(defaults: legacy)
            precondition(migrated.hasRequestedReview)
            precondition(!migrated.consumeRequest())
            legacy.removeObject(forKey: key)
            precondition(ReviewRequestGate(defaults: legacy).hasRequestedReview)
            migrated.reset()
            precondition(migrated.consumeRequest())
        }
        print("PASS: accurate used/total/pending quota display, deletion-only count/byte quota, no notices for keep-only sessions including exhausted quota, deletion threshold/size-resolution notices, preserved allowance migration, partial deletion, 1,000 quota cases, unified review gate")
    }

    private static func checkDeletionOnlyQuota() {
        let full = OrganizeFreeQuota.remaining(countLimit: 4, bytesLimit: 100, deletedCount: 0, deletedBytes: 0)
        precondition(full.remainingCount == 4 && full.remainingBytes == 100)

        // 额度只由成功删除的张数和体积决定，不再接收或扣除保留账本。
        let used = OrganizeFreeQuota.remaining(countLimit: 4, bytesLimit: 100, deletedCount: 2, deletedBytes: 30)
        precondition(used.remainingCount == 2 && used.remainingBytes == 70)
        precondition(used.allowedItems(from: [Int64(60), 50, 10], byteSize: { $0 }) == [60, 10])

        let countExhausted = OrganizeFreeQuota.remaining(countLimit: 4, bytesLimit: 100, deletedCount: 4, deletedBytes: 30)
        precondition(countExhausted.remainingCount == 0 && countExhausted.remainingBytes == 70)
        let bytesExhausted = OrganizeFreeQuota.remaining(countLimit: 4, bytesLimit: 100, deletedCount: 1, deletedBytes: 100)
        precondition(bytesExhausted.remainingCount == 3 && bytesExhausted.remainingBytes == 0)
        let overLimit = OrganizeFreeQuota.remaining(countLimit: 4, bytesLimit: 100, deletedCount: 8, deletedBytes: 200)
        precondition(overLimit.remainingCount == 0 && overLimit.remainingBytes == 0)
        precondition(OrganizeFreeQuota.remaining(countLimit: 4, bytesLimit: 100, deletedCount: -1, deletedBytes: -1) == full)

        // 历史已发放额度只改变本地上限，已成功删除的消耗继续保留。
        let preserved = OrganizeFreeQuota.remaining(countLimit: 54, bytesLimit: 300, deletedCount: 2, deletedBytes: 30)
        precondition(preserved.remainingCount == used.remainingCount + 50)
        precondition(preserved.remainingBytes == used.remainingBytes + 200)
    }

    private static func checkLocalAllowanceMigration() {
        let fresh = MemoryDefaults()
        precondition(FreeQuotaLimits.restored(defaults: fresh) == .standard)
        let review = ReviewRequestGate(defaults: fresh)
        precondition(review.consumeRequest())
        precondition(FreeQuotaLimits.restored(defaults: fresh) == .standard,
                     "Requesting a rating must never increase allowance")
        review.reset()
        precondition(FreeQuotaLimits.restored(defaults: fresh) == .standard)

        let existing = MemoryDefaults()
        let oldKey = "tidyAlbum.quota.reviewRewardClaimed"
        existing.set(true, forKey: oldKey)
        existing.set(17, forKey: "tidyAlbum.quota.deletedCount")
        let previousRequest = ReviewRequestGate(defaults: existing)
        precondition(previousRequest.hasRequestedReview)
        let preserved = FreeQuotaLimits.restored(defaults: existing)
        precondition(preserved.count == 70 && preserved.bytes == 300 * 1_024 * 1_024)
        precondition(!existing.bool(forKey: oldKey), "The obsolete flag must be removed on migration")
        precondition(existing.integer(forKey: "tidyAlbum.quota.deletedCount") == 17,
                     "Migration must preserve recorded usage")
        for _ in 0..<5 {
            precondition(FreeQuotaLimits.restored(defaults: existing) == preserved,
                         "Relaunching must not add allowance again")
        }
        previousRequest.reset()
        precondition(FreeQuotaLimits.restored(defaults: existing) == preserved,
                     "Rating history must be independent of preserved allowance")
        let remaining = OrganizeFreeQuota.remaining(
            countLimit: preserved.count, bytesLimit: preserved.bytes, deletedCount: 17, deletedBytes: 15
        )
        precondition(remaining.remainingCount == 53 && remaining.remainingBytes == preserved.bytes - 15)
#if DEBUG
        FreeQuotaLimits.reset(defaults: existing)
        precondition(FreeQuotaLimits.restored(defaults: existing) == .standard)
#endif
    }

    private static func checkQuotaUsageSummary() {
        let pending = DeletionQuotaUsage(
            countLimit: 20, bytesLimit: 100, usedCount: 0, usedBytes: 0,
            pending: .init(count: 20, bytes: 100)
        )
        // 待确认项目可以触发提前提醒，但不能伪装成已经消耗的额度。
        precondition(!pending.isExhausted)
        precondition(pending.usedCount == 0 && pending.usedBytes == 0)
        precondition(pending.pending.count == 20 && pending.pending.bytes == 100)
        precondition(DeletionQuotaUsage.Pending(count: 1, bytes: nil).bytes == nil)

        let countLimit = DeletionQuotaUsage(countLimit: 20, bytesLimit: 100, usedCount: 20, usedBytes: 60)
        precondition(countLimit.isExhausted && countLimit.hasReachedCountLimit && !countLimit.hasReachedBytesLimit)
        let bytesLimit = DeletionQuotaUsage(countLimit: 20, bytesLimit: 100, usedCount: 5, usedBytes: 100)
        precondition(bytesLimit.isExhausted && !bytesLimit.hasReachedCountLimit && bytesLimit.hasReachedBytesLimit)

        let preserved = DeletionQuotaUsage(countLimit: 70, bytesLimit: 300, usedCount: 20, usedBytes: 100)
        precondition(!preserved.isExhausted)
        precondition(preserved.countLimit == 70 && preserved.bytesLimit == 300)
        precondition(preserved.usedCount == 20 && preserved.usedBytes == 100)
        // 历史用量如果超过当前上限，也如实显示原值。
        let overLimit = DeletionQuotaUsage(countLimit: 20, bytesLimit: 100, usedCount: 25, usedBytes: 120)
        precondition(overLimit.isExhausted && overLimit.usedCount == 25 && overLimit.usedBytes == 120)
    }

    private static func checkDeletionNotices() {
        let quota = OrganizeFreeQuota(remainingCount: 20, remainingBytes: 100)
        for justMarkedDeletion in [false, true] {
            // 只保留照片时没有待删除项目，即使额度已耗尽也不显示额度提醒。
            for remaining in [quota,
                              OrganizeFreeQuota(remainingCount: 0, remainingBytes: 100),
                              OrganizeFreeQuota(remainingCount: 20, remainingBytes: 0),
                              OrganizeFreeQuota(remainingCount: 0, remainingBytes: 0)] {
                precondition(remaining.noticeForStagedDeletion(count: 0, bytes: 0, justMarkedDeletion: justMarkedDeletion) == nil)
            }
        }

        precondition(quota.noticeForStagedDeletion(count: 16, bytes: 10, justMarkedDeletion: true) == nil)
        precondition(quota.noticeForStagedDeletion(count: 17, bytes: 10, justMarkedDeletion: true) == .remainingCount(3))
        precondition(quota.noticeForStagedDeletion(count: 17, bytes: 10, justMarkedDeletion: false) == nil)
        precondition(quota.noticeForStagedDeletion(count: 20, bytes: 10, justMarkedDeletion: true) == .limitReached(exceeded: false))
        precondition(quota.noticeForStagedDeletion(count: 21, bytes: 10, justMarkedDeletion: true) == .limitReached(exceeded: true))

        // 删除项目的体积晚到时仍能提示空间上限；不依赖又做了一次删除手势。
        precondition(quota.noticeForStagedDeletion(count: 1, bytes: 100, justMarkedDeletion: false) == .limitReached(exceeded: false))
        precondition(quota.noticeForStagedDeletion(count: 1, bytes: 101, justMarkedDeletion: false) == .limitReached(exceeded: true))
        precondition(OrganizeFreeQuota(remainingCount: 0, remainingBytes: 100)
            .noticeForStagedDeletion(count: 1, bytes: 10, justMarkedDeletion: true) == .limitReached(exceeded: true))
    }
}

private final class MemoryDefaults: UserDefaults {
    private var values: [String: Any] = [:]
    override func bool(forKey defaultName: String) -> Bool { values[defaultName] as? Bool ?? false }
    override func integer(forKey defaultName: String) -> Int { values[defaultName] as? Int ?? 0 }
    override func dictionary(forKey defaultName: String) -> [String: Any]? { values[defaultName] as? [String: Any] }
    override func set(_ value: Bool, forKey defaultName: String) { values[defaultName] = value }
    override func set(_ value: Any?, forKey defaultName: String) { values[defaultName] = value }
    override func removeObject(forKey defaultName: String) { values[defaultName] = nil }
}
