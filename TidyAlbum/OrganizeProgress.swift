import SwiftUI

/// 进度相关的数字口径集中在这里，首页卡片和详情页显示出来的百分比必须一致
enum OrganizeProgressFormat {
    /// 没整理完之前最多显示 99，避免 99.6% 被四舍五入成 100% 却还剩几张
    static func percent(_ fraction: Double) -> Int {
        fraction >= 1 ? 100 : min(max(Int(fraction * 100), 0), 99)
    }

    static func monthDate(year: Int, month: Int) -> Date? {
        Calendar.current.date(from: DateComponents(year: year, month: month, day: 1))
    }
}

// MARK: - 首页进度卡

/// 首页顶部的整理进度卡：大号百分比 + 一根粗进度条交代整体进度，
/// 右上角「每月进度」提示点进来能按年按月看。
struct HomeProgressCard: View {
    let reviewedCount: Int
    let totalCount: Int
    let isLoading: Bool
    let yearProgress: [YearProgress]
    let onOpenDetail: () -> Void

    /// 进度条实际画出来的比例，单独存一份才能做从 0 长出来的入场动画
    @State private var displayedProgress: Double = 0

    private static let cornerRadius: CGFloat = 26
    private static let barHeight: CGFloat = 10

    private var remainingCount: Int { max(totalCount - reviewedCount, 0) }

    private var progress: Double {
        guard totalCount > 0 else { return 0 }
        return min(max(Double(reviewedCount) / Double(totalCount), 0), 1)
    }

    /// 总数还没统计出来、或者还没有任何月份数据时，点进去也没东西看
    private var canOpenDetail: Bool {
        totalCount > 0 && !yearProgress.isEmpty
    }

    var body: some View {
        Button(action: onOpenDetail) {
            VStack(alignment: .leading, spacing: 14) {
                header

                if totalCount > 0 {
                    summary
                    progressBar
                } else if isLoading {
                    // 空相册也可能已经加载完成，不能只根据总数为 0 判断是否仍在统计。
                    HStack(spacing: 8) {
                        ProgressView()
                            .controlSize(.small)
                            .tint(Color.tidyAccent)
                        Text("正在统计相册…")
                            .font(.system(size: 14, weight: .semibold, design: .rounded))
                            .foregroundStyle(Color.tidyMuted)
                    }
                    .frame(maxWidth: .infinity, minHeight: 56, alignment: .leading)
                } else {
                    Label("当前没有可访问的照片和视频", systemImage: "photo.on.rectangle.angled")
                        .font(.system(size: 14, weight: .semibold, design: .rounded))
                        .foregroundStyle(Color.tidyMuted)
                        .frame(maxWidth: .infinity, minHeight: 56, alignment: .leading)
                }
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(cardBackground)
            .overlay(
                RoundedRectangle(cornerRadius: Self.cornerRadius, style: .continuous)
                    .stroke(Color.tidyHairline, lineWidth: 1)
            )
            .contentShape(RoundedRectangle(cornerRadius: Self.cornerRadius, style: .continuous))
        }
        .buttonStyle(ProgressCardPressStyle())
        .disabled(!canOpenDetail)
        .onAppear {
            withAnimation(.spring(response: 0.9, dampingFraction: 0.85).delay(0.15)) {
                displayedProgress = progress
            }
        }
        .onChange(of: progress) { value in
            withAnimation(.spring(response: 0.6, dampingFraction: 0.85)) {
                displayedProgress = value
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("整理进度"))
        .accessibilityValue(Text(totalCount == 0
            ? L10n.text(isLoading ? "正在统计相册…" : "当前没有可访问的照片和视频")
            : L10n.format("已整理 %@ / %@", reviewedCount.formatted(), totalCount.formatted())))
        .accessibilityHint(canOpenDetail ? Text("查看每个月的整理进度") : Text(""))
        .accessibilityAddTraits(.isButton)
    }

    /// 标题在左，右边一枚柠檬色小胶囊点明这张卡能点
    private var header: some View {
        HStack(spacing: 6) {
            Text("整理进度")
                .font(.system(size: 13, weight: .semibold, design: .rounded))
                .foregroundStyle(Color.tidyMuted)

            Spacer(minLength: 8)

            if canOpenDetail {
                HStack(spacing: 3) {
                    Text("每月进度")
                    Image(systemName: "chevron.right")
                        .font(.system(size: 9, weight: .heavy))
                }
                .font(.system(size: 12, weight: .bold, design: .rounded))
                .foregroundStyle(Color.tidyAccent)
                .padding(.horizontal, 10)
                .frame(height: 24)
                .background(Color.tidyAccent.opacity(0.12), in: Capsule())
            }
        }
    }

    /// 百分比是主角；右边交代已整理多少、还剩多少，整理完就换成一句收尾的话
    private var summary: some View {
        HStack(alignment: .lastTextBaseline, spacing: 12) {
            HStack(alignment: .firstTextBaseline, spacing: 2) {
                Text("\(OrganizeProgressFormat.percent(progress))")
                    .font(.system(size: 46, weight: .heavy, design: .rounded))
                    .tracking(-1.2)
                    .contentTransition(.numericText())
                Text("%")
                    .font(.system(size: 20, weight: .heavy, design: .rounded))
                    .foregroundStyle(Color.tidyMuted)
            }
            .monospacedDigit()
            .foregroundStyle(Color.tidyInk)

            Spacer(minLength: 0)

            VStack(alignment: .trailing, spacing: 3) {
                Text(L10n.format("已整理 %@ 张", reviewedCount.formatted()))
                    .font(.system(size: 15, weight: .heavy, design: .rounded))
                    .foregroundStyle(Color.tidyAccent)
                    .contentTransition(.numericText())

                Text(
                    remainingCount == 0
                        ? L10n.text("相册已全部整理完")
                        : L10n.format("还剩 %@ 张 · 共 %@ 张", remainingCount.formatted(), totalCount.formatted())
                )
                .font(.system(size: 12, weight: .semibold, design: .rounded))
                .foregroundStyle(Color.tidyMuted)
            }
            .monospacedDigit()
            .lineLimit(1)
            .minimumScaleFactor(0.7)
        }
    }

    private var progressBar: some View {
        OrganizeProgressBar(fraction: displayedProgress, height: Self.barHeight, glows: true)
    }

    /// 左上角一团很淡的柠檬色光，让这张卡和其他灰卡片区分开
    private var cardBackground: some View {
        ZStack {
            Color.tidySurface
            RadialGradient(
                colors: [Color.tidyAccent.opacity(0.14), Color.tidyAccent.opacity(0)],
                center: UnitPoint(x: 0.12, y: 0.25),
                startRadius: 0,
                endRadius: 200
            )
        }
        .clipShape(RoundedRectangle(cornerRadius: Self.cornerRadius, style: .continuous))
    }
}

/// 粗进度条：灰色底槽，绿到柠檬的渐变往右长
struct OrganizeProgressBar: View {
    let fraction: Double
    let height: CGFloat
    var glows = false

    var body: some View {
        GeometryReader { proxy in
            let clamped = min(max(fraction, 0), 1)
            ZStack(alignment: .leading) {
                Capsule()
                    .fill(Color.white.opacity(0.07))

                Capsule()
                    .fill(LinearGradient(
                        colors: [Color.tidyKeep, Color.tidyAccent],
                        startPoint: .leading,
                        endPoint: .trailing
                    ))
                    // 进度很小时也留一个圆头，不至于看起来像没开始
                    .frame(width: clamped > 0 ? max(proxy.size.width * clamped, height) : 0)
                    .shadow(color: Color.tidyAccent.opacity(glows ? 0.45 : 0), radius: 6)
            }
        }
        .frame(height: height)
        .accessibilityHidden(true)
    }
}

/// 卡片按下时轻微缩小，和首页其他卡片的手感一致
private struct ProgressCardPressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.98 : 1)
            .animation(.spring(response: 0.25, dampingFraction: 0.8), value: configuration.isPressed)
    }
}

// MARK: - 每月进度详情

/// 点首页进度卡弹出的详情：顶部总进度，下面每年一张卡，月份从 12 月到 1 月排成 4×3 的格子，
/// 每格从下往上灌到这个月的进度，整理完的月份整格点亮。年份多时顶部的年份胶囊可以直接跳过去。
/// 还有没整理的月份可以点，点了直接进这个月的整理页。
struct OrganizeProgressDetailView: View {
    let reviewedCount: Int
    let totalCount: Int
    let yearProgress: [YearProgress]
    /// 点了某个月。详情页是弹出的 sheet，由外面负责先收起它再打开整理页
    let onOpenMonth: (MonthProgress) -> Void

    @Environment(\.dismiss) private var dismiss

    private var remainingCount: Int { max(totalCount - reviewedCount, 0) }

    private var progress: Double {
        guard totalCount > 0 else { return 0 }
        return min(max(Double(reviewedCount) / Double(totalCount), 0), 1)
    }

    private var allMonths: [MonthProgress] { yearProgress.flatMap(\.months) }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 14) {
                    summaryCard

                    ForEach(yearProgress) { year in
                        YearProgressCard(year: year, onOpenMonth: onOpenMonth)
                            .id(year.year)
                    }

                    Text("按拍摄时间归到每个月，保留、待删除和已删除的都算已整理。点月份可以直接整理这个月。")
                        .font(.system(size: 11, weight: .medium, design: .rounded))
                        .foregroundStyle(Color.tidyMuted)
                        .frame(maxWidth: .infinity)
                        .multilineTextAlignment(.center)
                        .padding(.top, 4)
                }
                .padding(.horizontal, 18)
                .padding(.top, 8)
                .padding(.bottom, 28)
            }
            // 标题和年份胶囊钉在顶上，往下翻到哪一年都能直接跳
            .safeAreaInset(edge: .top, spacing: 0) {
                pinnedHeader(proxy: proxy)
            }
        }
        .background(Color.tidyBackground.ignoresSafeArea())
        .presentationDragIndicator(.visible)
    }

    private func pinnedHeader(proxy: ScrollViewProxy) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .center) {
                Text("整理进度")
                    .font(.system(size: 26, weight: .heavy, design: .rounded))
                    .foregroundStyle(Color.tidyInk)

                Spacer()

                Button {
                    dismiss()
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 13, weight: .heavy))
                        .foregroundStyle(Color.tidyMuted)
                        .frame(width: 32, height: 32)
                        .background(Color.tidySurface, in: Circle())
                        .overlay(Circle().stroke(Color.tidyHairline, lineWidth: 1))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("关闭")
            }
            .padding(.horizontal, 18)

            if yearProgress.count > 1 {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(yearProgress) { year in
                            Button {
                                withAnimation(.easeInOut(duration: 0.35)) {
                                    proxy.scrollTo(year.year, anchor: .top)
                                }
                            } label: {
                                YearChip(year: year)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, 18)
                }
            }
        }
        .padding(.top, 22)
        .padding(.bottom, 12)
        .background(Color.tidyBackground.opacity(0.96))
    }

    /// 总进度：百分比 + 进度条，下面三格是已整理、还剩和整理完的月份
    private var summaryCard: some View {
        let months = allMonths
        let completedMonths = months.filter(\.isComplete).count

        return VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .firstTextBaseline, spacing: 2) {
                Text("\(OrganizeProgressFormat.percent(progress))")
                    .font(.system(size: 40, weight: .heavy, design: .rounded))
                    .tracking(-1)
                Text("%")
                    .font(.system(size: 18, weight: .heavy, design: .rounded))
                    .foregroundStyle(Color.tidyMuted)
                Spacer()
                Text(L10n.format("已整理 %@ / %@", reviewedCount.formatted(), totalCount.formatted()))
                    .font(.system(size: 12, weight: .semibold, design: .rounded))
                    .foregroundStyle(Color.tidyMuted)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }
            .monospacedDigit()
            .foregroundStyle(Color.tidyInk)

            OrganizeProgressBar(fraction: progress, height: 10, glows: true)

            HStack(spacing: 8) {
                statTile(label: "已整理", value: reviewedCount.formatted(), tint: .tidyAccent)
                statTile(label: "还剩", value: remainingCount.formatted(), tint: .tidyInk)
                statTile(
                    label: "整理完的月份",
                    value: "\(completedMonths.formatted()) / \(months.count.formatted())",
                    tint: .tidyInk
                )
            }
        }
        .padding(16)
        .background(Color.tidySurface, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .stroke(Color.tidyHairline, lineWidth: 1)
        )
    }

    private func statTile(label: String, value: String, tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            // label 是纯 String，不会自动查表，必须显式走 L10n
            Text(L10n.text(label))
                .font(.system(size: 11, weight: .semibold, design: .rounded))
                .foregroundStyle(Color.tidyMuted)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            Text(value)
                .font(.system(size: 16, weight: .heavy, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(tint)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 9)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .accessibilityElement(children: .combine)
    }
}

/// 顶部的年份胶囊：年份 + 这一年的百分比，整理完的那年直接点亮
private struct YearChip: View {
    let year: YearProgress

    var body: some View {
        HStack(spacing: 5) {
            Text(yearLabel)
                .font(.system(size: 13, weight: .heavy, design: .rounded))
            Text(verbatim: year.isComplete ? "✓" : "\(OrganizeProgressFormat.percent(year.fraction))%")
                .font(.system(size: 11, weight: .bold, design: .rounded))
                .opacity(0.75)
        }
        .monospacedDigit()
        .foregroundStyle(year.isComplete ? Color.tidyOnAccent : Color.tidyInk)
        .padding(.horizontal, 12)
        .frame(height: 30)
        .background(
            year.isComplete ? Color.tidyAccent : Color.tidySurface,
            in: Capsule()
        )
        .overlay(Capsule().stroke(year.isComplete ? Color.clear : Color.tidyHairline, lineWidth: 1))
    }

    private var yearLabel: String {
        guard let date = OrganizeProgressFormat.monthDate(year: year.year, month: 1) else { return "\(year.year)" }
        return L10n.date(date, template: "y")
    }
}

/// 一年一张卡：年份和这一年的进度在上，下面 12 个月的格子
private struct YearProgressCard: View {
    let year: YearProgress
    let onOpenMonth: (MonthProgress) -> Void

    private static let columns = Array(
        repeating: GridItem(.flexible(minimum: 0), spacing: 8),
        count: 4
    )

    private var monthsByNumber: [Int: MonthProgress] {
        Dictionary(uniqueKeysWithValues: year.months.map { ($0.month, $0) })
    }

    var body: some View {
        let months = monthsByNumber

        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(yearLabel)
                    .font(.system(size: 22, weight: .heavy, design: .rounded))
                    .foregroundStyle(Color.tidyInk)

                if year.isComplete {
                    Image(systemName: "checkmark.seal.fill")
                        .font(.system(size: 15, weight: .bold))
                        .foregroundStyle(Color.tidyAccent)
                }

                Spacer()

                Text(L10n.format("已整理 %@ / %@", year.reviewedCount.formatted(), year.totalCount.formatted()))
                    .font(.system(size: 11, weight: .semibold, design: .rounded))
                    .foregroundStyle(Color.tidyMuted)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)

                Text(verbatim: "\(OrganizeProgressFormat.percent(year.fraction))%")
                    .font(.system(size: 17, weight: .heavy, design: .rounded))
                    .foregroundStyle(year.isComplete ? Color.tidyAccent : Color.tidyInk)
            }
            .monospacedDigit()

            OrganizeProgressBar(fraction: year.fraction, height: 6)

            LazyVGrid(columns: Self.columns, spacing: 8) {
                ForEach((1...12).reversed(), id: \.self) { number in
                    // 只有还剩没整理的月份能点：整理完的、没照片的点进去也是空队列
                    if let month = months[number], month.remainingCount > 0 {
                        Button {
                            onOpenMonth(month)
                        } label: {
                            MonthProgressCell(year: year.year, month: number, progress: month, isTappable: true)
                        }
                        .buttonStyle(MonthCellPressStyle())
                    } else {
                        MonthProgressCell(year: year.year, month: number, progress: months[number], isTappable: false)
                    }
                }
            }
        }
        .padding(14)
        .background(Color.tidySurface, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .stroke(Color.tidyHairline, lineWidth: 1)
        )
    }

    private var yearLabel: String {
        guard let date = OrganizeProgressFormat.monthDate(year: year.year, month: 1) else { return "\(year.year)" }
        return L10n.date(date, template: "y")
    }
}

/// 月份格子按下时缩一下，提示点了能进整理页
private struct MonthCellPressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.94 : 1)
            .opacity(configuration.isPressed ? 0.85 : 1)
            .animation(.spring(response: 0.22, dampingFraction: 0.8), value: configuration.isPressed)
    }
}

/// 一个月一格：左上月份，左下百分比和「已整理 / 总数」。
/// 底色从下往上灌到这个月的进度；整理完整格点亮成柠檬色；这个月没照片就只留个淡淡的空格。
/// 能点的格子右上角带个小箭头。
private struct MonthProgressCell: View {
    let year: Int
    let month: Int
    let progress: MonthProgress?
    let isTappable: Bool

    private static let height: CGFloat = 76
    private static let radius: CGFloat = 14

    private var isComplete: Bool { progress?.isComplete ?? false }
    private var hasPhotos: Bool { (progress?.totalCount ?? 0) > 0 }

    private var foreground: Color {
        if isComplete { return .tidyOnAccent }
        return hasPhotos ? .tidyInk : Color.tidyMuted.opacity(0.45)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 2) {
                Text(monthLabel)
                    .font(.system(size: 12, weight: .bold, design: .rounded))
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                Spacer(minLength: 0)
                if isComplete {
                    Image(systemName: "checkmark")
                        .font(.system(size: 10, weight: .heavy))
                } else if isTappable {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 9, weight: .heavy))
                        .foregroundStyle(Color.tidyAccent.opacity(0.85))
                }
            }

            Spacer(minLength: 0)

            if let progress, hasPhotos {
                Text(verbatim: "\(OrganizeProgressFormat.percent(progress.fraction))%")
                    .font(.system(size: 17, weight: .heavy, design: .rounded))
                Text(verbatim: "\(progress.reviewedCount.formatted())/\(progress.totalCount.formatted())")
                    .font(.system(size: 9.5, weight: .semibold, design: .rounded))
                    .opacity(isComplete ? 0.7 : 0.55)
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
            } else {
                Text(verbatim: "—")
                    .font(.system(size: 15, weight: .heavy, design: .rounded))
            }
        }
        .monospacedDigit()
        .foregroundStyle(foreground)
        .padding(8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .frame(height: Self.height)
        .background(fill)
        .clipShape(RoundedRectangle(cornerRadius: Self.radius, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: Self.radius, style: .continuous)
                .stroke(isComplete ? Color.clear : Color.white.opacity(hasPhotos ? 0.06 : 0.03), lineWidth: 1)
        )
        .contentShape(RoundedRectangle(cornerRadius: Self.radius, style: .continuous))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(accessibilityMonthLabel))
        .accessibilityValue(Text(accessibilityValue))
        .accessibilityHint(isTappable ? Text("整理这个月的照片") : Text(""))
    }

    @ViewBuilder
    private var fill: some View {
        if isComplete {
            Color.tidyAccent
        } else if let progress, hasPhotos {
            ZStack(alignment: .bottom) {
                Color.white.opacity(0.05)
                LinearGradient(
                    colors: [Color.tidyKeep.opacity(0.42), Color.tidyAccent.opacity(0.3)],
                    startPoint: .bottom,
                    endPoint: .top
                )
                // 有一点进度也灌个底，免得 1% 和没开始看起来一样
                .frame(height: progress.reviewedCount > 0 ? max(Self.height * progress.fraction, 4) : 0)
            }
        } else {
            Color.white.opacity(0.02)
        }
    }

    private var monthLabel: String {
        guard let date = OrganizeProgressFormat.monthDate(year: year, month: month) else { return "\(month)" }
        return L10n.date(date, template: "MMM")
    }

    private var accessibilityMonthLabel: String {
        guard let date = OrganizeProgressFormat.monthDate(year: year, month: month) else { return "\(month)" }
        return L10n.date(date, template: "yMMMM")
    }

    private var accessibilityValue: String {
        guard let progress, hasPhotos else { return L10n.text("这个月没有照片") }
        return L10n.format("已整理 %@ / %@", progress.reviewedCount.formatted(), progress.totalCount.formatted())
    }
}
