import SwiftUI

struct SettingsView: View {
    let onShowOnboarding: () -> Void

    @EnvironmentObject private var purchaseStore: PurchaseStore
    @EnvironmentObject private var videoCompressionQuota: VideoCompressionQuota
    @EnvironmentObject private var photoLibrary: PhotoLibraryStore
    @AppStorage(PhotoListLimit.key) private var photoListLimit = PhotoListLimit.defaultValue
    @AppStorage(AppLanguage.storageKey) private var appLanguage = AppLanguage.system.rawValue
    @State private var showsPaywall = false
    @State private var showsOrganizeGuide = false
    @StateObject private var appIcons = AppIconStore()
#if DEBUG
    /// 点过「重置评分状态」后在按钮右边提示一下，避免以为没点上
    @State private var didResetReviewState = false
    @State private var showsStoreShowcase = false
    @State private var showsScanDebug = false
#endif

    private var versionText: String {
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String
        return [version, build].compactMap { $0 }.joined(separator: " (") + (version != nil && build != nil ? ")" : "")
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Button {
                        showsPaywall = true
                    } label: {
                        HStack(spacing: 12) {
                            Label(
                                purchaseStore.membershipLabel,
                                systemImage: purchaseStore.isPro ? "checkmark.seal.fill" : "sparkles"
                            )
                            .foregroundStyle(purchaseStore.isPro ? Color.tidyAccent : Color.tidyInk)
                            Spacer()
                            Text(L10n.text(purchaseStore.isPro ? "已解锁" : "查看方案"))
                                .foregroundStyle(Color.tidyMuted)
                            Image(systemName: "chevron.right")
                                .font(.caption.weight(.bold))
                                .foregroundStyle(Color.tidyMuted)
                        }
                    }

                    Button {
                        Task { _ = await purchaseStore.restorePurchases() }
                    } label: {
                        HStack {
                            Label("恢复购买", systemImage: "arrow.clockwise")
                            Spacer()
                            if purchaseStore.isPurchasing {
                                ProgressView()
                            }
                        }
                    }
                    .disabled(purchaseStore.isPurchasing)

                    if !purchaseStore.statusMessage.isEmpty {
                        Text(purchaseStore.statusMessage)
                            .font(.footnote)
                            .foregroundStyle(Color.tidyMuted)
                    }

                    HStack {
                        Label("用户编号", systemImage: "person.crop.circle")
                        Spacer()
                        Text(purchaseStore.displayUserID)
                            .font(.caption.monospaced())
                            .foregroundStyle(Color.tidyMuted)
                    }

#if DEBUG
                    Button(role: .destructive) {
                        photoLibrary.resetQuotaLedger()
                        videoCompressionQuota.reset()
                    } label: {
                        Label("重置免费额度（调试）", systemImage: "arrow.counterclockwise.circle")
                    }

                    // 仅重置系统评分请求记录，不改变免费额度。
                    Button(role: .destructive) {
                        photoLibrary.resetReviewState()
                        didResetReviewState = true
                        UINotificationFeedbackGenerator().notificationOccurred(.success)
                    } label: {
                        HStack {
                            Label("重置评分状态（调试）", systemImage: "star.slash")
                            Spacer()
                            if didResetReviewState {
                                Text("已重置")
                                    .font(.caption)
                                    .foregroundStyle(Color.tidyMuted)
                            }
                        }
                    }
#endif
                } header: {
                    Text("Minus Pro")
                } footer: {
                    Text(L10n.format("免费版可累计删除 %@，保留不占额度。实际价格以 App Store 为准。", FreeQuota.summaryText))
                }

                NotificationSettingsSection()

                Section("外观") {
                    NavigationLink {
                        AppIconPickerView()
                            .environmentObject(appIcons)
                    } label: {
                        HStack(spacing: 12) {
                            Image(appIcons.current.previewAssetName)
                                .resizable()
                                .frame(width: 32, height: 32)
                                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                                .accessibilityHidden(true)
                            Text("App 图标")
                            Spacer()
                            Text(L10n.text(appIcons.current.titleKey))
                                .font(.subheadline)
                                .foregroundStyle(Color.tidyMuted)
                        }
                    }
                }

                Section {
                    Picker(selection: $photoListLimit) {
                        ForEach(PhotoListLimit.options, id: \.self) { value in
                            Text(PhotoListLimit.label(value)).tag(value)
                        }
                    } label: {
                        Label("单组最多加载", systemImage: "square.stack.3d.down.right")
                    }
                    .pickerStyle(.menu)
                } header: {
                    Text("加载上限")
                } footer: {
                    Text("时间和相簿列表按当前类型筛选后，最多显示这么多项。照片和视频的缩略图按需加载；超出上限时列表顶部会说明。")
                }

                Section {
                    HStack {
                        Label("缓存占用", systemImage: "internaldrive")
                        Spacer()
                        if photoLibrary.isClearingCache {
                            ProgressView()
                                .controlSize(.small)
                        } else {
                            Text(ByteSizeText.full(photoLibrary.cacheSizeBytes))
                                .foregroundStyle(Color.tidyMuted)
                                .contentTransition(.numericText())
                        }
                    }

                    Button(role: .destructive) {
                        Task { await photoLibrary.clearCache() }
                    } label: {
                        Label(
                            L10n.text(photoLibrary.isClearingCache ? "正在清理…" : "清理缓存"),
                            systemImage: "trash"
                        )
                    }
                    .disabled(photoLibrary.isClearingCache)
                } header: {
                    Text("缓存")
                } footer: {
                    Text("照片原图和缩略图由系统照片图库按需提供，不会保存副本。清理会删除搜索分析索引和其他可重新生成的缓存；下次搜索可能需要重新分析。整理记录和待删除列表不会受影响。")
                }

                Section {
                    Picker(selection: $appLanguage) {
                        ForEach(AppLanguage.allCases) { language in
                            Text(language.titleKey).tag(language.rawValue)
                        }
                    } label: {
                        Label("App 语言", systemImage: "globe")
                    }
                    .pickerStyle(.menu)
                } footer: {
                    Text("默认跟随系统；也可以只为 Minus 选择语言。")
                }

                Section {
                    NavigationLink {
                        OrganizeControlsSettingsView()
                    } label: {
                        Label("整理页操作", systemImage: "hand.draw")
                    }
                } footer: {
                    Text("自定义整理页底部按钮从左到右的排列，以及上下左右四个滑动方向分别触发删除、保留、撤回、加入相簿还是留空。")
                }

                Section("整理偏好") {
                    Label("仅在设备上分析", systemImage: "lock.fill")
                    Label("保留原图和编辑记录", systemImage: "photo.on.rectangle")
                    Label("确认后才移入最近删除", systemImage: "checkmark.shield")
                }
                Section("使用帮助") {
                    Button {
                        showsOrganizeGuide = true
                    } label: {
                        Label("整理手势指引", systemImage: "hand.draw.fill")
                    }
                    Button(action: onShowOnboarding) {
                        Label("重新查看启动引导", systemImage: "sparkles.rectangle.stack")
                    }
                    // 反馈会话走后端工单，客服在管理台回复；有新回复时这一行显示红点
                    FeedbackEntryRow()
                }
#if DEBUG
                Section {
                    Button {
                        showsStoreShowcase = true
                    } label: {
                        Label("打开应用说明", systemImage: "iphone.gen3.radiowaves.left.and.right")
                    }
                } header: {
                    Text("商店截图")
                } footer: {
                    Text("共 5 张宣传页。进入后等待控件自动隐藏，再使用系统截图即可。")
                }

                Section {
                    Button {
                        showsScanDebug = true
                    } label: {
                        Label("打分引擎验证", systemImage: "sparkle.magnifyingglass")
                    }
                } header: {
                    Text("一键整理")
                } footer: {
                    Text("在真实相册上跑一遍打分引擎，逐张标记误判以统计各类判断的准确率。不会改动任何照片。")
                }
#endif
                Section("关于") {
                    HStack {
                        Text("Minus")
                        Spacer()
                        Text(versionText.isEmpty ? "—" : versionText)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            // 传入当前语言的标题，避免导航栏复用切换前缓存的文字。
            .navigationTitle(L10n.text("设置"))
            .navigationBarTitleDisplayMode(.inline)
            .task {
                appIcons.refresh()
                await photoLibrary.refreshCacheSize()
            }
            .fullScreenCover(isPresented: $showsPaywall) {
                PaywallView(entryReason: "settings")
            }
            .sheet(isPresented: $showsOrganizeGuide) {
                OrganizeGuideView { showsOrganizeGuide = false }
            }
#if DEBUG
            .fullScreenCover(isPresented: $showsStoreShowcase) {
                StoreShowcaseView {
                    showsStoreShowcase = false
                }
            }
            .fullScreenCover(isPresented: $showsScanDebug) {
                TidyScanDebugView {
                    showsScanDebug = false
                }
            }
#endif
        }
    }
}

private struct NotificationSettingsSection: View {
    @EnvironmentObject private var reminders: OrganizeReminderStore
    @Environment(\.openURL) private var openURL

    var body: some View {
        Section {
            Toggle(isOn: Binding(get: { reminders.isEnabled }, set: reminders.setEnabled)) {
                Label("开启推送", systemImage: "bell")
            }

            Picker(selection: Binding(get: { reminders.frequency }, set: reminders.setFrequency)) {
                ForEach(OrganizeReminderFrequency.allCases, id: \.self) { frequency in
                    Text(LocalizedStringKey(frequency.titleKey)).tag(frequency)
                }
            } label: {
                Label("整理提醒", systemImage: "calendar")
            }
            .pickerStyle(.menu)

            if OrganizeReminderStore.showsPreview {
                Button("试发整理提醒", action: reminders.startPreview)
                    .disabled(!reminders.isEnabled)
            }

            switch reminders.status {
            case .ready, .previewScheduled, .previewFailed:
                EmptyView()
            case .permissionRequired:
                Button("允许通知") { reminders.refresh(requestPermission: true) }
            case .systemDisabled:
                Button("前往设置") {
                    if let url = URL(string: UIApplication.openNotificationSettingsURLString) {
                        openURL(url)
                    }
                }
            case .failed:
                Button("重试") { reminders.refresh(requestPermission: true) }
            }
        } header: {
            Text("推送设置")
        } footer: {
            switch reminders.status {
            case .systemDisabled:
                Text("请在系统设置中允许通知，以接收整理提醒。")
            case .failed:
                Text("暂时无法安排整理提醒，请重试。")
            case .previewScheduled:
                Text("已安排试发。锁屏或退出 App 后查看通知。")
            case .previewFailed:
                Text("试发失败，请再试一次。")
            case .ready where OrganizeReminderStore.showsPreview:
                Text("每 10 秒试发一条，共 6 条。")
            default:
                EmptyView()
            }
        }
        .disabled(reminders.isUpdating)
    }
}
