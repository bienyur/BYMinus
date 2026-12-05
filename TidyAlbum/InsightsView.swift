import SwiftUI

// MARK: - 统计页

/// 统计页（整理战绩）。从上到下回答四个问题：
/// 1. 我腾出了多少空间、都是什么（空间卡，含待确认的提醒）
/// 2. 整个相册整理到哪了（进度构成卡，点进每月进度）
/// 3. 我最近有没有坚持（整理习惯：连续天数 + 17 周热力图）
/// 4. 每个月清理得怎么样、跟得上新增吗（月度柱状图，可点选月份）
/// 最后是勋章，突出「下一枚还差多少」，给继续整理一个近在眼前的目标。
struct InsightsView: View {
    @EnvironmentObject private var purchaseStore: PurchaseStore
    @EnvironmentObject private var remoteConfig: RemoteConfigStore
    @Binding var showSettings: Bool
    let progressTotalCount: Int
    let reviewedCount: Int
    let keptCount: Int
    let pendingCount: Int
    let deletedCount: Int
    let totalReleasedBytes: Int64
    let releasedBytesByKind: [ReleasedMediaKind: Int64]
    let currentMonthAddedCount: Int
    let monthlyReleases: [MonthlyRelease]
    let activity: OrganizeActivity
    let onOpenProgress: () -> Void
    let onOpenPending: () -> Void
    let onOpenPaywall: () -> Void

    var body: some View {
        ScrollView(showsIndicators: false) {
            VStack(spacing: 14) {
                header

                membershipEntry

                InsightsSpaceCard(
                    totalReleasedBytes: totalReleasedBytes,
                    releasedBytesByKind: releasedBytesByKind,
                    deletedCount: deletedCount,
                    currentMonthReleasedBytes: monthlyReleases.last?.bytes ?? 0,
                    pendingCount: pendingCount,
                    onOpenPending: onOpenPending
                )

                InsightsProgressCard(
                    totalCount: progressTotalCount,
                    reviewedCount: reviewedCount,
                    keptCount: keptCount,
                    pendingCount: pendingCount,
                    deletedCount: deletedCount,
                    onOpen: onOpenProgress
                )

                InsightsHabitCard(activity: activity)

                InsightsMonthlyCard(
                    releases: monthlyReleases,
                    currentMonthAddedCount: currentMonthAddedCount
                )

                InsightsAchievementCard(reviewedCount: reviewedCount)

                PrivacyFootnote()
            }
            .padding(.horizontal, 16)
            .padding(.top, 12)
            .padding(.bottom, 22)
        }
    }

    private var header: some View {
        HStack(alignment: .center) {
            Text(L10n.text("整理战绩"))
                .font(.system(size: 34, weight: .bold, design: .rounded))
                .foregroundStyle(Color.tidyInk)
                .accessibilityAddTraits(.isHeader)
            Spacer()
            Button { showSettings = true } label: {
                Image(systemName: "gearshape")
                    .font(.system(size: 19, weight: .semibold))
                    .foregroundStyle(Color.tidyInk)
                    .frame(width: 44, height: 44)
                    .background(Color.tidySurface, in: Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(L10n.text("设置"))
        }
        .padding(.horizontal, 2)
        .padding(.bottom, 4)
    }

    @ViewBuilder
    private var membershipEntry: some View {
        if remoteConfig.config.purchase.paywallEnabled && !purchaseStore.isPro {
            Button(action: onOpenPaywall) {
                HStack(spacing: 14) {
                    Image(systemName: "crown.fill")
                        .font(.system(size: 22, weight: .bold))
                        .frame(width: 46, height: 46)
                        .background(.black.opacity(0.12), in: Circle())

                    VStack(alignment: .leading, spacing: 4) {
                        Text(L10n.text("升级 Minus Pro"))
                            .font(.system(size: 18, weight: .bold, design: .rounded))
                        Text(L10n.text("解锁无限整理与清理"))
                            .font(.system(size: 13, weight: .medium, design: .rounded))
                            .opacity(0.72)
                    }
                    .fixedSize(horizontal: false, vertical: true)

                    Spacer(minLength: 0)

                    Image(systemName: "chevron.right")
                        .font(.system(size: 13, weight: .bold))
                        .frame(width: 30, height: 30)
                        .background(.black.opacity(0.10), in: Circle())
                }
                .foregroundStyle(Color.tidyOnAccent)
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(
                    LinearGradient(
                        colors: [Color.tidyAccent, Color.tidyKeep],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ),
                    in: RoundedRectangle(cornerRadius: 26, style: .continuous)
                )
            }
            .buttonStyle(.plain)
            .disabled(purchaseStore.isPurchasing)
            .accessibilityElement(children: .combine)
            .accessibilityHint(L10n.text("查看方案"))
        }
    }
}

// MARK: - 通用样式

/// 统计页卡片统一外观
private struct InsightsCard<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 0) { content }
            .padding(20)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.tidySurface, in: RoundedRectangle(cornerRadius: 26, style: .continuous))
    }
}

/// 卡片左上角的小标题，右侧可选放一个辅助信息
private struct InsightsCardTitle<Trailing: View>: View {
    let title: String
    @ViewBuilder var trailing: Trailing

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(L10n.text(title))
                .font(.system(size: 15, weight: .semibold, design: .rounded))
                .foregroundStyle(Color.tidyMuted)
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 8)
            trailing
        }
    }
}

extension InsightsCardTitle where Trailing == EmptyView {
    init(title: String) {
        self.init(title: title) { EmptyView() }
    }
}

/// 色点 + 名称 + 数值的图例，空间构成和进度构成共用
private struct InsightsLegendItem: View {
    let color: Color
    let title: String
    let value: String
    var isHollow = false

    var body: some View {
        HStack(spacing: 7) {
            Group {
                if isHollow {
                    Circle().strokeBorder(Color.tidyMuted.opacity(0.6), lineWidth: 1.5)
                } else {
                    Circle().fill(color)
                }
            }
            .frame(width: 8, height: 8)
            Text(title)
                .foregroundStyle(Color.tidyMuted)
                .lineLimit(1)
            Spacer(minLength: 4)
            Text(value)
                .foregroundStyle(Color.tidyInk)
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .font(.system(size: 13, weight: .semibold, design: .rounded))
        .accessibilityElement(children: .combine)
    }
}

/// 一根按比例分段的横条。段之间留 2pt 缝，太小的段至少露出一点，免得「有但看不见」
private struct InsightsSegmentedBar: View {
    struct Segment: Identifiable {
        let id: String
        let value: Double
        let color: Color
    }

    let segments: [Segment]
    var height: CGFloat = 12
    /// 没有任何数据时整条画成底色
    var trackColor: Color = .tidyHairline

    var body: some View {
        GeometryReader { proxy in
            let visible = segments.filter { $0.value > 0 }
            let total = visible.reduce(0) { $0 + $1.value }
            let gaps = CGFloat(max(visible.count - 1, 0)) * 2
            let usable = max(proxy.size.width - gaps, 0)

            HStack(spacing: 2) {
                if total > 0 {
                    ForEach(visible) { segment in
                        segment.color
                            .frame(width: max(usable * CGFloat(segment.value / total), 3))
                    }
                } else {
                    trackColor
                }
            }
            .frame(width: proxy.size.width, alignment: .leading)
            .clipShape(Capsule())
        }
        .frame(height: height)
    }
}

// MARK: - 1. 空间

private struct InsightsSpaceCard: View {
    let totalReleasedBytes: Int64
    let releasedBytesByKind: [ReleasedMediaKind: Int64]
    let deletedCount: Int
    let currentMonthReleasedBytes: Int64
    let pendingCount: Int
    let onOpenPending: () -> Void

    private var kinds: [ReleasedMediaKind] {
        ReleasedMediaKind.allCases.filter { (releasedBytesByKind[$0] ?? 0) > 0 }
    }

    var body: some View {
        InsightsCard {
            InsightsCardTitle(title: "累计腾出空间") {
                Image(systemName: "sparkles")
                    .font(.system(size: 15, weight: .bold))
                    .foregroundStyle(Color.tidyAccent)
            }

            if totalReleasedBytes > 0 {
                Text(ByteSizeText.full(totalReleasedBytes))
                    .font(.system(size: 52, weight: .bold, design: .rounded))
                    .foregroundStyle(Color.tidyAccent)
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                    .padding(.top, 6)

                Text(subtitle)
                    .font(.system(size: 14, weight: .medium, design: .rounded))
                    .foregroundStyle(Color.tidyMuted)
                    .padding(.top, 2)

                InsightsSegmentedBar(
                    segments: kinds.map {
                        .init(id: $0.rawValue, value: Double(releasedBytesByKind[$0] ?? 0), color: $0.chartColor)
                    },
                    height: 10
                )
                .padding(.top, 18)
                .accessibilityHidden(true)

                // 两列图例，类型多了也不会挤成一行
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 18), GridItem(.flexible(), spacing: 18)], spacing: 10) {
                    ForEach(kinds) { kind in
                        InsightsLegendItem(
                            color: kind.chartColor,
                            title: kind.chartTitle,
                            value: ByteSizeText.full(releasedBytesByKind[kind] ?? 0)
                        )
                    }
                }
                .padding(.top, 14)
            } else {
                // 还没真正删过：大数字没意义，换成一句说明，告诉用户这里什么时候会有数
                VStack(alignment: .leading, spacing: 6) {
                    Text(L10n.text("还没有腾出空间"))
                        .font(.system(size: 26, weight: .bold, design: .rounded))
                        .foregroundStyle(Color.tidyInk)
                    Text(L10n.text("在「待删除」里确认删除后，释放的空间会累计在这里"))
                        .font(.system(size: 14, weight: .medium, design: .rounded))
                        .foregroundStyle(Color.tidyMuted)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.top, 8)
            }

            if pendingCount > 0 {
                pendingReminder
                    .padding(.top, 18)
            }
        }
    }

    private var subtitle: String {
        var text = L10n.format("已删除 %@ 项", deletedCount.formatted())
        if currentMonthReleasedBytes > 0 {
            text += " · " + L10n.format("本月 %@", ByteSizeText.full(currentMonthReleasedBytes))
        }
        return text
    }

    /// 待删除还没确认 = 空间还没真正腾出来，这是统计页上唯一需要用户马上处理的事，做成可点的提示条
    private var pendingReminder: some View {
        Button(action: onOpenPending) {
            HStack(spacing: 12) {
                Image(systemName: "trash.fill")
                    .font(.system(size: 15, weight: .bold))
                    .foregroundStyle(Color.tidyAmber)
                    .frame(width: 36, height: 36)
                    .background(Color.tidyAmber.opacity(0.14), in: Circle())
                VStack(alignment: .leading, spacing: 2) {
                    Text(L10n.format("还有 %@ 项待删除未确认", pendingCount.formatted()))
                        .font(.system(size: 14, weight: .bold, design: .rounded))
                        .foregroundStyle(Color.tidyInk)
                    Text(L10n.text("确认后才会真正释放空间"))
                        .font(.system(size: 12, weight: .medium, design: .rounded))
                        .foregroundStyle(Color.tidyMuted)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(Color.tidyMuted)
            }
            .padding(12)
            .background(Color.tidyElevated, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
        .buttonStyle(InsightsPressStyle())
        .accessibilityHint(L10n.text("前往待删除"))
    }
}

// MARK: - 2. 整理进度

private struct InsightsProgressCard: View {
    let totalCount: Int
    let reviewedCount: Int
    let keptCount: Int
    let pendingCount: Int
    let deletedCount: Int
    let onOpen: () -> Void

    private var remainingCount: Int { max(totalCount - reviewedCount, 0) }

    private var fraction: Double {
        guard totalCount > 0 else { return 0 }
        return min(max(Double(reviewedCount) / Double(totalCount), 0), 1)
    }

    var body: some View {
        Button(action: onOpen) {
            InsightsCard {
                InsightsCardTitle(title: "整理进度") {
                    HStack(spacing: 3) {
                        Text(L10n.text("每月进度"))
                        Image(systemName: "chevron.right")
                            .font(.system(size: 11, weight: .bold))
                    }
                    .font(.system(size: 13, weight: .semibold, design: .rounded))
                    .foregroundStyle(Color.tidyAccent)
                }

                if totalCount > 0 {
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        Text("\(OrganizeProgressFormat.percent(fraction))%")
                            .font(.system(size: 44, weight: .bold, design: .rounded))
                            .foregroundStyle(Color.tidyInk)
                            .monospacedDigit()
                        Text(L10n.format("已整理 %@ / %@", reviewedCount.formatted(), totalCount.formatted()))
                            .font(.system(size: 14, weight: .medium, design: .rounded))
                            .foregroundStyle(Color.tidyMuted)
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                    }
                    .padding(.top, 6)

                    // 一根条看清整个相册的构成：保留、待删除、已删除、还没看
                    InsightsSegmentedBar(
                        segments: [
                            .init(id: "kept", value: Double(keptCount), color: .tidyKeep),
                            .init(id: "pending", value: Double(pendingCount), color: .tidyAmber),
                            .init(id: "deleted", value: Double(deletedCount), color: .tidyDanger),
                            .init(id: "remaining", value: Double(remainingCount), color: .tidyHairline)
                        ],
                        height: 12
                    )
                    .padding(.top, 14)
                    .accessibilityHidden(true)

                    LazyVGrid(columns: [GridItem(.flexible(), spacing: 18), GridItem(.flexible(), spacing: 18)], spacing: 10) {
                        InsightsLegendItem(color: .tidyKeep, title: L10n.text("保留"), value: keptCount.formatted())
                        InsightsLegendItem(color: .tidyAmber, title: L10n.text("待删除"), value: pendingCount.formatted())
                        InsightsLegendItem(color: .tidyDanger, title: L10n.text("已删除"), value: deletedCount.formatted())
                        InsightsLegendItem(color: .tidyHairline, title: L10n.text("未整理"), value: remainingCount.formatted(), isHollow: true)
                    }
                    .padding(.top, 14)
                } else {
                    Text(L10n.text("正在统计相册…"))
                        .font(.system(size: 15, weight: .medium, design: .rounded))
                        .foregroundStyle(Color.tidyMuted)
                        .padding(.top, 10)
                }
            }
        }
        .buttonStyle(InsightsPressStyle())
        .disabled(totalCount == 0)
        .accessibilityHint(L10n.text("查看每个月的整理进度"))
    }
}

// MARK: - 3. 整理习惯

private struct InsightsHabitCard: View {
    let activity: OrganizeActivity

    /// 点热力图某一格后显示那天的数字；没选时显示图例
    @State private var selectedDayID: String?

    private var selectedDay: OrganizeActivity.Day? {
        activity.days.first { $0.id == selectedDayID }
    }

    /// 7 个一列切成周
    private var weeks: [[OrganizeActivity.Day]] {
        stride(from: 0, to: activity.days.count, by: 7).map { Array(activity.days[$0..<min($0 + 7, activity.days.count)]) }
    }

    var body: some View {
        InsightsCard {
            InsightsCardTitle(title: "整理习惯")

            HStack(alignment: .center, spacing: 14) {
                Image(systemName: "flame.fill")
                    .font(.system(size: 22, weight: .bold))
                    .foregroundStyle(activity.streak > 0 ? Color.tidyAmber : Color.tidyMuted)
                    .frame(width: 48, height: 48)
                    .background((activity.streak > 0 ? Color.tidyAmber : Color.tidyMuted).opacity(0.14), in: Circle())

                VStack(alignment: .leading, spacing: 2) {
                    HStack(alignment: .firstTextBaseline, spacing: 4) {
                        Text(activity.streak.formatted())
                            .font(.system(size: 30, weight: .bold, design: .rounded))
                            .foregroundStyle(Color.tidyInk)
                            .monospacedDigit()
                        Text(L10n.text("天连续整理"))
                            .font(.system(size: 14, weight: .semibold, design: .rounded))
                            .foregroundStyle(Color.tidyMuted)
                    }
                    Text(streakMessage)
                        .font(.system(size: 13, weight: .medium, design: .rounded))
                        .foregroundStyle(Color.tidyMuted)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
            }
            .padding(.top, 12)
            .accessibilityElement(children: .combine)

            HStack(spacing: 0) {
                habitStat(value: activity.todayCount, label: "今天")
                Divider().frame(height: 30).overlay(Color.tidyHairline)
                habitStat(value: activity.lastSevenDaysCount, label: "近 7 天")
                Divider().frame(height: 30).overlay(Color.tidyHairline)
                habitStat(value: activity.bestDayCount, label: "单日最多")
            }
            .padding(.vertical, 10)
            .background(Color.tidyBackground.opacity(0.6), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .padding(.top, 14)

            heatmap
                .padding(.top, 16)

            heatmapFooter
                .padding(.top, 10)
        }
    }

    private var streakMessage: String {
        if activity.streak == 0 {
            return L10n.text("今天整理几张，就能开始连续记录")
        }
        if activity.todayCount == 0 {
            return L10n.text("今天还没整理，整理一张就能续上")
        }
        return L10n.text("今天已打卡，明天继续")
    }

    private func habitStat(value: Int, label: String) -> some View {
        VStack(spacing: 2) {
            Text(value.formatted())
                .font(.system(size: 18, weight: .bold, design: .rounded))
                .foregroundStyle(Color.tidyInk)
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            Text(L10n.text(label))
                .font(.system(size: 11, weight: .medium, design: .rounded))
                .foregroundStyle(Color.tidyMuted)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
    }

    /// 每列一周，从上到下是一周的七天；最右边一列是本周。格子跟着卡片宽度自适应成正方形
    private var heatmap: some View {
        HStack(alignment: .top, spacing: 3) {
            ForEach(weeks.indices, id: \.self) { index in
                VStack(spacing: 3) {
                    ForEach(weeks[index]) { day in
                        heatCell(day)
                    }
                }
                .frame(maxWidth: .infinity)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(L10n.text("整理热力图"))
        .accessibilityValue(
            L10n.format("最近 %lld 周有 %lld 天整理过", OrganizeActivity.weekCount,
                        activity.days.filter { $0.count > 0 }.count)
        )
    }

    private func heatCell(_ day: OrganizeActivity.Day) -> some View {
        let isSelected = day.id == selectedDayID
        return RoundedRectangle(cornerRadius: 3, style: .continuous)
            .fill(day.isFuture ? Color.clear : heatColor(for: day.count))
            .overlay {
                RoundedRectangle(cornerRadius: 3, style: .continuous)
                    .strokeBorder(isSelected ? Color.tidyInk : .clear, lineWidth: 1.5)
            }
            .aspectRatio(1, contentMode: .fit)
            .contentShape(Rectangle())
            .onTapGesture {
                guard !day.isFuture else { return }
                withAnimation(.easeOut(duration: 0.15)) {
                    selectedDayID = isSelected ? nil : day.id
                }
                UISelectionFeedbackGenerator().selectionChanged()
            }
    }

    /// 固定档位而不是按最大值归一，免得某天整理了一千张之后其他日子全变成最浅色
    private func heatColor(for count: Int) -> Color {
        switch count {
        case 0: Color.tidyHairline
        case 1..<20: Color.tidyAccent.opacity(0.28)
        case 20..<60: Color.tidyAccent.opacity(0.5)
        case 60..<150: Color.tidyAccent.opacity(0.75)
        default: Color.tidyAccent
        }
    }

    private var heatmapFooter: some View {
        HStack(spacing: 6) {
            if let selectedDay {
                Text(L10n.date(selectedDay.date, template: "MMMd EEE"))
                    .foregroundStyle(Color.tidyInk)
                Text(
                    selectedDay.count > 0
                        ? L10n.format("整理了 %@ 张", selectedDay.count.formatted())
                        : L10n.text("这天没有整理")
                )
                .foregroundStyle(Color.tidyMuted)
                Spacer(minLength: 0)
            } else {
                Text(L10n.format("%lld 周前", OrganizeActivity.weekCount - 1))
                    .foregroundStyle(Color.tidyMuted)
                Spacer(minLength: 0)
                Text(L10n.text("少"))
                    .foregroundStyle(Color.tidyMuted)
                ForEach([0, 10, 40, 100, 200], id: \.self) { value in
                    RoundedRectangle(cornerRadius: 2, style: .continuous)
                        .fill(heatColor(for: value))
                        .frame(width: 10, height: 10)
                }
                Text(L10n.text("多"))
                    .foregroundStyle(Color.tidyMuted)
            }
        }
        .font(.system(size: 12, weight: .semibold, design: .rounded))
        .frame(height: 16)
        .accessibilityHidden(selectedDay == nil)
    }
}

// MARK: - 4. 每月清理

private struct InsightsMonthlyCard: View {
    let releases: [MonthlyRelease]
    let currentMonthAddedCount: Int

    /// 默认选中本月（最后一个）
    @State private var selectedID: String?

    private var selected: MonthlyRelease? {
        releases.first { $0.id == selectedID } ?? releases.last
    }

    private var maxBytes: Int64 {
        max(releases.map(\.bytes).max() ?? 0, 1)
    }

    private static let chartHeight: CGFloat = 110

    var body: some View {
        InsightsCard {
            InsightsCardTitle(title: "每月清理") {
                // 柱子能点，告诉用户怎么用
                Text(L10n.text("点柱子看详情"))
                    .font(.system(size: 12, weight: .medium, design: .rounded))
                    .foregroundStyle(Color.tidyMuted.opacity(0.8))
            }

            if let selected {
                selectedSummary(selected)
                    .padding(.top, 8)
            }

            chart
                .padding(.top, 16)

            balanceRow
                .padding(.top, 16)
        }
    }

    private func selectedSummary(_ release: MonthlyRelease) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(ByteSizeText.full(release.bytes))
                    .font(.system(size: 30, weight: .bold, design: .rounded))
                    .foregroundStyle(Color.tidyInk)
                    .monospacedDigit()
                Text(L10n.format("%@ · 删除 %@ 项", release.label, release.deletedCount.formatted()))
                    .font(.system(size: 13, weight: .semibold, design: .rounded))
                    .foregroundStyle(Color.tidyMuted)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            // 选中月份的类型明细，只列有数的
            let kinds = ReleasedMediaKind.allCases.filter { release.bytes(for: $0) > 0 }
            if !kinds.isEmpty {
                HStack(spacing: 12) {
                    ForEach(kinds) { kind in
                        HStack(spacing: 5) {
                            Circle().fill(kind.chartColor).frame(width: 7, height: 7)
                            Text("\(kind.chartTitle) \(ByteSizeText.compact(release.bytes(for: kind)))")
                                .lineLimit(1)
                        }
                    }
                }
                .font(.system(size: 12, weight: .semibold, design: .rounded))
                .foregroundStyle(Color.tidyMuted)
            }
        }
        .animation(.easeOut(duration: 0.15), value: release.id)
        .accessibilityElement(children: .combine)
    }

    private var chart: some View {
        HStack(alignment: .bottom, spacing: 10) {
            ForEach(releases) { release in
                let isSelected = release.id == selected?.id
                Button {
                    withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) {
                        selectedID = release.id
                    }
                    UISelectionFeedbackGenerator().selectionChanged()
                } label: {
                    VStack(spacing: 8) {
                        // 柱子底下垫一层浅色满高轨道，没数据的月份也有点击目标
                        ZStack(alignment: .bottom) {
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .fill(Color.tidyBackground.opacity(isSelected ? 0.9 : 0.5))
                            InsightsStackedBar(release: release)
                                .frame(height: barHeight(for: release.bytes))
                                .opacity(isSelected ? 1 : 0.55)
                        }
                        .frame(height: Self.chartHeight)

                        Text(release.label)
                            .font(.system(size: 12, weight: isSelected ? .bold : .semibold, design: .rounded))
                            .foregroundStyle(isSelected ? Color.tidyInk : Color.tidyMuted)
                            .lineLimit(1)
                            .minimumScaleFactor(0.7)
                    }
                    .frame(maxWidth: .infinity)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(release.accessibilityBreakdown)
                .accessibilityAddTraits(isSelected ? .isSelected : [])
            }
        }
    }

    private func barHeight(for bytes: Int64) -> CGFloat {
        guard bytes > 0 else { return 0 }
        return max(6, Self.chartHeight * CGFloat(bytes) / CGFloat(maxBytes))
    }

    /// 本月新增 vs 本月清理：一句话告诉用户相册是在变轻还是变重
    private var balanceRow: some View {
        let cleaned = releases.last?.deletedCount ?? 0
        let difference = cleaned - currentMonthAddedCount
        let isLighter = difference >= 0

        return HStack(spacing: 12) {
            Image(systemName: isLighter ? "arrow.down.right" : "arrow.up.right")
                .font(.system(size: 14, weight: .bold))
                .foregroundStyle(isLighter ? Color.tidyKeep : Color.tidyAmber)
                .frame(width: 34, height: 34)
                .background((isLighter ? Color.tidyKeep : Color.tidyAmber).opacity(0.14), in: Circle())

            VStack(alignment: .leading, spacing: 2) {
                Text(L10n.format("本月新增 %@ · 清理 %@", currentMonthAddedCount.formatted(), cleaned.formatted()))
                    .font(.system(size: 14, weight: .bold, design: .rounded))
                    .foregroundStyle(Color.tidyInk)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                Text(
                    currentMonthAddedCount == 0 && cleaned == 0
                        ? L10n.text("这个月还没有新增和清理")
                        : (isLighter
                            ? L10n.text("清理跟上了新增，相册在变轻")
                            : L10n.format("新增比清理多 %@ 项", (-difference).formatted()))
                )
                .font(.system(size: 12, weight: .medium, design: .rounded))
                .foregroundStyle(Color.tidyMuted)
            }
            Spacer(minLength: 0)
        }
        .padding(12)
        .background(Color.tidyElevated, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .accessibilityElement(children: .combine)
    }
}

/// 按媒体类型分段的竖向柱子，体积大的类型占更高的段
private struct InsightsStackedBar: View {
    let release: MonthlyRelease

    private var visibleKinds: [ReleasedMediaKind] {
        ReleasedMediaKind.allCases.filter { release.bytes(for: $0) > 0 }
    }

    var body: some View {
        GeometryReader { proxy in
            VStack(spacing: 1) {
                ForEach(visibleKinds) { kind in
                    kind.chartColor
                        .frame(
                            height: max(
                                1,
                                (proxy.size.height - CGFloat(max(visibleKinds.count - 1, 0)))
                                    * CGFloat(release.bytes(for: kind)) / CGFloat(max(release.bytes, 1))
                            )
                        )
                }
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
    }
}

// MARK: - 5. 勋章

/// 勋章的唯一定义来源，解锁门槛按已整理张数
private struct Achievement: Identifiable {
    let threshold: Int
    let symbol: String
    let title: String
    let tint: Color

    var id: Int { threshold }

    static let all: [Achievement] = [
        Achievement(threshold: 1, symbol: "drop.fill", title: "破冰", tint: .tidyAccent),
        Achievement(threshold: 10, symbol: "sparkles", title: "小试身手", tint: .tidyCyan),
        Achievement(threshold: 50, symbol: "leaf.fill", title: "渐入佳境", tint: .tidyKeep),
        Achievement(threshold: 100, symbol: "rosette", title: "百张挑战", tint: .tidyDanger),
        Achievement(threshold: 500, symbol: "flame.fill", title: "五百精选", tint: .tidyAmber),
        Achievement(threshold: 1_000, symbol: "star.fill", title: "千张达人", tint: .tidyAccent),
        Achievement(threshold: 2_000, symbol: "bolt.fill", title: "两千里", tint: .tidyCyan),
        Achievement(threshold: 5_000, symbol: "shield.fill", title: "五千大关", tint: .tidyKeep),
        Achievement(threshold: 10_000, symbol: "trophy.fill", title: "万张宗师", tint: .tidyDanger),
        Achievement(threshold: 20_000, symbol: "mountain.2.fill", title: "两万征程", tint: .tidyAmber),
        Achievement(threshold: 50_000, symbol: "seal.fill", title: "五万传奇", tint: .tidyAccent),
        Achievement(threshold: 100_000, symbol: "crown.fill", title: "十万巅峰", tint: .tidyCyan)
    ]
}

private struct InsightsAchievementCard: View {
    let reviewedCount: Int

    private var unlockedCount: Int {
        Achievement.all.filter { reviewedCount >= $0.threshold }.count
    }

    /// 下一枚还没拿到的勋章；全拿完时为 nil
    private var next: Achievement? {
        Achievement.all.first { reviewedCount < $0.threshold }
    }

    /// 下一枚的进度从上一枚的门槛算起，进度条才不会一直卡在很短的位置
    private var nextProgress: Double {
        guard let next else { return 1 }
        let previous = Achievement.all.last { $0.threshold <= reviewedCount }?.threshold ?? 0
        let span = Double(next.threshold - previous)
        return span > 0 ? min(max(Double(reviewedCount - previous) / span, 0), 1) : 0
    }

    var body: some View {
        InsightsCard {
            InsightsCardTitle(title: "荣誉勋章") {
                Text("\(unlockedCount) / \(Achievement.all.count)")
                    .font(.system(size: 13, weight: .bold, design: .rounded))
                    .foregroundStyle(Color.tidyInk)
                    .monospacedDigit()
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
                    .background(Color.tidyElevated, in: Capsule())
            }

            nextGoal
                .padding(.top, 14)

            // 横向一排小徽章，已解锁的上色，没解锁的是锁
            ScrollViewReader { reader in
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 10) {
                        ForEach(Achievement.all) { achievement in
                            badge(achievement)
                                .id(achievement.id)
                        }
                    }
                    .padding(.horizontal, 20)
                }
                .padding(.horizontal, -20)
                .onAppear {
                    // 打开时把下一枚滚到可见位置，不用自己往右翻
                    if let next { reader.scrollTo(next.id, anchor: .center) }
                }
            }
            .padding(.top, 16)
        }
    }

    @ViewBuilder
    private var nextGoal: some View {
        if let next {
            HStack(spacing: 14) {
                Image(systemName: next.symbol)
                    .font(.system(size: 22, weight: .bold))
                    .foregroundStyle(next.tint)
                    .frame(width: 52, height: 52)
                    .background(next.tint.opacity(0.14), in: Circle())

                VStack(alignment: .leading, spacing: 6) {
                    HStack(alignment: .firstTextBaseline) {
                        Text(L10n.format("下一枚：%@", L10n.text(next.title)))
                            .font(.system(size: 16, weight: .bold, design: .rounded))
                            .foregroundStyle(Color.tidyInk)
                            .lineLimit(1)
                        Spacer(minLength: 6)
                        Text(L10n.format("还差 %@ 张", (next.threshold - reviewedCount).formatted()))
                            .font(.system(size: 12, weight: .semibold, design: .rounded))
                            .foregroundStyle(Color.tidyMuted)
                            .lineLimit(1)
                    }
                    InsightsSegmentedBar(
                        segments: [
                            .init(id: "done", value: nextProgress, color: next.tint),
                            .init(id: "rest", value: 1 - nextProgress, color: .tidyHairline)
                        ],
                        height: 6
                    )
                }
            }
            .padding(14)
            .background(Color.tidyElevated, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .accessibilityElement(children: .combine)
        } else {
            Label(L10n.text("全部勋章都拿到了"), systemImage: "crown.fill")
                .font(.system(size: 16, weight: .bold, design: .rounded))
                .foregroundStyle(Color.tidyAmber)
                .padding(14)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.tidyElevated, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        }
    }

    private func badge(_ achievement: Achievement) -> some View {
        let isUnlocked = reviewedCount >= achievement.threshold
        let isNext = achievement.id == next?.id

        return VStack(spacing: 6) {
            Image(systemName: isUnlocked ? achievement.symbol : "lock.fill")
                .font(.system(size: isUnlocked ? 18 : 14, weight: .bold))
                .foregroundStyle(isUnlocked ? achievement.tint : Color.tidyMuted.opacity(0.7))
                .frame(width: 46, height: 46)
                .background((isUnlocked ? achievement.tint : Color.tidyMuted).opacity(isUnlocked ? 0.16 : 0.08), in: Circle())
                .overlay {
                    if isNext {
                        Circle().strokeBorder(achievement.tint.opacity(0.7), style: StrokeStyle(lineWidth: 1.5, dash: [3, 3]))
                    }
                }
            Text(L10n.text(achievement.title))
                .font(.system(size: 11, weight: .semibold, design: .rounded))
                .foregroundStyle(isUnlocked ? Color.tidyInk : Color.tidyMuted)
                .lineLimit(1)
            Text(achievement.threshold.formatted())
                .font(.system(size: 10, weight: .medium, design: .rounded))
                .foregroundStyle(Color.tidyMuted)
                .monospacedDigit()
        }
        .frame(width: 64)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(L10n.text(achievement.title))
        .accessibilityValue(
            isUnlocked
                ? L10n.text("已解锁")
                : L10n.format("还差 %@ 张", (achievement.threshold - reviewedCount).formatted())
        )
    }
}

// MARK: - 辅助

/// 统计页可点卡片的按压反馈：轻微缩小 + 变暗
private struct InsightsPressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.98 : 1)
            .opacity(configuration.isPressed ? 0.85 : 1)
            .animation(.spring(response: 0.25, dampingFraction: 0.8), value: configuration.isPressed)
    }
}

extension ReleasedMediaKind {
    var chartTitle: String {
        switch self {
        case .photo: L10n.text("照片")
        case .video: L10n.text("视频")
        case .motion: L10n.text("动态")
        case .other: L10n.text("其他")
        }
    }

    var chartColor: Color {
        switch self {
        // 和进度卡的保留 / 待删除 / 已删除用不同的颜色，同屏两张图不会混淆
        case .photo: .tidyAccent
        case .video: .tidyCyan
        case .motion: .tidyViolet
        case .other: .tidyMuted
        }
    }
}

private extension MonthlyRelease {
    var accessibilityBreakdown: String {
        let details = ReleasedMediaKind.allCases.compactMap { kind -> String? in
            let value = bytes(for: kind)
            return value > 0 ? "\(kind.chartTitle) \(ByteSizeText.full(value))" : nil
        }
        let total = L10n.format("%@，总计 %@", label, ByteSizeText.full(bytes))
        return total + (details.isEmpty ? "" : L10n.text("，") + details.joined(separator: L10n.text("，")))
    }
}
