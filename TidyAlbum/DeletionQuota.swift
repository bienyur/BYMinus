import Foundation

/// 张数和体积必须同时落在剩余额度内。无法确定大小的项目暂留在待删除。
struct OrganizeFreeQuota: Equatable {
    let remainingCount: Int
    let remainingBytes: Int64
    /// 区分奖励扩容和撤回返还，避免撤回时误提示「奖励到账」。
    var countLimit: Int? = nil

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

/// 保留项目按资产去重计费；撤回或改判删除时返还，确认删除后由删除账本接续。
struct KeptQuotaUsage: Equatable {
    private static let storageKey = "tidyAlbum.quota.keptBytesByIdentifier"
    private(set) var bytesByIdentifier: [String: Int64] = [:]

    init() {}

    init(defaults: UserDefaults, previouslyKeptIdentifiers: Set<String>, exemptIdentifiers: Set<String>) {
        if let saved = defaults.dictionary(forKey: Self.storageKey) {
            bytesByIdentifier = saved.compactMapValues { ($0 as? NSNumber)?.int64Value }
                .mapValues { max($0, 0) }
        } else {
            // 旧版本没有保留账本，先补张数，再异步读取体积；已知盲盒项目继续免计费。
            bytesByIdentifier = Dictionary(uniqueKeysWithValues:
                previouslyKeptIdentifiers.subtracting(exemptIdentifiers).map { ($0, 0) })
        }
    }

    var count: Int { bytesByIdentifier.count }
    var totalBytes: Int64 { bytesByIdentifier.values.reduce(0, +) }
    var unresolvedIdentifiers: [String] {
        bytesByIdentifier.compactMap { $0.value == 0 ? $0.key : nil }
    }

    mutating func record(identifier: String, byteSize: Int64) {
        bytesByIdentifier[identifier] = max(byteSize, bytesByIdentifier[identifier] ?? 0, 0)
    }

    mutating func remove(identifier: String) {
        bytesByIdentifier.removeValue(forKey: identifier)
    }

    mutating func resolve(identifier: String, byteSize: Int64) {
        // 异步结果不能把已撤回、已改判或重置掉的项目重新扣进账本。
        guard bytesByIdentifier[identifier] == 0, byteSize > 0 else { return }
        bytesByIdentifier[identifier] = byteSize
    }

    mutating func replaceIdentifier(_ originalID: String, with currentID: String) {
        guard let bytes = bytesByIdentifier.removeValue(forKey: originalID) else { return }
        record(identifier: currentID, byteSize: bytes)
    }

    func remainingQuota(countLimit: Int, bytesLimit: Int64, deletedCount: Int, deletedBytes: Int64) -> OrganizeFreeQuota {
        OrganizeFreeQuota(
            remainingCount: max(countLimit - deletedCount - count, 0),
            remainingBytes: max(bytesLimit - deletedBytes - totalBytes, 0),
            countLimit: countLimit
        )
    }

    func persist(to defaults: UserDefaults) {
        defaults.set(bytesByIdentifier, forKey: Self.storageKey)
    }
}
