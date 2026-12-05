import Combine
import Photos
import PhotosUI
import SwiftUI

@MainActor
final class MotionPhotoPlaybackModel: ObservableObject {
    @Published private(set) var activePhotoID: String?
    @Published private(set) var isHolding = false
    @Published private(set) var livePhoto: PHLivePhoto?
    @Published private(set) var animatedSource: AnimatedImageSource?
    @Published private(set) var progress = 0.0
    @Published private(set) var errorMessage: String?
    /// 由「实况」按钮点开的播放：不用一直按着，实况放完一遍自己收起，动图则循环到再点一次
    @Published private(set) var isLatched = false

    private var requestID: PHImageRequestID?
    private var decodeTask: Task<Void, Never>?
    private var generation: UUID?
    private let renderer = MotionPhotoRenderer()

    func beginPress(_ photo: PhotoItem) {
        guard photo.motionKind != .none else { return }
        if activePhotoID != photo.id { reset() }
        activePhotoID = photo.id
        isHolding = true
        errorMessage = nil
        // 已加载的当前张可以立即再次播放，不重复下载 iCloud 资源。
        guard livePhoto == nil, animatedSource == nil, requestID == nil, decodeTask == nil else { return }
        progress = 0
        let token = UUID()
        generation = token

        if let data = photo.animatedImageData {
            prepareAnimation(data, token: token)
            return
        }
        guard let identifier = photo.assetIdentifier,
              let asset = PHAsset.fetchAssets(withLocalIdentifiers: [identifier], options: nil).firstObject else {
            errorMessage = L10n.text("无法读取动态内容，请检查照片访问范围。")
            return
        }

        let progressHandler: PHAssetImageProgressHandler = { [weak self] value, _, _, _ in
            Task { @MainActor [weak self] in
                guard let self, self.generation == token, self.isHolding else { return }
                self.progress = value
            }
        }
        if photo.motionKind == .livePhoto {
            let options = PHLivePhotoRequestOptions()
            options.deliveryMode = .highQualityFormat
            options.isNetworkAccessAllowed = true
            options.progressHandler = progressHandler
            requestID = PHImageManager.default().requestLivePhoto(
                for: asset, targetSize: CGSize(width: 1_600, height: 1_600),
                contentMode: .aspectFit, options: options
            ) { [weak self] livePhoto, info in
                let cancelled = (info?[PHImageCancelledKey] as? Bool) == true
                let degraded = (info?[PHImageResultIsDegradedKey] as? Bool) == true
                Task { @MainActor [weak self] in
                    guard let self, self.generation == token, self.isHolding, !cancelled, !degraded else { return }
                    self.requestID = nil
                    self.livePhoto = livePhoto
                    if livePhoto == nil { self.errorMessage = L10n.text("实况照片加载失败。") }
                }
            }
        } else {
            let options = PHImageRequestOptions()
            options.version = .original
            options.isNetworkAccessAllowed = true
            options.progressHandler = progressHandler
            requestID = PHImageManager.default().requestImageDataAndOrientation(for: asset, options: options) { [weak self] data, _, _, info in
                let cancelled = (info?[PHImageCancelledKey] as? Bool) == true
                Task { @MainActor [weak self] in
                    guard let self, self.generation == token, self.isHolding, !cancelled else { return }
                    self.requestID = nil
                    guard let data else {
                        self.errorMessage = L10n.text("动图加载失败。")
                        return
                    }
                    self.prepareAnimation(data, token: token)
                }
            }
        }
    }

    private func prepareAnimation(_ data: Data, token: UUID) {
        decodeTask = Task { [weak self] in
            let source = await Task.detached(priority: .userInitiated) {
                AnimatedImageSource(data: data)
            }.value
            guard !Task.isCancelled, let self, self.generation == token, self.isHolding else { return }
            self.decodeTask = nil
            self.animatedSource = source
            if source == nil { self.errorMessage = L10n.text("这张图片没有可播放的动态内容。") }
        }
    }

    /// 整理页「实况」按钮：没在播就开始，正在播就停
    func togglePlayback(_ photo: PhotoItem) {
        if isHolding, activePhotoID == photo.id {
            endPress()
        } else {
            beginPress(photo)
            isLatched = true
        }
    }

    /// 实况播完一遍。按钮点开的就此收起；长按中的保持画面，等用户松手
    func livePlaybackDidEnd() {
        guard isLatched else { return }
        endPress()
    }

    func endPress() {
        renderer.stop()
        isHolding = false
        isLatched = false
        generation = nil
        if let requestID { PHImageManager.default().cancelImageRequest(requestID) }
        requestID = nil
        decodeTask?.cancel()
        decodeTask = nil
    }

    func reset() {
        endPress()
        renderer.reset()
        activePhotoID = nil
        livePhoto = nil
        animatedSource = nil
        progress = 0
        errorMessage = nil
    }

    func reportDecodeFailure() {
        renderer.stop()
        errorMessage = L10n.text("动图暂时无法播放。")
        animatedSource = nil
    }

    fileprivate func attach(to container: UIView, isMuted: Bool) {
        guard isHolding else { return }
        renderer.attach(
            to: container,
            livePhoto: livePhoto,
            animatedSource: animatedSource,
            isMuted: isMuted,
            onPlaybackEnded: { [weak self] in self?.livePlaybackDidEnd() },
            onFailure: { [weak self] in self?.reportDecodeFailure() }
        )
    }

    fileprivate func detach(from container: UIView) {
        renderer.detach(from: container)
    }
}

struct MotionPhotoPlaybackButton: View {
    let photo: PhotoItem
    @ObservedObject var playback: MotionPhotoPlaybackModel
    var supportsLongPress = true
    let action: () -> Void

    private var isPlaying: Bool { playback.activePhotoID == photo.id && playback.isHolding }
    private var hasError: Bool { playback.activePhotoID == photo.id && playback.errorMessage != nil }
    private var isLoading: Bool {
        isPlaying && playback.livePhoto == nil && playback.animatedSource == nil && !hasError
    }

    var body: some View {
        Button {
            if hasError { playback.endPress() }
            action()
        } label: {
            HStack(spacing: 5) {
                Group {
                    if isLoading {
                        ProgressView().controlSize(.mini).tint(isPlaying ? Color.tidyOnAccent : .white)
                    } else {
                        Image(systemName: hasError ? "arrow.clockwise" : (photo.motionKind == .livePhoto ? "livephoto" : "photo.stack"))
                            .font(.system(size: 14, weight: .semibold))
                    }
                }
                .frame(width: 16, height: 16)
                Text(L10n.text(hasError ? "重试" : isPlaying ? "停止" : photo.motionKind == .livePhoto ? "实况" : "动图"))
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
        .accessibilityLabel(hasError ? L10n.text("重试") : isPlaying ? L10n.text("停止") : L10n.format("播放%@", photo.motionKind.title))
        .accessibilityHint(supportsLongPress ? L10n.text("也可以长按照片播放") : "")
    }
}

struct MotionPhotoContent: View {
    @ObservedObject var playback: MotionPhotoPlaybackModel
    /// 实况自带声音，整理页跟视频共用同一个静音偏好
    var isMuted = false

    var body: some View {
        Group {
            if let error = playback.errorMessage {
                Text(error)
                    .font(.subheadline)
                    .multilineTextAlignment(.center)
                    .padding(18)
                    .background(.black.opacity(0.7), in: RoundedRectangle(cornerRadius: 16))
            } else if playback.livePhoto != nil || playback.animatedSource != nil {
                MotionPhotoSurface(playback: playback, isMuted: isMuted)
            } else {
                VStack(spacing: 10) {
                    ProgressView().tint(.white)
                    Text(
                        playback.progress > 0
                            ? L10n.format("正在加载… %lld%%", Int(playback.progress * 100))
                            : L10n.text("正在加载动态内容…")
                    )
                        .font(.subheadline)
                }
                .padding(18)
                .background(.black.opacity(0.7), in: RoundedRectangle(cornerRadius: 16))
            }
        }
        .foregroundStyle(.white)
        .allowsHitTesting(false)
    }
}

/// 播放画面持续存在，媒体区域改变尺寸时保留当前帧和播放位置。
private struct MotionPhotoSurface: UIViewRepresentable {
    let playback: MotionPhotoPlaybackModel
    let isMuted: Bool

    func makeCoordinator() -> MotionPhotoPlaybackModel { playback }

    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        view.backgroundColor = .black
        view.isUserInteractionEnabled = false
        view.clipsToBounds = true
        return view
    }

    func updateUIView(_ view: UIView, context: Context) {
        playback.attach(to: view, isMuted: isMuted)
    }

    static func dismantleUIView(_ view: UIView, coordinator: MotionPhotoPlaybackModel) {
        coordinator.detach(from: view)
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: UIView, context: Context) -> CGSize? {
        proposal.replacingUnspecifiedDimensions()
    }
}

@MainActor
private final class MotionPhotoRenderer: NSObject, PHLivePhotoViewDelegate {
    private var liveView: PHLivePhotoView?
    private var animatedView: AnimatedPhotoImageView?
    private var hasStartedLivePlayback = false
    private var onPlaybackEnded: (() -> Void)?

    func attach(
        to container: UIView,
        livePhoto: PHLivePhoto?,
        animatedSource: AnimatedImageSource?,
        isMuted: Bool,
        onPlaybackEnded: @escaping () -> Void,
        onFailure: @escaping () -> Void
    ) {
        if let livePhoto {
            let view: PHLivePhotoView
            if let liveView {
                view = liveView
            } else {
                view = PHLivePhotoView()
                view.delegate = self
                view.contentMode = .scaleAspectFit
                view.backgroundColor = .black
                view.isUserInteractionEnabled = false
                view.playbackGestureRecognizer.isEnabled = false
                liveView = view
            }
            self.onPlaybackEnded = onPlaybackEnded
            view.isMuted = isMuted
            embed(view, in: container)
            if view.livePhoto !== livePhoto {
                view.livePhoto = livePhoto
                hasStartedLivePlayback = false
            }
            if !hasStartedLivePlayback {
                hasStartedLivePlayback = true
                view.startPlayback(with: .full)
            }
        } else if let animatedSource {
            let view = animatedView ?? AnimatedPhotoImageView()
            animatedView = view
            embed(view, in: container)
            view.play(animatedSource, onFailure: onFailure)
        }
    }

    private func embed(_ view: UIView, in container: UIView) {
        if view.superview !== container { container.addSubview(view) }
        view.frame = container.bounds
        view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
    }

    func detach(from container: UIView) {
        if liveView?.superview === container { liveView?.removeFromSuperview() }
        if animatedView?.superview === container { animatedView?.removeFromSuperview() }
    }

    func stop() {
        onPlaybackEnded = nil
        hasStartedLivePlayback = false
        liveView?.stopPlayback()
        animatedView?.stop()
    }

    func reset() {
        stop()
        liveView?.delegate = nil
        liveView?.livePhoto = nil
        liveView?.removeFromSuperview()
        liveView = nil
        animatedView?.removeFromSuperview()
        animatedView = nil
    }

    func livePhotoView(_ livePhotoView: PHLivePhotoView, didEndPlaybackWith playbackStyle: PHLivePhotoViewPlaybackStyle) {
        onPlaybackEnded?()
    }
}

@MainActor
private final class AnimatedPhotoImageView: UIImageView {
    private var playbackTask: Task<Void, Never>?
    private var source: AnimatedImageSource?

    init() {
        super.init(frame: .zero)
        contentMode = .scaleAspectFit
        backgroundColor = .black
        isUserInteractionEnabled = false
        clipsToBounds = true
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    deinit { playbackTask?.cancel() }

    func play(_ source: AnimatedImageSource, onFailure: @escaping () -> Void) {
        guard self.source !== source else { return }
        stop()
        self.source = source
        playbackTask = Task { @MainActor [weak self] in
            var index = 0
            while !Task.isCancelled {
                let started = Date.timeIntervalSinceReferenceDate
                let frame = await Task.detached(priority: .userInitiated) { source.frame(at: index) }.value
                guard !Task.isCancelled else { return }
                guard let frame else { onFailure(); return }
                self?.image = UIImage(cgImage: frame.image)
                let wait = max(0.001, frame.duration - (Date.timeIntervalSinceReferenceDate - started))
                do { try await Task.sleep(for: .seconds(wait)) } catch { return }
                index = (index + 1) % source.frameCount
            }
        }
    }

    func stop() {
        playbackTask?.cancel()
        playbackTask = nil
        source = nil
        image = nil
    }
}
