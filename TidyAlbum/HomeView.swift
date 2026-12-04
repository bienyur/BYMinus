import SwiftUI

/// 首页：顶部日期与品牌名，接着是进度看板，再是合集轮播大图（点开进整理页），往下是分组磁贴和相册管理
struct HomeView: View {
    @EnvironmentObject private var purchaseStore: PurchaseStore
    @EnvironmentObject private var remoteConfig: RemoteConfigStore

    /// 首页常驻在视图树里，切到别的标签时只是隐藏；隐藏期间自动轮播暂停
    let isVisible: Bool
    /// 首页只展示不修改，所有决定都在整理页里做
    let inbox: [PhotoItem]
    /// 轮播的几个合集：最近新增、那年今月、截图之类，每个占一张卡
    let collections: [PhotoCollectionPreview]
    @Binding var showImportPicker: Bool
    let isLibraryAuthorized: Bool
    let isLibraryAccessDenied: Bool
    let isLibraryLoading: Bool
    let progressTotalCount: Int
    let reviewedCount: Int
    let remainingCount: Int
    /// 每年每月的整理进度，进度卡底下的小柱子和详情页都用它
    let yearProgress: [YearProgress]
    let groups: [PhotoGroup]
    let isScanning: Bool
    let albumCount: Int
    @Binding var hasShownResumeBanner: Bool
    let resumeReviewedCount: Int
    let resumeRemainingCount: Int
    let onOpenSearch: () -> Void
    /// 点了进度卡。每月进度详情由 ContentView 弹，它还要负责点月份后切到整理页、整理完再弹回来
    let onOpenProgress: () -> Void
    /// 点了预览卡：合集为 nil 表示这张卡展示的是整理队列本身；
    /// 照片是卡片当时的封面，整理页要从它开始
    let onOpenOrganize: (PhotoCollectionPreview?, PhotoItem) -> Void
    let onHeroReady: () -> Void
    let onOpenPaywall: () -> Void
    let onStartTrial: (PaywallPlan) -> Void
    let onOpenCategory: (GroupSection) -> Void
    let onOpenAlbums: () -> Void
    let onOpenVideoCompression: () -> Void
    let onLoadNextBatch: () -> Void
    let onRequestAccess: () -> Void
    let onScan: () -> Void

    @State private var isResumeBannerVisible = false
    /// 首页轮播使用两个槽位：一个展示，另一个在背后预加载。
    @State private var heroSlotIDs: [String?] = [nil, nil]
    @State private var activeHeroSlot = 0
    @State private var readyHeroIDs: Set<String> = []
    @State private var wantsHeroSwitch = false
    /// 用户手动选中的那屏。非空时自动轮播暂停，停在这里
    @State private var pinnedHeroID: String?
    /// isVisible 的 @State 镜像：轮播循环是长驻 Task，读 let 属性拿到的是启动时的旧值，必须经 @State 才能读到最新
    @State private var isHeroRotationPaused = false
    /// 刚在分类栏里点中、正等封面就绪再切过去的那屏
    @State private var pendingHeroID: String?

    /// 首页可以滚动，图片区域用固定高度就够，不必再按屏幕反推；加高一些让合集大图更有沉浸感
    private static let heroHeight: CGFloat = 320
    /// 首页所有卡片统一的圆角
    private static let cardRadius: CGFloat = 26
    private static let categoryColumns = [
        GridItem(.flexible(minimum: 0), spacing: 12),
        GridItem(.flexible(minimum: 0), spacing: 12)
    ]
    private var sections: [GroupSection] {
        makeGroupSections(from: groups)
    }

    var body: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: 16) {
                titleRow
                HomeProgressCard(
                    reviewedCount: reviewedCount,
                    totalCount: progressTotalCount,
                    yearProgress: yearProgress,
                    onOpenDetail: onOpenProgress
                )
                heroSection
                membershipOffer
                groupsHeader
                groupsContent
                albumsEntry
                PrivacyFootnote()
                    .padding(.top, 4)
                videoCompressionEntry
            }
            .padding(.horizontal, 18)
            .padding(.top, 10)
            .padding(.bottom, 22)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .overlay(alignment: .top) { resumeBanner }
        .task(id: resumeReviewedCount) {
            guard resumeReviewedCount > 0, !hasShownResumeBanner else { return }
            hasShownResumeBanner = true

            withAnimation(.spring(response: 0.38, dampingFraction: 0.82)) {
                isResumeBannerVisible = true
            }

            try? await Task.sleep(nanoseconds: 3_200_000_000)
            guard !Task.isCancelled else { return }
            dismissResumeBanner()
        }
        // 合集重算后要从头开始轮播，id 变了就重启这个循环
        .task(id: heroSlides.map(\.id)) {
            await rotateHeroPreview()
        }
        .onAppear { isHeroRotationPaused = !isVisible }
        .onChange(of: isVisible) { visible in
            isHeroRotationPaused = !visible
        }
    }

    /// 日期小字压在品牌名上方，像一份当天的整理清单；右边是搜索
    private var titleRow: some View {
        HStack(alignment: .bottom) {
            VStack(alignment: .leading, spacing: 1) {
                // 模板交给系统按语言排版：中文“10月27日 星期二”，英文“Tuesday, October 27”
                Text(L10n.date(Date(), template: "MMMMdEEEE"))
                    .font(.system(size: 13, weight: .semibold, design: .rounded))
                    .foregroundStyle(Color.tidyMuted)

                HStack(alignment: .firstTextBaseline, spacing: 3) {
                    Text("Minus")
                        .font(.system(size: 34, weight: .heavy, design: .rounded))
                        .tracking(-0.8)
                        .foregroundStyle(Color.tidyInk)
                    // 品牌色小圆点当句号，呼应“做减法”
                    Circle()
                        .fill(Color.tidyAccent)
                        .frame(width: 8, height: 8)
                }
            }

            Spacer()

            if isLibraryAuthorized {
                Button(action: onOpenSearch) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 17, weight: .bold))
                        .foregroundStyle(Color.tidyAccent)
                        .frame(width: 44, height: 44)
                        .background(Color.tidySurface, in: Circle())
                        .overlay(Circle().stroke(Color.tidyHairline, lineWidth: 1))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("搜索照片")
            }
        }
    }

    /// 首页预览：三屏依次是「上次整理」（整个图库的队列，从上次停下的地方接着来）、照片盲盒、最近新增。
    /// 没手动选过时每 7 秒自动换下一个；左下角的分类栏把几个分类名都摆出来，当前的大号纯白、其余缩小半透明，
    /// 点半透明的那个就切过去并停在那里，点当前的那个和点卡片一样直接开始整理。
    @ViewBuilder
    private var heroSection: some View {
        if !isLibraryAuthorized || (isLibraryLoading && inbox.isEmpty) {
            LibraryConnectionView(
                isLoading: isLibraryLoading,
                isAccessDenied: isLibraryAccessDenied,
                contentHeight: Self.heroHeight,
                onRequestAccess: onRequestAccess
            )
        } else if inbox.isEmpty {
            EmptyInboxView(
                showImportPicker: $showImportPicker,
                isAuthorized: true,
                remainingCount: remainingCount,
                contentHeight: Self.heroHeight,
                onLoadNextBatch: onLoadNextBatch,
                onRequestAccess: onRequestAccess
            )
        } else if let slide = currentSlide {
            let titleSlide = highlightedSlide ?? slide

            // 点的是哪个合集、封面是哪张，整理页就从那儿开始
            Button {
                onOpenOrganize(slide.collection, slide.cover)
            } label: {
                ZStack(alignment: .bottomLeading) {
                    heroCard(at: 0)
                    heroCard(at: 1)

                    // 轮播卡片里正在展示的那张是 zIndex(1)，叠在上面的标题必须更高，否则一切换就被新卡片盖住
                    heroTitleBlock(titleSlide)
                        .padding(.leading, 18)
                        .padding(.bottom, 14)
                        // 右下角是“开始整理”圆钮，标题区给它让出位置
                        .padding(.trailing, 18 + PhotoCard.startButtonSize + 14)
                        .zIndex(3)
                }
                .frame(height: Self.heroHeight)
                .clipShape(RoundedRectangle(cornerRadius: 30, style: .continuous))
            }
            .buttonStyle(CardPressStyle())
            // 字符串插值不会查本地化表，带变量的文案统一交给 L10n.format
            .accessibilityLabel(L10n.format("整理%@ · %lld 项", L10n.text(titleSlide.title), titleSlide.count))
            .accessibilityHint("打开整理页")
            // 旁白用户上下轻扫切换合集，对应点分类栏里的其他分类
            .accessibilityAdjustableAction { direction in
                stepHero(by: direction == .increment ? 1 : -1)
            }
            .frame(maxWidth: .infinity)
        }
    }

    /// 大卡左下角的标题区：分类栏 + 封面日期
    private func heroTitleBlock(_ slide: HeroSlide) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            heroCategoryBar(selectedID: slide.id)

            // 封面那张自己的拍摄日期，提示这是合集里的哪个时间段。
            // 不接点击，点在日期上照样算点卡片
            Text(slide.cover.title)
                .font(.system(size: 13, weight: .semibold, design: .rounded))
                .foregroundStyle(.white.opacity(0.75))
                .lineLimit(1)
                .id(slide.cover.id)
                .transition(.opacity)
                .allowsHitTesting(false)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// 分类栏：所有分类名排成一行，当前的大号纯白，其余小一号、半透明，
    /// 一眼看得出这里还有别的分类可以换。英文、俄文放不下时整行换小一号字，再不行再小一号。
    private func heroCategoryBar(selectedID: String) -> some View {
        ViewThatFits(in: .horizontal) {
            heroCategoryRow(selectedID: selectedID, selectedSize: 24, otherSize: 15)
            heroCategoryRow(selectedID: selectedID, selectedSize: 20, otherSize: 13)
            // 最后一档允许压缩字号，再长的译名也不会顶到右下角的圆钮
            heroCategoryRow(selectedID: selectedID, selectedSize: 17, otherSize: 12, allowsShrinking: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .animation(.spring(response: 0.32, dampingFraction: 0.85), value: selectedID)
        // 整卡已经带了旁白的上下轻扫切换，这里不再让旁白逐个念分类名
        .accessibilityHidden(true)
    }

    private func heroCategoryRow(
        selectedID: String,
        selectedSize: CGFloat,
        otherSize: CGFloat,
        allowsShrinking: Bool = false
    ) -> some View {
        HStack(alignment: .lastTextBaseline, spacing: allowsShrinking ? 10 : 14) {
            ForEach(heroSlides, id: \.id) { slide in
                let isSelected = slide.id == selectedID
                // title 是纯 String，不会自动查表，必须显式走 L10n
                Text(L10n.text(slide.title))
                    .font(.system(size: isSelected ? selectedSize : otherSize, weight: .heavy, design: .rounded))
                    .tracking(isSelected ? -0.4 : 0)
                    .foregroundStyle(.white.opacity(isSelected ? 1 : 0.45))
                    .lineLimit(1)
                    .minimumScaleFactor(allowsShrinking ? 0.6 : 1)
                    .fixedSize(horizontal: !allowsShrinking, vertical: false)
                    // 压缩时当前分类最后才缩，保证它始终最显眼
                    .layoutPriority(isSelected ? 1 : 0)
                    .shadow(color: .black.opacity(0.3), radius: 6, y: 1)
                    // 上下多留一点点击范围，半透明的小字也好点中
                    .padding(.vertical, 6)
                    .contentShape(Rectangle())
                    // 子视图的点击手势优先于外层卡片按钮，点分类名只切换，不会顺手打开整理页
                    .onTapGesture { tapHeroCategory(slide) }
            }
        }
    }

    /// 点当前分类等于点卡片；点别的分类就切过去并钉住
    @MainActor
    private func tapHeroCategory(_ slide: HeroSlide) {
        guard slide.id != highlightedHeroID else {
            onOpenOrganize(slide.collection, slide.cover)
            return
        }
        AnalyticsReporter.shared.track(.homeCollectionSwitch(method: "tab", collection: slide.id))
        selectHero(slide.id)
    }

    /// 旁白的上下轻扫：按顺序切到前一个或后一个合集
    @MainActor
    private func stepHero(by step: Int) {
        guard let index = heroSlides.firstIndex(where: { $0.id == highlightedHeroID }) else { return }
        let target = index + step
        guard heroSlides.indices.contains(target) else { return }
        AnalyticsReporter.shared.track(.homeCollectionSwitch(method: "accessibility", collection: heroSlides[target].id))
        selectHero(heroSlides[target].id)
    }

    /// 轮播的一屏内容：第一屏固定是整个图库（上次整理），后面是照片盲盒和最近新增
    private struct HeroSlide {
        let id: String
        /// 分类栏里的名字，选中时就是卡片上的大标题
        let title: String
        /// 已经本地化好的范围说明，例如「最近一周」「2024年10月」
        let scopeText: String
        let count: Int
        let symbol: String
        let cover: PhotoItem
        /// nil 表示这张卡展示的是整个图库的整理队列，不是某个合集
        let collection: PhotoCollectionPreview?
    }

    private static let allSlideID = "all"

    private var heroSlides: [HeroSlide] {
        var slides: [HeroSlide] = []

        // 整理队列按拍摄时间从新到旧、跳过已整理的，队首就是上次停下的地方
        if let cover = inbox.first {
            slides.append(HeroSlide(
                id: Self.allSlideID,
                title: "上次整理",
                scopeText: L10n.text("从上次停下的地方继续"),
                // 图库里所有没整理过的，不只是已经装进队列的这一批
                count: remainingCount > 0 ? remainingCount : inbox.count,
                symbol: "photo.on.rectangle.angled",
                cover: cover,
                collection: nil
            ))
        }

        slides += collections.map { collection in
            // 盲盒今天这批开完了还留着这屏，范围说明换成「明天再来」
            let isFinishedBlindBox = collection.kind.isBlindBox && collection.count == 0
            return HeroSlide(
                id: collection.id,
                title: collection.kind.title,
                scopeText: isFinishedBlindBox ? L10n.text("今日已开完 · 明天再来") : collection.kind.scopeText,
                count: collection.count,
                symbol: collection.kind.symbol,
                cover: collection.cover,
                collection: collection
            )
        }
        return slides
    }

    /// 标题显示哪一屏：用户刚选的那个（封面可能还在加载）优先，否则是正在展示的那个
    private var highlightedHeroID: String? {
        pendingHeroID ?? currentSlide?.id
    }

    private var highlightedSlide: HeroSlide? {
        heroSlides.first { $0.id == highlightedHeroID }
    }

    private var currentSlide: HeroSlide? {
        slide(at: activeHeroSlot) ?? heroSlides.first
    }

    private func slide(at slot: Int) -> HeroSlide? {
        guard heroSlotIDs.indices.contains(slot) else { return nil }
        if let id = heroSlotIDs[slot] {
            return heroSlides.first { $0.id == id }
        }
        // 第一次 task 启动前先显示第一个合集，避免首页出现一帧空白。
        if slot == 0, heroSlotIDs.allSatisfy({ $0 == nil }) {
            return heroSlides.first
        }
        return nil
    }

    @ViewBuilder
    private func heroCard(at slot: Int) -> some View {
        if let slide = slide(at: slot) {
            // 标题不画在卡片里，由 heroSection 统一叠一层，换照片时标题能单独做上下滚动
            PhotoCard(
                photo: slide.cover,
                scopeText: slide.scopeText,
                count: slide.count,
                symbol: slide.symbol,
                isActive: activeHeroSlot == slot,
                cardHeight: Self.heroHeight,
                onArtworkReady: onHeroReady,
                onMediaReady: markHeroReady
            )
            // 带上封面 id：“全部”这屏的封面是队首，整理一张就换一张，id 不变的话 ArtworkView 不会重新取图
            .id("\(slot)-\(slide.id)-\(slide.cover.id)")
            .opacity(activeHeroSlot == slot ? 1 : 0)
            .allowsHitTesting(activeHeroSlot == slot)
            .zIndex(activeHeroSlot == slot ? 1 : 0)
        }
    }

    @MainActor
    private func rotateHeroPreview() async {
        let slides = heroSlides
        guard !slides.isEmpty else {
            heroSlotIDs = [nil, nil]
            readyHeroIDs.removeAll()
            return
        }

        // 合集列表变了会重启这里；用户手动选的那屏还在就接着停在那，不在了才回到第一屏
        let pinnedIndex = pinnedHeroID.flatMap { id in slides.firstIndex { $0.id == id } }
        if pinnedIndex == nil { pinnedHeroID = nil }
        let startIndex = pinnedIndex ?? 0

        // 合集按固定顺序轮播，不再随机，所以背后那个槽位预载的就是下一个合集
        heroSlotIDs = [
            slides[startIndex].id,
            slides.count > 1 ? slides[(startIndex + 1) % slides.count].id : nil
        ]
        activeHeroSlot = 0
        readyHeroIDs.removeAll()
        wantsHeroSwitch = false
        pendingHeroID = nil

        while !Task.isCancelled {
            try? await Task.sleep(for: .seconds(7))
            guard !Task.isCancelled else { return }
            // 用户手动选过就不再自动换；首页被隐藏时也不换
            guard pinnedHeroID == nil, !isHeroRotationPaused else { continue }
            wantsHeroSwitch = true
            advanceHeroIfReady()
        }
    }

    /// 在分类栏里点中了某个分类：钉住这一屏，把它放进背后的槽位，封面就绪就交叉淡化过去
    @MainActor
    private func selectHero(_ id: String) {
        pinnedHeroID = id
        UISelectionFeedbackGenerator().selectionChanged()

        guard currentSlide?.id != id else {
            // 点的就是正在展示的那屏（或在切换途中又点回来），取消待切换即可
            pendingHeroID = nil
            wantsHeroSwitch = false
            return
        }

        let targetSlot = activeHeroSlot == 0 ? 1 : 0
        if heroSlotIDs[targetSlot] != id {
            heroSlotIDs[targetSlot] = id
            // 槽位换了内容，得等新封面重新报就绪
            if let slide = heroSlides.first(where: { $0.id == id }) {
                readyHeroIDs.remove(slide.cover.id)
            }
        }

        pendingHeroID = id
        wantsHeroSwitch = true
        advanceHeroIfReady()

        // 封面迟迟没好（比如要从 iCloud 下）也不能让点击像没反应，最多等 0.8 秒先切过去，卡片里会转圈
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(800))
            guard pendingHeroID == id else { return }
            advanceHeroIfReady(force: true)
        }
    }

    /// 就绪状态按封面照片的 id 记，PhotoCard 回调给的就是照片 id
    @MainActor
    private func markHeroReady(_ id: String) {
        readyHeroIDs.insert(id)
        advanceHeroIfReady()
    }

    /// force 用于手动选择的兜底：封面没就绪也切过去
    @MainActor
    private func advanceHeroIfReady(force: Bool = false) {
        let nextSlot = activeHeroSlot == 0 ? 1 : 0
        guard wantsHeroSwitch,
              let nextSlide = slide(at: nextSlot),
              force || readyHeroIDs.contains(nextSlide.cover.id) else { return }

        withAnimation(.easeInOut(duration: 0.55)) {
            activeHeroSlot = nextSlot
        }
        wantsHeroSwitch = false
        pendingHeroID = nil

        // 等交叉淡化完成再替换已经退到背后的槽位，避免旧画面提前消失露出底色。
        let preloadSlot = nextSlot == 0 ? 1 : 0
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(600))
            // 这期间用户又点了别的标签，背后槽位已被占用，不能再覆盖
            guard !Task.isCancelled, activeHeroSlot == nextSlot, !wantsHeroSwitch else { return }

            let slides = heroSlides
            guard let currentIndex = slides.firstIndex(where: { $0.id == nextSlide.id }) else { return }

            let preload = slides[(currentIndex + 1) % slides.count]
            let previousPreloadID = heroSlotIDs[preloadSlot]
            heroSlotIDs[preloadSlot] = preload.id
            if preload.id != previousPreloadID {
                readyHeroIDs.remove(preload.cover.id)
            }
        }
    }

    @ViewBuilder
    private var membershipOffer: some View {
        if shouldShowMembershipOffer {
            Button(action: openMembershipOffer) {
                HStack(spacing: 14) {
                    Image(systemName: "crown.fill")
                        .font(.system(size: 22, weight: .bold))
                        .foregroundStyle(Color.tidyOnAccent)
                        .frame(width: 48, height: 48)
                        .background(.black.opacity(0.16), in: Circle())

                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 7) {
                            Text(membershipOfferTitle)
                                .font(.system(size: 18, weight: .black, design: .rounded))
                                // 宽度不够时让标题缩放让位，而不是把角标挤成两行
                                .lineLimit(1)
                                .minimumScaleFactor(0.8)
                            Text(membershipOfferBadge)
                                .font(.system(size: 10, weight: .black, design: .rounded))
                                .foregroundStyle(Color.tidyAccent)
                                .lineLimit(1)
                                // 角标按内容取足宽度、不参与压缩，否则英文会换行
                                .fixedSize(horizontal: true, vertical: false)
                                .padding(.horizontal, 7)
                                .padding(.vertical, 3)
                                .background(.black.opacity(0.74), in: Capsule())
                        }
                        if let subtitle = membershipOfferSubtitle {
                            Text(subtitle)
                                .font(.system(size: 13, weight: .semibold, design: .rounded))
                                .opacity(0.72)
                                .lineLimit(1)
                                .minimumScaleFactor(0.78)
                        }
                    }

                    Spacer(minLength: 4)

                    Group {
                        if purchaseStore.isPurchasing {
                            ProgressView()
                                .tint(Color.tidyOnAccent)
                        } else {
                            Image(systemName: "chevron.right")
                                .font(.system(size: 14, weight: .black))
                        }
                    }
                    .frame(width: 34, height: 34)
                    .background(.black.opacity(0.10), in: Circle())
                }
                .foregroundStyle(Color.tidyOnAccent)
                .padding(14)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(
                    LinearGradient(
                        colors: [Color.tidyAccent, Color.tidyKeep],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ),
                    in: RoundedRectangle(cornerRadius: 24, style: .continuous)
                )
                .overlay {
                    RoundedRectangle(cornerRadius: 24, style: .continuous)
                        .stroke(.white.opacity(0.30), lineWidth: 1)
                }
                .shadow(color: Color.tidyAccent.opacity(0.18), radius: 14, y: 7)
            }
            .buttonStyle(.plain)
            .disabled(purchaseStore.isPurchasing || purchaseStore.isPro)
            .accessibilityLabel(membershipOfferAccessibilityLabel)
        }
    }

    private func openMembershipOffer() {
        if let trial = eligibleHomeTrial {
            onStartTrial(trial.plan)
        } else {
            onOpenPaywall()
        }
    }

    /// 首页只宣传 StoreKit 确实返回、且 RevenueCat 判定当前用户可领取的试用。
    private var eligibleHomeTrial: (plan: PaywallPlan, days: Int)? {
        for plan in purchaseStore.plans {
            if let days = purchaseStore.eligibleFreeTrialDays(for: plan) {
                return (plan, days)
            }
        }
        return nil
    }

    /// 标题两种状态都是“升级 Minus Pro”，能领试用时后面的小胶囊换成“免费试用”。
    /// 首页不展示续费价格，续费金额由随后弹出的 Apple 支付确认页展示
    private var membershipOfferTitle: String {
        L10n.text("升级 Minus Pro")
    }

    private var membershipOfferBadge: String {
        guard eligibleHomeTrial != nil else { return L10n.text("限时优惠") }
        return L10n.text("免费试用")
    }

    private var membershipOfferSubtitle: String? {
        guard eligibleHomeTrial == nil else { return L10n.text("解锁全部会员功能") }
        return L10n.text("解锁无限整理与清理")
    }

    private var membershipOfferAccessibilityLabel: String {
        guard eligibleHomeTrial != nil else { return L10n.text("查看 Minus Pro 优惠方案") }
        return L10n.text("升级 Minus Pro") + "，" + L10n.text("免费试用")
    }

    /// 调试包固定保留首页优惠入口，方便反复检查内购页面；正式包只向非会员展示。
    private var shouldShowMembershipOffer: Bool {
#if DEBUG
        true
#else
        isLibraryAuthorized
            && remoteConfig.config.purchase.paywallEnabled
            && !purchaseStore.isPro
#endif
    }

    /// 分组标题：右边在已有分类时显示分类数，后台还在扫描就换成一枚“正在分析”的小标签
    private var groupsHeader: some View {
        HStack(alignment: .lastTextBaseline) {
            VStack(alignment: .leading, spacing: 3) {
                Text("分组整理")
                    .font(.system(size: 22, weight: .bold, design: .rounded))
                    .foregroundStyle(Color.tidyInk)
                Text("按类别批量清理，先挑最省心的一组")
                    .font(.system(size: 13, weight: .medium, design: .rounded))
                    .foregroundStyle(Color.tidyMuted)
            }

            Spacer(minLength: 8)

            if isScanning, !sections.isEmpty {
                HStack(spacing: 6) {
                    ProgressView()
                        .controlSize(.mini)
                        .tint(Color.tidyAccent)
                    Text("正在分析")
                }
                .font(.system(size: 12, weight: .bold, design: .rounded))
                .foregroundStyle(Color.tidyAccent)
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(Color.tidyAccent.opacity(0.12), in: Capsule())
            } else if !sections.isEmpty {
                Text(L10n.format("%lld 类", sections.count))
                    .font(.system(size: 13, weight: .semibold, design: .rounded))
                    .foregroundStyle(Color.tidyMuted)
            }
        }
        .padding(.top, 10)
    }

    @ViewBuilder
    private var groupsContent: some View {
        // 扫描提示与已有分类并存，避免扫描期间整个列表消失
        if isScanning, sections.isEmpty {
            scanningRow
        }

        if sections.isEmpty {
            if !isScanning {
                emptyStateCard
            }
        } else {
            // 首页只留分类入口，两列照片磁贴，具体方案进去再看
            LazyVGrid(columns: Self.categoryColumns, spacing: 12) {
                ForEach(sections) { section in
                    CategoryTile(section: section) { onOpenCategory(section) }
                }
            }
        }
    }

    /// 相册管理入口，和分类入口同一种行样式
    @ViewBuilder
    private var albumsEntry: some View {
        if isLibraryAuthorized {
            EntryRow(
                symbol: "rectangle.stack",
                tint: Color.tidyAccent,
                title: L10n.text("相册管理"),
                subtitle: albumCount > 0
                    ? L10n.format("%@ 个相簿 · 新建或删除", albumCount.formatted())
                    : L10n.text("还没有相簿 · 新建一个"),
                action: onOpenAlbums
            )
            .background(Color.tidySurface, in: RoundedRectangle(cornerRadius: Self.cardRadius, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: Self.cardRadius, style: .continuous)
                    .stroke(Color.tidyHairline, lineWidth: 1)
            )
        }
    }

    private var videoCompressionEntry: some View {
        EntryRow(
            symbol: "arrow.down.right.and.arrow.up.left",
            tint: .tidyCyan,
            title: L10n.text("视频压缩"),
            subtitle: L10n.text("保留拍摄时间、位置和相簿顺序"),
            action: onOpenVideoCompression
        )
        .background(Color.tidySurface, in: RoundedRectangle(cornerRadius: Self.cardRadius, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: Self.cardRadius, style: .continuous)
                .stroke(Color.tidyHairline, lineWidth: 1)
        )
    }

    @ViewBuilder
    private var resumeBanner: some View {
        if isResumeBannerVisible {
            ResumeBanner(
                reviewedCount: resumeReviewedCount,
                remainingCount: resumeRemainingCount,
                onClose: dismissResumeBanner
            )
            .padding(.horizontal, 18)
            .padding(.top, 12)
            .transition(.move(edge: .top).combined(with: .opacity))
            .zIndex(20)
        }
    }

    /// 还没有任何分类时的扫描占位：两块骨架磁贴 + 一行说明，和扫完后的磁贴网格占同样的位置
    private var scanningRow: some View {
        VStack(alignment: .leading, spacing: 12) {
            LazyVGrid(columns: Self.categoryColumns, spacing: 12) {
                ForEach(0..<2, id: \.self) { _ in
                    RoundedRectangle(cornerRadius: 22, style: .continuous)
                        .fill(Color.tidySurface)
                        .frame(height: CategoryTile.height)
                        .overlay {
                            RoundedRectangle(cornerRadius: 22, style: .continuous)
                                .stroke(Color.tidyHairline, lineWidth: 1)
                        }
                        .overlay {
                            ProgressView()
                                .tint(Color.tidyAccent)
                        }
                }
            }

            Text("正在本机分析相似照片…")
                .font(.system(size: 13, weight: .semibold, design: .rounded))
                .foregroundStyle(Color.tidyMuted)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var emptyStateCard: some View {
        HStack(alignment: .top, spacing: 14) {
            Image(systemName: "checkmark.seal.fill")
                .font(.system(size: 20, weight: .bold))
                .foregroundStyle(Color.tidyKeep)
                .frame(width: 42, height: 42)
                .background(Color.tidyKeep.opacity(0.13), in: RoundedRectangle(cornerRadius: 12, style: .continuous))

            VStack(alignment: .leading, spacing: 8) {
                Text("暂未发现可合并的相似照片")
                    .font(.system(size: 16, weight: .bold, design: .rounded))
                    .foregroundStyle(Color.tidyInk)
                Text("分析已在本机完成。导入更多照片后可以再次扫描。")
                    .font(.system(size: 13, weight: .medium, design: .rounded))
                    .foregroundStyle(Color.tidyMuted)
                    .fixedSize(horizontal: false, vertical: true)
                Button { onScan() } label: {
                    Label("重新扫描", systemImage: "arrow.clockwise")
                        .font(.system(size: 13, weight: .bold, design: .rounded))
                        .foregroundStyle(Color.tidyOnAccent)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 7)
                        .background(Color.tidyAccent, in: Capsule())
                }
                .buttonStyle(CardPressStyle())
                .padding(.top, 2)
            }

            Spacer(minLength: 0)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.tidySurface, in: RoundedRectangle(cornerRadius: Self.cardRadius, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: Self.cardRadius, style: .continuous)
                .stroke(Color.tidyHairline, lineWidth: 1)
        )
    }

    private func dismissResumeBanner() {
        withAnimation(.easeInOut(duration: 0.22)) {
            isResumeBannerVisible = false
        }
    }
}

/// 首页卡片的按压反馈：大块卡片只微缩一点，按下去有实感又不晃眼
struct CardPressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .opacity(configuration.isPressed ? 0.9 : 1)
            .animation(.spring(response: 0.25, dampingFraction: 0.75), value: configuration.isPressed)
    }
}

/// 首页上的入口行：图标、标题、说明和右侧箭头
private struct EntryRow: View {
    let symbol: String
    let tint: Color
    let title: String
    let subtitle: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 14) {
                // 圆角方块图标，和分组磁贴左上角的图标同一种形状
                Image(systemName: symbol)
                    .font(.system(size: 17, weight: .bold))
                    .foregroundStyle(tint)
                    .frame(width: 42, height: 42)
                    .background(tint.opacity(0.13), in: RoundedRectangle(cornerRadius: 12, style: .continuous))

                VStack(alignment: .leading, spacing: 3) {
                    Text(title)
                        .font(.system(size: 16, weight: .bold, design: .rounded))
                        .foregroundStyle(Color.tidyInk)
                    Text(subtitle)
                        .font(.system(size: 13, weight: .medium, design: .rounded))
                        .foregroundStyle(Color.tidyMuted)
                        .lineLimit(1)
                }
                .layoutPriority(1)

                Spacer(minLength: 0)

                Image(systemName: "chevron.right")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(Color.tidyMuted.opacity(0.7))
            }
            .padding(14)
            .contentShape(Rectangle())
        }
        .buttonStyle(CardPressStyle())
        .accessibilityLabel("\(title)，\(subtitle)")
    }
}

/// 首页分组磁贴：用这一类最新的一张照片当封面，左上角是分类图标，底部大字写数量，
/// 下面一行补充组数和体积。没有封面时退回分类色的渐变底。
private struct CategoryTile: View {
    let section: GroupSection
    let action: () -> Void

    /// 扫描占位的骨架磁贴也用这个高度，扫完替换时页面不跳
    static let height: CGFloat = 168
    private static let radius: CGFloat = 22

    var body: some View {
        Button(action: action) {
            ZStack(alignment: .bottomLeading) {
                cover

                // 底部压暗托住文字，顶部轻压一点让图标在亮照片上也清楚
                LinearGradient(
                    stops: [
                        .init(color: .black.opacity(0.28), location: 0),
                        .init(color: .black.opacity(0.05), location: 0.35),
                        .init(color: .black.opacity(0.82), location: 1)
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )

                VStack(alignment: .leading, spacing: 0) {
                    HStack {
                        Image(systemName: section.symbol)
                            .font(.system(size: 13, weight: .bold))
                            .foregroundStyle(Color.tidyOnAccent)
                            .frame(width: 30, height: 30)
                            .background(section.tint, in: RoundedRectangle(cornerRadius: 9, style: .continuous))

                        Spacer(minLength: 0)

                        Image(systemName: "arrow.up.right")
                            .font(.system(size: 11, weight: .black))
                            .foregroundStyle(.white.opacity(0.9))
                            .frame(width: 26, height: 26)
                            .background(.ultraThinMaterial, in: Circle())
                    }

                    Spacer(minLength: 0)

                    Text(L10n.text(section.id))
                        .font(.system(size: 15, weight: .bold, design: .rounded))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)

                    HStack(alignment: .firstTextBaseline, spacing: 3) {
                        Text(section.photoCount.formatted())
                            .font(.system(size: 24, weight: .heavy, design: .rounded))
                            .monospacedDigit()
                        Text(section.unitText)
                            .font(.system(size: 12, weight: .bold, design: .rounded))
                            .opacity(0.75)
                    }
                    .foregroundStyle(.white)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)

                    if !section.detailText.isEmpty {
                        Text(section.detailText)
                            .font(.system(size: 11, weight: .semibold, design: .rounded))
                            .foregroundStyle(.white.opacity(0.62))
                            .lineLimit(1)
                            .minimumScaleFactor(0.85)
                    }
                }
                .padding(12)
            }
            .frame(maxWidth: .infinity)
            .frame(height: Self.height)
            .clipShape(RoundedRectangle(cornerRadius: Self.radius, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: Self.radius, style: .continuous)
                    .stroke(Color.tidyHairline, lineWidth: 1)
            }
            .contentShape(RoundedRectangle(cornerRadius: Self.radius, style: .continuous))
        }
        .buttonStyle(CardPressStyle())
        .accessibilityLabel("\(L10n.text(section.id))，\(section.summary)")
    }

    @ViewBuilder
    private var cover: some View {
        if let photo = section.coverPhoto {
            // 分类内容变了封面也要换，ArtworkView 只在出现时取图，靠 id 让它重建
            ArtworkView(photo: photo)
                .id(photo.id)
        } else {
            LinearGradient(
                colors: [section.tint.opacity(0.45), Color.tidySurface],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
        }
    }
}

/// 某个分类下的具体方案，从首页的分类入口进来
struct CategoryDetailView: View {
    let section: GroupSection
    let onBack: () -> Void
    let onOpenGroup: (PhotoGroup) -> Void

    var body: some View {
        VStack(spacing: 0) {
            header

            ScrollView(.vertical, showsIndicators: false) {
                VStack(spacing: 14) {
                    ForEach(section.groups) { group in
                        GroupCard(group: group) { onOpenGroup(group) }
                    }
                }
                .padding(.horizontal, 18)
                .padding(.top, 4)
                .padding(.bottom, 24)
            }
        }
        // 盖在首页之上，必须撑满并且不透明
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.tidyBackground)
    }

    private var header: some View {
        HStack(spacing: 12) {
            Button(action: onBack) {
                Image(systemName: "chevron.left")
                    .font(.system(size: 23, weight: .bold))
                    .foregroundStyle(Color.tidyInk)
                    .frame(width: 54, height: 54)
                    .background(Color.tidySurface, in: Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("返回")

            VStack(alignment: .leading, spacing: 2) {
                Text(L10n.text(section.id))
                    .font(.system(size: 22, weight: .bold, design: .rounded))
                    .foregroundStyle(Color.tidyInk)
                Text(section.summary)
                    .font(.system(size: 13, weight: .medium, design: .rounded))
                    .foregroundStyle(Color.tidyMuted)
            }

            Spacer(minLength: 0)
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 10)
        .background(Color.tidyBackground)
    }
}

private struct ResumeBanner: View {
    let reviewedCount: Int
    let remainingCount: Int
    let onClose: () -> Void

    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: "arrow.right.circle.fill")
                .font(.system(size: 24, weight: .semibold))
                .foregroundStyle(Color.tidyAccent)
                .frame(width: 42, height: 42)
                .background(Color.tidyAccent.opacity(0.12), in: Circle())

            VStack(alignment: .leading, spacing: 3) {
                Text("继续上次整理")
                    .font(.system(size: 18, weight: .bold, design: .rounded))
                Text(L10n.format("上次已整理 %@ 项 · 还剩 %@ 项", reviewedCount.formatted(), remainingCount.formatted()))
                    .font(.system(size: 14, weight: .medium, design: .rounded))
                    .foregroundStyle(Color.tidyMuted)
            }

            Spacer(minLength: 8)

            Button(action: onClose) {
                Image(systemName: "xmark")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(Color.tidyMuted)
                    .frame(width: 32, height: 32)
                    .background(Color.tidyMuted.opacity(0.10), in: Circle())
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("关闭继续整理提示")
        }
        .padding(14)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .stroke(Color.white.opacity(0.08), lineWidth: 1)
        }
        .shadow(color: Color.black.opacity(0.12), radius: 20, y: 10)
    }
}

struct LibraryConnectionView: View {
    let isLoading: Bool
    let isAccessDenied: Bool
    let contentHeight: CGFloat
    let onRequestAccess: () -> Void

    var body: some View {
        VStack(spacing: 16) {
            if isLoading {
                ProgressView()
                    .controlSize(.large)
                    .tint(Color.tidyAccent)
                Text("正在读取照片和视频…")
                    .font(.system(size: 20, weight: .bold, design: .rounded))
                Text("数据只在这台设备上处理")
                    .font(.system(size: 14, weight: .medium, design: .rounded))
                    .foregroundStyle(Color.tidyMuted)
            } else {
                Image(systemName: "photo.on.rectangle.angled")
                    .font(.system(size: 48, weight: .medium))
                    .foregroundStyle(Color.tidyAccent)
                Text("选择照片图库")
                    .font(.system(size: 23, weight: .bold, design: .rounded))
                Text(L10n.text(isAccessDenied ? "你已关闭照片访问，可在系统设置中重新开启。" : "在下一步选择要整理的照片和视频。"))
                    .font(.system(size: 15, weight: .medium, design: .rounded))
                    .foregroundStyle(Color.tidyMuted)
                    .multilineTextAlignment(.center)

                Button(action: onRequestAccess) {
                    Text(L10n.text(isAccessDenied ? "前往设置" : "继续"))
                }
                    .font(.system(size: 15, weight: .bold, design: .rounded))
                    .foregroundStyle(Color.tidyOnAccent)
                    .padding(.horizontal, 24)
                    .padding(.vertical, 12)
                    .background(Color.tidyAccent, in: Capsule())
                    .buttonStyle(.plain)
            }
        }
        .frame(maxWidth: .infinity)
        .frame(height: contentHeight)
        .padding(.horizontal, 24)
        .background(Color.tidySurface, in: RoundedRectangle(cornerRadius: 30, style: .continuous))
    }
}

private struct EmptyInboxView: View {
    @Binding var showImportPicker: Bool
    let isAuthorized: Bool
    let remainingCount: Int
    let contentHeight: CGFloat
    let onLoadNextBatch: () -> Void
    let onRequestAccess: () -> Void

    var body: some View {
        VStack(spacing: 16) {
            Image(systemName: remainingCount == 0 && isAuthorized ? "checkmark.seal.fill" : "photo.on.rectangle.angled")
                .font(.system(size: 48))
                .foregroundStyle(remainingCount == 0 && isAuthorized ? Color.tidyKeep : Color.tidyAccent)
            Text(L10n.text(isAuthorized ? (remainingCount == 0 ? "相册已经整理完成" : "当前批次已完成") : "选择照片图库"))
                .font(.system(size: 23, weight: .bold, design: .rounded))
            Text(emptyDescription)
                .font(.system(size: 15, weight: .medium, design: .rounded))
                .foregroundStyle(Color.tidyMuted)

            Button {
                if !isAuthorized {
                    onRequestAccess()
                } else if remainingCount > 0 {
                    onLoadNextBatch()
                } else {
                    showImportPicker = true
                }
            } label: {
                Text(L10n.text(isAuthorized ? (remainingCount == 0 ? "导入照片或视频" : "加载下一批") : "继续"))
            }
                .font(.system(size: 15, weight: .bold, design: .rounded))
                .foregroundStyle(Color.tidyOnAccent)
                .padding(.horizontal, 22)
                .padding(.vertical, 12)
                .background(Color.tidyAccent, in: Capsule())
        }
        .frame(maxWidth: .infinity)
        .frame(height: contentHeight)
        .background(Color.tidySurface, in: RoundedRectangle(cornerRadius: 30, style: .continuous))
    }

    private var emptyDescription: String {
        guard isAuthorized else { return L10n.text("在下一步选择要整理的照片和视频。") }
        guard remainingCount > 0 else { return L10n.text("暂时没有更多待整理项目。") }
        return L10n.format("还有 %lld 项等待整理。", remainingCount)
    }
}

/// 同一分类下的所有方案，分类名只在分区标题出现一次
struct GroupSection: Identifiable {
    let id: String
    let symbol: String
    let tint: Color
    let groups: [PhotoGroup]

    var photoCount: Int {
        groups.reduce(0) { $0 + $1.photoCount }
    }

    var byteSize: Int64 {
        groups.reduce(0) { $0 + $1.byteSize }
    }

    /// 首页磁贴的封面：这个类别里最新的一张。只要一张，单次遍历取最大值，不必整体排序
    var coverPhoto: PhotoItem? {
        groups
            .lazy
            .flatMap(\.photos)
            .max { ($0.capturedAt ?? .distantPast) < ($1.capturedAt ?? .distantPast) }
    }

    /// 全是视频时按“段”计，否则按“项”
    var unitText: String {
        groups.allSatisfy { $0.photos.allSatisfy(\.isVideo) }
            ? L10n.text("段")
            : L10n.text("项")
    }

    /// 数量之外的补充信息：几组、占多大。体积是后台回填的，还没算出来时先不显示，避免闪一下 0 KB
    var detailText: String {
        var parts: [String] = []
        if groups.count > 1 {
            parts.append(L10n.format("%lld 组", groups.count))
        }
        if byteSize > 0 {
            parts.append(ByteSizeText.full(byteSize))
        }
        return parts.joined(separator: " · ")
    }

    var summary: String {
        var parts: [String] = []
        if groups.count > 1 {
            parts.append(L10n.format("%lld 组", groups.count))
        }
        parts.append(L10n.format("%@ %@", photoCount.formatted(), unitText))
        if byteSize > 0 {
            parts.append(ByteSizeText.full(byteSize))
        }
        return parts.joined(separator: " · ")
    }
}

/// 把分组按分类名归并：首页只展示分类入口，具体方案进分类页再看
func makeGroupSections(from groups: [PhotoGroup]) -> [GroupSection] {
    var order: [String] = []
    var buckets: [String: [PhotoGroup]] = [:]

    for group in groups {
        if buckets[group.title] == nil {
            order.append(group.title)
        }
        buckets[group.title, default: []].append(group)
    }

    return order.compactMap { title in
        guard let items = buckets[title], let first = items.first else { return nil }
        return GroupSection(
            id: title,
            symbol: first.symbol,
            tint: first.tint,
            groups: items
        )
    }
}

private struct GroupCard: View {
    let group: PhotoGroup
    let action: () -> Void

    private let previewColumns = [
        GridItem(.flexible(minimum: 0), spacing: 8),
        GridItem(.flexible(minimum: 0), spacing: 8)
    ]

    /// 分类名已经在分区标题上，卡片只放预览图，因此每格可以给得更大
    private var previewPhotos: [PhotoItem] {
        Array(group.photos.prefix(2))
    }

    private var hiddenCount: Int {
        max(group.photoCount - previewPhotos.count, 0)
    }

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 12) {
                LazyVGrid(columns: previewColumns, spacing: 8) {
                    ForEach(Array(previewPhotos.enumerated()), id: \.element.id) { index, photo in
                        ArtworkView(photo: photo)
                            .aspectRatio(1, contentMode: .fit)
                            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                            .overlay {
                                if index == previewPhotos.count - 1, hiddenCount > 0 {
                                    ZStack {
                                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                                            .fill(.black.opacity(0.42))
                                        Text("+\(hiddenCount.formatted())")
                                            .font(.system(size: 24, weight: .bold, design: .rounded))
                                            .foregroundStyle(.white)
                                    }
                                }
                            }
                    }
                }

                HStack(spacing: 6) {
                    Text(L10n.format("%@ 张", group.photoCount.formatted()))
                        .font(.system(size: 15, weight: .bold, design: .rounded))
                        .foregroundStyle(Color.tidyInk)

                    if group.byteSize > 0 {
                        Text("·")
                            .foregroundStyle(Color.tidyMuted)
                        HStack(spacing: 4) {
                            // 组内存在未下载的照片时才加云端标识
                            if group.hasCloudPhotos {
                                Image(systemName: "icloud")
                                    .font(.system(size: 12, weight: .bold))
                            }
                            Text(ByteSizeText.full(group.byteSize))
                        }
                        .font(.system(size: 14, weight: .semibold, design: .rounded))
                        .foregroundStyle(group.tint)
                        .lineLimit(1)
                    }

                    Spacer(minLength: 0)

                    Image(systemName: "chevron.right")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(group.tint)
                }
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.tidySurface, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 24, style: .continuous)
                    .stroke(Color.tidyHairline, lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
        .frame(maxWidth: .infinity)
    }
}
