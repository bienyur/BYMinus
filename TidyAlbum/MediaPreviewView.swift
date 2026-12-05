import Photos
import SwiftUI
import UIKit

extension View {
    func fullScreenMediaPreview(item: Binding<PhotoItem?>) -> some View {
        modifier(MediaPreviewPresentation(item: item))
    }

    func mediaPreviewSource(id: String, cornerRadius: CGFloat) -> some View {
        modifier(MediaPreviewSource(id: id, cornerRadius: cornerRadius))
    }
}

private struct MediaPreviewSourcesKey: EnvironmentKey {
    static let defaultValue: MediaPreviewSources? = nil
}

private extension EnvironmentValues {
    var mediaPreviewSources: MediaPreviewSources? {
        get { self[MediaPreviewSourcesKey.self] }
        set { self[MediaPreviewSourcesKey.self] = newValue }
    }
}

@MainActor
private struct MediaPreviewPresentation: ViewModifier {
    @Binding var item: PhotoItem?
    @StateObject private var sources = MediaPreviewSources()

    func body(content: Content) -> some View {
        content
            .environment(\.mediaPreviewSources, sources)
            .background {
                MediaPreviewPresenter(
                    item: $item,
                    sources: sources
                )
                .frame(width: 0, height: 0)
            }
    }
}

private struct MediaPreviewSource: ViewModifier {
    let id: String
    let cornerRadius: CGFloat
    @Environment(\.mediaPreviewSources) private var sources

    func body(content: Content) -> some View {
        if let sources {
            content.background {
                MediaPreviewSourceAnchor(id: id, cornerRadius: cornerRadius, sources: sources)
                    .allowsHitTesting(false)
            }
        } else {
            content
        }
    }
}

@MainActor
private final class MediaPreviewSources: ObservableObject {
    struct Source {
        weak var view: UIView?
        let cornerRadius: CGFloat
    }

    var views: [String: Source] = [:]
}

private struct MediaPreviewSourceAnchor: UIViewRepresentable {
    let id: String
    let cornerRadius: CGFloat
    let sources: MediaPreviewSources

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        view.isUserInteractionEnabled = false
        return view
    }

    func updateUIView(_ view: UIView, context: Context) {
        if let previousID = context.coordinator.id, previousID != id,
           context.coordinator.sources?.views[previousID]?.view === view {
            context.coordinator.sources?.views.removeValue(forKey: previousID)
        }
        context.coordinator.id = id
        context.coordinator.sources = sources
        sources.views[id] = .init(view: view, cornerRadius: cornerRadius)
    }

    static func dismantleUIView(_ view: UIView, coordinator: Coordinator) {
        if let id = coordinator.id, coordinator.sources?.views[id]?.view === view {
            coordinator.sources?.views.removeValue(forKey: id)
        }
    }

    final class Coordinator {
        var id: String?
        weak var sources: MediaPreviewSources?
    }
}

/// 只让媒体层展开和收起，呈现页保持原来的布局，不参与系统整页缩放。
private struct MediaPreviewPresenter: UIViewControllerRepresentable {
    @Binding var item: PhotoItem?
    let sources: MediaPreviewSources
    @Environment(\.locale) private var locale

    func makeCoordinator() -> Coordinator { Coordinator(item: $item) }

    func makeUIViewController(context: Context) -> Presenter {
        let presenter = Presenter()
        presenter.onReady = { [weak coordinator = context.coordinator] presenter in
            coordinator?.synchronize(from: presenter)
        }
        return presenter
    }

    func updateUIViewController(_ presenter: Presenter, context: Context) {
        context.coordinator.item = $item
        context.coordinator.sources = sources
        context.coordinator.locale = locale
        context.coordinator.synchronize(from: presenter)
    }

    static func dismantleUIViewController(_ presenter: Presenter, coordinator: Coordinator) {
        presenter.onReady = nil
        coordinator.host?.dismiss(animated: false)
    }

    final class Presenter: UIViewController {
        var onReady: ((Presenter) -> Void)?

        override func loadView() {
            view = UIView()
            view.isUserInteractionEnabled = false
        }

        override func viewDidAppear(_ animated: Bool) {
            super.viewDidAppear(animated)
            onReady?(self)
        }
    }

    final class Coordinator: NSObject, UIViewControllerTransitioningDelegate {
        var item: Binding<PhotoItem?>
        var sources: MediaPreviewSources?
        var locale = Locale.current
        var host: UIHostingController<AnyView>?
        private var transition: MediaPreviewZoomTransition?
        private var isPresenting = false
        private var isDismissing = false

        init(item: Binding<PhotoItem?>) { self.item = item }

        func synchronize(from presenter: Presenter) {
            guard presenter.viewIfLoaded?.window != nil, !isPresenting, !isDismissing else { return }
            if let photo = item.wrappedValue, host == nil {
                let host = UIHostingController(rootView: preview(for: photo))
                host.modalPresentationStyle = .overFullScreen
                // 状态栏归呈现页管理，避免安全区变化推挤整理页的头部和底部。
                host.modalPresentationCapturesStatusBarAppearance = false
                host.transitioningDelegate = self
                host.view.backgroundColor = .clear
                host.view.accessibilityViewIsModal = true
                self.host = host
                transition = MediaPreviewZoomTransition(
                    source: sources?.views[photo.id],
                    aspectRatio: photo.displayAspectRatio
                )
                isPresenting = true
                presenter.present(host, animated: true) { [weak self, weak presenter] in
                    guard let self, let presenter else { return }
                    self.isPresenting = false
                    self.synchronize(from: presenter)
                }
            } else if let photo = item.wrappedValue, let host {
                host.rootView = preview(for: photo)
            } else if item.wrappedValue == nil, let host {
                isDismissing = true
                host.dismiss(animated: true) { [weak self] in
                    self?.host = nil
                    self?.transition = nil
                    self?.isDismissing = false
                }
            }
        }

        private func preview(for photo: PhotoItem) -> AnyView {
            AnyView(MediaPreviewView(
                photo: photo,
                onDismiss: { [weak self] in self?.item.wrappedValue = nil }
            )
            .environment(\.locale, locale)
            .tint(Color.tidyAccent))
        }

        func animationController(
            forPresented presented: UIViewController,
            presenting: UIViewController,
            source: UIViewController
        ) -> UIViewControllerAnimatedTransitioning? {
            transition?.isPresenting = true
            return transition
        }

        func animationController(forDismissed dismissed: UIViewController) -> UIViewControllerAnimatedTransitioning? {
            transition?.isPresenting = false
            return transition
        }
    }
}

@MainActor
private final class MediaPreviewZoomTransition: NSObject, UIViewControllerAnimatedTransitioning {
    var isPresenting = true
    private let source: MediaPreviewSources.Source?
    private let aspectRatio: CGFloat?
    private var thumbnail: UIImage?

    init(source: MediaPreviewSources.Source?, aspectRatio: CGFloat?) {
        self.source = source
        self.aspectRatio = aspectRatio
    }

    func transitionDuration(using transitionContext: UIViewControllerContextTransitioning?) -> TimeInterval {
        UIAccessibility.isReduceMotionEnabled ? 0.18 : 0.35
    }

    func animateTransition(using context: UIViewControllerContextTransitioning) {
        let container = context.containerView
        let key: UITransitionContextViewKey = isPresenting ? .to : .from
        guard let preview = context.view(forKey: key) else {
            context.completeTransition(false)
            return
        }
        let opening = isPresenting
        preview.alpha = opening ? 0 : 1

        var sourceFrame: CGRect?
        if let view = source?.view, let window = view.window, !view.bounds.isEmpty {
            let frame = view.convert(view.bounds, to: container)
            if frame.intersects(container.bounds) {
                sourceFrame = frame
                if isPresenting {
                    let windowFrame = view.convert(view.bounds, to: window)
                    thumbnail = UIGraphicsImageRenderer(size: view.bounds.size).image { renderer in
                        renderer.cgContext.translateBy(x: -windowFrame.minX, y: -windowFrame.minY)
                        window.drawHierarchy(in: window.bounds, afterScreenUpdates: false)
                    }
                }
            }
        }

        if isPresenting {
            preview.frame = container.bounds
            container.addSubview(preview)
            preview.layoutIfNeeded()
        }

        var mediaFrame = container.bounds
        if let aspectRatio, aspectRatio.isFinite, aspectRatio > 0 {
            let width = min(mediaFrame.width, mediaFrame.height * aspectRatio)
            let size = CGSize(width: width, height: width / aspectRatio)
            mediaFrame = CGRect(
                x: container.bounds.midX - size.width / 2,
                y: container.bounds.midY - size.height / 2,
                width: size.width,
                height: size.height
            )
        }

        let snapshot: UIImageView?
        if !UIAccessibility.isReduceMotionEnabled, let sourceFrame, let thumbnail {
            let image = UIImageView(image: thumbnail)
            image.contentMode = .scaleAspectFill
            image.clipsToBounds = true
            image.frame = isPresenting ? sourceFrame : mediaFrame
            image.layer.cornerRadius = isPresenting ? (source?.cornerRadius ?? 0) : 0
            image.alpha = isPresenting ? 1 : 0
            container.addSubview(image)
            snapshot = image
        } else {
            snapshot = nil
        }

        UIView.animateKeyframes(withDuration: transitionDuration(using: context), delay: 0, options: .calculationModeCubic) {
            UIView.addKeyframe(withRelativeStartTime: 0, relativeDuration: 1) {
                snapshot?.frame = opening ? mediaFrame : (sourceFrame ?? mediaFrame)
                snapshot?.layer.cornerRadius = opening ? 0 : (self.source?.cornerRadius ?? 0)
                preview.alpha = opening ? 1 : 0
            }
            UIView.addKeyframe(withRelativeStartTime: opening ? 0.45 : 0, relativeDuration: opening ? 0.55 : 0.4) {
                snapshot?.alpha = opening ? 0 : 1
            }
        } completion: { _ in
            snapshot?.removeFromSuperview()
            preview.alpha = 1
            context.completeTransition(!context.transitionWasCancelled)
        }
    }
}

private struct MediaPreviewView: View {
    let photo: PhotoItem
    var onDismiss: (() -> Void)? = nil

    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @AppStorage("minus.organize.videoMuted") private var isMuted = true
    @StateObject private var videoPlayback = VideoPlaybackModel()
    @StateObject private var motionPlayback = MotionPhotoPlaybackModel()

    private var hasMotion: Bool {
        !photo.isVideo && photo.motionKind != .none
    }

    private var showsVideoPlayer: Bool {
        photo.isVideo && videoPlayback.activePhotoID == photo.id && videoPlayback.isReady
            && videoPlayback.player != nil && videoPlayback.errorMessage == nil
    }

    private var showsMotionSurface: Bool {
        hasMotion && motionPlayback.activePhotoID == photo.id && motionPlayback.isHolding
            && (motionPlayback.livePhoto != nil || motionPlayback.animatedSource != nil)
    }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            ZoomableMediaPreview(aspectRatio: photo.displayAspectRatio, onSingleTap: close) {
                if showsVideoPlayer {
                    InlineVideoContent(playback: videoPlayback)
                } else {
                    FullScreenArtwork(photo: photo, loadsZoomDetail: !photo.isVideo)
                        .overlay {
                            if showsMotionSurface {
                                MotionPhotoContent(playback: motionPlayback, isMuted: isMuted)
                            }
                        }
                }
            }
            .ignoresSafeArea()

            if hasMotion, motionPlayback.activePhotoID == photo.id, motionPlayback.isHolding, !showsMotionSurface {
                MotionPhotoContent(playback: motionPlayback, isMuted: isMuted)
            }
        }
        .overlay(alignment: .topTrailing) {
            Button(action: close) {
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
            if photo.isVideo {
                OrganizeVideoBar(
                    playback: videoPlayback,
                    photoID: photo.id,
                    fallbackDuration: photo.duration,
                    isInCloud: photo.isInCloud,
                    isMuted: isMuted,
                    onTogglePlayback: toggleVideoPlayback,
                    onToggleMute: toggleMute
                )
                .id(photo.id)
                .frame(maxWidth: 460)
                .padding(10)
            } else if hasMotion {
                motionControls.padding(16)
            }
        }
        .task(id: photo.id) {
            if photo.isVideo {
                if videoPlayback.activePhotoID != photo.id { loadVideo() }
            } else if hasMotion, motionPlayback.activePhotoID != photo.id {
                motionPlayback.togglePlayback(photo)
            }
        }
        .onChange(of: scenePhase) { phase in
            guard phase != .active else { return }
            videoPlayback.pause()
            motionPlayback.endPress()
        }
        .onDisappear {
            videoPlayback.stop()
            motionPlayback.reset()
        }
    }

    private func close() {
        if let onDismiss { onDismiss() } else { dismiss() }
    }

    private var motionControls: some View {
        HStack(spacing: 4) {
            MotionPhotoPlaybackButton(photo: photo, playback: motionPlayback, supportsLongPress: false) {
                motionPlayback.togglePlayback(photo)
            }

            if photo.motionKind == .livePhoto {
                MediaMuteButton(isMuted: isMuted, action: toggleMute)
            }
        }
        .padding(4)
        .modifier(OrganizeChromeBackground())
    }

    private func loadVideo() {
        videoPlayback.load(photo, muted: isMuted)
    }

    private func toggleVideoPlayback() {
        if videoPlayback.activePhotoID != photo.id || videoPlayback.errorMessage != nil {
            loadVideo()
        } else {
            videoPlayback.togglePlayback()
        }
    }

    private func toggleMute() {
        isMuted.toggle()
        videoPlayback.setMuted(isMuted)
        UISelectionFeedbackGenerator().selectionChanged()
    }
}

/// 同一个媒体容器的缩放和拖动；整理模式禁用手势，收回时复位。
struct ZoomableMediaPreview<Content: View>: View {
    let aspectRatio: CGFloat?
    var isEnabled = true
    var onSingleTap: (() -> Void)? = nil
    @ViewBuilder var content: Content

    @State private var scale: CGFloat = 1
    @State private var offset: CGSize = .zero
    @GestureState private var pinchScale: CGFloat = 1
    @GestureState private var dragTranslation: CGSize = .zero

    var body: some View {
        GeometryReader { proxy in
            let viewport = proxy.size
            let mediaSize = fittedSize(in: viewport)
            let zoom = isEnabled ? clampedScale(scale * pinchScale) : 1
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
            .gesture(
                TapGesture(count: 2)
                    .onEnded { _ in
                        withAnimation(.spring(response: 0.3, dampingFraction: 0.82)) {
                            setScale(scale > 1 ? 1 : 2, mediaSize: mediaSize, viewport: viewport)
                        }
                    }
                    .exclusively(before: TapGesture().onEnded { _ in onSingleTap?() }),
                including: isEnabled ? .all : .none
            )
            .simultaneousGesture(
                MagnificationGesture(minimumScaleDelta: 0.01)
                    .updating($pinchScale) { value, state, _ in state = value }
                    .onEnded { setScale(scale * $0, mediaSize: mediaSize, viewport: viewport) },
                including: isEnabled ? .all : .none
            )
            .simultaneousGesture(isEnabled && scale > 1 ? panGesture(mediaSize: mediaSize, viewport: viewport) : nil)
            .accessibilityZoomAction { action in
                guard isEnabled else { return }
                let factor: CGFloat = action.direction == .zoomIn ? 2 : 0.5
                setScale(scale * factor, mediaSize: mediaSize, viewport: viewport)
            }
            .onChange(of: isEnabled) { enabled in
                if !enabled {
                    scale = 1
                    offset = .zero
                }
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

/// 整理时提前读取清晰预览，队列前移时保留仍会用到的请求和图片。
@MainActor
final class OrganizeImagePrefetcher: ObservableObject {
    /// 当前张加后面八张；只保留这段窗口，避免长时间整理后持续占用内存。
    static let windowSize = 9
    private static let concurrentRequestLimit = 4

    @Published private(set) var images: [String: UIImage] = [:]

    private struct Request {
        let id: PHImageRequestID
        let token: UUID
    }

    private let imageManager = PHImageManager()
    private var identifiers: [String] = []
    private var assets: [String: PHAsset] = [:]
    private var requests: [String: Request] = [:]
    private var completedIdentifiers: Set<String> = []
    private var failedIdentifiers: Set<String> = []

    func prefetch(_ photos: [PhotoItem]) {
        identifiers = photos.prefix(Self.windowSize).compactMap(\.assetIdentifier)
        let wanted = Set(identifiers)

        for identifier in Array(requests.keys) where !wanted.contains(identifier) {
            if let request = requests.removeValue(forKey: identifier) {
                imageManager.cancelImageRequest(request.id)
            }
        }
        images = images.filter { wanted.contains($0.key) }
        completedIdentifiers.formIntersection(wanted)
        failedIdentifiers.formIntersection(wanted)
        // 提前加载失败的图片进入可见位置时再试一次，不能一直卡在缩略图。
        let retries = failedIdentifiers.intersection(identifiers.prefix(2))
        completedIdentifiers.subtract(retries)
        failedIdentifiers.subtract(retries)

        assets.removeAll(keepingCapacity: true)
        let fetched = PHAsset.fetchAssets(withLocalIdentifiers: identifiers, options: nil)
        fetched.enumerateObjects { asset, _, _ in
            self.assets[asset.localIdentifier] = asset
        }
        startRequestsIfNeeded()
    }

    func reset() {
        identifiers.removeAll()
        assets.removeAll()
        let cancelledRequests = Array(requests.values)
        requests.removeAll()
        completedIdentifiers.removeAll()
        failedIdentifiers.removeAll()
        images.removeAll()
        for request in cancelledRequests {
            imageManager.cancelImageRequest(request.id)
        }
    }

    private func startRequestsIfNeeded() {
        // 按整理顺序启动，优先让当前张和下一张清晰。
        for identifier in identifiers {
            guard requests.count < Self.concurrentRequestLimit else { break }
            guard requests[identifier] == nil, !completedIdentifiers.contains(identifier),
                  let asset = assets[identifier] else { continue }

            let token = UUID()
            let options = PHImageRequestOptions()
            options.deliveryMode = .opportunistic
            options.resizeMode = .exact
            options.isNetworkAccessAllowed = true
            let requestID = imageManager.requestImage(
                for: asset,
                targetSize: CGSize(width: 1_600, height: 1_600),
                contentMode: .aspectFit,
                options: options
            ) { [weak self] image, info in
                let cancelled = (info?[PHImageCancelledKey] as? Bool) == true
                let degraded = (info?[PHImageResultIsDegradedKey] as? Bool) == true
                let failed = cancelled || info?[PHImageErrorKey] != nil
                let finished = !degraded || failed || image == nil
                let result = failed ? nil : image

                // UIKit 在后台解码清晰图，避免轮到这张时才在显示阶段解码。
                if let result, finished {
                    result.prepareForDisplay { [weak self] prepared in
                        Task { @MainActor [weak self] in
                            self?.receive(prepared ?? result, for: identifier, token: token, finished: true)
                        }
                    }
                } else {
                    Task { @MainActor [weak self] in
                        self?.receive(result, for: identifier, token: token, finished: finished)
                    }
                }
            }
            requests[identifier] = Request(id: requestID, token: token)
        }
    }

    private func receive(_ image: UIImage?, for identifier: String, token: UUID, finished: Bool) {
        // 滑走、撤回或退出后，旧请求即使回调也不能覆盖新一轮的预览。
        guard requests[identifier]?.token == token else { return }
        if let image, finished || images[identifier] == nil { images[identifier] = image }
        guard finished else { return }
        requests.removeValue(forKey: identifier)
        completedIdentifiers.insert(identifier)
        if image == nil { failedIdentifiers.insert(identifier) }
        startRequestsIfNeeded()
    }
}

struct FullScreenArtwork: View {
    let photo: PhotoItem
    var loadsZoomDetail = false
    var preparedImage: UIImage? = nil
    var loadsLibraryImage = true

    @State private var loadedImage: UIImage?
    @State private var loadedPhotoID: String?
    @State private var imageRequestID: PHImageRequestID?

    private struct RequestKey: Hashable {
        let photoID: String
        let loadsZoomDetail: Bool
        let loadsLibraryImage: Bool
    }

    private var displayImage: UIImage? {
        [preparedImage, loadedImage, photo.image].compactMap { $0 }.max { first, second in
            Self.pixelCount(first) < Self.pixelCount(second)
        }
    }

    private static func pixelCount(_ image: UIImage) -> CGFloat {
        image.size.width * image.size.height * image.scale * image.scale
    }

    var body: some View {
        Group {
            if let image = displayImage {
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
        .task(id: RequestKey(photoID: photo.id, loadsZoomDetail: loadsZoomDetail, loadsLibraryImage: loadsLibraryImage)) {
            if loadsLibraryImage { requestImageIfNeeded() } else { cancelRequest() }
        }
        .onDisappear(perform: cancelRequest)
    }

    private func requestImageIfNeeded() {
        cancelRequest()
        if loadedPhotoID != photo.id {
            loadedImage = nil
            loadedPhotoID = photo.id
        }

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
                guard loadedPhotoID == photo.id else { return }
                if let loadedImage, Self.pixelCount(loadedImage) >= Self.pixelCount(image) { return }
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
