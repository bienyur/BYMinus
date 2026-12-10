import Foundation

/// 未同步的会员状态不是免费版；先恢复购买身份，再接收该身份的权益。
struct MembershipState: Equatable, Sendable {
    enum Tier: Equatable, Sendable { case unknown, free, pro }

    private(set) var tier: Tier = .unknown
    private(set) var hasResolvedIdentity = false

    var isPro: Bool { tier == .pro }
    var hasSyncedEntitlements: Bool { tier != .unknown }
    var shouldOfferUpgrade: Bool { tier == .free }

    mutating func confirmIdentity() {
        hasResolvedIdentity = true
    }

    mutating func receiveEntitlement(isActive: Bool) {
        guard hasResolvedIdentity else { return }
        tier = isActive ? .pro : .free
    }

    /// 初始空缓存不能把未知状态定为免费；有效会员缓存则可在网络重试时恢复权益。
    mutating func receiveStreamEntitlement(isActive: Bool) {
        guard hasSyncedEntitlements || isActive else { return }
        receiveEntitlement(isActive: isActive)
    }
}
