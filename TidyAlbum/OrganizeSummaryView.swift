import SwiftUI

struct OrganizeSessionSummary: Equatable {
    let reviewedCount: Int
    let keptCount: Int
    let pendingCount: Int
    let pendingPhotoIDs: Set<String>
    /// 任意一项大小未知时不显示部分合计，避免误报成整批的空间。
    var pendingBytes: Int64?
    let deletedCount: Int
    let deletedBytes: Int64?
    let elapsedSeconds: TimeInterval
    let finishedQueue: Bool
    let completionTitle: String?

    var elapsedText: String {
        let seconds = max(Int(elapsedSeconds.rounded()), 1)
        if seconds < 60 { return L10n.format("%lld 秒", seconds) }
        let minutes = seconds / 60
        let remainder = seconds % 60
        return remainder == 0
            ? L10n.format("%lld 分钟", minutes)
            : L10n.format("%lld 分 %lld 秒", minutes, remainder)
    }
}

/// 一次整理的收尾：数量、选择的去向和实际清理结果，按阅读顺序展开。
struct OrganizeSummaryView: View {
    let summary: OrganizeSessionSummary
    let canContinue: Bool
    let onContinue: () -> Void
    let onDone: () -> Void
    /// 预览可以直接展示动画结束后的状态。
    var animatesEntrance = true

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @ScaledMetric(relativeTo: .largeTitle) private var countSize: CGFloat = 104
    @State private var appeared = false

    private var revealed: Bool { appeared || reduceMotion || !animatesEntrance }

    private var segments: [SummarySegment] {
        [
            SummarySegment(id: "kept", title: "已保留", count: summary.keptCount, color: .tidyKeep),
            SummarySegment(id: "deleted", title: "已删除", count: summary.deletedCount, color: .tidyCyan),
            SummarySegment(id: "pending", title: "待删除", count: summary.pendingCount, color: .tidyAmber)
        ].filter { $0.count > 0 }
    }

    var body: some View {
        ZStack {
            Color.tidyBackground.ignoresSafeArea()
            RadialGradient(
                colors: [Color.tidyAccent.opacity(0.08), .clear],
                center: .topTrailing, startRadius: 10, endRadius: 430
            )
            .ignoresSafeArea()

            GeometryReader { proxy in
                let compact = proxy.size.height < 620
                ScrollView(.vertical, showsIndicators: false) {
                    VStack(alignment: .leading, spacing: compact ? 16 : 28) {
                        heading(compact: compact)
                        Spacer(minLength: compact ? 0 : 8)
                        hero(compact: compact)

                        if !segments.isEmpty {
                            VStack(spacing: 18) {
                                results
                                storageResult
                            }
                        }
                        Spacer(minLength: compact ? 0 : 8)
                    }
                    .padding(.horizontal, 24)
                    .padding(.vertical, compact ? 20 : 28)
                    .frame(maxWidth: 540)
                    .frame(minHeight: proxy.size.height, alignment: .top)
                    .frame(maxWidth: .infinity)
                }
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) { actions }
        .task {
            guard animatesEntrance, !appeared else { return }
            withAnimation(reduceMotion ? nil : .spring(response: 0.8, dampingFraction: 0.84)) {
                appeared = true
            }
        }
    }

    private func heading(compact: Bool) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(summary.completionTitle ?? L10n.text(summary.reviewedCount == 0 ? "暂未整理项目" : "本次整理完成"))
                .font(.system(compact ? .title2 : .title, design: .rounded, weight: .bold))
                .foregroundStyle(Color.tidyInk)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)

            if summary.reviewedCount > 0 {
                Label(summary.elapsedText, systemImage: "clock")
                    .font(.system(.subheadline, design: .rounded, weight: .medium))
                    .foregroundStyle(Color.tidyMuted)
            }
        }
        .opacity(revealed ? 1 : 0)
        .offset(y: revealed ? 0 : 8)
    }

    private func hero(compact: Bool) -> some View {
        HStack(alignment: .center, spacing: 12) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(summary.reviewedCount.formatted())
                    .font(.system(size: min(countSize, compact ? 84 : 160), weight: .heavy, design: .rounded))
                    .tracking(-4)
                    .monospacedDigit()
                    .foregroundStyle(summary.reviewedCount > 0 ? Color.tidyAccent : Color.tidyMuted)
                    .lineLimit(1)
                    .minimumScaleFactor(0.35)
                    .contentTransition(.numericText())
                Text("项")
                    .font(.system(.headline, design: .rounded, weight: .semibold))
                    .foregroundStyle(Color.tidyMuted)
                    .fixedSize()
            }
            .layoutPriority(1)

            Spacer(minLength: 0)
            if !dynamicTypeSize.isAccessibilitySize {
                CompletionPhotoStack(completed: summary.reviewedCount > 0, revealed: revealed)
                    .scaleEffect(compact ? 0.9 : 1)
                    .frame(width: compact ? 100 : 112, height: compact ? 110 : 138)
            }
        }
        .padding(.vertical, 8)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("已整理"))
        .accessibilityValue(Text(L10n.format("%@ 项", summary.reviewedCount.formatted())))
    }

    private var results: some View {
        VStack(alignment: .leading, spacing: 22) {
            GeometryReader { proxy in
                let total = max(segments.reduce(0) { $0 + $1.count }, 1)
                let gap: CGFloat = 4
                let width = max(proxy.size.width - gap * CGFloat(segments.count - 1), 0)
                HStack(spacing: gap) {
                    ForEach(segments) { segment in
                        Capsule()
                            .fill(segment.color)
                            .frame(width: width * CGFloat(segment.count) / CGFloat(total))
                    }
                }
                .scaleEffect(x: revealed ? 1 : 0.01, y: 1, anchor: .leading)
            }
            .frame(height: 7)
            .accessibilityHidden(true)

            if dynamicTypeSize.isAccessibilitySize {
                VStack(spacing: 18) {
                    ForEach(segments) { segment in
                        HStack {
                            metricLabel(segment)
                            Spacer(minLength: 12)
                            metricValue(segment)
                        }
                        .accessibilityElement(children: .combine)
                    }
                }
            } else {
                HStack(alignment: .top, spacing: 16) {
                    ForEach(segments) { segment in
                        VStack(alignment: .leading, spacing: 8) {
                            metricValue(segment)
                            metricLabel(segment)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .accessibilityElement(children: .combine)
                    }
                }
            }
        }
        .padding(22)
        .background(Color.tidySurface, in: RoundedRectangle(cornerRadius: 26, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 26, style: .continuous).strokeBorder(Color.tidyHairline, lineWidth: 1))
        .opacity(revealed ? 1 : 0)
        .offset(y: revealed ? 0 : 14)
    }

    private func metricLabel(_ segment: SummarySegment) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Circle().fill(segment.color).frame(width: 5, height: 5)
                .alignmentGuide(.firstTextBaseline) { $0[VerticalAlignment.center] }
            Text(L10n.text(segment.title))
                .font(.system(.subheadline, design: .rounded, weight: .medium))
                .foregroundStyle(Color.tidyMuted)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func metricValue(_ segment: SummarySegment) -> some View {
        Text(segment.count.formatted())
            .font(.system(.title2, design: .rounded, weight: .bold))
            .monospacedDigit()
            .foregroundStyle(Color.tidyInk)
            .contentTransition(.numericText())
    }

    @ViewBuilder
    private var storageResult: some View {
        if summary.deletedCount > 0 {
            spaceResult(
                title: summary.deletedBytes != nil ? "已释放空间" : "已完成删除",
                bytes: summary.deletedBytes,
                symbol: "externaldrive.badge.checkmark",
                tint: .tidyAccent,
                detail: "已移入最近删除，可在系统相册恢复"
            )
        } else if summary.pendingCount > 0 {
            spaceResult(
                title: summary.pendingBytes != nil ? "预计可释放" : "待确认删除",
                bytes: summary.pendingBytes,
                symbol: "tray",
                tint: .tidyAmber,
                detail: "前往待删除页确认后才会清理"
            )
        } else if summary.keptCount > 0 {
            Label("这次全部选择了保留", systemImage: "checkmark.shield")
                .font(.system(.subheadline, design: .rounded, weight: .medium))
                .foregroundStyle(Color.tidyMuted)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 4)
        }
    }

    private func spaceResult(title: String, bytes: Int64?, symbol: String, tint: Color, detail: String) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            Label(L10n.text(title), systemImage: symbol)
                .font(.system(.subheadline, design: .rounded, weight: .semibold))
                .foregroundStyle(tint)

            if let bytes, bytes > 0 {
                Text(ByteSizeText.full(bytes))
                    .font(.system(.largeTitle, design: .rounded, weight: .bold))
                    .foregroundStyle(Color.tidyInk)
                    .contentTransition(.numericText())
                    .minimumScaleFactor(0.65)
                    .lineLimit(1)
            }

            Text(L10n.text(detail))
                .font(.system(.footnote, design: .rounded, weight: .medium))
                .foregroundStyle(Color.tidyMuted)
                .fixedSize(horizontal: false, vertical: true)

            if summary.deletedCount > 0, summary.pendingCount > 0 {
                Text(L10n.format("还有 %lld 项待确认", summary.pendingCount))
                    .font(.system(.footnote, design: .rounded, weight: .semibold))
                    .foregroundStyle(Color.tidyAmber)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(22)
        .background(tint.opacity(0.045), in: RoundedRectangle(cornerRadius: 26, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 26, style: .continuous).strokeBorder(tint.opacity(0.14), lineWidth: 1))
        .opacity(revealed ? 1 : 0)
        .offset(y: revealed ? 0 : 18)
    }

    private var actions: some View {
        VStack(spacing: 4) {
            Button(action: canContinue ? onContinue : onDone) {
                HStack(spacing: 10) {
                    Text(L10n.text(canContinue ? "继续整理" : "完成"))
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                    if !dynamicTypeSize.isAccessibilitySize {
                        Image(systemName: canContinue ? "arrow.right" : "checkmark")
                            .font(.system(.body, weight: .bold))
                            .accessibilityHidden(true)
                    }
                }
                .font(.system(.headline, design: .rounded, weight: .bold))
                .foregroundStyle(Color.tidyOnAccent)
                .padding(.horizontal, 20)
                .padding(.vertical, 14)
                .frame(maxWidth: .infinity, minHeight: 56)
                .background(Color.tidyAccent, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
            }
            .buttonStyle(SummaryActionStyle())

            if canContinue {
                Button(action: onDone) {
                    Text("完成")
                        .font(.system(.subheadline, design: .rounded, weight: .semibold))
                        .foregroundStyle(Color.tidyMuted)
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(SummaryActionStyle())
            }
        }
        .padding(.horizontal, 24)
        .padding(.top, 16)
        .padding(.bottom, 12)
        .frame(maxWidth: 540)
        .frame(maxWidth: .infinity)
        .background(Color.tidyBackground)
    }
}

private struct SummarySegment: Identifiable {
    let id: String
    let title: String
    let count: Int
    let color: Color
}

/// 照片从散开到归拢，只在进入页面时播放一次；减少动态效果时直接呈现归位状态。
private struct CompletionPhotoStack: View {
    let completed: Bool
    let revealed: Bool

    var body: some View {
        ZStack {
            photoCard(color: .tidyElevated)
                .rotationEffect(.degrees(revealed ? -12 : -32))
                .offset(x: revealed ? -13 : -34, y: revealed ? 4 : 12)
            photoCard(color: Color.tidyInk.opacity(0.12))
                .rotationEffect(.degrees(revealed ? 9 : 27))
                .offset(x: revealed ? 10 : 30, y: revealed ? -3 : -12)
            photoCard(color: completed ? .tidyAccent : .tidyElevated)
                .rotationEffect(.degrees(revealed ? -2 : 9))
                .overlay(alignment: .bottomTrailing) {
                    if completed {
                        Image(systemName: "checkmark")
                            .font(.system(size: 16, weight: .heavy))
                            .foregroundStyle(Color.tidyAccent)
                            .frame(width: 36, height: 36)
                            .background(Color.tidyBackground, in: Circle())
                            .overlay(Circle().strokeBorder(Color.tidyAccent.opacity(0.25), lineWidth: 1))
                            .offset(x: 12, y: 12)
                            .scaleEffect(revealed ? 1 : 0.3)
                            .opacity(revealed ? 1 : 0)
                    }
                }
                .scaleEffect(revealed ? 1 : 0.9)
        }
        .accessibilityHidden(true)
    }

    private func photoCard(color: Color) -> some View {
        RoundedRectangle(cornerRadius: 15, style: .continuous)
            .fill(color.gradient)
            .overlay {
                Image(systemName: "photo")
                    .font(.system(size: 36, weight: .ultraLight))
                    .foregroundStyle(completed ? Color.tidyOnAccent.opacity(0.35) : Color.tidyMuted)
            }
            .overlay(RoundedRectangle(cornerRadius: 15, style: .continuous).strokeBorder(Color.white.opacity(0.08), lineWidth: 1))
            .frame(width: 76, height: 98)
    }
}

private struct SummaryActionStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .opacity(configuration.isPressed ? 0.85 : 1)
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.98 : 1)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.16), value: configuration.isPressed)
    }
}
