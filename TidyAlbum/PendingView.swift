import SwiftUI

struct PendingView: View {
    @Binding var pendingPhotos: [PhotoItem]
    let totalPendingCount: Int
    let onConfirmDelete: () -> Void
    let onRestore: (PhotoItem) -> Void
    let onOpenPhoto: (PhotoItem) -> Void
    var isDeleting = false

    private let columns = [
        GridItem(.flexible(minimum: 0), spacing: 12),
        GridItem(.flexible(minimum: 0), spacing: 12),
        GridItem(.flexible(minimum: 0), spacing: 12)
    ]

    var body: some View {
        ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: 18) {
                HStack {
                    Text(L10n.format("%@ 项", totalPendingCount.formatted()))
                        .font(.system(size: 16, weight: .semibold, design: .rounded))
                        .foregroundStyle(Color.tidyAccent)
                        .padding(.horizontal, 18)
                        .frame(height: 44)
                        .background(Color.tidySurface, in: Capsule())

                    Spacer()

                    Button(action: onConfirmDelete) {
                        Group {
                            if isDeleting {
                                ProgressView().tint(.white)
                            } else {
                                Image(systemName: "trash.fill")
                            }
                        }
                        .font(.system(size: 18, weight: .bold))
                        .foregroundStyle(.white)
                        .frame(width: 48, height: 48)
                        .background(Color.tidyDanger, in: Circle())
                        .shadow(color: Color.tidyDanger.opacity(0.24), radius: 12, y: 6)
                    }
                    .buttonStyle(.plain)
                    .disabled(pendingPhotos.isEmpty || isDeleting)
                    .opacity(pendingPhotos.isEmpty ? 0.4 : 1)
                }

                Text("待删除")
                    .font(.system(size: 40, weight: .bold, design: .rounded))

                if pendingPhotos.isEmpty {
                    VStack(spacing: 14) {
                        Image(systemName: "trash.slash")
                            .font(.system(size: 42, weight: .medium))
                            .foregroundStyle(Color.tidyMuted)
                        Text("这里还没有待删除的照片或视频")
                            .font(.system(size: 18, weight: .bold, design: .rounded))
                        Text("在整理页左滑，或在首页的分组整理里批量清理")
                            .font(.system(size: 14, weight: .medium, design: .rounded))
                            .foregroundStyle(Color.tidyMuted)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 100)
                } else {
                    Text(pendingSummary)
                        .font(.system(size: 14, weight: .medium, design: .rounded))
                        .foregroundStyle(Color.tidyMuted)

                    LazyVGrid(columns: columns, spacing: 12) {
                        ForEach(pendingPhotos) { photo in
                            PendingPhotoCell(photo: photo) {
                                onRestore(photo)
                            } onOpen: {
                                onOpenPhoto(photo)
                            }
                            .id(photo.id)
                        }
                    }
                    .disabled(isDeleting)
                }
            }
            .padding(.horizontal, 18)
            .padding(.top, 18)
            .padding(.bottom, 22)
        }
    }

    private var pendingSummary: String {
        if totalPendingCount == pendingPhotos.count {
            return L10n.format("已暂存 %lld 项 · 确认后才会真正生效", totalPendingCount)
        }
        return L10n.format("待确认 %lld 项 · 当前显示最近 %lld 项", totalPendingCount, pendingPhotos.count)
    }
}

struct PendingPhotoCell: View {
    let photo: PhotoItem
    let onUndo: () -> Void
    let onOpen: () -> Void

    var body: some View {
        Button(action: onOpen) {
            ZStack(alignment: .bottomLeading) {
                Color.clear

                ArtworkView(photo: photo)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .clipped()

                LinearGradient(colors: [.clear, .black.opacity(0.65)], startPoint: .center, endPoint: .bottom)

                HStack {
                    Spacer()
                    Text(photo.isVideo ? "▶ \(photo.durationText)" : photo.resolutionText)
                        .font(.system(size: 12, weight: .bold, design: .rounded))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 6)
                        .background(.black.opacity(0.50), in: Capsule())
                }
                .padding(9)
            }
            .frame(maxWidth: .infinity)
            .aspectRatio(1, contentMode: .fit)
            .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
            .mediaPreviewSource(id: photo.id, cornerRadius: 18)
            .contentShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        }
        .buttonStyle(.plain)
        .overlay(alignment: .bottomLeading) {
            Button(action: onUndo) {
                Image(systemName: "arrow.uturn.backward")
                    .font(.system(size: 14, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(width: 34, height: 34)
                    .background(.black.opacity(0.48), in: Circle())
            }
            .buttonStyle(.plain)
            .padding(9)
        }
        .clipped()
    }
}
