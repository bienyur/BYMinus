import Photos
import SwiftUI

struct AppRootView: View {
    var onLaunchReady: () -> Void = { }

    @EnvironmentObject private var remoteConfig: RemoteConfigStore
    @Environment(\.scenePhase) private var scenePhase
    @State private var isShowingLaunch = true
    @State private var isInitialContentReady = false
    @State private var hasFinishedLaunchTransition = false
    @State private var opensDailyBlindBoxFromWidget = false
    @State private var photoLibraryAuthorization = PHPhotoLibrary.authorizationStatus(for: .readWrite)
    @AppStorage(OnboardingPreference.completionKey) private var hasCompletedOnboarding = false

    var body: some View {
        ZStack {
            // 目标页面始终在启动动画下方提前创建，动画结束时只移除遮罩，首页不会再重建闪烁。
            if !remoteConfig.loadState.isLoaded {
                // 配置没拿到之前不放行，避免用错误的开关状态渲染任何页面
                RemoteConfigGateView(state: remoteConfig.loadState) {
                    Task { await remoteConfig.refresh() }
                }
                .transition(.opacity)
                .zIndex(2)
            } else if !hasPhotoLibraryAccess {
                PhotoLibraryPermissionView(
                    authorization: $photoLibraryAuthorization,
                    canRequestAccess: !isShowingLaunch && remoteConfig.updateState == .none
                )
                    .transition(.opacity)
                    .zIndex(1)
            } else if !hasCompletedOnboarding {
                OnboardingView {
                    withAnimation(.easeInOut(duration: 0.28)) {
                        hasCompletedOnboarding = true
                    }
                }
                .transition(.opacity.combined(with: .move(edge: .trailing)))
                .zIndex(1)
            } else {
                ContentView(
                    onShowOnboarding: {
                        withAnimation(.easeInOut(duration: 0.28)) {
                            hasCompletedOnboarding = false
                        }
                    },
                    onInitialContentReady: { isInitialContentReady = true },
                    allowsMediaPlayback: hasFinishedLaunchTransition,
                    allowsDailyBlindBoxNavigation: !isShowingLaunch && remoteConfig.updateState != .forced,
                    opensDailyBlindBoxFromWidget: $opensDailyBlindBoxFromWidget
                )
                    .transition(.opacity)
            }

            if isShowingLaunch {
                LaunchAnimationView(canFinish: canRevealDestination) {
                    withAnimation(.easeOut(duration: 0.28)) {
                        isShowingLaunch = false
                    }
                }
                .transition(.opacity)
                .zIndex(2)
            }

            // 升级提示压在最上层，强制更新时要能挡住引导页和主界面
            if !isShowingLaunch, remoteConfig.loadState.isLoaded, remoteConfig.updateState != .none {
                UpdatePromptView(
                    update: remoteConfig.config.update,
                    isForced: remoteConfig.updateState == .forced,
                    onSkip: { remoteConfig.skipCurrentUpdate() }
                )
                .transition(.opacity)
                .zIndex(3)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.tidyBackground.ignoresSafeArea())
        .task(id: !isShowingLaunch && scenePhase == .active) {
            guard !isShowingLaunch, scenePhase == .active, !hasFinishedLaunchTransition else { return }
            do { try await Task.sleep(for: .milliseconds(350)) } catch { return }
            guard !Task.isCancelled, scenePhase == .active else { return }
            hasFinishedLaunchTransition = true
            onLaunchReady()
        }
        .onChange(of: scenePhase) { phase in
            guard phase == .active else { return }
            // 在系统设置中开启或撤销权限后，按真实权限重新决定是否放行。
            photoLibraryAuthorization = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        }
        .onOpenURL { url in
            if url == DailyBlindBoxWidgetSnapshot.openURL {
                opensDailyBlindBoxFromWidget = true
            }
        }
    }

    private var hasPhotoLibraryAccess: Bool {
        photoLibraryAuthorization == .authorized || photoLibraryAuthorization == .limited
    }

    private var canRevealDestination: Bool {
        switch remoteConfig.loadState {
        case .loading:
            return false
        case .failed:
            // 失败页已经可以交互，必须显示出来让用户重试。
            return true
        case .loaded:
            // 权限页和引导页可以立即显示，不等待尚未创建的首页加载图库。
            return !hasPhotoLibraryAccess || !hasCompletedOnboarding || isInitialContentReady
        }
    }
}

/// 配置加载中 / 加载失败时的拦截页，失败时只能重试，不提供跳过入口。
private struct RemoteConfigGateView: View {
    let state: RemoteConfigLoadState
    let onRetry: () -> Void

    var body: some View {
        VStack(spacing: 18) {
            if case .failed(let message) = state {
                Image(systemName: "wifi.exclamationmark")
                    .font(.system(size: 40, weight: .bold))
                    .foregroundStyle(Color.tidyMuted)

                Text("无法加载配置")
                    .font(.title3.weight(.heavy))
                    .foregroundStyle(Color.tidyInk)

                Text(message)
                    .font(.subheadline)
                    .foregroundStyle(Color.tidyMuted)
                    .multilineTextAlignment(.center)

                Button(action: onRetry) {
                    Text("重试")
                        .fontWeight(.heavy)
                        .foregroundStyle(Color.tidyOnAccent)
                        .frame(maxWidth: .infinity)
                        .frame(height: 48)
                        .background(Color.tidyAccent, in: RoundedRectangle(cornerRadius: 15, style: .continuous))
                }
                .frame(maxWidth: 240)
            } else {
                ProgressView()
                    .tint(Color.tidyAccent)
                Text("正在加载…")
                    .font(.subheadline)
                    .foregroundStyle(Color.tidyMuted)
            }
        }
        .padding(.horizontal, 32)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.tidyBackground.ignoresSafeArea())
    }
}

/// 版本升级提示。强制更新时不提供任何关闭入口。
private struct UpdatePromptView: View {
    let update: AppRemoteConfig.Update
    let isForced: Bool
    let onSkip: () -> Void

    @Environment(\.openURL) private var openURL
    private let appStoreURL = URL(string: "https://apps.apple.com/app/id6805741070")!

    var body: some View {
        ZStack {
            Color.black.opacity(0.55).ignoresSafeArea()

            VStack(spacing: 16) {
                Image(systemName: "arrow.down.circle.fill")
                    .font(.system(size: 42, weight: .bold))
                    .foregroundStyle(Color.tidyAccent)

                Text(
                    isForced
                        ? L10n.text("请更新到最新版本")
                        : L10n.format("发现新版本 %@", update.latestVersion)
                )
                    .font(.title3.weight(.heavy))
                    .foregroundStyle(Color.tidyInk)
                    .multilineTextAlignment(.center)

                if !update.releaseNotes.isEmpty {
                    Text(update.releaseNotes)
                        .font(.subheadline)
                        .foregroundStyle(Color.tidyMuted)
                        .multilineTextAlignment(.center)
                }

                if isForced {
                    Text("当前版本已停止支持，更新后才能继续使用。")
                        .font(.caption)
                        .foregroundStyle(Color.tidyMuted)
                        .multilineTextAlignment(.center)
                }

                VStack(spacing: 10) {
                    Button {
                        print("[Minus Update] Opening hardcoded App Store URL: \(appStoreURL.absoluteString)")
                        openURL(appStoreURL) { accepted in
                            print("[Minus Update] openURL accepted: \(accepted)")
                        }
                    } label: {
                        Text("前往 App Store 更新")
                            .fontWeight(.heavy)
                            .foregroundStyle(Color.tidyOnAccent)
                            .frame(maxWidth: .infinity)
                            .frame(height: 48)
                            .background(Color.tidyAccent, in: RoundedRectangle(cornerRadius: 15, style: .continuous))
                    }

                    if !isForced {
                        Button("稍后再说", action: onSkip)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(Color.tidyMuted)
                    }
                }
            }
            .padding(24)
            .frame(maxWidth: 340)
            .background(Color.tidySurface, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 24, style: .continuous)
                    .stroke(Color.tidyHairline, lineWidth: 1)
            }
            .padding(.horizontal, 28)
        }
    }
}

/// 照片归拢、减号展开，再交给已经准备好的首屏；不重复播放或模拟加载进度。
private enum LaunchStage: Int {
    case initial, gathering, signed, ready

    var hasSignature: Bool { rawValue >= Self.signed.rawValue }
}

private struct LaunchPlayback: Equatable {
    let isActive: Bool
    let reduceMotion: Bool
}

private struct LaunchAnimationView: View {
    let canFinish: Bool
    let onFinished: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    @State private var stage = LaunchStage.initial
    @State private var hasPlayed = false
    @State private var didFinish = false

    var body: some View {
        LaunchScene(stage: reduceMotion ? .ready : stage, reduceMotion: reduceMotion)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(L10n.text("Minus，减掉多余的，留下值得的，照片只在本机分析"))
            .task(id: LaunchPlayback(isActive: scenePhase == .active, reduceMotion: reduceMotion)) {
                await runAnimation()
            }
            .onChange(of: hasPlayed && canFinish && scenePhase == .active) { isReady in
                guard isReady, !didFinish else { return }
                didFinish = true
                onFinished()
            }
    }

    @MainActor
    private func runAnimation() async {
        guard scenePhase == .active, !hasPlayed else { return }
        do {
            if reduceMotion {
                stage = .ready
                try await Task.sleep(for: .milliseconds(180))
            } else {
                if stage == .initial {
                    withAnimation(.spring(response: 0.62, dampingFraction: 0.84)) { stage = .gathering }
                    try await Task.sleep(for: .milliseconds(320))
                }
                if !stage.hasSignature {
                    withAnimation(.timingCurve(0.22, 1, 0.36, 1, duration: 0.48)) { stage = .signed }
                    try await Task.sleep(for: .milliseconds(660))
                }
                if stage != .ready {
                    withAnimation(.easeOut(duration: 0.2)) { stage = .ready }
                    try await Task.sleep(for: .milliseconds(200))
                }
            }
            try Task.checkCancellation()
            // 准备完成后由 onChange 放行；慢网时安静停留，无需轮询或循环播放。
            hasPlayed = true
        } catch {
            // 视图消失时停止整段动画，不触发后续跳转。
            return
        }
    }
}

private struct LaunchScene: View {
    let stage: LaunchStage
    let reduceMotion: Bool

    var body: some View {
        GeometryReader { proxy in
            let isRegular = proxy.size.width >= 700
            let isCompact = proxy.size.height < 600
            let markSize: CGFloat = isRegular ? 320 : (isCompact ? 214 : 264)

            ZStack {
                Color.tidyBackground.ignoresSafeArea()

                VStack(spacing: 0) {
                    LaunchBrandMark(stage: stage, reduceMotion: reduceMotion)
                        .frame(width: markSize, height: markSize)
                        .padding(.bottom, isCompact ? 0 : 8)

                    HStack(alignment: .firstTextBaseline, spacing: 3) {
                        Text(verbatim: "Minus")
                            .font(.system(size: isRegular ? 54 : 42, weight: .semibold, design: .rounded))
                            .tracking(-1.6)
                            .foregroundStyle(Color.tidyInk)
                        Circle()
                            .fill(Color.tidyAccent)
                            .frame(width: isRegular ? 9 : 7, height: isRegular ? 9 : 7)
                    }
                    .opacity(stage.hasSignature ? 1 : 0)
                    .offset(y: reduceMotion || stage.hasSignature ? 0 : 8)

                    Text("减掉多余的，留下值得的")
                        .font(.system(size: isRegular ? 17 : 14, weight: .medium))
                        .foregroundStyle(Color.tidyMuted)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.top, 12)
                        .opacity(stage.hasSignature ? 1 : 0)
                        .offset(y: reduceMotion || stage.hasSignature ? 0 : 8)
                }
                .padding(.horizontal, 30)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .offset(y: isCompact ? -14 : -28)
            }
            .overlay(alignment: .bottom) {
                HStack(spacing: 6) {
                    Image(systemName: "lock.fill")
                        .font(.system(size: 10, weight: .medium))
                    Text("照片只在本机分析")
                        .font(.system(size: isRegular ? 13 : 11, weight: .medium))
                        .multilineTextAlignment(.center)
                }
                .foregroundStyle(Color.tidyMuted.opacity(0.8))
                .padding(.horizontal, 24)
                .padding(.bottom, isCompact ? 16 : 28)
                .opacity(stage.hasSignature ? 1 : 0)
            }
        }
    }
}

/// 用原生形状重现图标的两张相片与减号，不读取图库或解码示例照片。
private struct LaunchBrandMark: View {
    let stage: LaunchStage
    let reduceMotion: Bool

    var body: some View {
        GeometryReader { proxy in
            let unit = min(proxy.size.width, proxy.size.height) / 240
            let gathered = stage.hasSignature

            ZStack {
                RadialGradient(
                    colors: [Color.tidyAccent.opacity(0.09), .clear],
                    center: .center,
                    startRadius: 12 * unit,
                    endRadius: 116 * unit
                )
                .opacity(gathered ? 1 : 0)

                LaunchPhotoOutline(isFront: false)
                    .frame(width: 101 * unit, height: 137 * unit)
                    .rotationEffect(.degrees(gathered || reduceMotion ? -10 : -24))
                    .offset(
                        x: (gathered || reduceMotion ? -17 : -40) * unit,
                        y: (gathered || reduceMotion ? -3 : 10) * unit
                    )

                LaunchPhotoOutline(isFront: true)
                    .frame(width: 101 * unit, height: 137 * unit)
                    .rotationEffect(.degrees(gathered || reduceMotion ? 5 : 19))
                    .offset(
                        x: (gathered || reduceMotion ? 17 : 36) * unit,
                        y: (gathered || reduceMotion ? 3 : -9) * unit
                    )

                Capsule()
                    .fill(Color.tidyAccent)
                    .frame(width: 168 * unit, height: 36 * unit)
                    .shadow(color: Color.tidyAccent.opacity(0.12), radius: 16 * unit)
                    .scaleEffect(x: gathered ? 1 : 0.05, y: 1)
                    .opacity(gathered ? 1 : 0)
            }
            .frame(width: proxy.size.width, height: proxy.size.height)
            .opacity(stage == .initial ? 0 : 1)
            .scaleEffect(reduceMotion || stage != .initial ? 1 : 0.94)
        }
        .accessibilityHidden(true)
    }
}

private struct LaunchPhotoOutline: View {
    let isFront: Bool

    var body: some View {
        GeometryReader { proxy in
            let radius = proxy.size.width * 0.19
            RoundedRectangle(cornerRadius: radius, style: .continuous)
                .fill(isFront ? Color.tidyElevated : Color.tidySurface)
                .overlay {
                    RoundedRectangle(cornerRadius: radius, style: .continuous)
                        .strokeBorder(
                            Color.tidyMuted.opacity(isFront ? 0.48 : 0.26),
                            lineWidth: proxy.size.width * 0.046
                        )
                }
        }
    }
}
