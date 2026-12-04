import SwiftUI

/// 石墨主题：深底 + 电光柠檬。非 private，让 store 也能用同一套分类色
extension Color {
    /// 页面底色
    static let tidyBackground = Color(red: 0.067, green: 0.071, blue: 0.086)
    /// 卡片底色
    static let tidySurface = Color(red: 0.106, green: 0.114, blue: 0.133)
    /// 卡片之上再抬一层，用于选中态和次级色块
    static let tidyElevated = Color(red: 0.145, green: 0.157, blue: 0.180)
    /// 主文字
    static let tidyInk = Color(red: 0.945, green: 0.949, blue: 0.957)
    /// 次要文字
    static let tidyMuted = Color(red: 0.533, green: 0.557, blue: 0.596)
    /// 描边与分隔线
    static let tidyHairline = Color(red: 0.165, green: 0.176, blue: 0.204)
    /// 品牌主色
    static let tidyAccent = Color(red: 0.769, green: 0.937, blue: 0.290)
    /// 落在主色等亮色块上的文字，必须是深色
    static let tidyOnAccent = Color(red: 0.078, green: 0.082, blue: 0.098)
    /// 保留
    static let tidyKeep = Color(red: 0.482, green: 0.851, blue: 0.341)
    /// 删除
    static let tidyDanger = Color(red: 1.0, green: 0.353, blue: 0.373)
    /// 以下为分类辅助色，亮度都按深底调过
    static let tidyCyan = Color(red: 0.310, green: 0.847, blue: 0.910)
    static let tidyAmber = Color(red: 0.961, green: 0.698, blue: 0.239)
    static let tidyViolet = Color(red: 0.663, green: 0.545, blue: 1.0)
}
