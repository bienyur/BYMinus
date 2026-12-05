import AVFoundation
import SwiftUI

@MainActor
struct VideoCompressionComparisonView: View {
    private enum Version { case original, compressed }

    let videos: [VideoCompression.PreparedVideo]
    @Binding var choices: [String: VideoCompression.RetentionChoice]
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @AppStorage("minus.organize.videoMuted") private var isMuted = true
    @StateObject private var originalPlayback = VideoPlaybackModel()
    @StateObject private var compressedPlayback = VideoPlaybackModel()
    @State private var index: Int
    @State private var version = Version.original
    @State private var pendingSwitch: (time: Double, resume: Bool)?

    init(
        videos: [VideoCompression.PreparedVideo],
        initialID: String,
        choices: Binding<[String: VideoCompression.RetentionChoice]>
    ) {
        self.videos = videos
        self._choices = choices
        self._index = State(initialValue: videos.firstIndex { $0.id == initialID } ?? 0)
    }

    private var video: VideoCompression.PreparedVideo { videos[index] }
    private var playback: VideoPlaybackModel { version == .original ? originalPlayback : compressedPlayback }

    var body: some View {
        NavigationStack {
            GeometryReader { geometry in
                ScrollView {
                    VStack(spacing: 16) {
                        navigation
                        HStack(spacing: 10) {
                            versionButton(.original, title: "压缩前", bytes: video.previousBytes)
                            versionButton(.compressed, title: "压缩后", bytes: video.compressedBytes)
                        }
                        ZoomableMediaPreview(aspectRatio: video.originalSize.width / max(video.originalSize.height, 1)) {
                            InlineVideoContent(playback: playback, onRetry: retryPlayback)
                        }
                        .id(video.id)
                        .frame(height: max(180, min(480, geometry.size.height * 0.48)))
                        .clipShape(RoundedRectangle(cornerRadius: 12))
                        InlineVideoControls(
                            playback: playback,
                            fallbackDuration: video.source.duration,
                            isMuted: isMuted,
                            onTogglePlayback: {
                                if playback.errorMessage != nil {
                                    retryPlayback()
                                } else {
                                    playback.togglePlayback()
                                }
                            },
                            onToggleMute: { isMuted.toggle() }
                        )
                        .id(version)
                        .id(video.id)
                        Text("切换前后版本时保持同一播放位置。")
                            .font(.caption)
                            .foregroundStyle(.white.opacity(0.65))
                        HStack(spacing: 10) {
                            retentionButton(.original, title: "保留原视频")
                            retentionButton(.compressed, title: "保留压缩版")
                        }
                        Text("选择后仍可更改，确认保存才会写入相册。")
                            .font(.caption)
                            .foregroundStyle(.white.opacity(0.65))
                            .multilineTextAlignment(.center)
                    }
                    .padding(16)
                    .frame(maxWidth: 640)
                    .frame(maxWidth: .infinity)
                }
            }
            .background(Color.black.ignoresSafeArea())
            .navigationTitle("压缩前后对比")
            .navigationBarTitleDisplayMode(.inline)
            .toolbarColorScheme(.dark, for: .navigationBar)
            .toolbarBackground(.black, for: .navigationBar)
            .toolbarBackground(.visible, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成选择") { dismiss() }
                }
            }
        }
        .tint(Color.tidyAccent)
        .task(id: video.id) { loadPlayers() }
        .onChange(of: version) { _ in synchronizeVersion() }
        .onChange(of: originalPlayback.isReady) { ready in
            if ready, version == .original { finishSwitch() }
        }
        .onChange(of: compressedPlayback.isReady) { ready in
            if ready, version == .compressed { finishSwitch() }
        }
        .onChange(of: isMuted) { muted in
            originalPlayback.setMuted(muted)
            compressedPlayback.setMuted(muted)
        }
        .onChange(of: scenePhase) { phase in
            guard phase != .active else { return }
            pendingSwitch = pendingSwitch.map { ($0.time, false) }
            originalPlayback.pause()
            compressedPlayback.pause()
        }
        .onDisappear {
            originalPlayback.stop()
            compressedPlayback.stop()
        }
    }

    private var navigation: some View {
        HStack {
            Button { index -= 1 } label: {
                Image(systemName: "chevron.left").frame(width: 44, height: 44)
            }
            .disabled(index == 0)
            .accessibilityLabel(L10n.text("上一个视频"))
            Spacer()
            VStack(spacing: 3) {
                Text(L10n.format("第 %lld / %lld 个视频", index + 1, videos.count))
                    .font(.subheadline.weight(.semibold))
                Text(L10n.format("体积减少 %lld%%", Int((1 - Double(video.compressedBytes) / Double(video.previousBytes)) * 100)))
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.white.opacity(0.65))
            }
            Spacer()
            Button { index += 1 } label: {
                Image(systemName: "chevron.right").frame(width: 44, height: 44)
            }
            .disabled(index == videos.count - 1)
            .accessibilityLabel(L10n.text("下一个视频"))
        }
        .foregroundStyle(.white)
        .buttonStyle(.plain)
    }

    private func versionButton(_ candidate: Version, title: LocalizedStringKey, bytes: Int64) -> some View {
        let selected = version == candidate
        let size = candidate == .original ? video.originalSize : video.compressedSize

        return Button { version = candidate } label: {
            VStack(spacing: 5) {
                Text(title).font(.subheadline.weight(.semibold))
                Text(ByteSizeText.full(bytes)).font(.subheadline.monospacedDigit())
                Text("\(Int(size.width)) × \(Int(size.height))")
                    .font(.caption.monospacedDigit())
                    .opacity(0.7)
            }
            .foregroundStyle(selected ? Color.tidyOnAccent : .white)
            .frame(maxWidth: .infinity, minHeight: 78)
            .padding(.vertical, 8)
            .background(selected ? Color.tidyAccent : .white.opacity(0.12), in: RoundedRectangle(cornerRadius: 12))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func retentionButton(_ choice: VideoCompression.RetentionChoice, title: LocalizedStringKey) -> some View {
        let selected = choices[video.id] == choice
        return Button {
            choices[video.id] = choice
        } label: {
            Label(title, systemImage: selected ? "checkmark.circle.fill" : "circle")
                .font(.subheadline.weight(.semibold))
                .multilineTextAlignment(.center)
                .foregroundStyle(selected ? Color.tidyOnAccent : .white)
                .frame(maxWidth: .infinity, minHeight: 50)
                .padding(.horizontal, 8)
                .background(selected ? Color.tidyAccent : .white.opacity(0.12), in: RoundedRectangle(cornerRadius: 12))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func loadPlayers() {
        pendingSwitch = nil
        originalPlayback.load(video.originalAsset, duration: video.source.duration, muted: isMuted, autoplay: false)
        compressedPlayback.load(AVURLAsset(url: video.url), duration: video.source.duration, muted: isMuted, autoplay: false)
        version = .original
    }

    private func synchronizeVersion() {
        let previous = version == .original ? compressedPlayback : originalPlayback
        let position = pendingSwitch ?? (previous.currentTime, previous.isPlaying)
        previous.pause()
        playback.pause()
        pendingSwitch = position
        finishSwitch()
    }

    private func finishSwitch() {
        guard playback.isReady, let position = pendingSwitch else { return }
        pendingSwitch = nil
        playback.seek(to: position.time, resume: position.resume)
    }

    private func retryPlayback() {
        if version == .original {
            originalPlayback.load(video.originalAsset, duration: video.source.duration, muted: isMuted, autoplay: false)
        } else {
            compressedPlayback.load(AVURLAsset(url: video.url), duration: video.source.duration, muted: isMuted, autoplay: false)
        }
    }
}
