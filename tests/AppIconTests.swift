// Standalone: swiftc TidyAlbum/AppIcon.swift tests/AppIconTests.swift -o /tmp/minus-app-icon-tests
import Foundation

@main
enum AppIconTests {
    static func main() {
        precondition(AppIcon.allCases.count == 7)
        precondition(Set(AppIcon.allCases.map(\.rawValue)).count == 7)
        precondition(Set(AppIcon.allCases.map(\.previewAssetName)).count == 7)
        precondition(AppIcon.graphite.alternateIconName == nil)
        precondition(AppIcon.current(named: nil) == .graphite)
        precondition(AppIcon.current(named: "unknown") == .graphite)
        precondition(AppIcon.graphite.isUnlocked(isPro: false, organizedCount: 0))

        for icon in AppIcon.allCases {
            precondition(AppIcon.current(named: icon.alternateIconName) == icon)
            if let required = icon.requiredOrganizedCount {
                precondition(!icon.isUnlocked(isPro: false, organizedCount: required - 1))
                precondition(!icon.isUnlocked(isPro: true, organizedCount: required - 1))
                precondition(icon.isUnlocked(isPro: false, organizedCount: required))
                precondition(icon.isUnlocked(isPro: false, organizedCount: required + 1))
            }
            if icon.isMemberExclusive {
                precondition(!icon.isUnlocked(isPro: false, organizedCount: 10_000))
                precondition(icon.isUnlocked(isPro: true, organizedCount: 0))
            }
        }
        precondition(AppIcon.mint.requiredOrganizedCount == 20)
        precondition(AppIcon.sunset.requiredOrganizedCount == 100)
        precondition(AppIcon.glacier.requiredOrganizedCount == 500)
        precondition(AppIcon.lava.requiredOrganizedCount == 2_000)
        precondition(AppIcon.cosmos.requiredOrganizedCount == 5_000)
        precondition(AppIcon.allCases.filter(\.isMemberExclusive) == [.aurora])

        let defaults = MemoryDefaults()
        let milestones = AppIconMilestones(defaults: defaults)
        precondition(milestones.highestOrganizedCount == 0)
        milestones.record(organizedCount: 19)
        precondition(!AppIcon.mint.isUnlocked(isPro: false, organizedCount: milestones.highestOrganizedCount))
        milestones.record(organizedCount: 20)
        milestones.record(organizedCount: 0)
        precondition(milestones.highestOrganizedCount == 20)
        precondition(AppIcon.mint.isUnlocked(isPro: false, organizedCount: milestones.highestOrganizedCount))

        // Previously recorded progress survives relaunches, undo, and external photo removals.
        let relaunched = AppIconMilestones(defaults: defaults)
        precondition(relaunched.highestOrganizedCount == 20)
        relaunched.record(organizedCount: 120)
        relaunched.record(organizedCount: 8)
        precondition(milestones.highestOrganizedCount == 120)
        precondition(AppIcon.sunset.isUnlocked(isPro: false, organizedCount: milestones.highestOrganizedCount))
        relaunched.record(organizedCount: 500)
        precondition(AppIcon.glacier.isUnlocked(isPro: false, organizedCount: milestones.highestOrganizedCount))
        relaunched.record(organizedCount: 2_000)
        precondition(AppIcon.lava.isUnlocked(isPro: false, organizedCount: milestones.highestOrganizedCount))
        precondition(!AppIcon.cosmos.isUnlocked(isPro: true, organizedCount: milestones.highestOrganizedCount))
        relaunched.record(organizedCount: 5_000)
        relaunched.record(organizedCount: 0)
        precondition(AppIcon.cosmos.isUnlocked(isPro: false, organizedCount: milestones.highestOrganizedCount))
        print("PASS: seven unique icon identities/previews, default restoration, Aurora-only Pro gate, exact 20/100/500/2000/5000 milestones for free and Pro, persistent unlock progress, undo/pruning retention")
    }
}

private final class MemoryDefaults: UserDefaults {
    private var values: [String: Int] = [:]
    override func integer(forKey key: String) -> Int { values[key] ?? 0 }
    override func set(_ value: Int, forKey key: String) { values[key] = value }
}
