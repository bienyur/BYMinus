import SwiftUI
import UIKit

enum OnboardingPreference {
    static let completionKey = "tidyAlbum.hasCompletedOnboarding"
}

struct OnboardingView: View {
    let onComplete: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var selectedPage = 0

    private let pages = OnboardingPage.allCases
    private var currentPage: OnboardingPage { pages[selectedPage] }
    private var isLastPage: Bool { selectedPage == pages.count - 1 }

    var body: some View {
        GeometryReader { proxy in
            let isWide = proxy.size.width >= 700

            VStack(spacing: 0) {
                header
                    .padding(.horizontal, isWide ? 36 : 24)

                TabView(selection: $selectedPage) {
                    ForEach(pages) { page in
                        OnboardingPageView(page: page, isActive: selectedPage == page.rawValue)
                            .padding(.horizontal, isWide ? 36 : 24)
                            .tag(page.rawValue)
                    }
                }
                .tabViewStyle(.page(indexDisplayMode: .never))

                footer
                    .frame(maxWidth: 540)
                    .padding(.horizontal, isWide ? 36 : 24)
                    .frame(maxWidth: .infinity)
            }
            .padding(.top, 8)
            .padding(.bottom, 12)
            .frame(maxWidth: 1080)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background {
            ZStack(alignment: .topTrailing) {
                Color.tidyBackground
                RadialGradient(
                    colors: [currentPage.tint.opacity(0.09), .clear],
                    center: .topTrailing,
                    startRadius: 0,
                    endRadius: 460
                )
            }
            .ignoresSafeArea()
        }
        .animation(.easeInOut(duration: reduceMotion ? 0 : 0.3), value: selectedPage)
    }

    private var header: some View {
        HStack {
            HStack(alignment: .firstTextBaseline, spacing: 3) {
                Text(verbatim: "Minus")
                    .font(.system(size: 27, weight: .heavy, design: .rounded))
                    .tracking(-0.8)
                    .foregroundStyle(Color.tidyInk)
                Circle()
                    .fill(Color.tidyAccent)
                    .frame(width: 6, height: 6)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Minus")

            Spacer()

            Button("跳过", action: onComplete)
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(Color.tidyMuted)
                .frame(minWidth: 56, minHeight: 44)
                .contentShape(Rectangle())
                .buttonStyle(.plain)
                .accessibilityIdentifier("onboarding.skip")
        }
        .frame(height: 48)
    }

    private var footer: some View {
        VStack(spacing: 16) {
            HStack(spacing: 7) {
                ForEach(pages) { page in
                    Button {
                        selectPage(page.rawValue)
                    } label: {
                        Capsule()
                            .fill(page.rawValue <= selectedPage ? currentPage.tint : Color.tidyHairline)
                            .frame(height: 3)
                            .frame(maxWidth: .infinity, minHeight: 28)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(
                        L10n.format("第 %lld 页，共 %lld 页", page.rawValue + 1, pages.count)
                        + ", " + L10n.text(page.accessibilityTitle)
                    )
                    .accessibilityAddTraits(page == currentPage ? .isSelected : [])
                    .accessibilityIdentifier("onboarding.page.\(page.rawValue)")
                }
            }

            HStack(spacing: 12) {
                if selectedPage > 0 {
                    Button {
                        selectPage(selectedPage - 1)
                    } label: {
                        Image(systemName: "arrow.left")
                            .font(.system(size: 18, weight: .semibold))
                            .foregroundStyle(Color.tidyInk)
                            .frame(width: 56, height: 56)
                            .background(Color.tidySurface, in: RoundedRectangle(cornerRadius: 19))
                            .overlay {
                                RoundedRectangle(cornerRadius: 19)
                                    .stroke(Color.tidyHairline, lineWidth: 1)
                            }
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("上一页")
                    .accessibilityIdentifier("onboarding.previous")
                }

                Button {
                    if isLastPage {
                        // 延续前置权限页取得的授权；演示本身从不读取或修改图库。
                        onComplete()
                    } else {
                        selectPage(selectedPage + 1)
                    }
                } label: {
                    HStack(spacing: 10) {
                        Text(L10n.text(isLastPage ? "开始整理" : "继续"))
                        Spacer(minLength: 0)
                        Image(systemName: isLastPage ? "checkmark" : "arrow.right")
                    }
                    .font(.system(size: 17, weight: .bold, design: .rounded))
                    .foregroundStyle(Color.tidyOnAccent)
                    .padding(.horizontal, 22)
                    .frame(maxWidth: .infinity, minHeight: 56)
                    .background(Color.tidyAccent, in: RoundedRectangle(cornerRadius: 19))
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("onboarding.continue")
            }
        }
    }

    private func selectPage(_ index: Int) {
        guard pages.indices.contains(index), index != selectedPage else { return }
        withAnimation(.easeInOut(duration: reduceMotion ? 0 : 0.3)) {
            selectedPage = index
        }
        UISelectionFeedbackGenerator().selectionChanged()
    }
}

private enum OnboardingPage: Int, CaseIterable, Identifiable {
    case swipe, groups, compression, ready

    var id: Int { rawValue }

    var tint: Color {
        switch self {
        case .swipe, .ready: .tidyAccent
        case .groups: .tidyViolet
        case .compression: .tidyCyan
        }
    }

    var accessibilityTitle: String {
        switch self {
        case .swipe: "轻松整理"
        case .groups: "智能分组"
        case .compression: "视频压缩"
        case .ready: "安心做减法"
        }
    }

    var title: String {
        switch self {
        case .swipe: "相册轻一点，"
        case .groups: "相似的回忆，"
        case .compression: "给视频瘦身，"
        case .ready: "每一次去留，"
        }
    }

    var highlightedTitle: String {
        switch self {
        case .swipe: "喜欢的留多一点。"
        case .groups: "放在一起选。"
        case .compression: "给空间松绑。"
        case .ready: "都由你决定。"
        }
    }

    var accessibilitySummary: String {
        switch self {
        case .swipe: "滑动或轻点，快速决定去留。标记删除后，还能随时撤回。"
        case .groups: "重复、截图和连拍自动归类。相似照片放在一起，看清再选。"
        case .compression: "在本机压缩视频，完成后对比画面，再选择保留原片或压缩版。"
        case .ready: "标记后可撤回，删除前再次确认。照片分析与视频压缩，都在你的设备上完成。"
        }
    }

    /// 减少动态效果时显示有意义的完成态，不运行演示计时器。
    var stillPhase: Int {
        switch self {
        case .swipe: 4
        case .groups, .compression, .ready: 3
        }
    }

    /// 每一拍分别指定转场时长与停留时间；循环由 SwiftUI task 管理，离页即取消。
    var beats: [(phase: Int, duration: Double, hold: UInt64)] {
        switch self {
        case .swipe:
            [(1, 0.7, 1200), (2, 0.45, 650), (3, 0.35, 800),
             (4, 0.7, 1200), (5, 0.45, 650), (6, 0.35, 1200)]
        case .groups:
            [(1, 0.85, 1500), (2, 0.5, 1100), (3, 0.4, 2000)]
        case .compression:
            [(1, 0.45, 700), (2, 1.8, 2000), (3, 0.4, 2200)]
        case .ready:
            [(1, 0.5, 1200), (2, 0.7, 1500), (3, 0.5, 2200)]
        }
    }
}

private struct OnboardingPageView: View {
    let page: OnboardingPage
    let isActive: Bool

    @ScaledMetric(relativeTo: .largeTitle) private var titleSize = 36

    var body: some View {
        GeometryReader { proxy in
            let isHorizontal = proxy.size.width >= 700 && proxy.size.width > proxy.size.height * 1.3
            let isCompact = proxy.size.height < 570
            let isShort = proxy.size.height < 430
            let stageHeight = isShort
                ? max(230, proxy.size.height - 110)
                : min(480, max(300, proxy.size.height - 150))

            ScrollView(.vertical, showsIndicators: false) {
                if isHorizontal {
                    HStack(spacing: 36) {
                        introduction(isCompact: false)
                            .frame(maxWidth: .infinity)
                        OnboardingDemoStage(page: page, isActive: isActive)
                            .frame(maxWidth: .infinity)
                            .frame(height: max(280, min(430, proxy.size.height - 24)))
                    }
                    .frame(minHeight: proxy.size.height)
                } else {
                    VStack(alignment: .leading, spacing: isShort ? 16 : 26) {
                        introduction(isCompact: isCompact, isShort: isShort)
                        OnboardingDemoStage(page: page, isActive: isActive)
                            .frame(height: stageHeight)
                    }
                    .padding(.top, isShort ? 8 : (isCompact ? 14 : 28))
                    .padding(.bottom, isShort ? 8 : 14)
                    .frame(maxWidth: 540)
                    .frame(maxWidth: .infinity, minHeight: proxy.size.height, alignment: .center)
                }
            }
        }
    }

    private func introduction(isCompact: Bool, isShort: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(L10n.text(page.title))
                .foregroundStyle(Color.tidyInk)
            Text(L10n.text(page.highlightedTitle))
                .foregroundStyle(page.tint)
        }
        .font(.system(size: titleSize * (isShort ? 0.76 : (isCompact ? 0.9 : 1)), weight: .bold, design: .rounded))
        .tracking(-0.8)
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(L10n.text(page.title) + " " + L10n.text(page.highlightedTitle))
        .accessibilityHint(L10n.text(page.accessibilitySummary))
        .accessibilityAddTraits(.isHeader)
    }
}

private struct OnboardingPlayback: Equatable {
    let isActive: Bool
    let isRunning: Bool
    let reduceMotion: Bool
}

private struct OnboardingDemoStage: View {
    let page: OnboardingPage
    let isActive: Bool

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    @State private var phase = 0

    private var playback: OnboardingPlayback {
        OnboardingPlayback(
            isActive: isActive,
            isRunning: isActive && scenePhase == .active && !reduceMotion,
            reduceMotion: reduceMotion
        )
    }

    var body: some View {
        GeometryReader { proxy in
            let scale = min(proxy.size.width / 340, proxy.size.height / 340)
            demo
                .frame(width: 340, height: 340)
                .scaleEffect(scale)
                .frame(width: proxy.size.width, height: proxy.size.height)
        }
        .accessibilityHidden(true)
        .task(id: playback) { await runDemo() }
    }

    @ViewBuilder
    private var demo: some View {
        switch page {
        case .swipe: OnboardingSwipeDemo(phase: phase)
        case .groups: OnboardingGroupsDemo(phase: phase)
        case .compression: OnboardingCompressionDemo(phase: phase)
        case .ready: OnboardingSafetyDemo(phase: phase)
        }
    }

    @MainActor
    private func runDemo() async {
        guard playback.isRunning else {
            if reduceMotion {
                reset(to: page.stillPhase)
            }
            return
        }
        reset(to: 0)
        guard await wait(650) else { return }

        while !Task.isCancelled {
            for beat in page.beats {
                withAnimation(.easeInOut(duration: beat.duration)) { phase = beat.phase }
                guard await wait(beat.hold) else { return }
            }
            withAnimation(.easeInOut(duration: 0.45)) { phase = 0 }
            guard await wait(1400) else { return }
        }
    }

    private func reset(to value: Int) {
        var transaction = Transaction()
        transaction.disablesAnimations = true
        withTransaction(transaction) { phase = value }
    }

    private func wait(_ milliseconds: UInt64) async -> Bool {
        do {
            try await Task.sleep(nanoseconds: milliseconds * 1_000_000)
            return !Task.isCancelled
        } catch {
            return false
        }
    }
}

private struct OnboardingSwipeDemo: View {
    let phase: Int

    @AppStorage(OrganizeControlsPreference.swipeActionKey)
    private var swipeActionRaw = OrganizeControlsPreference.defaultSwipeActionRaw

    private var controls: OrganizeControlsPreference {
        OrganizeControlsPreference(
            buttonOrderRaw: OrganizeControlsPreference.defaultButtonOrderRaw,
            swipeActionRaw: swipeActionRaw
        )
    }

    private var isKeeping: Bool { phase >= 3 }
    private var isPushed: Bool { phase == 1 || phase == 4 }
    private var isFlying: Bool { phase == 2 || phase == 5 }
    private var decision: SwipeDecision { isKeeping ? .keep : .delete }
    private var tint: Color { isKeeping ? .tidyKeep : .tidyDanger }
    private var direction: SwipeDirection { controls.exitDirection(for: decision) }
    private var hasSwipeBinding: Bool {
        SwipeDirection.allCases.contains { controls.decision(for: $0) == decision }
    }

    private var cardOffset: CGSize {
        guard isPushed || isFlying else { return .zero }
        return direction.exitOffset(distance: isFlying ? 370 : 64, from: .zero)
    }

    var body: some View {
        ZStack {
            OnboardingPhoto(image: "SampleFlowers", width: 200, height: 240)
                .rotationEffect(.degrees(9))
                .offset(x: 13, y: -25)
            OnboardingPhoto(image: "SampleLake", width: 204, height: 246)
                .rotationEffect(.degrees(-5))
                .offset(x: -7, y: -32)

            OnboardingPhoto(image: isKeeping ? "SampleLake" : "SampleCity", width: 204, height: 246)
                .overlay {
                    RoundedRectangle(cornerRadius: 23)
                        .stroke(tint.opacity(isPushed || isFlying ? 0.9 : 0), lineWidth: 3)
                }
                .rotationEffect(.degrees(Double(cardOffset.width) / 7))
                .offset(x: cardOffset.width, y: cardOffset.height - 35)
                .opacity(isFlying || phase == 6 ? 0 : 1)
                .id(isKeeping)

            HStack(spacing: 64) {
                decisionLabel(.delete, title: "待删除", color: .tidyDanger)
                decisionLabel(.keep, title: "保留", color: .tidyKeep)
            }
            .offset(y: 123)

            Image(systemName: hasSwipeBinding ? "hand.draw.fill" : "hand.tap.fill")
                .font(.system(size: 29))
                .foregroundStyle(.white.opacity(0.9))
                .shadow(color: .black.opacity(0.4), radius: 5, y: 3)
                .offset(
                    x: hasSwipeBinding ? cardOffset.width * 0.65 + 12 : (isKeeping ? 80 : -80),
                    y: hasSwipeBinding ? cardOffset.height * 0.4 + 45 : 126
                )
                .opacity(isPushed ? 1 : 0)
        }
    }

    private func decisionLabel(_ decision: SwipeDecision, title: String, color: Color) -> some View {
        let isHighlighted = self.decision == decision && (isPushed || isFlying)

        return VStack(spacing: 7) {
            Image(systemName: decision == .delete ? "xmark" : "checkmark")
                .font(.system(size: 20, weight: .bold))
                .foregroundStyle(isHighlighted ? Color.tidyOnAccent : color)
                .frame(width: 48, height: 48)
                .background(isHighlighted ? color : Color.tidyElevated, in: Circle())
                .overlay(Circle().stroke(color.opacity(0.35), lineWidth: 1))
                .scaleEffect(isHighlighted ? 1.1 : 1)
            Text(L10n.text(title))
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(color)
        }
    }
}

private struct OnboardingGroupsDemo: View {
    let phase: Int

    private let images = ["SampleLake", "SampleLake", "SampleBreakfast", "SampleBreakfast", "SampleFlowers", "SampleFlowers"]
    private let titles = ["相似", "截图", "连拍"]
    private let colors: [Color] = [.tidyViolet, .tidyCyan, .tidyAmber]
    private let scattered: [CGSize] = [
        CGSize(width: -98, height: -89), CGSize(width: 8, height: -109),
        CGSize(width: 102, height: -50), CGSize(width: -101, height: 47),
        CGSize(width: 5, height: 91), CGSize(width: 104, height: 76)
    ]

    var body: some View {
        ZStack {
            ForEach(0..<3) { row in
                HStack(spacing: 8) {
                    Spacer().frame(width: 112)
                    Text(L10n.text(titles[row]))
                        .font(.system(size: 14, weight: .bold))
                        .foregroundStyle(Color.tidyInk)
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 14)
                .frame(width: 296, height: 80)
                .background(Color.tidyElevated.opacity(0.65), in: RoundedRectangle(cornerRadius: 19))
                .overlay {
                    RoundedRectangle(cornerRadius: 19)
                        .stroke(colors[row].opacity(row == 0 && phase >= 2 ? 0.8 : 0.16), lineWidth: 1)
                }
                .offset(y: CGFloat(row) * 92 - 99)
                .opacity(phase >= 1 ? 1 : 0)
            }

            ForEach(images.indices, id: \.self) { index in
                let row = index / 2
                let column = index % 2
                Group {
                    if row == 1 {
                        screenshot
                    } else {
                        OnboardingPhoto(image: images[index], width: 70, height: 82, radius: 12)
                    }
                }
                .overlay(alignment: .bottomLeading) {
                    if index == 0 && phase >= 3 {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.system(size: 21, weight: .bold))
                            .foregroundStyle(Color.tidyAccent)
                            .background(Color.tidyBackground, in: Circle())
                            .padding(3)
                    }
                }
                .scaleEffect(phase >= 1 ? 0.78 : 1)
                .rotationEffect(.degrees(phase >= 1 ? (column == 0 ? -7 : 4) : Double(index % 3 - 1) * 13))
                .offset(
                    x: phase >= 1 ? CGFloat(column) * 40 - 108 : scattered[index].width,
                    y: phase >= 1 ? CGFloat(row) * 92 - 99 : scattered[index].height
                )
            }

            Image(systemName: "hand.tap.fill")
                .font(.system(size: 26))
                .foregroundStyle(.white.opacity(0.9))
                .shadow(color: .black.opacity(0.4), radius: 5, y: 3)
                .offset(x: -93, y: -77)
                .opacity(phase == 2 ? 1 : 0)
        }
    }

    private var screenshot: some View {
        VStack(alignment: .leading, spacing: 6) {
            RoundedRectangle(cornerRadius: 3).fill(Color.tidyViolet).frame(height: 18)
            RoundedRectangle(cornerRadius: 2).fill(Color.black.opacity(0.15)).frame(width: 33, height: 4)
            RoundedRectangle(cornerRadius: 2).fill(Color.black.opacity(0.08)).frame(height: 4)
            RoundedRectangle(cornerRadius: 2).fill(Color.black.opacity(0.08)).frame(width: 24, height: 4)
            Spacer(minLength: 0)
        }
        .padding(8)
        .frame(width: 70, height: 82)
        .background(Color(red: 0.92, green: 0.92, blue: 0.95), in: RoundedRectangle(cornerRadius: 12))
        .shadow(color: .black.opacity(0.2), radius: 8, y: 4)
    }
}

private struct OnboardingCompressionDemo: View {
    let phase: Int

    private var progress: CGFloat { phase >= 2 ? 1 : (phase == 1 ? 0.12 : 0) }

    var body: some View {
        ZStack {
            OnboardingPhoto(image: "SampleCoast", width: 274, height: 154, radius: 19)
                .overlay {
                    Rectangle()
                        .fill(Color.tidyCyan)
                        .frame(width: 2)
                        .shadow(color: .tidyCyan, radius: 8)
                        .offset(x: -136 + progress * 272)
                        .opacity(phase == 1 || phase == 2 ? 0.8 : 0)
                }
                .clipShape(RoundedRectangle(cornerRadius: 19))
                .offset(y: -70)

            HStack(spacing: 8) {
                sizeCard(title: "压缩前", value: "128 MB", isCompressed: false)
                Image(systemName: "arrow.right")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Color.tidyMuted)
                sizeCard(title: "压缩后", value: phase >= 3 ? "42 MB" : "—", isCompressed: true)
            }
            .offset(y: 57)

            Capsule()
                .fill(Color.tidyHairline)
                .frame(width: 274, height: 4)
                .overlay(alignment: .leading) {
                    Capsule()
                        .fill(Color.tidyCyan)
                        .frame(width: 274 * progress, height: 4)
                }
                .offset(y: 111)
                .opacity(phase == 1 || phase == 2 ? 1 : 0)
        }
    }

    private func sizeCard(title: String, value: String, isCompressed: Bool) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(L10n.text(title))
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(Color.tidyMuted)
            Text(verbatim: value)
                .font(.system(size: 23, weight: .bold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(isCompressed ? Color.tidyCyan : Color.tidyInk)
                .contentTransition(.opacity)
        }
        .frame(width: 100, alignment: .leading)
        .padding(.horizontal, 12)
        .padding(.vertical, 12)
        .background(Color.tidyElevated.opacity(0.65), in: RoundedRectangle(cornerRadius: 15))
        .overlay {
            RoundedRectangle(cornerRadius: 15)
                .stroke(isCompressed ? Color.tidyCyan.opacity(phase >= 3 ? 0.6 : 0.18) : Color.tidyHairline, lineWidth: 1)
        }
    }
}

private struct OnboardingSafetyDemo: View {
    let phase: Int

    private let images = ["SampleCity", "SampleBreakfast", "SampleFlowers"]

    var body: some View {
        ZStack {
            VStack(spacing: 18) {
                HStack {
                    Text("待删除")
                        .font(.system(size: 14, weight: .bold))
                    Spacer()
                    Image(systemName: "arrow.uturn.backward")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(phase == 2 ? Color.tidyAccent : Color.tidyMuted)
                        .scaleEffect(phase == 2 ? 1.2 : 1)
                }

                HStack(spacing: 10) {
                    ForEach(images.indices, id: \.self) { index in
                        OnboardingPhoto(image: images[index], width: 70, height: 82, radius: 11)
                            .overlay(alignment: .topTrailing) {
                                Image(systemName: "minus.circle.fill")
                                    .font(.system(size: 16, weight: .bold))
                                    .foregroundStyle(Color.tidyDanger)
                                    .background(Color.tidyBackground, in: Circle())
                                    .padding(4)
                                    .opacity(phase >= 1 && !(index == 2 && phase == 2) ? 1 : 0)
                            }
                            .offset(y: index == 2 && phase == 2 ? -70 : 0)
                            .rotationEffect(.degrees(index == 2 && phase == 2 ? 12 : 0))
                            .opacity(index == 2 && phase == 2 ? 0.25 : 1)
                    }
                }

                Label("确认删除", systemImage: "checkmark.shield")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(phase >= 3 ? Color.tidyOnAccent : Color.tidyAccent)
                    .frame(maxWidth: .infinity)
                    .frame(height: 40)
                    .background(phase >= 3 ? Color.tidyAccent : Color.tidyAccent.opacity(0.09), in: RoundedRectangle(cornerRadius: 12))
            }
            .foregroundStyle(Color.tidyInk)
            .padding(20)
            .frame(width: 278)
            .background(Color.tidyElevated, in: RoundedRectangle(cornerRadius: 25))
            .overlay(RoundedRectangle(cornerRadius: 25).stroke(.white.opacity(0.07), lineWidth: 1))
            .shadow(color: .black.opacity(0.16), radius: 20, y: 12)
            .offset(y: -12)

            Image(systemName: "lock.shield.fill")
                .font(.system(size: 28, weight: .medium))
                .foregroundStyle(Color.tidyOnAccent)
                .frame(width: 64, height: 64)
                .background(Color.tidyAccent, in: RoundedRectangle(cornerRadius: 21))
                .rotationEffect(.degrees(phase >= 3 ? 0 : 9))
                .scaleEffect(phase >= 3 ? 1.06 : 1)
                .shadow(color: .black.opacity(0.2), radius: 12, y: 7)
                .offset(x: 100, y: -136)
        }
    }
}

private struct OnboardingPhoto: View {
    let image: String
    let width: CGFloat
    let height: CGFloat
    var radius: CGFloat = 23

    var body: some View {
        Image(image)
            .resizable()
            .scaledToFill()
            .frame(width: width, height: height)
            .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .stroke(.white.opacity(0.13), lineWidth: 1)
            }
            .shadow(color: .black.opacity(0.22), radius: 12, y: 7)
    }
}
