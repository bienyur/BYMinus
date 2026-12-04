import Photos
import SwiftUI
import UIKit

/// 整理页顶部进度条的数据。文案由调用方拼好并本地化，比例单独给，进度条才画得出来
struct SwipeProgress: Equatable {
    let text: String
    /// 0...1，超出范围画的时候会被夹住
    let fraction: Double
    /// 跟在进度后面的小标签，比如分组标记模式下的“已标记删除”
    var badge: String?
}

/// 拖动过程中的判定反馈：朝哪个方向、绑了什么动作、离阈值还有多远
private struct SwipeDragFeedback: Equatable {
    let direction: SwipeDirection
    let action: SwipeDirectionAction
    /// 0...1，到 1 表示已越过阈值，松手就会生效
    let progress: Double

    var isArmed: Bool { progress >= 1 }

    /// 越过阈值时的方向，用来在刚越线的那一下给触感反馈
    var armedDirection: SwipeDirection? { isArmed ? direction : nil }

    /// 染色渐变从被拖向的那条边铺进来
    var washStart: UnitPoint {
        switch direction {
        case .up: .top
        case .down: .bottom
        case .left: .leading
        case .right: .trailing
        }
    }
}

/// 整理页卡片浮层统一底色：深色毛玻璃 + 细描边，压在亮色照片上也读得清。
/// 传 fill 时换成实心（比如实况播放中的高亮）
private struct OrganizeChromeBackground: ViewModifier {
    var fill: Color?

    func body(content: Content) -> some View {
        content
            .background {
                if let fill {
                    Capsule().fill(fill)
                } else {
                    Capsule().fill(.ultraThinMaterial)
                        .overlay(Capsule().fill(.black.opacity(0.25)))
                }
            }
            .overlay(Capsule().strokeBorder(.white.opacity(fill == nil ? 0.14 : 0), lineWidth: 1))
            .environment(\.colorScheme, .dark)
    }
}

/// 整理页按钮的按压反馈：按下微缩，松开回弹
struct SwipePressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.9 : 1)
            .animation(.spring(response: 0.22, dampingFraction: 0.7), value: configuration.isPressed)
    }
}

/// 全屏整理：上下左右滑动照片，或使用底部操作栏做决定
struct FullScreenSwipeView: View {
    /// 第一张是当前照片，后面的只做预载
    let photos: [PhotoItem]
    /// 顶部进度条，整理页不需要就给 nil
    let progress: SwipeProgress?
    @Binding var dragOffset: CGSize
    let isAnimatingOut: Bool
    let canUndo: Bool
    /// 整理页队列暂时为空时显示原地加载，不退出全屏。
    let isLoadingPhotos: Bool
    /// 分组内预览走完可以自动返回；主整理页则由续批结果决定。
    let closesWhenEmpty: Bool
    /// 参数是卡片飞出屏幕的方向：滑动时用实际方向，点按钮时用设置里绑定的方向
    let onDelete: (SwipeDirection) -> Void
    let onKeep: (SwipeDirection) -> Void
    let onUndo: () -> Void
    /// 只有整理页需要“添加”，分组里的标记模式传 nil 就不显示
    var onAdd: (() -> Void)?
    let onClose: () -> Void
    /// 整理页用自己的提示条显示分享失败。
    var onShareFailure: (() -> Void)?
    /// 滑动挑相簿用的候选列表；为空时“加入相簿”方向自动失效
    var albums: [PhotoAlbum] = []
    var onAddToAlbum: ((PhotoAlbum) -> Void)?

    /// 手指没松开时的相簿挑选现场
    private struct AlbumPickSession: Equatable {
        /// 触发挑选的方向，决定卡片保留哪一轴的位移
        let direction: SwipeDirection
        /// 进入挑选那一刻的位移，之后的横向偏移都相对它计算
        let anchor: CGSize
        let index: Int
    }

    /// 进入挑选后退出条件放宽，横向扫动时不会轻易掉出挑选状态
    private static let albumReleaseScale: CGFloat = 0.6
    /// 横向推出这么多才换一格
    private static let albumScrollStepOffset: CGFloat = 52
    /// 换完一格后要退回这个范围内才重新蓄力。回中线比换格线紧得多，
    /// 两者之间留出一大段缓冲，手指往回带过了头也不会顺手在反方向换一格。
    private static let albumScrollRearmOffset: CGFloat = 16
    /// 推过这条线才开始连发，之前都是推一次只走一格
    private static let albumScrollRepeatOffset: CGFloat = 104
    /// 推到这么远达到最高速
    private static let albumScrollMaxOffset: CGFloat = 200
    /// 连发速度区间，单位是每秒几个相簿
    private static let albumScrollMinRate: CGFloat = 3
    private static let albumScrollMaxRate: CGFloat = 14
    private static let albumScrollTick: CGFloat = 1.0 / 60.0
    /// 相簿列表渐显时从上方滑下来的距离
    private static let albumStripSlide: CGFloat = 36
    /// 中间图片/视频的圆角
    private static let photoCornerRadius: CGFloat = 22
    /// 照片卡左右留出的空隙
    private static let photoHorizontalInset: CGFloat = 12
    private static let albumChipWidth: CGFloat = 132
    private static let albumChipSpacing: CGFloat = 10

    /// 底部按钮顺序与滑动方向绑定都来自设置页，改完立刻生效
    @AppStorage(OrganizeControlsPreference.buttonOrderKey)
    private var buttonOrderRaw = OrganizeControlsPreference.defaultButtonOrderRaw
    @AppStorage(OrganizeControlsPreference.swipeActionKey)
    private var swipeActionRaw = OrganizeControlsPreference.defaultSwipeActionRaw

    /// 手指还没松开的相簿挑选现场；为 nil 表示不在挑选状态
    @State private var albumPick: AlbumPickSession?
    /// 连发的方向（-1 / 0 / 1）、速度（每秒几个相簿）与不足一格的累计量
    @State private var albumScrollSign = 0
    @State private var albumScrollRate: CGFloat = 0
    @State private var albumScrollProgress: CGFloat = 0
    @State private var albumScrollTimer: Timer?
    @State private var photoInfo = OrganizePhotoInfoPresentation()
    @State private var photoForPreview: PhotoItem?
    /// 当前这张的原片是否只在 iCloud：照片在信息胶囊里标一朵云，视频的控制条改成「点击下载播放」
    @State private var isCurrentMediaInCloud = false
    @StateObject private var videoPlayback = VideoPlaybackModel()
    /// 视频和实况共用的静音偏好，默认静音并记住上次选择
    @AppStorage("minus.organize.videoMuted") private var isVideoMuted = true
    @StateObject private var motionPlayback = MotionPhotoPlaybackModel()
    @GestureState private var isHoldingMotion = false
    @Environment(\.scenePhase) private var scenePhase

    private var currentPhoto: PhotoItem? { photos.first }

    private var controls: OrganizeControlsPreference {
        OrganizeControlsPreference(buttonOrderRaw: buttonOrderRaw, swipeActionRaw: swipeActionRaw)
    }

    /// 当前拖动的主方向：横纵两轴里位移更大的那一边说了算
    private var draggingDirection: SwipeDirection? {
        guard abs(dragOffset.width) > 1 || abs(dragOffset.height) > 1 else { return nil }
        if abs(dragOffset.width) >= abs(dragOffset.height) {
            return dragOffset.width < 0 ? .left : .right
        }
        return dragOffset.height < 0 ? .up : .down
    }

    /// 任意方向上的拖动幅度，用来淡入下一张并让浮层控件让路
    private var dragDistance: CGFloat {
        max(abs(dragOffset.width), abs(dragOffset.height))
    }

    /// 相簿挑选可用的前提：设置里绑了方向，且这个入口确实拿到了相簿
    private var canPickAlbum: Bool {
        !albums.isEmpty && onAddToAlbum != nil && !controls.albumDirections.isEmpty
    }

    private var pickedAlbum: PhotoAlbum? {
        guard let albumPick, albums.indices.contains(albumPick.index) else { return nil }
        return albums[albumPick.index]
    }

    /// 相簿方向比横向分量领先多少。用差值而不是“谁是主方向”，
    /// 这样普通左右滑带的一点上扬永远算不出正值，斜着拖时也是连续变化不会跳。
    private func albumLead(_ translation: CGSize, direction: SwipeDirection) -> CGFloat {
        direction.distance(in: translation) - abs(direction.crossAxisDistance(in: translation))
    }

    /// 取所有“会把当前这张带走”的方向里拖得最远的那个。
    /// 不看主方向，避免斜着拖时下一张的透明度在两个方向间跳变。
    /// 挑相簿时松手是加入相簿、不换照片，横向扫得再远也不该把下一张带出来。
    private func nextPhotoOpacity(threshold: CGFloat) -> Double {
        guard threshold > 0, albumPick == nil else { return 0 }
        let reach = SwipeDirection.allCases
            .filter { controls.decision(for: $0) != nil }
            .map { $0.distance(in: dragOffset) }
            .max() ?? 0
        return min(max(Double(reach / threshold), 0), 1)
    }

    /// 主方向绑了松手即生效的动作才给反馈；方向留空、相簿方向、没得撤的撤回都不染色不盖章
    private func dragFeedback(threshold: CGFloat) -> SwipeDragFeedback? {
        guard threshold > 0, albumPick == nil, let direction = draggingDirection else { return nil }

        let action = controls.action(for: direction)
        switch action {
        case .delete, .keep:
            break
        case .undo:
            guard canUndo else { return nil }
        case .album, .none:
            return nil
        }

        let progress = min(max(Double(direction.distance(in: dragOffset) / threshold), 0), 1)
        guard progress > 0 else { return nil }
        return SwipeDragFeedback(direction: direction, action: action, progress: progress)
    }

    /// 底部按钮跟着手势点亮：朝哪个判定拖，对应的按钮就逐渐填满颜色；挑相簿时“添加”常亮
    private func dockEmphasis(for action: OrganizeAction, feedback: SwipeDragFeedback?) -> Double {
        if action == .add { return albumPick != nil ? 1 : 0 }
        guard let feedback else { return 0 }

        let matched: OrganizeAction?
        switch feedback.action {
        case .delete: matched = .delete
        case .keep: matched = .keep
        case .undo: matched = .undo
        case .album, .none: matched = nil
        }
        return matched == action ? feedback.progress : 0
    }

    var body: some View {
        GeometryReader { proxy in
            let threshold = min(max(proxy.size.width * 0.22, 70), 120)
            let feedback = dragFeedback(threshold: threshold)

            // 竖排三段：信息贴着顶、操作栏贴着底，图片只占中间剩下的空间，三者互不遮挡
            VStack(spacing: 10) {
                if let currentPhoto {
                    topBar(currentPhoto)
                        // 图片层声明了 zIndex，同层级里没声明的会被排到最底下，所以这两栏也要显式抬高
                        .zIndex(9)
                }

                photoStack(threshold: threshold, feedback: feedback)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .zIndex(0)

                actionBar(feedback: feedback)
                    .zIndex(9)
            }
            // 刚越过阈值的那一下轻震，提示现在松手就会生效；点按钮触发的飞出不重复震
            .onChange(of: feedback?.armedDirection) { direction in
                guard direction != nil, !isAnimatingOut else { return }
                UIImpactFeedbackGenerator(style: .rigid).impactOccurred(intensity: 0.55)
            }
        }
        .background(Color.tidyBackground.ignoresSafeArea())
        .fullScreenCover(item: $photoForPreview) { photo in
            OrganizeMediaPreview(photo: photo)
        }
        .sheet(item: $photoInfo.presented) { info in
            OrganizePhotoInfoSheet(info: info)
        }
        .task(id: scenePhase == .active ? currentPhoto?.id : nil) {
            guard scenePhase == .active, let photo = currentPhoto,
                  photoInfo.prepared?.id != photo.id else { return }
            let info = await OrganizePhotoInfo.prepare(photo)
            guard !Task.isCancelled else { return }
            photoInfo.finish(info)
        }
        // 换张时查一下原片在不在本机；查询前先当作本机，避免本地内容闪一下 iCloud 标记。
        .task(id: currentPhoto?.id) {
            isCurrentMediaInCloud = false
            guard let photo = currentPhoto, let identifier = photo.assetIdentifier else { return }
            let inCloud = await AssetStorage.isCurrentMediaInCloud(forAssetIdentifier: identifier)
            guard !Task.isCancelled else { return }
            isCurrentMediaInCloud = inCloud
        }
        // 最后一张处理完就自动退出全屏
        .onChange(of: photos.isEmpty) { isEmpty in
            if isEmpty, closesWhenEmpty, !isLoadingPhotos { onClose() }
        }
        .onChange(of: currentPhoto?.id) { identifier in
            photoInfo.reset(for: identifier)
            motionPlayback.reset()
            videoPlayback.stop()
            cancelAlbumPick()
            withTransaction(Transaction(animation: nil)) { dragOffset = .zero }
        }
        .onChange(of: isHoldingMotion) { holding in
            if holding, let photo = currentPhoto, !isAnimatingOut, photoForPreview == nil, dragDistance < 10 {
                motionPlayback.beginPress(photo)
            } else {
                motionPlayback.endPress()
            }
        }
        .onChange(of: isAnimatingOut) { animating in
            if animating {
                photoInfo.cancelRequest()
                motionPlayback.reset()
                videoPlayback.pause()
            }
        }
        .onChange(of: scenePhase) { phase in
            if phase != .active {
                motionPlayback.reset()
                videoPlayback.pause()
            }
        }
        // 打开拍摄信息或全屏预览时先停下，别在背后继续出声
        .onChange(of: photoInfo.presented != nil || photoForPreview != nil) { covered in
            if covered { videoPlayback.pause() }
        }
        .onDisappear {
            motionPlayback.reset()
            videoPlayback.stop()
            stopAlbumScroll()
        }
    }

    /// 图片与判定印章共用中间这块区域
    private func photoStack(threshold: CGFloat, feedback: SwipeDragFeedback?) -> some View {
        GeometryReader { proxy in
            ZStack {
                if currentPhoto == nil {
                    VStack(spacing: 16) {
                        ProgressView()
                            .controlSize(.large)
                            .tint(Color.tidyAccent)
                            .frame(width: 72, height: 72)
                            .background(.ultraThinMaterial, in: Circle())
                        Text(L10n.text(isLoadingPhotos ? "正在准备接下来的照片和视频…" : "正在检查剩余项目…"))
                            .font(.system(size: 15, weight: .semibold, design: .rounded))
                            .foregroundStyle(.white.opacity(0.72))
                    }
                }

                // 按 id 保持各自身份，滑走当前张时下一张已经带着图留在视图树里，不会闪黑屏
                ForEach(Array(photos.prefix(2).enumerated()).reversed(), id: \.element.id) { offset, photo in
                    ZStack {
                        FullScreenArtwork(photo: photo)
                        if offset == 0, motionPlayback.activePhotoID == photo.id, motionPlayback.isHolding {
                            MotionPhotoContent(playback: motionPlayback, isMuted: isVideoMuted)
                        }
                        if offset == 0, photo.isVideo, videoPlayback.activePhotoID == photo.id,
                           videoPlayback.isReady, videoPlayback.player != nil, videoPlayback.errorMessage == nil {
                            InlineVideoContent(playback: videoPlayback)
                        }
                        if offset == 0, let feedback {
                            decisionWash(feedback)
                        }
                    }
                        // 先按真实比例收成媒体自己的大小再切圆角，让圆角贴着画面边缘。
                        .mediaAspect(photo.displayAspectRatio)
                        .clipShape(RoundedRectangle(cornerRadius: Self.photoCornerRadius, style: .continuous))
                        .overlay {
                            RoundedRectangle(cornerRadius: Self.photoCornerRadius, style: .continuous)
                                .strokeBorder(.white.opacity(0.1), lineWidth: 1)
                        }
                        .shadow(color: .black.opacity(0.45), radius: 22, y: 12)
                        .padding(.horizontal, Self.photoHorizontalInset)
                        // 圆角只收窄画面，手势区域仍然是整块中间区域
                        .frame(width: proxy.size.width, height: proxy.size.height)
                        .contentShape(Rectangle())
                        // 静止时藏住下一张，避免两张长宽比不同的图边缘互相露出；
                        // 只有朝着会把当前这张带走的方向拖，下一张才跟着淡入
                        .opacity(offset == 0 ? 1 : nextPhotoOpacity(threshold: threshold))
                        .offset(offset == 0 ? dragOffset : .zero)
                        .rotationEffect(.degrees(offset == 0 ? Double(dragOffset.width / 28) : 0))
                        .allowsHitTesting(offset == 0)
                        .gesture(offset == 0 ? organizingGesture(threshold: threshold, photo: photo) : nil)
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel(offset == 0 ? L10n.text("全屏预览") : "")
                        .accessibilityValue(offset == 0 && photo.isVideo ? photo.durationText : "")
                        .accessibilityAddTraits(offset == 0 ? .isButton : [])
                        .accessibilityAction { openPreview(photo) }
                        .accessibilityHidden(offset != 0)
                        .zIndex(Double(2 - offset))
                }

                // 挑相簿时不显示删除或保留的印章。
                if currentPhoto != nil, let feedback {
                    // 印章盖在图片上方，必须放弃点击否则会吞掉中间的拖动
                    decisionStamp(feedback)
                        // 和当前照片走同一套位移与旋转，印章始终落在被拖动的照片中心。
                        .offset(dragOffset)
                        .rotationEffect(.degrees(Double(dragOffset.width / 28)))
                        .allowsHitTesting(false)
                        .zIndex(8)
                }

                // 到达触发高度前完全不露，到了才淡入滑下；常驻视图树是为了进出都能走同一段动画
                if canPickAlbum {
                    let isPicking = albumPick != nil

                    VStack(spacing: 0) {
                        albumStrip(width: proxy.size.width)
                        Spacer(minLength: 0)
                    }
                    .opacity(isPicking ? 1 : 0)
                    .offset(y: isPicking ? 0 : -Self.albumStripSlide)
                    .animation(.spring(response: 0.34, dampingFraction: 0.86), value: isPicking)
                    .allowsHitTesting(false)
                    .zIndex(10)
                }

                // 卡片上的浮层：左上信息胶囊（时间 · iCloud · ⓘ），右上实况按钮，视频底部控制条。
                // 与媒体同比例同留边，跟着卡片一起位移旋转；一拖动就淡出，把画面让给判定反馈
                if let photo = currentPhoto {
                    let chromeOpacity = isAnimatingOut ? 0 : max(0, 1 - Double(dragDistance / 36))

                    Color.clear
                        .mediaAspect(photo.displayAspectRatio)
                        .allowsHitTesting(false)
                        .overlay(alignment: .topLeading) {
                            photoInfoChip(for: photo)
                                .padding(10)
                        }
                        .overlay(alignment: .topTrailing) {
                            if photo.motionKind != .none {
                                motionButton(for: photo)
                                    .padding(10)
                            }
                        }
                        .overlay(alignment: .bottom) {
                            if photo.isVideo {
                                OrganizeVideoBar(
                                    playback: videoPlayback,
                                    photoID: photo.id,
                                    fallbackDuration: photo.duration,
                                    isInCloud: isCurrentMediaInCloud,
                                    isMuted: isVideoMuted,
                                    onTogglePlayback: { playOrPauseVideo(photo) },
                                    onToggleMute: toggleMute
                                )
                                .id(photo.id)
                                .frame(maxWidth: 460)
                                .padding(10)
                            }
                        }
                        .padding(.horizontal, Self.photoHorizontalInset)
                        .frame(width: proxy.size.width, height: proxy.size.height)
                        .offset(dragOffset)
                        .rotationEffect(.degrees(Double(dragOffset.width / 28)))
                        .opacity(chromeOpacity)
                        .allowsHitTesting(chromeOpacity > 0.9)
                        // 每张照片一套新浮层：换张时位移是瞬间归零的，不能让旧浮层从屏幕外插值飞回来；
                        // 新浮层只做淡入，动画挂在转场上，不影响位移
                        .id(photo.id)
                        .transition(.opacity.animation(.easeOut(duration: 0.2)))
                        .zIndex(9)
                }
            }
        }
    }

    private func playOrPauseVideo(_ photo: PhotoItem) {
        guard photo.id == currentPhoto?.id, !isAnimatingOut, photoInfo.presented == nil,
              photoForPreview == nil, scenePhase == .active else { return }
        motionPlayback.reset()
        if videoPlayback.activePhotoID != photo.id || videoPlayback.errorMessage != nil {
            videoPlayback.load(photo, muted: isVideoMuted)
        } else {
            videoPlayback.togglePlayback()
        }
    }

    /// 视频和实况共用一个喇叭开关，改完当前视频立刻生效，后面的也照此播放
    private func toggleMute() {
        isVideoMuted.toggle()
        videoPlayback.setMuted(isVideoMuted)
        UISelectionFeedbackGenerator().selectionChanged()
    }

    private func openPreview(_ photo: PhotoItem) {
        guard photo.id == currentPhoto?.id, photoInfo.presented == nil, photoForPreview == nil,
              !isAnimatingOut, dragDistance < 8 else { return }
        photoInfo.cancelRequest()
        motionPlayback.reset()
        videoPlayback.pause()
        photoForPreview = photo
    }

    /// 左上角信息胶囊：拍摄时间 + ⓘ，原片在 iCloud 的照片前面多一朵云。整颗都能点，打开拍摄信息。
    /// 视频的 iCloud 状态由底部控制条说明，这里不重复
    private func photoInfoChip(for photo: PhotoItem) -> some View {
        let isWaiting = photoInfo.requestedPhotoID == photo.id
        let showsCloud = isCurrentMediaInCloud && !photo.isVideo

        return Button {
            photoInfo.request(for: photo.id)
        } label: {
            HStack(spacing: 6) {
                if showsCloud {
                    Image(systemName: "icloud")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(.white.opacity(0.85))
                }
                Text(photo.title)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                Group {
                    if isWaiting {
                        ProgressView().controlSize(.mini).tint(.white)
                    } else {
                        Image(systemName: "info.circle.fill")
                            .font(.system(size: 15, weight: .semibold))
                            .symbolRenderingMode(.hierarchical)
                    }
                }
                .frame(width: 16, height: 16)
            }
            .font(.system(size: 12, weight: .semibold, design: .rounded))
            .foregroundStyle(.white)
            .padding(.leading, showsCloud ? 9 : 11)
            .padding(.trailing, 7)
            .frame(height: 32)
            .modifier(OrganizeChromeBackground())
            .contentShape(Capsule())
        }
        .buttonStyle(SwipePressStyle())
        .accessibilityLabel(L10n.format("%@，拍摄信息", photo.title))
        .accessibilityValue(
            isWaiting ? L10n.text("正在准备拍摄信息…") : (showsCloud ? "iCloud" : "")
        )
    }

    /// 右上角实况 / 动图按钮：点一下播放（实况放完自己停，动图循环到再点），长按照片也照样能播。
    /// 播放中高亮成主题色，加载 iCloud 原片时转圈
    private func motionButton(for photo: PhotoItem) -> some View {
        let isPlaying = motionPlayback.activePhotoID == photo.id && motionPlayback.isHolding
        let isLoading = isPlaying && motionPlayback.livePhoto == nil && motionPlayback.animatedSource == nil
            && motionPlayback.errorMessage == nil

        return Button {
            guard !isAnimatingOut, dragDistance < 8 else { return }
            videoPlayback.pause()
            motionPlayback.togglePlayback(photo)
        } label: {
            HStack(spacing: 5) {
                Group {
                    if isLoading {
                        ProgressView().controlSize(.mini).tint(isPlaying ? Color.tidyOnAccent : .white)
                    } else {
                        Image(systemName: photo.motionKind == .livePhoto ? "livephoto" : "photo.stack")
                            .font(.system(size: 14, weight: .semibold))
                    }
                }
                .frame(width: 16, height: 16)
                // 按钮上用短名，完整名称留给读屏
                Text(isPlaying ? L10n.text("停止") : L10n.text(photo.motionKind == .livePhoto ? "实况" : "动图"))
                    .lineLimit(1)
            }
            .font(.system(size: 12, weight: .semibold, design: .rounded))
            .foregroundStyle(isPlaying ? Color.tidyOnAccent : .white)
            .padding(.horizontal, 10)
            .frame(height: 32)
            .modifier(OrganizeChromeBackground(fill: isPlaying ? Color.tidyAccent : nil))
            .contentShape(Capsule())
            .animation(.easeInOut(duration: 0.18), value: isPlaying)
        }
        .buttonStyle(SwipePressStyle())
        .accessibilityLabel(
            isPlaying ? L10n.text("停止") : L10n.format("播放%@", photo.motionKind.title)
        )
        .accessibilityHint(L10n.text("也可以长按照片播放"))
    }

    /// 拖动时照片从被拖向的那条边染上判定色，描边同步加深，越接近阈值越浓
    private func decisionWash(_ feedback: SwipeDragFeedback) -> some View {
        let tint = feedback.action.tint

        return ZStack {
            LinearGradient(
                colors: [tint.opacity(0.55 * feedback.progress), tint.opacity(0)],
                startPoint: feedback.washStart,
                endPoint: .center
            )
            RoundedRectangle(cornerRadius: Self.photoCornerRadius, style: .continuous)
                .strokeBorder(tint.opacity(feedback.progress), lineWidth: 3)
        }
        .allowsHitTesting(false)
    }

    /// 顶栏一行：左返回、右分享，进度夹在中间。拍摄时间和详细信息挪到照片左上角的「时间 ⓘ」胶囊里
    private func topBar(_ photo: PhotoItem) -> some View {
        HStack(alignment: .center, spacing: 12) {
            Button(action: onClose) {
                Image(systemName: "chevron.left")
                    .font(.system(size: 16, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(width: 40, height: 40)
                    .background(.ultraThinMaterial, in: Circle())
                    .overlay(Circle().strokeBorder(.white.opacity(0.1), lineWidth: 1))
                    // 圆圈只有 40，点击区域补到 44 才符合系统最小可点尺寸
                    .frame(width: 44, height: 44)
                    .contentShape(Circle())
            }
            .buttonStyle(SwipePressStyle())
            .accessibilityLabel("返回")

            Group {
                if let progress {
                    progressStrip(progress)
                } else {
                    Color.clear.frame(height: 1)
                }
            }
            .frame(maxWidth: .infinity)

            if let onShareFailure {
                OrganizeShareButton(
                    photo: photo,
                    isAnimatingOut: isAnimatingOut,
                    onPresent: {
                        motionPlayback.reset()
                        videoPlayback.pause()
                    },
                    onFailure: onShareFailure
                )
                .id(photo.id)
            } else {
                // 没有分享键时占住同样的宽度，进度仍然落在正中间
                Color.clear.frame(width: 44, height: 44)
            }
        }
        .padding(.horizontal, 14)
        // 尽量贴着安全区顶端，把纵向空间留给图片
        .padding(.top, 2)
    }

    /// 上面一行进度文字（带可选的小标签），下面一根细进度条，宽度撑满返回和分享之间
    private func progressStrip(_ progress: SwipeProgress) -> some View {
        let fraction = min(max(progress.fraction, 0), 1)

        return VStack(spacing: 6) {
            HStack(spacing: 6) {
                Text(progress.text)
                    .font(.system(size: 12, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(.white.opacity(0.82))
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)

                if let badge = progress.badge {
                    Text(badge)
                        .font(.system(size: 11, weight: .bold, design: .rounded))
                        .foregroundStyle(Color.tidyDanger)
                        .lineLimit(1)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 2)
                        .background(Color.tidyDanger.opacity(0.18), in: Capsule())
                        .transition(.opacity.combined(with: .scale(scale: 0.8)))
                }
            }

            GeometryReader { proxy in
                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(.white.opacity(0.14))
                    Capsule()
                        .fill(Color.tidyAccent)
                        // 刚开始整理时也露出一小截，让人知道这是进度条
                        .frame(width: max(proxy.size.width * fraction, 4))
                }
            }
            .frame(height: 4)
            .animation(.spring(response: 0.45, dampingFraction: 0.85), value: fraction)
        }
        .animation(.easeInOut(duration: 0.2), value: progress.badge)
        .accessibilityElement(children: .combine)
    }

    /// 圆形徽章印章：没到阈值时是描边空心、跟着位移渐显放大，越过阈值变成实心并弹一下，表示松手就生效。
    /// 相簿方向、留空方向和没得撤的撤回在 dragFeedback 里已经被排除，这里不会出现。
    private func decisionStamp(_ feedback: SwipeDragFeedback) -> some View {
        let tint = feedback.action.tint
        let isArmed = feedback.isArmed

        return VStack(spacing: 10) {
            Image(systemName: feedback.action.symbol)
                .font(.system(size: 30, weight: .black))
                .foregroundStyle(isArmed ? Color.tidyOnAccent : tint)
                .frame(width: 80, height: 80)
                .background {
                    Circle()
                        .fill(isArmed ? AnyShapeStyle(tint) : AnyShapeStyle(.ultraThinMaterial))
                }
                .overlay { Circle().strokeBorder(tint, lineWidth: 3) }
                .scaleEffect(isArmed ? 1.08 : 1)

            // title 是纯 String，不会自动查表，必须显式走 L10n
            Text(L10n.text(feedback.action.title))
                .font(.system(size: 15, weight: .heavy, design: .rounded))
                .foregroundStyle(.white)
                .padding(.horizontal, 14)
                .padding(.vertical, 6)
                .background(.black.opacity(0.45), in: Capsule())
        }
        .shadow(color: .black.opacity(0.35), radius: 16, y: 8)
        .scaleEffect(0.7 + 0.3 * feedback.progress)
        .opacity(feedback.progress)
        .animation(.spring(response: 0.26, dampingFraction: 0.55), value: isArmed)
    }

    /// 挑相簿时顶部铺开的横向列表，选中的那张停在正中间
    private func albumStrip(width: CGFloat) -> some View {
        let strip = albums
        let selectedIndex = albumPick?.index ?? 0
        let step = Self.albumChipWidth + Self.albumChipSpacing
        // 把第 selectedIndex 张推到容器正中：整排中心与目标项中心的差就是位移
        let centerOffset = (CGFloat(strip.count - 1) / 2 - CGFloat(selectedIndex)) * step

        // 面板左右各缩进一点浮在照片上方，列表宽度跟着面板走
        let panelWidth = max(width - Self.photoHorizontalInset * 2, 1)

        return VStack(spacing: 10) {
            Label("左右滑动选相簿 · 松手加入", systemImage: "hand.draw")
                .font(.system(size: 12, weight: .bold, design: .rounded))
                .foregroundStyle(.white.opacity(0.8))

            HStack(spacing: Self.albumChipSpacing) {
                ForEach(Array(strip.enumerated()), id: \.element.id) { index, album in
                    albumChip(album, isSelected: index == selectedIndex)
                }
            }
            .offset(x: centerOffset)
            .frame(width: panelWidth, alignment: .center)
            .animation(.spring(response: 0.26, dampingFraction: 0.84), value: selectedIndex)
            // 两侧淡出，暗示还有更多相簿在列表外
            .mask {
                LinearGradient(
                    stops: [
                        .init(color: .clear, location: 0),
                        .init(color: .black, location: 0.16),
                        .init(color: .black, location: 0.84),
                        .init(color: .clear, location: 1)
                    ],
                    startPoint: .leading,
                    endPoint: .trailing
                )
            }
        }
        .padding(.vertical, 14)
        .frame(width: panelWidth)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .strokeBorder(.white.opacity(0.1), lineWidth: 1)
        }
        // 圆角面板要把两侧淡出的列表一起收进去
        .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
        .shadow(color: .black.opacity(0.35), radius: 18, y: 8)
        .padding(.top, 8)
        .frame(width: width)
    }

    private func albumChip(_ album: PhotoAlbum, isSelected: Bool) -> some View {
        VStack(spacing: 3) {
            HStack(spacing: 4) {
                // 选中项带个勾，松手会加到哪里一眼就能看出来
                if isSelected {
                    Image(systemName: "checkmark")
                        .font(.system(size: 11, weight: .black))
                }
                Text(album.title)
                    .font(.system(size: 14, weight: .bold, design: .rounded))
                    .lineLimit(1)
            }
            .foregroundStyle(isSelected ? Color.tidyOnAccent : .white.opacity(0.9))
            Text(L10n.format("%@ 项", album.count.formatted()))
                .font(.system(size: 11, weight: .semibold, design: .rounded))
                .foregroundStyle(isSelected ? Color.tidyOnAccent.opacity(0.7) : .white.opacity(0.5))
        }
        .padding(.horizontal, 10)
        .frame(width: Self.albumChipWidth, height: 54)
        .background(
            isSelected ? Color.tidyAccent : Color.white.opacity(0.1),
            in: RoundedRectangle(cornerRadius: 16, style: .continuous)
        )
        .overlay {
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(.white.opacity(isSelected ? 0 : 0.08), lineWidth: 1)
        }
        .scaleEffect(isSelected ? 1 : 0.88)
    }

    /// 底部操作栏：按钮收进一块毛玻璃底板，亮照片上也压得住；每个按钮均分一格
    private func actionBar(feedback: SwipeDragFeedback?) -> some View {
        // 按设置里的顺序排；分组标记模式没有“添加”，直接跳过它
        let actions = controls.buttonOrder.filter { $0 != .add || onAdd != nil }

        return HStack(spacing: 0) {
            ForEach(actions) { action in
                actionButton(action, emphasis: dockEmphasis(for: action, feedback: feedback))
            }
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 10)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 30, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 30, style: .continuous)
                .strokeBorder(.white.opacity(0.08), lineWidth: 1)
        }
        .padding(.horizontal, 14)
        // 尽量贴着安全区底端
        .padding(.bottom, 2)
    }

    @ViewBuilder
    private func actionButton(_ action: OrganizeAction, emphasis: Double) -> some View {
        switch action {
        case .undo:
            FullScreenActionButton(action: action, emphasis: emphasis, perform: onUndo)
                .opacity(canUndo ? 1 : 0.38)
                .disabled(!canUndo)
        case .delete:
            FullScreenActionButton(action: action, emphasis: emphasis) {
                onDelete(controls.exitDirection(for: .delete))
            }
            .opacity(currentPhoto == nil ? 0.38 : 1)
            .disabled(currentPhoto == nil)
        case .keep:
            FullScreenActionButton(action: action, emphasis: emphasis) {
                onKeep(controls.exitDirection(for: .keep))
            }
            .opacity(currentPhoto == nil ? 0.38 : 1)
            .disabled(currentPhoto == nil)
        case .add:
            if let onAdd {
                FullScreenActionButton(action: action, emphasis: emphasis, perform: onAdd)
                    .opacity(currentPhoto == nil ? 0.38 : 1)
                    .disabled(currentPhoto == nil)
            }
        }
    }

    private func organizingGesture(threshold: CGFloat, photo: PhotoItem) -> AnyGesture<Void> {
        let swipeOrTap = dragGesture(threshold: threshold)
            .exclusively(before: TapGesture().onEnded { openPreview(photo) })
        guard photo.motionKind != .none else { return AnyGesture(swipeOrTap.map { _ in () }) }

        // 长按成功后由零距离拖动维持到松手；普通滑动超过 10pt 时长按失败，交回原来的整理手势。
        // 用互斥手势避免“先长按播放，再移动松手”意外触发删除。
        let hold = LongPressGesture(minimumDuration: 0.3, maximumDistance: 10)
            .sequenced(before: DragGesture(minimumDistance: 0))
            .updating($isHoldingMotion) { value, state, _ in
                if case .second(true, _) = value { state = true }
            }
        return AnyGesture(hold.exclusively(before: swipeOrTap).map { _ in () })
    }

    private func dragGesture(threshold: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 12)
            .onChanged { value in
                guard !isAnimatingOut, photoForPreview == nil else { return }
                updateAlbumPick(translation: value.translation, threshold: threshold)

                // 挑相簿时卡片照样完全跟手，四个方向都能拖出屏幕；
                // 横向位移额外拿去算滚动速度，但不因此限制卡片怎么走。
                dragOffset = value.translation
            }
            .onEnded { value in
                guard !isAnimatingOut, photoForPreview == nil else { return }

                // 挑相簿时松手就加入，照片留在队列里继续做删留决定
                if let album = pickedAlbum {
                    onAddToAlbum?(album)
                    UINotificationFeedbackGenerator().notificationOccurred(.success)
                    cancelAlbumPick()
                    withAnimation(.spring(response: 0.34, dampingFraction: 0.78)) {
                        dragOffset = .zero
                    }
                    return
                }

                // 没越过阈值、方向留空、或撤回时已经没得撤，一律弹回原位。
                let bounceBack = {
                    withAnimation(.spring(response: 0.34, dampingFraction: 0.78)) {
                        dragOffset = .zero
                    }
                }

                guard let direction = resolvedDirection(value, threshold: threshold) else {
                    bounceBack()
                    return
                }

                switch controls.action(for: direction) {
                case .delete: onDelete(direction)
                case .keep: onKeep(direction)
                case .undo:
                    // 撤回不带走当前这张，卡片弹回原位，上一张插到队首
                    guard canUndo else {
                        bounceBack()
                        return
                    }
                    onUndo()
                    bounceBack()
                case .none, .album:
                    bounceBack()
                }
            }
    }

    /// 挑出越过阈值且绑定了“松手即触发”动作的方向；多个方向同时越界时取位移最大的那个
    private func resolvedDirection(_ value: DragGesture.Value, threshold: CGFloat) -> SwipeDirection? {
        let projectedThreshold = threshold * 1.35

        return SwipeDirection.allCases
            .filter { controls.action(for: $0).firesOnRelease }
            .filter {
                $0.distance(in: value.translation) >= threshold
                    || $0.distance(in: value.predictedEndTranslation) >= projectedThreshold
            }
            .max { $0.distance(in: value.translation) < $1.distance(in: value.translation) }
    }

    /// 相簿方向领先够多就进入挑选：记下当时的位移作锚点，之后横向推多远决定列表滚多快。
    /// 进入后只看该方向的原始位移，低于放宽后的退出线才退出，横向扫动不会把挑选状态甩掉。
    private func updateAlbumPick(translation: CGSize, threshold: CGFloat) {
        guard canPickAlbum else {
            cancelAlbumPick()
            return
        }

        let session: AlbumPickSession
        if let albumPick {
            // 已经在挑了就只认当初那个方向，退出线放宽，横向扫动不会把挑选状态甩掉
            guard albumPick.direction.distance(in: translation) >= threshold * Self.albumReleaseScale else {
                cancelAlbumPick()
                return
            }
            session = albumPick
        } else {
            // 上下都能绑“加入相簿”，谁领先得多就由谁接管
            guard let direction = controls.albumDirections
                .filter({ albumLead(translation, direction: $0) >= threshold })
                .max(by: { albumLead(translation, direction: $0) < albumLead(translation, direction: $1) })
            else { return }

            // 列表的显隐由拖动进度驱动，这里只记录挑选现场，不需要额外动画
            session = AlbumPickSession(direction: direction, anchor: translation, index: 0)
            albumScrollSign = 0
            albumScrollProgress = 0
            albumPick = session
            UIImpactFeedbackGenerator(style: .medium).impactOccurred(intensity: 0.8)
            startAlbumScroll()
        }

        // 横向偏移分三段：换格线内蓄力，推过换格线换一格就停住，推过连发线才持续滚。
        // sign 记着这一下已经用掉了，手指必须退回回中线以内才能再换下一格。
        let cross = albumCrossOffset(translation: translation, session: session)

        if albumScrollSign == 0 {
            let sign = cross >= Self.albumScrollStepOffset ? 1 : (cross <= -Self.albumScrollStepOffset ? -1 : 0)
            if sign != 0 {
                albumScrollSign = sign
                stepAlbumSelection(by: sign)
                // 首格之后先退一整格，进了连发区也不会紧跟着第一下连成一片
                albumScrollProgress = -1
            }
        } else if abs(cross) <= Self.albumScrollRearmOffset {
            albumScrollSign = 0
            albumScrollProgress = 0
        }

        albumScrollRate = scrollRate(forCrossOffset: cross)
    }

    private func albumCrossOffset(translation: CGSize, session: AlbumPickSession) -> CGFloat {
        session.direction.crossAxisDistance(in: translation)
            - session.direction.crossAxisDistance(in: session.anchor)
    }

    /// 横向偏移映射成“每秒滚过几个相簿”。只推到换一格的距离时速度为零，
    /// 停在原地等手指回中间；推过连发线才持续滚，越远越快。
    private func scrollRate(forCrossOffset offset: CGFloat) -> CGFloat {
        let magnitude = abs(offset)
        guard magnitude >= Self.albumScrollRepeatOffset else { return 0 }

        let span = Self.albumScrollMaxOffset - Self.albumScrollRepeatOffset
        let normalized = span > 0 ? min((magnitude - Self.albumScrollRepeatOffset) / span, 1) : 1
        let speed = Self.albumScrollMinRate
            + (Self.albumScrollMaxRate - Self.albumScrollMinRate) * normalized * normalized
        return offset < 0 ? -speed : speed
    }

    /// 按帧攒进度，攒够一整格才换，所以慢推是一格一格走、推到头就连成连续滚动
    private func advanceAlbumScroll() {
        guard albumPick != nil, albumScrollRate != 0, albums.count > 1 else { return }

        albumScrollProgress += albumScrollRate * Self.albumScrollTick
        let steps = Int(albumScrollProgress.rounded(.towardZero))
        guard steps != 0 else { return }

        albumScrollProgress -= CGFloat(steps)
        stepAlbumSelection(by: steps)
    }

    private func stepAlbumSelection(by steps: Int) {
        guard let albumPick, !albums.isEmpty else { return }

        let index = min(max(albumPick.index + steps, 0), albums.count - 1)
        guard index != albumPick.index else { return }

        self.albumPick = AlbumPickSession(
            direction: albumPick.direction,
            anchor: albumPick.anchor,
            index: index
        )
        UISelectionFeedbackGenerator().selectionChanged()
    }

    private func startAlbumScroll() {
        guard albumScrollTimer == nil else { return }
        let timer = Timer(timeInterval: TimeInterval(Self.albumScrollTick), repeats: true) { _ in
            self.advanceAlbumScroll()
        }
        // 必须挂在 common 模式，手势跟踪期间默认模式的定时器会被挂起
        RunLoop.main.add(timer, forMode: .common)
        albumScrollTimer = timer
    }

    private func stopAlbumScroll() {
        albumScrollTimer?.invalidate()
        albumScrollTimer = nil
        albumScrollSign = 0
        albumScrollRate = 0
        albumScrollProgress = 0
    }

    private func cancelAlbumPick() {
        guard albumPick != nil else { return }
        stopAlbumScroll()
        albumPick = nil
    }
}

/// 分组内的全屏整理：左右滑或按钮标记删除/保留，标记结果回到网格里继续用
struct GroupReviewView: View {
    let photos: [PhotoItem]
    @Binding var selectedPhotoIDs: Set<String>
    let onClose: () -> Void

    @State private var index: Int
    @State private var dragOffset: CGSize = .zero
    @State private var isAnimatingOut = false
    /// 每一步改动前的标记状态，撤回时用它精确还原
    @State private var history: [(id: String, wasSelected: Bool)] = []

    init(
        photos: [PhotoItem],
        startIndex: Int,
        selectedPhotoIDs: Binding<Set<String>>,
        onClose: @escaping () -> Void
    ) {
        self.photos = photos
        _selectedPhotoIDs = selectedPhotoIDs
        self.onClose = onClose
        _index = State(initialValue: startIndex)
    }

    private var currentPhoto: PhotoItem? {
        photos.indices.contains(index) ? photos[index] : nil
    }

    /// 当前张加一张预载，交给全屏视图做无缝衔接
    private var upcomingPhotos: [PhotoItem] {
        guard photos.indices.contains(index) else { return [] }
        return Array(photos[index...].prefix(2))
    }

    /// 分组里按张数走进度；当前这张已被标记时在进度后挂一枚红色小标签
    private var progress: SwipeProgress? {
        guard let currentPhoto, !photos.isEmpty else { return nil }
        return SwipeProgress(
            text: "\(index + 1) / \(photos.count)",
            fraction: Double(index + 1) / Double(photos.count),
            badge: selectedPhotoIDs.contains(currentPhoto.id) ? L10n.text("已标记删除") : nil
        )
    }

    var body: some View {
        // 走完最后一张后列表变空，全屏视图会自动退出
        FullScreenSwipeView(
            photos: upcomingPhotos,
            progress: progress,
            dragOffset: $dragOffset,
            isAnimatingOut: isAnimatingOut,
            canUndo: !history.isEmpty,
            isLoadingPhotos: false,
            closesWhenEmpty: true,
            onDelete: { advance(markDelete: true, exitDirection: $0) },
            onKeep: { advance(markDelete: false, exitDirection: $0) },
            onUndo: undoLast,
            onClose: onClose
        )
    }

    /// 分组里的删除只是打标记，回到网格后仍由“加入待删除”统一生效
    private func advance(markDelete: Bool, exitDirection: SwipeDirection) {
        guard !isAnimatingOut, let photo = currentPhoto else { return }
        isAnimatingOut = true

        let feedback = UIImpactFeedbackGenerator(style: .medium)
        feedback.prepare()
        // 取一个大于任何机型宽高的距离，保证卡片完全飞出屏幕
        let exitDistance: CGFloat = 900

        withAnimation(.easeOut(duration: 0.32)) {
            dragOffset = exitDirection.exitOffset(distance: exitDistance, from: dragOffset)
        }

        DispatchQueue.main.asyncAfter(deadline: .now() + 0.32) {
            var transaction = Transaction()
            transaction.animation = nil
            withTransaction(transaction) {
                history.append((photo.id, selectedPhotoIDs.contains(photo.id)))
                if markDelete {
                    selectedPhotoIDs.insert(photo.id)
                } else {
                    selectedPhotoIDs.remove(photo.id)
                }
                index += 1
                dragOffset = .zero
                isAnimatingOut = false
            }
            feedback.impactOccurred(intensity: markDelete ? 0.9 : 0.7)
        }
    }

    private func undoLast() {
        guard !isAnimatingOut, let last = history.popLast() else { return }

        if last.wasSelected {
            selectedPhotoIDs.insert(last.id)
        } else {
            selectedPhotoIDs.remove(last.id)
        }
        index = max(index - 1, 0)
        dragOffset = .zero
        UISelectionFeedbackGenerator().selectionChanged()
    }
}

private struct OrganizeMediaPreview: View {
    let photo: PhotoItem

    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @AppStorage("minus.organize.videoMuted") private var isVideoMuted = true
    @StateObject private var playback = VideoPlaybackModel()

    private var showsPlayer: Bool {
        photo.isVideo && playback.player != nil && playback.errorMessage == nil
    }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            if photo.isVideo, !showsPlayer {
                FullScreenArtwork(photo: photo)
                InlineVideoContent(playback: playback, onRetry: loadVideo)
            } else {
                ZoomableMediaPreview(aspectRatio: photo.displayAspectRatio) {
                    if photo.isVideo {
                        InlineVideoContent(playback: playback)
                    } else {
                        FullScreenArtwork(photo: photo, loadsZoomDetail: true)
                    }
                }
                .ignoresSafeArea()
            }
        }
        .overlay(alignment: .topTrailing) {
            Button { dismiss() } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 44, height: 44)
                    .background(.black.opacity(0.72), in: Circle())
                    .overlay(Circle().strokeBorder(.white.opacity(0.18)))
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(L10n.text("关闭"))
            .padding(16)
        }
        .overlay(alignment: .bottom) {
            if showsPlayer {
                InlineVideoControls(
                    playback: playback,
                    fallbackDuration: photo.duration,
                    isMuted: isVideoMuted,
                    onTogglePlayback: playback.togglePlayback,
                    onToggleMute: {
                        isVideoMuted.toggle()
                        playback.setMuted(isVideoMuted)
                    }
                )
                .frame(maxWidth: 560)
                .padding(16)
            }
        }
        .statusBarHidden(true)
        .task(id: photo.id) {
            if photo.isVideo { loadVideo() }
        }
        .onChange(of: scenePhase) { phase in
            if phase != .active { playback.pause() }
        }
        .onDisappear { playback.stop() }
    }

    private func loadVideo() {
        playback.load(photo, muted: isVideoMuted)
    }
}

/// 预览自己的缩放和拖动状态随全屏页面销毁。
private struct ZoomableMediaPreview<Content: View>: View {
    let aspectRatio: CGFloat?
    @ViewBuilder var content: Content

    @State private var scale: CGFloat = 1
    @State private var offset: CGSize = .zero
    @GestureState private var pinchScale: CGFloat = 1
    @GestureState private var dragTranslation: CGSize = .zero

    var body: some View {
        GeometryReader { proxy in
            let viewport = proxy.size
            let mediaSize = fittedSize(in: viewport)
            let zoom = clampedScale(scale * pinchScale)
            let pan = clampedOffset(translated(by: dragTranslation), at: zoom, mediaSize: mediaSize, viewport: viewport)

            ZStack {
                Color.clear
                content
                    .frame(width: mediaSize.width, height: mediaSize.height)
                    .scaleEffect(zoom)
                    .offset(pan)
            }
            .frame(width: viewport.width, height: viewport.height)
            .clipped()
            .contentShape(Rectangle())
            .onTapGesture(count: 2) {
                withAnimation(.spring(response: 0.3, dampingFraction: 0.82)) {
                    setScale(scale > 1 ? 1 : 2, mediaSize: mediaSize, viewport: viewport)
                }
            }
            .simultaneousGesture(
                MagnificationGesture(minimumScaleDelta: 0.01)
                    .updating($pinchScale) { value, state, _ in state = value }
                    .onEnded { setScale(scale * $0, mediaSize: mediaSize, viewport: viewport) }
            )
            .simultaneousGesture(scale > 1 ? panGesture(mediaSize: mediaSize, viewport: viewport) : nil)
            .accessibilityZoomAction { action in
                let factor: CGFloat = action.direction == .zoomIn ? 2 : 0.5
                setScale(scale * factor, mediaSize: mediaSize, viewport: viewport)
            }
        }
    }

    private func fittedSize(in viewport: CGSize) -> CGSize {
        guard let aspectRatio else { return viewport }
        let width = min(viewport.width, viewport.height * aspectRatio)
        return CGSize(width: width, height: width / aspectRatio)
    }

    private func panGesture(mediaSize: CGSize, viewport: CGSize) -> some Gesture {
        DragGesture()
            .updating($dragTranslation) { value, state, _ in state = value.translation }
            .onEnded { value in
                offset = clampedOffset(translated(by: value.translation), at: scale, mediaSize: mediaSize, viewport: viewport)
            }
    }

    private func setScale(_ newScale: CGFloat, mediaSize: CGSize, viewport: CGSize) {
        scale = clampedScale(newScale)
        offset = clampedOffset(offset, at: scale, mediaSize: mediaSize, viewport: viewport)
    }

    private func clampedScale(_ value: CGFloat) -> CGFloat {
        min(max(value, 1), 5)
    }

    private func translated(by translation: CGSize) -> CGSize {
        CGSize(width: offset.width + translation.width, height: offset.height + translation.height)
    }

    private func clampedOffset(_ offset: CGSize, at scale: CGFloat, mediaSize: CGSize, viewport: CGSize) -> CGSize {
        let horizontalLimit = max((mediaSize.width * scale - viewport.width) / 2, 0)
        let verticalLimit = max((mediaSize.height * scale - viewport.height) / 2, 0)
        return CGSize(
            width: min(max(offset.width, -horizontalLimit), horizontalLimit),
            height: min(max(offset.height, -verticalLimit), verticalLimit)
        )
    }
}

private extension View {
    /// 按给定比例收成 aspectFit 后的大小；比例未知就保持铺满，不去猜内容的固有尺寸
    @ViewBuilder
    func mediaAspect(_ ratio: CGFloat?) -> some View {
        if let ratio {
            aspectRatio(ratio, contentMode: .fit)
        } else {
            self
        }
    }
}

private struct FullScreenArtwork: View {
    let photo: PhotoItem
    var loadsZoomDetail = false

    @State private var loadedImage: UIImage?
    @State private var imageRequestID: PHImageRequestID?

    var body: some View {
        Group {
            if let image = loadedImage ?? photo.image {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFit()
            } else {
                if photo.isVideo, photo.assetIdentifier == nil {
                    Image(systemName: "video.fill")
                        .font(.largeTitle)
                        .foregroundStyle(.white.opacity(0.6))
                } else {
                    ProgressView().tint(.white)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .task(id: photo.id) { requestImageIfNeeded() }
        .onDisappear(perform: cancelRequest)
    }

    private func requestImageIfNeeded() {
        cancelRequest()
        loadedImage = nil

        guard (photo.image == nil || loadsZoomDetail),
              let identifier = photo.assetIdentifier else { return }

        let assets = PHAsset.fetchAssets(withLocalIdentifiers: [identifier], options: nil)
        guard let asset = assets.firstObject else { return }

        let options = PHImageRequestOptions()
        // 预览先显示缩略图，再取适合放大查看的版本。
        options.deliveryMode = .opportunistic
        options.resizeMode = loadsZoomDetail ? .exact : .fast
        options.isNetworkAccessAllowed = true
        let maximumDimension: CGFloat = loadsZoomDetail ? 4_096 : 1_600
        imageRequestID = PHImageManager.default().requestImage(
            for: asset,
            targetSize: CGSize(width: maximumDimension, height: maximumDimension),
            contentMode: .aspectFit,
            options: options
        ) { image, info in
            guard let image,
                  (info?[PHImageCancelledKey] as? Bool) != true,
                  photo.image == nil || (info?[PHImageResultIsDegradedKey] as? Bool) != true else { return }
            DispatchQueue.main.async {
                loadedImage = image
            }
        }
    }

    private func cancelRequest() {
        guard let imageRequestID else { return }
        PHImageManager.default().cancelImageRequest(imageRequestID)
        self.imageRequestID = nil
    }
}

/// 底部操作栏里的一格。删除、保留是主操作：底色带判定色、圆更大；撤回、添加是辅助操作：只用浅色底。
/// emphasis 由拖动驱动，朝这个按钮对应的判定拖得越远，圆里填的颜色越满。
private struct FullScreenActionButton: View {
    let action: OrganizeAction
    /// 0...1
    var emphasis: Double = 0
    let perform: () -> Void

    private var isPrimary: Bool { action == .delete || action == .keep }

    var body: some View {
        let tint = action.tint
        let size = action.buttonSize

        Button(action: perform) {
            VStack(spacing: 6) {
                ZStack {
                    Circle()
                        .fill(isPrimary ? tint.opacity(0.16) : Color.white.opacity(0.08))
                    Circle()
                        .fill(tint)
                        .opacity(emphasis)
                    Image(systemName: action.symbol)
                        .font(.system(size: isPrimary ? 24 : 18, weight: .bold))
                        // 颜色填过一半后图标换成深色，避免同色图标糊在色块里
                        .foregroundStyle(emphasis > 0.5 ? Color.tidyOnAccent : tint)
                }
                .frame(width: size, height: size)
                .overlay {
                    Circle().strokeBorder(tint.opacity(isPrimary ? 0.45 : 0.16), lineWidth: 1.5)
                }
                .scaleEffect(1 + 0.1 * emphasis)

                // title 是纯 String，不会自动查表，必须显式走 L10n
                Text(L10n.text(action.title))
                    .font(.system(size: 11, weight: .semibold, design: .rounded))
                    .foregroundStyle(.white.opacity(emphasis > 0.5 ? 1 : 0.7))
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(SwipePressStyle())
        .animation(.easeOut(duration: 0.12), value: emphasis > 0.5)
    }
}
