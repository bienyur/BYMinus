import Photos
import SwiftUI
import UIKit

extension View {
    func fullScreenMediaPreview(item: Binding<PhotoItem?>) -> some View {
        fullScreenCover(item: item) { photo in
            MediaPreviewView(photo: photo)
        }
    }
}

private struct MediaPreviewView: View {
    let photo: PhotoItem

    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @AppStorage("minus.organize.videoMuted") private var isMuted = true
    @StateObject private var videoPlayback = VideoPlaybackModel()
    @StateObject private var motionPlayback = MotionPhotoPlaybackModel()

    private var hasMotion: Bool {
        !photo.isVideo && photo.motionKind != .none
    }

    private var showsVideoPlayer: Bool {
        photo.isVideo && videoPlayback.player != nil && videoPlayback.errorMessage == nil
    }

    private var showsMotionSurface: Bool {
        motionPlayback.isHolding && (motionPlayback.livePhoto != nil || motionPlayback.animatedSource != nil)
    }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            ZoomableMediaPreview(aspectRatio: photo.displayAspectRatio) {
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

            if photo.isVideo, !showsVideoPlayer {
                InlineVideoContent(playback: videoPlayback, onRetry: loadVideo)
            } else if motionPlayback.isHolding, !showsMotionSurface {
                MotionPhotoContent(playback: motionPlayback, isMuted: isMuted)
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
            if showsVideoPlayer {
                InlineVideoControls(
                    playback: videoPlayback,
                    fallbackDuration: photo.duration,
                    isMuted: isMuted,
                    onTogglePlayback: videoPlayback.togglePlayback,
                    onToggleMute: toggleMute
                )
                .frame(maxWidth: 560)
                .padding(16)
            } else if hasMotion {
                motionControls.padding(16)
            }
        }
        .statusBarHidden(true)
        .task(id: photo.id) {
            if photo.isVideo {
                loadVideo()
            } else if hasMotion {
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

    private var motionControls: some View {
        let hasError = motionPlayback.errorMessage != nil
        let isPlaying = motionPlayback.isHolding
        let title = hasError ? L10n.text("重试")
            : (isPlaying ? L10n.text("停止") : L10n.format("播放%@", photo.motionKind.title))
        let symbol = hasError ? "arrow.clockwise" : (isPlaying ? "stop.fill" : "play.fill")

        return HStack(spacing: 4) {
            Button {
                if hasError { motionPlayback.reset() }
                motionPlayback.togglePlayback(photo)
            } label: {
                Label(title, systemImage: symbol)
                    .padding(.horizontal, 12)
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
            }

            if photo.motionKind == .livePhoto {
                Button(action: toggleMute) {
                    Image(systemName: isMuted ? "speaker.slash.fill" : "speaker.wave.2.fill")
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel(isMuted ? L10n.text("取消静音") : L10n.text("静音"))
            }
        }
        .buttonStyle(.plain)
        .font(.subheadline.weight(.semibold))
        .foregroundStyle(.white)
        .padding(4)
        .background(.black.opacity(0.72), in: Capsule())
        .overlay(Capsule().strokeBorder(.white.opacity(0.18)).allowsHitTesting(false))
    }

    private func loadVideo() {
        videoPlayback.load(photo, muted: isMuted)
    }

    private func toggleMute() {
        isMuted.toggle()
        videoPlayback.setMuted(isMuted)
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

struct FullScreenArtwork: View {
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
