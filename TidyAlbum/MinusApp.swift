import SwiftUI

@main
struct MinusApp: App {
    @Environment(\.scenePhase) private var scenePhase
    @StateObject private var purchaseStore = PurchaseStore()
    @StateObject private var videoCompressionQuota = VideoCompressionQuota()
    @StateObject private var remoteConfig = RemoteConfigStore()
    @StateObject private var accountStore = AccountStore()
    /// 反馈会话放在 App 级别：设置页入口要显示新回复红点，反馈页也要用同一份数据
    @StateObject private var feedbackStore = FeedbackStore()
    @StateObject private var reminders = OrganizeReminderStore()
    @State private var didInitializeUserServices = false
    @State private var hasFinishedLaunch = false
    @AppStorage(AppLanguage.storageKey) private var appLanguage = AppLanguage.system.rawValue

    var body: some Scene {
        WindowGroup {
            AppRootView(onLaunchReady: { hasFinishedLaunch = true })
                // 石墨主题是深色，锁定深色才能让状态栏、弹窗、系统控件跟着走
                .preferredColorScheme(.dark)
                .environmentObject(purchaseStore)
                .environmentObject(videoCompressionQuota)
                .environmentObject(remoteConfig)
                .environmentObject(accountStore)
                .environmentObject(feedbackStore)
                .environmentObject(reminders)
                .environment(\.locale, selectedLocale)
                .task(id: scenePhase) {
                    if scenePhase == .active { reminders.refresh() }
                }
                .onChange(of: scenePhase) { phase in
                    guard phase == .active else { return }
                    // 独立任务不会被系统授权弹窗引起的 inactive 状态取消。
                    Task { await remoteConfig.refreshIfNeeded() }
                }
                .onChange(of: appLanguage) { _ in
                    reminders.refresh()
                }
                .task {
                    AnalyticsReporter.shared.track(.appOpen(launchSource: "cold_start"))
                    // 配置请求本身等待首次联网授权，放行后直接继续初始化。
                    await remoteConfig.refresh()
                }
                .task(id: hasFinishedLaunch && remoteConfig.loadState.isLoaded) {
                    // 启动遮罩淡出后才配置购买组件，避免磁盘、钥匙串和 SDK 初始化抢占动画帧。
                    guard hasFinishedLaunch, remoteConfig.loadState.isLoaded,
                          !didInitializeUserServices else { return }
                    didInitializeUserServices = true

                    await purchaseStore.start()
                    let registered = await accountStore.start(userID: purchaseStore.userID)
                    if registered {
                        AnalyticsReporter.shared.track(.accountReady(source: "network"))
                    }
                }
        }
    }

    private var selectedLocale: Locale {
        Locale(identifier: (AppLanguage(rawValue: appLanguage) ?? .system).resolvedIdentifier)
    }
}
