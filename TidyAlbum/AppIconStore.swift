import Combine
import UIKit

@MainActor
final class AppIconStore: ObservableObject {
    @Published private(set) var current = AppIcon.current(named: UIApplication.shared.alternateIconName)
    @Published private(set) var changingTo: AppIcon?
    @Published var errorMessage: String?

    var supportsChanging: Bool { UIApplication.shared.supportsAlternateIcons }

    func refresh() {
        current = AppIcon.current(named: UIApplication.shared.alternateIconName)
    }

    func select(_ icon: AppIcon, isPro: Bool, organizedCount: Int) {
        guard changingTo == nil, icon != current else { return }
        guard icon.isUnlocked(isPro: isPro, organizedCount: organizedCount) else { return }
        guard supportsChanging else {
            errorMessage = L10n.text("当前设备暂不支持切换图标。")
            return
        }
        errorMessage = nil
        changingTo = icon
        UIApplication.shared.setAlternateIconName(icon.alternateIconName) { [weak self] error in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.changingTo = nil
                self.refresh()
                if error != nil {
                    self.errorMessage = L10n.text("暂时无法切换图标，请稍后重试。")
                }
            }
        }
    }
}
