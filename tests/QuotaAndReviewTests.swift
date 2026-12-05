// 独立运行：swiftc TidyAlbum/DeletionQuota.swift TidyAlbum/ReviewRequestGate.swift tests/QuotaAndReviewTests.swift -o /tmp/minus-quota-tests
import Foundation

@main
enum QuotaAndReviewTests {
    private struct Item {
        let id: Int
        let bytes: Int64
    }

    static func main() {
        checkKeptQuotaUsage()
        let items = (0..<80).map { Item(id: $0, bytes: 1_048_576) }
        let rewardQuota = OrganizeFreeQuota(remainingCount: 70, remainingBytes: 300 * 1_048_576)
        let allowed = rewardQuota.allowedItems(from: items, byteSize: \.bytes)
        precondition(allowed.map(\.id) == Array(0..<70))
        precondition(items.filter { item in !allowed.contains { $0.id == item.id } }.count == 10)

        // 以前已经删除的部分也占额度，奖励不是重置账本。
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
        // 删除、盲盒、奖励和延迟任务重复到达，共用同一份资格；重建对象也不会再请求。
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
        print("PASS: kept/deleted combined quota, undo/reclassification, late size resolution, blind-box exemption, persistence/migration/reset, partial deletion, 1,000 quota cases, unified review gate")
    }

    private static func checkKeptQuotaUsage() {
        let defaults = MemoryDefaults()
        var usage = KeptQuotaUsage(
            defaults: defaults,
            previouslyKeptIdentifiers: ["kept", "blind-box"],
            exemptIdentifiers: ["blind-box"]
        )
        precondition(usage.count == 1 && usage.totalBytes == 0)
        precondition(usage.unresolvedIdentifiers == ["kept"])
        usage.resolve(identifier: "kept", byteSize: 40)
        usage.record(identifier: "kept", byteSize: 0)
        precondition(usage.count == 1 && usage.totalBytes == 40)

        // 保留 1 项、已删除 2 项后，数量和体积都只剩一部分，可删除的项目据此裁剪。
        let combined = usage.remainingQuota(countLimit: 4, bytesLimit: 100, deletedCount: 2, deletedBytes: 30)
        precondition(combined.remainingCount == 1 && combined.remainingBytes == 30)
        precondition(combined.allowedItems(from: [Int64(40), 20, 10], byteSize: { $0 }) == [20])
        precondition(usage.remainingQuota(countLimit: 1, bytesLimit: 100, deletedCount: 0, deletedBytes: 0).remainingCount == 0)
        precondition(usage.remainingQuota(countLimit: 4, bytesLimit: 40, deletedCount: 0, deletedBytes: 0).remainingBytes == 0)

        usage.persist(to: defaults)
        let restored = KeptQuotaUsage(
            defaults: defaults,
            previouslyKeptIdentifiers: ["kept", "blind-box"],
            exemptIdentifiers: []
        )
        precondition(restored == usage) // 重启沿用账本，不把免额度盲盒补计进去。

        // 撤回或改判删除先返还保留额度，晚到的体积回填不能再扣；确认删除后总消耗不变。
        usage.remove(identifier: "kept")
        usage.resolve(identifier: "kept", byteSize: 40)
        precondition(usage.count == 0 && usage.totalBytes == 0)
        precondition(usage.remainingQuota(countLimit: 4, bytesLimit: 100, deletedCount: 3, deletedBytes: 70) == combined)

        usage.record(identifier: "unknown", byteSize: -1)
        precondition(usage.count == 1 && usage.totalBytes == 0)
        usage.resolve(identifier: "unknown", byteSize: -1)
        usage.resolve(identifier: "unknown", byteSize: 30)
        usage.resolve(identifier: "unknown", byteSize: 50)
        precondition(usage.totalBytes == 30)
        usage.replaceIdentifier("unknown", with: "compressed")
        usage.record(identifier: "compressed", byteSize: 20)
        precondition(usage.count == 1 && usage.totalBytes == 30)

        let exhausted = usage.remainingQuota(countLimit: 1, bytesLimit: 30, deletedCount: 0, deletedBytes: 0)
        let rewarded = usage.remainingQuota(countLimit: 51, bytesLimit: 230, deletedCount: 0, deletedBytes: 0)
        precondition(exhausted.remainingCount == 0 && exhausted.remainingBytes == 0)
        precondition(rewarded.remainingCount == 50 && rewarded.remainingBytes == 200)
        precondition(rewarded.countLimit! > exhausted.countLimit!)

        usage = KeptQuotaUsage()
        usage.persist(to: defaults)
        usage.resolve(identifier: "compressed", byteSize: 30)
        precondition(usage.count == 0)
        precondition(KeptQuotaUsage(defaults: defaults, previouslyKeptIdentifiers: ["kept"], exemptIdentifiers: []).count == 0)
    }
}

private final class MemoryDefaults: UserDefaults {
    private var values: [String: Any] = [:]
    override func bool(forKey defaultName: String) -> Bool { values[defaultName] as? Bool ?? false }
    override func dictionary(forKey defaultName: String) -> [String: Any]? { values[defaultName] as? [String: Any] }
    override func set(_ value: Bool, forKey defaultName: String) { values[defaultName] = value }
    override func set(_ value: Any?, forKey defaultName: String) { values[defaultName] = value }
    override func removeObject(forKey defaultName: String) { values[defaultName] = nil }
}
