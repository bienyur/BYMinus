import Photos
import SwiftUI
import UIKit

/// 首次进入引导页前先取得照片访问权限；拒绝后留在此页，开启权限后自动放行。
struct PhotoLibraryPermissionView: View {
    @Binding var authorization: PHAuthorizationStatus
    let canRequestAccess: Bool

    @Environment(\.openURL) private var openURL
    @Environment(\.scenePhase) private var scenePhase
    @State private var isRequestingAccess = false

    var body: some View {
        GeometryReader { proxy in
            ScrollView {
                VStack(spacing: 32) {
                    Image(systemName: "photo.on.rectangle.angled")
                        .font(.system(size: 66, weight: .medium))
                        .foregroundStyle(Color.tidyAccent)
                        .frame(width: 160, height: 160)
                        .background(
                            Color.tidyAccent.opacity(0.10),
                            in: RoundedRectangle(cornerRadius: 48, style: .continuous)
                        )
                        .accessibilityHidden(true)

                    VStack(spacing: 14) {
                        Text("连接你的相册")
                            .font(.system(size: 32, weight: .bold, design: .rounded))
                            .foregroundStyle(Color.tidyInk)

                        Text(accessDescription)
                            .font(.system(size: 16, weight: .medium, design: .rounded))
                            .foregroundStyle(Color.tidyMuted)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .multilineTextAlignment(.center)

                    Label("照片和分析结果都留在这台设备上", systemImage: "lock.shield")
                        .font(.system(size: 14, weight: .medium, design: .rounded))
                        .foregroundStyle(Color.tidyMuted)
                        .padding(20)
                        .frame(maxWidth: .infinity)
                        .background(
                            Color.tidySurface,
                            in: RoundedRectangle(cornerRadius: 20, style: .continuous)
                        )
                }
                .padding(.horizontal, 28)
                .padding(.vertical, 36)
                .frame(maxWidth: 520)
                .frame(maxWidth: .infinity, minHeight: proxy.size.height)
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            VStack(spacing: 14) {
                Button(action: requestAccess) {
                    HStack(spacing: 10) {
                        if isRequestingAccess {
                            ProgressView()
                                .tint(Color.tidyOnAccent)
                        }
                        Text(L10n.text(isRequestingAccess
                            ? "正在等待授权…"
                            : (requiresSettings ? "前往设置" : "继续")))
                    }
                    .font(.system(size: 17, weight: .bold, design: .rounded))
                    .foregroundStyle(Color.tidyOnAccent)
                    .frame(maxWidth: .infinity)
                    .frame(minHeight: 56)
                    .background(
                        Color.tidyAccent,
                        in: RoundedRectangle(cornerRadius: 18, style: .continuous)
                    )
                }
                .buttonStyle(.plain)
                .disabled(isRequestingAccess)

                Text("你可以允许访问全部照片，或仅选择部分照片。")
                    .font(.system(size: 12, weight: .medium, design: .rounded))
                    .foregroundStyle(Color.tidyMuted)
                    .multilineTextAlignment(.center)
            }
            .padding(.horizontal, 28)
            .padding(.top, 16)
            .padding(.bottom, 20)
            .frame(maxWidth: 520)
            .frame(maxWidth: .infinity)
            .background(Color.tidyBackground)
        }
        .background {
            ZStack {
                Color.tidyBackground
                RadialGradient(
                    colors: [Color.tidyAccent.opacity(0.10), .clear],
                    center: .topTrailing,
                    startRadius: 10,
                    endRadius: 360
                )
            }
            .ignoresSafeArea()
        }
        .task(id: canRequestAccess && scenePhase == .active) {
            // 页面会在启动动画下提前创建，真正显示且 App 在前台时才弹系统授权。
            guard canRequestAccess, scenePhase == .active,
                  PHPhotoLibrary.authorizationStatus(for: .readWrite) == .notDetermined else { return }
            requestAccess()
        }
    }

    private var requiresSettings: Bool {
        authorization == .denied || authorization == .restricted
    }

    private var accessDescription: String {
        switch authorization {
        case .denied:
            return L10n.text("你已关闭照片访问，可在系统设置中重新开启。")
        case .restricted:
            return L10n.text("照片访问受到系统限制，请检查屏幕使用时间或设备管理设置。")
        default:
            return L10n.text("在下一步选择要整理的照片和视频。")
        }
    }

    private func requestAccess() {
        guard !isRequestingAccess else { return }
        let currentStatus = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        authorization = currentStatus

        switch currentStatus {
        case .notDetermined:
            isRequestingAccess = true
            Task { @MainActor in
                authorization = await PHPhotoLibrary.requestAuthorization(for: .readWrite)
                isRequestingAccess = false
            }
        case .denied, .restricted:
            guard let settingsURL = URL(string: UIApplication.openSettingsURLString) else { return }
            openURL(settingsURL)
        default:
            break
        }
    }
}
