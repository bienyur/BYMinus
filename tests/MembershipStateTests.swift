// swiftc TidyAlbum/MembershipState.swift tests/MembershipStateTests.swift -o /tmp/minus-membership-tests
import Foundation

@main
enum MembershipStateTests {
    static func main() {
        var state = MembershipState()
        precondition(!state.shouldOfferUpgrade && !state.hasSyncedEntitlements)

        // SDK 初始化可能先收到临时匿名身份的免费缓存，不能据此展示升级入口。
        state.receiveEntitlement(isActive: false)
        precondition(state.tier == .unknown && !state.shouldOfferUpgrade)
        state.receiveEntitlement(isActive: true)
        precondition(state.tier == .unknown)

        state.confirmIdentity()
        precondition(!state.shouldOfferUpgrade && !state.hasSyncedEntitlements)
        state.receiveStreamEntitlement(isActive: false)
        precondition(!state.hasSyncedEntitlements && !state.shouldOfferUpgrade)
        state.receiveEntitlement(isActive: true)
        precondition(state.isPro && state.hasSyncedEntitlements && !state.shouldOfferUpgrade)

        // 杀掉重进时先回到未知，而不是免费；确认旧身份的权益后恢复会员。
        var relaunched = MembershipState()
        precondition(!relaunched.shouldOfferUpgrade)
        relaunched.receiveEntitlement(isActive: false)
        precondition(!relaunched.shouldOfferUpgrade)
        relaunched.confirmIdentity()
        relaunched.receiveEntitlement(isActive: true)
        precondition(relaunched == state && !relaunched.shouldOfferUpgrade)

        // 只有真实确认免费（包括权益到期）后才展示升级；重新购买后马上隐藏。
        relaunched.receiveEntitlement(isActive: false)
        precondition(!relaunched.isPro && relaunched.hasSyncedEntitlements && relaunched.shouldOfferUpgrade)
        relaunched.receiveEntitlement(isActive: true)
        precondition(relaunched.isPro && !relaunched.shouldOfferUpgrade)

        var free = MembershipState()
        free.confirmIdentity()
        free.receiveEntitlement(isActive: false)
        precondition(free.shouldOfferUpgrade && !free.isPro)

        // 网络查询失败后，迟到的有效会员缓存仍能恢复状态；之后的真实到期也可更新。
        var recovering = MembershipState()
        recovering.receiveStreamEntitlement(isActive: true)
        precondition(recovering.tier == .unknown)
        recovering.confirmIdentity()
        recovering.receiveStreamEntitlement(isActive: true)
        precondition(recovering.isPro && !recovering.shouldOfferUpgrade)
        recovering.receiveStreamEntitlement(isActive: false)
        precondition(recovering.shouldOfferUpgrade && !recovering.isPro)
        print("PASS: unknown/anonymous states never show upgrade, paid state survives relaunch restoration, confirmed free/expired state offers upgrade, new purchase hides upgrade")
    }
}
