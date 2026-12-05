import SwiftUI

@MainActor
struct AppIconPickerView: View {
    @EnvironmentObject private var appIcons: AppIconStore
    @EnvironmentObject private var purchaseStore: PurchaseStore
    @EnvironmentObject private var photoLibrary: PhotoLibraryStore
    @EnvironmentObject private var remoteConfig: RemoteConfigStore
    @Environment(\.scenePhase) private var scenePhase
    @AppStorage(AppIconMilestones.storageKey) private var highestOrganizedCount = 0
    @State private var showsPaywall = false

    private var organizedCount: Int { max(highestOrganizedCount, photoLibrary.reviewedCount) }
    private var hasProAccess: Bool { purchaseStore.isPro || !remoteConfig.config.purchase.paywallEnabled }
    private var checkingMembership: Bool {
        remoteConfig.config.purchase.paywallEnabled && !purchaseStore.hasSyncedEntitlements
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 28) {
                iconGroup([.graphite])

                VStack(alignment: .leading, spacing: 12) {
                    sectionHeading("会员限定", detail: "开启 Minus Pro，解锁极光专属图标。")
                    if checkingMembership {
                        HStack(spacing: 8) {
                            if purchaseStore.isLoading { ProgressView().controlSize(.small) }
                            Text("正在确认会员状态…")
                            if !purchaseStore.isLoading {
                                Button("重试") { Task { await purchaseStore.start() } }
                            }
                        }
                        .font(.caption)
                        .foregroundStyle(Color.tidyMuted)
                        .padding(.horizontal, 18)
                    }
                    iconGroup(AppIcon.allCases.filter(\.isMemberExclusive))
                }

                VStack(alignment: .leading, spacing: 12) {
                    sectionHeading("整理成就", detail: "每一次整理，都在为新的外观积攒进度。")
                    HStack {
                        Text(L10n.format("累计整理 %lld 项", organizedCount))
                        Spacer()
                        Text("解锁后永久保留")
                    }
                    .font(.caption)
                    .foregroundStyle(Color.tidyMuted)
                    .padding(.horizontal, 18)
                    iconGroup(AppIcon.allCases.filter { $0.requiredOrganizedCount != nil })
                }

                if !appIcons.supportsChanging {
                    Text("当前设备暂不支持切换图标。")
                        .font(.footnote)
                        .foregroundStyle(Color.tidyMuted)
                        .padding(.horizontal, 18)
                }
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 18)
            .frame(maxWidth: 640)
            .frame(maxWidth: .infinity)
        }
        .background(Color.tidyBackground.ignoresSafeArea())
        .navigationTitle("App 图标")
        .navigationBarTitleDisplayMode(.inline)
        .tint(Color.tidyAccent)
        .fullScreenCover(isPresented: $showsPaywall) {
            PaywallView(entryReason: "app_icons")
        }
        .alert("无法切换图标", isPresented: Binding(
            get: { appIcons.errorMessage != nil },
            set: { if !$0 { appIcons.errorMessage = nil } }
        )) {
            Button("好", role: .cancel) { appIcons.errorMessage = nil }
        } message: {
            Text(appIcons.errorMessage ?? "")
        }
        .task {
            appIcons.refresh()
            AppIconMilestones().record(organizedCount: photoLibrary.reviewedCount)
            if checkingMembership { await purchaseStore.start() }
        }
        .onChange(of: scenePhase) { phase in
            if phase == .active { appIcons.refresh() }
        }
    }

    private func sectionHeading(_ title: LocalizedStringKey, detail: LocalizedStringKey) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title)
                .font(.title3.weight(.bold))
                .foregroundStyle(Color.tidyInk)
                .accessibilityAddTraits(.isHeader)
            Text(detail)
                .font(.subheadline)
                .foregroundStyle(Color.tidyMuted)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 18)
    }

    private func iconGroup(_ icons: [AppIcon]) -> some View {
        VStack(spacing: 0) {
            ForEach(icons) { icon in
                iconRow(icon)
                if icon != icons.last {
                    Divider()
                        .overlay(Color.tidyHairline)
                        .padding(.leading, 106)
                        .padding(.trailing, 20)
                }
            }
        }
        .background(Color.tidySurface, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
    }

    private func iconRow(_ icon: AppIcon) -> some View {
        let selected = appIcons.current == icon
        let unlocked = icon.isUnlocked(isPro: hasProAccess, organizedCount: organizedCount)
        let canOpenPaywall = icon.isMemberExclusive && !checkingMembership

        return Button {
            guard !selected else { return }
            if unlocked {
                appIcons.select(icon, isPro: hasProAccess, organizedCount: organizedCount)
            } else if canOpenPaywall {
                showsPaywall = true
            }
        } label: {
            HStack(spacing: 18) {
                Image(icon.previewAssetName)
                    .resizable()
                    .frame(width: 68, height: 68)
                    .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .strokeBorder(Color.white.opacity(0.12), lineWidth: 1)
                    }
                    .opacity(unlocked || selected ? 1 : 0.6)
                    .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: 5) {
                    Text(L10n.text(icon.titleKey))
                        .font(.headline)
                        .foregroundStyle(Color.tidyInk)
                    if let required = icon.requiredOrganizedCount {
                        Text(L10n.format("整理 %lld 项后解锁", required))
                            .font(.subheadline)
                            .foregroundStyle(Color.tidyMuted)
                        if !unlocked {
                            ProgressView(value: Double(min(organizedCount, required)), total: Double(required))
                                .tint(Color.tidyAccent)
                                .frame(maxWidth: 180)
                                .accessibilityLabel(L10n.format("还差 %lld 项", max(0, required - organizedCount)))
                        }
                    } else if icon.isMemberExclusive {
                        Text(L10n.text(unlocked ? "会员已解锁" : "Minus Pro 专属"))
                            .font(.subheadline)
                            .foregroundStyle(Color.tidyMuted)
                    }
                }
                Spacer(minLength: 4)
                Group {
                    if appIcons.changingTo == icon {
                        ProgressView().tint(Color.tidyAccent)
                    } else if selected {
                        Image(systemName: "checkmark")
                            .font(.title3.weight(.semibold))
                            .foregroundStyle(Color.tidyAccent)
                    } else if !unlocked {
                        Image(systemName: "lock.fill")
                            .font(.body)
                            .foregroundStyle(Color.tidyMuted)
                    }
                }
                .frame(width: 24)
            }
            .padding(20)
            .frame(minHeight: 110)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(appIcons.changingTo != nil || !appIcons.supportsChanging || (!unlocked && !canOpenPaywall))
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityValue(L10n.text(selected ? "当前图标" : unlocked ? "已解锁" : "未解锁"))
    }
}
