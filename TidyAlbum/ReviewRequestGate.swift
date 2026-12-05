import Foundation

/// 所有评分场景共用一次请求资格；记录的是已请求，不代表用户实际提交了评分。
struct ReviewRequestGate {
    private static let requestedKey = "tidyAlbum.review.requested"
    private static let legacyKeys = [
        "tidyAlbum.firstDeletionReviewScheduled",
        "tidyAlbum.blindBox.reviewRequested",
        "tidyAlbum.quota.reviewRewardClaimed"
    ]
    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        // 升级前任一入口已经请求过，也沿用为已请求，避免更新后重复打扰。
        if Self.legacyKeys.contains(where: { defaults.bool(forKey: $0) }) {
            defaults.set(true, forKey: Self.requestedKey)
        }
    }

    var hasRequestedReview: Bool { defaults.bool(forKey: Self.requestedKey) }

    func consumeRequest() -> Bool {
        guard !hasRequestedReview else { return false }
        defaults.set(true, forKey: Self.requestedKey)
        return true
    }

    func reset() {
        defaults.removeObject(forKey: Self.requestedKey)
        for key in Self.legacyKeys {
            defaults.removeObject(forKey: key)
        }
    }
}
