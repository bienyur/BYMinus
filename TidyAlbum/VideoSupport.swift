import AVKit
import Combine
import CoreTransferable
import Photos
import SwiftUI
import UniformTypeIdentifiers

enum MediaFilter: String, CaseIterable, Identifiable {
    case all = "全部"
    case photos = "照片"
    case videos = "视频"

    var id: Self { self }

    var title: String { L10n.text(rawValue) }

    var emptyTitle: String {
        switch self {
        case .all: L10n.text("没有可显示的项目")
        case .photos: L10n.text("没有可显示的照片")
        case .videos: L10n.text("没有可显示的视频")
        }
    }

    func includes(_ item: PhotoItem) -> Bool {
        switch self {
        case .all: true
        case .photos: !item.isVideo
        case .videos: item.isVideo
        }
    }
}

enum VideoDuration {
    static func text(_ duration: TimeInterval) -> String {
        guard duration.isFinite, duration >= 0, duration < Double(Int.max) else { return "0:00" }
        let seconds = Int(duration.rounded(.down))
        if seconds >= 3_600 {
            return String(format: "%d:%02d:%02d", seconds / 3_600, seconds / 60 % 60, seconds % 60)
        }
        return String(format: "%d:%02d", seconds / 60, seconds % 60)
    }
}

/// 使用文件传输，避免把完整影片读成 Data 而占满内存。
struct ImportedVideo: Transferable {
    let url: URL

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(importedContentType: .movie) { received in
            let directory = FileManager.default.temporaryDirectory
                .appendingPathComponent("MinusImportedVideos", isDirectory: true)
                .appendingPathComponent(UUID().uuidString, isDirectory: true)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let destination = directory.appendingPathComponent(received.file.lastPathComponent)
            try FileManager.default.copyItem(at: received.file, to: destination)
            return ImportedVideo(url: destination)
        }
    }

    func makeItem() async throws -> PhotoItem {
        let asset = AVURLAsset(url: url)
        let duration = try await asset.load(.duration).seconds
        let track = try await asset.loadTracks(withMediaType: .video).first
        var size = CGSize.zero
        if let track {
            let naturalSize = try await track.load(.naturalSize)
            let transform = try await track.load(.preferredTransform)
            size = naturalSize.applying(transform)
        }
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: 1200, height: 1200)
        let thumbnail = try? await generator.image(at: .zero)
        let values = try url.resourceValues(forKeys: [.fileSizeKey])

        return PhotoItem(
            title: "刚刚导入",
            detail: L10n.format("视频 · %@", VideoDuration.text(duration)),
            pixelWidth: Int(abs(size.width)),
            pixelHeight: Int(abs(size.height)),
            byteSize: Int64(values.fileSize ?? 0),
            artwork: .imported,
            image: thumbnail.map { UIImage(cgImage: $0.image) },
            tag: "视频",
            mediaType: .video,
            duration: duration,
            localVideoURL: url
        )
    }
}

@MainActor
final class VideoPlaybackModel: ObservableObject {
    @Published private(set) var player: AVPlayer?
    @Published private(set) var activePhotoID: String?
    @Published private(set) var isPlaying = false
    @Published private(set) var currentTime = 0.0
    @Published private(set) var duration = 0.0
    @Published private(set) var progress = 0.0
    @Published private(set) var errorMessage: String?
    @Published private(set) var isReady = false
    /// 当前是否静音。整理页的静音键读它，切视频时由调用方在 load 里带上用户上次的选择
    @Published private(set) var isMuted = false
    private var requestID: PHImageRequestID?
    private var generation: UUID?
    private var statusObservation: AnyCancellable?
    private var playbackObservation: AnyCancellable?
    private var timeObserver: Any?
    private var shouldPlayWhenReady = false
    private var shouldMute = false

    func load(_ photo: PhotoItem, muted: Bool = false, autoplay: Bool = true) {
        stop()
        activePhotoID = photo.id
        duration = photo.duration.isFinite ? max(photo.duration, 0) : 0
        shouldPlayWhenReady = autoplay
        shouldMute = muted
        isMuted = muted
        errorMessage = nil
        isReady = false
        progress = 0
        let token = UUID()
        generation = token

        if let url = photo.localVideoURL {
            prepare(AVPlayerItem(url: url))
            return
        }

        guard let identifier = photo.assetIdentifier,
              let asset = PHAsset.fetchAssets(withLocalIdentifiers: [identifier], options: nil).firstObject,
              asset.mediaType == .video else {
            errorMessage = L10n.text("无法读取视频，请检查照片访问范围。")
            return
        }

        let options = PHVideoRequestOptions()
        options.deliveryMode = .automatic
        options.isNetworkAccessAllowed = true
        options.progressHandler = { [weak self] progress, _, _, _ in
            Task { @MainActor [weak self] in
                guard let self, self.generation == token else { return }
                self.progress = progress
            }
        }
        requestID = PHImageManager.default().requestPlayerItem(forVideo: asset, options: options) { [weak self] item, info in
            let cancelled = (info?[PHImageCancelledKey] as? Bool) == true
            Task { @MainActor [weak self] in
                guard let self, self.generation == token, !cancelled else { return }
                self.requestID = nil
                guard let item else {
                    self.errorMessage = L10n.text("视频加载失败，请检查网络后重试。")
                    return
                }
                self.prepare(item)
            }
        }
    }

    private func prepare(_ item: AVPlayerItem) {
        let newPlayer = AVPlayer(playerItem: item)
        newPlayer.isMuted = shouldMute
        player = newPlayer
        let token = generation
        statusObservation = item.publisher(for: \.status)
            .receive(on: DispatchQueue.main)
            .sink { [weak self, weak newPlayer] status in
                guard let self, self.generation == token else { return }
                switch status {
                case .readyToPlay:
                    self.isReady = true
                    if self.shouldPlayWhenReady { newPlayer?.play() }
                case .failed:
                    newPlayer?.pause()
                    self.errorMessage = L10n.text("视频暂时无法播放，请重试。")
                case .unknown:
                    break
                @unknown default:
                    break
                }
            }
        playbackObservation = newPlayer.publisher(for: \.timeControlStatus)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] status in
                guard self?.generation == token else { return }
                self?.isPlaying = status != .paused
            }
        timeObserver = newPlayer.addPeriodicTimeObserver(
            forInterval: CMTime(seconds: 0.25, preferredTimescale: 600),
            queue: .main
        ) { [weak self, weak newPlayer] time in
            Task { @MainActor [weak self, weak newPlayer] in
                guard let self, self.generation == token, let newPlayer else { return }
                if time.seconds.isFinite { self.currentTime = max(time.seconds, 0) }
                if let duration = newPlayer.currentItem?.duration.seconds, duration.isFinite, duration > 0 {
                    self.duration = duration
                }
            }
        }
    }

    func togglePlayback() {
        guard let player else { return }
        if player.timeControlStatus != .paused {
            pause()
        } else if duration > 0, currentTime >= duration - 0.1 {
            seek(to: 0, resume: true)
        } else {
            shouldPlayWhenReady = true
            player.play()
        }
    }

    func pause() {
        shouldPlayWhenReady = false
        player?.pause()
    }

    /// 还没拿到播放器（比如正在从 iCloud 下载）时也记下来，准备好后按这个状态出声
    func setMuted(_ muted: Bool) {
        shouldMute = muted
        isMuted = muted
        player?.isMuted = muted
    }

    func seek(to seconds: Double, resume: Bool) {
        guard let player, seconds.isFinite else { return }
        shouldPlayWhenReady = resume
        let target = min(max(seconds, 0), duration)
        currentTime = target
        let token = generation
        player.seek(to: CMTime(seconds: target, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero) { [weak self] finished in
            Task { @MainActor [weak self] in
                guard let self, self.generation == token, finished, self.shouldPlayWhenReady else { return }
                self.player?.play()
            }
        }
    }

    func stop() {
        generation = nil
        shouldPlayWhenReady = false
        shouldMute = false
        if let requestID { PHImageManager.default().cancelImageRequest(requestID) }
        requestID = nil
        statusObservation = nil
        playbackObservation = nil
        if let timeObserver { player?.removeTimeObserver(timeObserver) }
        timeObserver = nil
        player?.pause()
        player?.replaceCurrentItem(with: nil)
        player = nil
        activePhotoID = nil
        isPlaying = false
        isReady = false
        currentTime = 0
        duration = 0
    }
}

/// 只呈现画面，触摸交给整理页；控制条作为独立兄弟视图，不参与左右滑动判定。
private struct InlinePlayerSurface: UIViewRepresentable {
    let player: AVPlayer
    var fillsBounds = false

    final class PlayerView: UIView {
        override class var layerClass: AnyClass { AVPlayerLayer.self }
        var playerLayer: AVPlayerLayer { layer as! AVPlayerLayer }
    }

    func makeUIView(context: Context) -> PlayerView {
        let view = PlayerView()
        view.backgroundColor = .black
        view.isUserInteractionEnabled = false
        view.playerLayer.videoGravity = fillsBounds ? .resizeAspectFill : .resizeAspect
        view.playerLayer.player = player
        return view
    }

    func updateUIView(_ view: PlayerView, context: Context) {
        view.playerLayer.videoGravity = fillsBounds ? .resizeAspectFill : .resizeAspect
        view.playerLayer.player = player
    }

    static func dismantleUIView(_ view: PlayerView, coordinator: ()) {
        view.playerLayer.player = nil
    }
}

struct InlineVideoContent: View {
    @ObservedObject var playback: VideoPlaybackModel
    var fillsBounds = false
    var onRetry: (() -> Void)?

    var body: some View {
        ZStack {
            if playback.errorMessage == nil, let player = playback.player {
                InlinePlayerSurface(player: player, fillsBounds: fillsBounds)
            } else {
                Color.black.opacity(0.65)
                VStack(spacing: 12) {
                    if let error = playback.errorMessage {
                        Image(systemName: "video.slash").font(.title)
                        Text(error)
                        if let onRetry {
                            Button(L10n.text("重试"), action: onRetry)
                                .buttonStyle(.bordered)
                        } else {
                            Text("轻点重试").font(.caption)
                        }
                    } else {
                        ProgressView().tint(.white)
                        // 系统只有在从 iCloud 下载时才会回调进度，有进度就说明是在下载原片
                        Text(
                            playback.progress > 0
                                ? L10n.format("正在从 iCloud 加载视频… %lld%%", Int(playback.progress * 100))
                                : L10n.text("正在加载视频…")
                        )
                    }
                }
                .font(.subheadline)
                .multilineTextAlignment(.center)
                .foregroundStyle(.white)
                .padding(24)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .clipped()
        .allowsHitTesting(onRetry != nil && playback.errorMessage != nil)
    }
}

/// 视频预览底部的播放、进度和静音控制。
struct InlineVideoControls: View {
    @ObservedObject var playback: VideoPlaybackModel
    /// 这条视频的时长，播放器还没准备好时先拿它显示总时长
    let fallbackDuration: Double
    let isMuted: Bool
    let onTogglePlayback: () -> Void
    let onToggleMute: () -> Void
    @State private var isSeeking = false
    @State private var seekPosition = 0.0
    @State private var resumeAfterSeeking = false

    private var duration: Double {
        playback.duration > 0 ? playback.duration : max(fallbackDuration, 0)
    }

    var body: some View {
        HStack(spacing: 10) {
            Button(action: onTogglePlayback) {
                Image(systemName: playback.isPlaying ? "pause.fill" : "play.fill")
                    .font(.system(size: 20, weight: .semibold))
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(playback.isPlaying ? L10n.text("暂停视频") : L10n.text("播放视频"))

            VStack(spacing: 2) {
                Slider(
                    value: Binding(
                        get: { min(isSeeking ? seekPosition : playback.currentTime, max(duration, 0.1)) },
                        set: { seekPosition = $0 }
                    ),
                    in: 0...max(duration, 0.1),
                    onEditingChanged: { editing in
                        if editing {
                            resumeAfterSeeking = playback.isPlaying
                            isSeeking = true
                            playback.pause()
                        } else {
                            playback.seek(to: seekPosition, resume: resumeAfterSeeking)
                            isSeeking = false
                        }
                    }
                )
                // 播放器没准备好之前拖了也没处可跳
                .disabled(playback.player == nil || playback.duration <= 0)
                .tint(Color.tidyAccent)
                .accessibilityLabel("视频播放进度")

                HStack {
                    Text(VideoDuration.text(isSeeking ? seekPosition : playback.currentTime))
                    Spacer()
                    Text(VideoDuration.text(duration))
                }
                .font(.caption.monospacedDigit())
            }

            Button(action: onToggleMute) {
                Image(systemName: isMuted ? "speaker.slash.fill" : "speaker.wave.2.fill")
                    .font(.system(size: 17, weight: .semibold))
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(isMuted ? L10n.text("取消静音") : L10n.text("静音"))
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(.black.opacity(0.72), in: RoundedRectangle(cornerRadius: 18))
        .onAppear { seekPosition = playback.currentTime }
        .onChange(of: playback.currentTime) { time in
            // 只按住进度条而没有拖动时，也应停留在当前进度，而不是跳回开头。
            if !isSeeking { seekPosition = time }
        }
    }
}

/// 整理页卡片底部的视频条：左边主按钮（播放 / 暂停 / 从 iCloud 下载 / 重试），中间时间和可拖的进度，右边静音。
/// 一条视频的所有状态都在这一条里表达，画面中间不再压大按钮，判断删留时能看清内容
struct OrganizeVideoBar: View {
    @ObservedObject var playback: VideoPlaybackModel
    let photoID: String
    /// 播放器还没准备好时先用图库给的时长
    let fallbackDuration: Double
    /// 原片只在 iCloud，点了才下载，不自动耗流量
    let isInCloud: Bool
    let isMuted: Bool
    let onTogglePlayback: () -> Void
    let onToggleMute: () -> Void

    /// 拖进度时的位置（0...1），松手才真正 seek
    @State private var scrubFraction: Double?
    @State private var resumeAfterScrub = false

    private var isActive: Bool { playback.activePhotoID == photoID }
    private var hasError: Bool { isActive && playback.errorMessage != nil }
    private var hasPlayer: Bool { isActive && playback.player != nil && !hasError }
    /// 已经开始加载但播放器还没出来，iCloud 视频这段时间就是在下载
    private var isLoading: Bool { isActive && playback.player == nil && !hasError }
    /// 还没碰过的 iCloud 视频，主按钮显示下载
    private var awaitsDownload: Bool { !isActive && isInCloud }

    private var duration: Double {
        isActive && playback.duration > 0 ? playback.duration : max(fallbackDuration, 0)
    }

    private var elapsed: Double {
        guard isActive else { return 0 }
        if let scrubFraction { return scrubFraction * duration }
        return playback.currentTime
    }

    private var fraction: Double {
        duration > 0 ? min(max(elapsed / duration, 0), 1) : 0
    }

    var body: some View {
        HStack(spacing: 8) {
            primaryButton

            Group {
                if hasError {
                    statusText(L10n.text("视频加载失败，轻点重试"), tint: Color.tidyDanger)
                } else if isLoading {
                    statusText(
                        playback.progress > 0
                            ? L10n.format("正在从 iCloud 加载视频… %lld%%", Int(playback.progress * 100))
                            : L10n.text("正在加载视频…"),
                        tint: .white.opacity(0.85)
                    )
                } else if awaitsDownload {
                    statusText(L10n.text("视频存储在 iCloud，点击下载播放"), tint: .white.opacity(0.85))
                } else {
                    timeline
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            // 状态文字区域和主按钮做同一件事，点哪儿都行，不用瞄准小圆钮
            .contentShape(Rectangle())
            .onTapGesture {
                if hasError || awaitsDownload { onTogglePlayback() }
            }

            muteButton
        }
        .padding(.leading, 6)
        .padding(.trailing, 2)
        .frame(height: 48)
        .background(.ultraThinMaterial, in: Capsule())
        .background(.black.opacity(0.25), in: Capsule())
        .overlay(Capsule().strokeBorder(.white.opacity(0.14), lineWidth: 1))
        .environment(\.colorScheme, .dark)
        .foregroundStyle(.white)
        .animation(.easeInOut(duration: 0.2), value: isLoading)
        .animation(.easeInOut(duration: 0.2), value: hasError)
    }

    /// 白底圆钮在照片上最显眼；下载中换成进度圈，用户能看到还要等多久
    private var primaryButton: some View {
        Button(action: onTogglePlayback) {
            ZStack {
                Circle().fill(.white)
                if isLoading {
                    Circle()
                        .stroke(.black.opacity(0.12), lineWidth: 3)
                        .padding(5)
                    Circle()
                        .trim(from: 0, to: max(playback.progress, 0.04))
                        .stroke(Color.tidyAccent, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                        .padding(5)
                        .animation(.linear(duration: 0.2), value: playback.progress)
                } else {
                    Image(systemName: primarySymbol)
                        .font(.system(size: 15, weight: .bold))
                        .foregroundStyle(.black)
                        // play 图形视觉重心偏左，往右挪一点才显得居中
                        .offset(x: primarySymbol == "play.fill" ? 1.5 : 0)
                }
            }
            .frame(width: 36, height: 36)
            .frame(width: 44, height: 44)
            .contentShape(Circle())
        }
        .buttonStyle(SwipePressStyle())
        .disabled(isLoading)
        .accessibilityLabel(primaryLabel)
    }

    private var primarySymbol: String {
        if hasError { return "arrow.clockwise" }
        if awaitsDownload { return "icloud.and.arrow.down" }
        return isActive && playback.isPlaying ? "pause.fill" : "play.fill"
    }

    private var primaryLabel: String {
        if hasError { return L10n.text("重试") }
        if awaitsDownload { return L10n.text("视频存储在 iCloud，点击下载播放") }
        if isLoading { return L10n.text("正在加载视频…") }
        return isActive && playback.isPlaying ? L10n.text("暂停视频") : L10n.text("播放视频")
    }

    /// 已播 / 总长 + 细进度条。进度条整条都能按住拖，热区比画出来的线高得多
    private var timeline: some View {
        let canScrub = hasPlayer && playback.duration > 0

        return HStack(spacing: 10) {
            Text("\(VideoDuration.text(elapsed)) / \(VideoDuration.text(duration))")
                .font(.system(size: 12, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .lineLimit(1)
                .fixedSize()

            GeometryReader { proxy in
                let width = max(proxy.size.width, 1)
                ZStack(alignment: .leading) {
                    Capsule().fill(.white.opacity(0.22))
                        .frame(height: 4)
                    Capsule().fill(.white)
                        .frame(width: max(width * fraction, 4), height: 4)
                    Circle().fill(.white)
                        .frame(width: scrubFraction == nil ? 10 : 16, height: scrubFraction == nil ? 10 : 16)
                        .shadow(color: .black.opacity(0.25), radius: 3, y: 1)
                        .offset(x: width * fraction - (scrubFraction == nil ? 5 : 8))
                        .opacity(canScrub ? 1 : 0)
                }
                .frame(maxHeight: .infinity)
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { value in
                            guard canScrub else { return }
                            if scrubFraction == nil {
                                resumeAfterScrub = playback.isPlaying
                                playback.pause()
                            }
                            scrubFraction = min(max(value.location.x / width, 0), 1)
                        }
                        .onEnded { _ in
                            guard let scrubFraction else { return }
                            playback.seek(to: scrubFraction * duration, resume: resumeAfterScrub)
                            self.scrubFraction = nil
                        }
                )
                .animation(.spring(response: 0.25, dampingFraction: 0.8), value: scrubFraction == nil)
            }
            .frame(height: 44)
        }
        .padding(.trailing, 4)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(L10n.text("视频播放进度"))
        .accessibilityValue("\(VideoDuration.text(elapsed)) / \(VideoDuration.text(duration))")
        .accessibilityAdjustableAction { direction in
            guard canScrub else { return }
            let step: Double = direction == .increment ? 5 : -5
            playback.seek(to: elapsed + step, resume: playback.isPlaying)
        }
    }

    private func statusText(_ text: String, tint: Color) -> some View {
        Text(text)
            .font(.system(size: 13, weight: .semibold, design: .rounded))
            .monospacedDigit()
            .foregroundStyle(tint)
            .lineLimit(1)
            .minimumScaleFactor(0.75)
            .transition(.opacity)
    }

    private var muteButton: some View {
        Button(action: onToggleMute) {
            Image(systemName: isMuted ? "speaker.slash.fill" : "speaker.wave.2.fill")
                .font(.system(size: 15, weight: .semibold))
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(SwipePressStyle())
        .accessibilityLabel(isMuted ? L10n.text("取消静音") : L10n.text("静音"))
    }
}

struct VideoPreviewView: View {
    let photo: PhotoItem
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @StateObject private var playback = VideoPlaybackModel()

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            if let error = playback.errorMessage {
                VStack(spacing: 18) {
                    Image(systemName: "video.slash").font(.largeTitle)
                    Text(error).multilineTextAlignment(.center)
                    Button("重试") { playback.load(photo) }
                        .buttonStyle(.bordered)
                }
                .foregroundStyle(.white)
                .padding(24)
            } else if let player = playback.player {
                VideoPlayer(player: player)
            } else {
                VStack(spacing: 14) {
                    ProgressView().tint(.white)
                    Text(
                        playback.progress > 0
                            ? L10n.format("正在从 iCloud 加载视频… %lld%%", Int(playback.progress * 100))
                            : L10n.text("正在加载视频…")
                    )
                        .font(.subheadline)
                        .foregroundStyle(.white.opacity(0.8))
                }
            }
        }
        .safeAreaInset(edge: .top) {
            HStack {
                Label(photo.durationText, systemImage: "video.fill")
                Spacer()
                Button("关闭") { dismiss() }
                    .buttonStyle(.bordered)
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 18)
            .padding(.vertical, 8)
            .background(.black)
        }
        .task(id: photo.id) { playback.load(photo) }
        .onDisappear { playback.stop() }
        .onChange(of: scenePhase) { phase in
            if phase != .active { playback.pause() }
        }
    }
}
