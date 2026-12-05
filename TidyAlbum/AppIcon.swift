import Foundation

enum AppIcon: String, CaseIterable, Identifiable {
    case graphite = "AppIcon"
    case mint = "AppIconMint"
    case sunset = "AppIconSunset"
    case glacier = "AppIconGlacier"
    case aurora = "AppIconAurora"
    case lava = "AppIconLava"
    case cosmos = "AppIconCosmos"

    var id: String { rawValue }
    var alternateIconName: String? { self == .graphite ? nil : rawValue }
    var previewAssetName: String { "IconPreview" + (self == .graphite ? "Classic" : String(rawValue.dropFirst(7))) }

    var titleKey: String {
        switch self {
        case .graphite: "经典石墨"
        case .mint: "薄荷"
        case .sunset: "落日"
        case .glacier: "冰川"
        case .aurora: "极光"
        case .lava: "熔岩"
        case .cosmos: "星河"
        }
    }

    var requiredOrganizedCount: Int? {
        switch self {
        case .mint: 20
        case .sunset: 100
        case .glacier: 500
        case .lava: 2_000
        case .cosmos: 5_000
        default: nil
        }
    }

    var isMemberExclusive: Bool { self == .aurora }

    func isUnlocked(isPro: Bool, organizedCount: Int) -> Bool {
        if self == .graphite { return true }
        if isMemberExclusive { return isPro }
        return requiredOrganizedCount.map { organizedCount >= $0 } ?? false
    }

    static func current(named alternateName: String?) -> Self {
        alternateName.flatMap(Self.init(rawValue:)) ?? .graphite
    }
}

/// Milestones retain the highest recorded progress, so undoing or pruning assets never relocks rewards.
struct AppIconMilestones {
    static let storageKey = "tidyAlbum.appIcon.highestOrganizedCount"
    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) { self.defaults = defaults }

    var highestOrganizedCount: Int { max(0, defaults.integer(forKey: Self.storageKey)) }

    func record(organizedCount: Int) {
        guard organizedCount > highestOrganizedCount else { return }
        defaults.set(organizedCount, forKey: Self.storageKey)
    }
}
