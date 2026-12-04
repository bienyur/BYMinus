import Photos
import SwiftUI
import UIKit

/// 相册管理：列出用户自己的相簿，可以新建、打开、合并和删除
struct AlbumsView: View {
    private struct MergeSelection: Identifiable {
        let id = UUID()
        let albums: [PhotoAlbum]
    }

    let albums: [PhotoAlbum]
    let loadingAlbumID: String?
    let onBack: () -> Void
    let onOpenAlbum: (PhotoAlbum) -> Void
    let onCreateAlbum: (String) -> Void
    let onDeleteAlbums: ([PhotoAlbum]) async -> Bool
    let onMergeAlbums: ([PhotoAlbum], AlbumMergeDestination) async throws -> AlbumMergeResult
    let onDeleteMergedSources: (AlbumMergeResult) async -> Bool

    @State private var isNaming = false
    @State private var newAlbumName = ""
    @State private var isSelecting = false
    @State private var selectedAlbumIDs: Set<String> = []
    @State private var isConfirmingDeletion = false
    @State private var isDeleting = false
    @State private var mergeSelection: MergeSelection?

    private var selectedAlbums: [PhotoAlbum] {
        albums.filter { $0.canDelete && selectedAlbumIDs.contains($0.id) }
    }

    var body: some View {
        let selection = selectedAlbums

        VStack(spacing: 0) {
            header

            ScrollView(.vertical, showsIndicators: false) {
                Group {
                    if albums.isEmpty {
                        emptyCard
                    } else {
                        AlbumList(
                            albums: albums,
                            selectedAlbumIDs: isSelecting ? selectedAlbumIDs : nil,
                            loadingAlbumID: loadingAlbumID,
                            canTapAlbum: { isSelecting ? $0.canDelete : $0.count > 0 },
                            onTapAlbum: tapAlbum
                        )
                    }
                }
                .padding(.horizontal, 18)
                .padding(.bottom, 24)
            }

            if isSelecting {
                selectionBar(selection: selection)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.tidyBackground)
        .disabled(isDeleting)
        .onChange(of: albums) { updated in
            selectedAlbumIDs.formIntersection(updated.lazy.filter(\.canDelete).map(\.id))
        }
        .alert("新建相簿", isPresented: $isNaming) {
            TextField("相簿名称", text: $newAlbumName)
            Button("取消", role: .cancel) { }
            Button("创建") {
                let name = newAlbumName.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !name.isEmpty else { return }
                onCreateAlbum(name)
            }
        }
        .alert(
            Text(deletionTitle(for: selection)),
            isPresented: $isConfirmingDeletion,
            presenting: selection
        ) { albums in
            Button("取消", role: .cancel) { }
            Button("删除", role: .destructive) {
                deleteAlbums(albums)
            }
        } message: { _ in
            Text("照片和视频会保留在图库中。")
        }
        .sheet(item: $mergeSelection) { batch in
            AlbumMergeView(
                albums: albums.filter(\.canAddContent),
                onMerge: { destination in try await onMergeAlbums(batch.albums, destination) },
                onDeleteSources: onDeleteMergedSources,
                onMerged: endSelection
            )
            .presentationDetents([.medium, .large])
        }
    }

    private var header: some View {
        let canSelect = loadingAlbumID == nil && albums.contains(where: \.canDelete)

        return HStack(spacing: 8) {
            Button(action: onBack) {
                Image(systemName: "chevron.left")
                    .font(.system(size: 20, weight: .bold))
                    .foregroundStyle(Color.tidyInk)
                    .frame(width: 44, height: 44)
                    .background(Color.tidySurface, in: Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("返回")

            Text("相册管理")
                .font(.system(size: 22, weight: .bold, design: .rounded))
                .foregroundStyle(Color.tidyInk)
                .lineLimit(2)
                .minimumScaleFactor(0.8)

            Spacer(minLength: 0)

            Button {
                if isSelecting {
                    endSelection()
                } else {
                    isSelecting = true
                }
            } label: {
                Text(L10n.text(isSelecting ? "取消" : "多选"))
                    .font(.system(size: 14, weight: .semibold, design: .rounded))
                    .foregroundStyle(isSelecting ? Color.tidyInk : Color.tidyAccent)
                    .padding(.horizontal, 12)
                    .frame(minWidth: 44, minHeight: 44)
                    .background(Color.tidySurface, in: Capsule())
                    .overlay(Capsule().strokeBorder(Color.tidyHairline, lineWidth: 1))
                    .fixedSize()
            }
            .buttonStyle(.plain)
            .disabled(!isSelecting && !canSelect)
            .opacity(isSelecting || canSelect ? 1 : 0.45)

            if !isSelecting {
                Button {
                    newAlbumName = ""
                    isNaming = true
                } label: {
                    Image(systemName: "plus")
                        .font(.system(size: 17, weight: .bold))
                        .foregroundStyle(Color.tidyAccent)
                        .frame(width: 44, height: 44)
                        .background(Color.tidySurface, in: Circle())
                        .overlay(Circle().stroke(Color.tidyHairline, lineWidth: 1))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("新建相簿")
            }
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 10)
        .background(Color.tidyBackground)
    }

    private func tapAlbum(_ album: PhotoAlbum) {
        guard isSelecting else {
            onOpenAlbum(album)
            return
        }
        if selectedAlbumIDs.contains(album.id) {
            selectedAlbumIDs.remove(album.id)
        } else {
            selectedAlbumIDs.insert(album.id)
        }
    }

    private func selectionBar(selection: [PhotoAlbum]) -> some View {
        let selectedCount = selection.count

        return HStack(spacing: 8) {
            Text(L10n.format("已选 %lld 个", selectedCount))
                .font(.system(.subheadline, design: .rounded).weight(.semibold))
                .foregroundStyle(Color.tidyInk)

            Spacer(minLength: 0)

            Button {
                mergeSelection = MergeSelection(albums: selection)
            } label: {
                Text("合并")
                    .font(.system(.subheadline, design: .rounded).weight(.bold))
                    .foregroundStyle(Color.tidyOnAccent)
                    .padding(.horizontal, 16)
                    .frame(minWidth: 44, minHeight: 44)
                    .background(Color.tidyAccent, in: Capsule())
                    .opacity(selectedCount < 2 ? 0.45 : 1)
            }
            .buttonStyle(.plain)
            .disabled(selectedCount < 2)

            Button(role: .destructive) {
                isConfirmingDeletion = true
            } label: {
                HStack(spacing: 8) {
                    if isDeleting {
                        ProgressView().tint(Color.tidyDanger)
                    }
                    Text("删除")
                        .font(.system(.subheadline, design: .rounded).weight(.bold))
                }
                .foregroundStyle(Color.tidyDanger)
                .padding(.horizontal, 20)
                .frame(minHeight: 44)
                .background(Color.tidyDanger.opacity(0.12), in: Capsule())
                .opacity(selectedCount == 0 ? 0.45 : 1)
            }
            .buttonStyle(.plain)
            .disabled(selectedCount == 0)
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 8)
        .background(Color.tidySurface.ignoresSafeArea(edges: .bottom))
        .overlay(alignment: .top) { Divider().overlay(Color.tidyHairline) }
    }

    private func deletionTitle(for albums: [PhotoAlbum]) -> String {
        if albums.count == 1, let album = albums.first {
            return L10n.format("删除相簿「%@」？", album.title)
        }
        return L10n.format("删除 %lld 个相簿？", albums.count)
    }

    private func endSelection() {
        isSelecting = false
        selectedAlbumIDs.removeAll()
    }

    private func deleteAlbums(_ albums: [PhotoAlbum]) {
        guard !isDeleting, !albums.isEmpty else { return }
        isDeleting = true
        Task {
            if await onDeleteAlbums(albums) {
                endSelection()
            }
            isDeleting = false
        }
    }

    private var emptyCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label("还没有相簿", systemImage: "rectangle.stack.badge.plus")
                .font(.system(size: 17, weight: .bold, design: .rounded))
                .foregroundStyle(Color.tidyInk)
            Text("新建一个相簿，整理时就能把想留的照片顺手归进去。")
                .font(.system(size: 14, weight: .medium, design: .rounded))
                .foregroundStyle(Color.tidyMuted)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.tidySurface, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .stroke(Color.tidyHairline, lineWidth: 1)
        )
    }
}

private struct AlbumMergeView: View {
    let albums: [PhotoAlbum]
    let onMerge: (AlbumMergeDestination) async throws -> AlbumMergeResult
    let onDeleteSources: (AlbumMergeResult) async -> Bool
    let onMerged: () -> Void

    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @State private var newAlbumName = ""
    @State private var isNaming = false
    @State private var targetAlbum: PhotoAlbum?
    @State private var isConfirmingTarget = false
    @State private var result: AlbumMergeResult?
    @State private var isConfirmingSourceDeletion = false
    @State private var isWorking = false
    @State private var mergeError: AlbumMergeError?

    var body: some View {
        NavigationStack {
            ScrollView(.vertical, showsIndicators: false) {
                if let result {
                    mergeSummary(result)
                        .padding(.horizontal, 18)
                } else {
                    destinationList
                        .padding(.horizontal, 18)
                }
            }
            .background(Color.tidyBackground.ignoresSafeArea())
            .navigationTitle(L10n.text(result == nil ? "选择目标相簿" : "合并相簿"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if result == nil {
                    ToolbarItem(placement: .navigationBarTrailing) {
                        Button("取消") { dismiss() }
                    }
                }
            }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                if let mergeError {
                    errorMessage(mergeError)
                }
            }
            .overlay {
                if isWorking {
                    ProgressView()
                        .tint(Color.tidyAccent)
                        .padding(20)
                        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
                }
            }
            .disabled(isWorking)
            .alert("新建相簿", isPresented: $isNaming) {
                TextField("相簿名称", text: $newAlbumName)
                Button("取消", role: .cancel) { }
                Button("合并") {
                    let name = newAlbumName.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !name.isEmpty else { return }
                    merge(into: .newAlbum(name: name))
                }
            }
            .alert(
                Text(L10n.format("合并到「%@」？", targetAlbum?.title ?? "")),
                isPresented: $isConfirmingTarget,
                presenting: targetAlbum
            ) { target in
                Button("取消", role: .cancel) { }
                Button("合并") { merge(into: .existing(target)) }
            }
            .alert(
                Text(L10n.format("删除 %lld 个原相簿？", result?.sourceAlbumIDs.count ?? 0)),
                isPresented: $isConfirmingSourceDeletion,
                presenting: result
            ) { result in
                Button("取消", role: .cancel) { }
                Button("删除", role: .destructive) { deleteSources(of: result) }
            } message: { _ in
                Text("照片和视频会保留在图库中。")
            }
        }
        .interactiveDismissDisabled(isWorking)
    }

    private var destinationList: some View {
        VStack(spacing: 12) {
            Button {
                newAlbumName = ""
                isNaming = true
            } label: {
                Label("新建相簿", systemImage: "plus")
                    .font(.system(.body, design: .rounded).weight(.semibold))
                    .foregroundStyle(Color.tidyAccent)
                    .frame(maxWidth: .infinity, minHeight: 48, alignment: .leading)
                    .padding(.horizontal, 14)
                    .background(Color.tidySurface, in: RoundedRectangle(cornerRadius: 16))
            }
            .buttonStyle(.plain)

            if !albums.isEmpty {
                AlbumList(albums: albums, onTapAlbum: { album in
                    targetAlbum = album
                    isConfirmingTarget = true
                })
            }
        }
        .padding(.top, 8)
        .padding(.bottom, 24)
    }

    private func mergeSummary(_ result: AlbumMergeResult) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(L10n.format("已合并到「%@」", result.targetTitle))
                .font(.system(.title3, design: .rounded).weight(.bold))
                .foregroundStyle(Color.tidyInk)

            Button {
                dismiss()
            } label: {
                Text("保留原相簿")
                    .font(.system(.body, design: .rounded).weight(.semibold))
                    .foregroundStyle(Color.tidyOnAccent)
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .background(Color.tidyAccent, in: Capsule())
            }
            .buttonStyle(.plain)

            Button(role: .destructive) {
                isConfirmingSourceDeletion = true
            } label: {
                Text("删除原相簿")
                    .font(.system(.body, design: .rounded).weight(.semibold))
                    .foregroundStyle(Color.tidyDanger)
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .background(Color.tidyDanger.opacity(0.12), in: Capsule())
            }
            .buttonStyle(.plain)
        }
        .padding(18)
        .background(Color.tidySurface, in: RoundedRectangle(cornerRadius: 24))
        .padding(.top, 8)
        .padding(.bottom, 24)
    }

    private func errorMessage(_ error: AlbumMergeError) -> some View {
        let message: String
        switch error {
        case .fullPhotoAccessRequired:
            message = "合并相簿需要完全访问照片。"
        case .mergeFailed:
            message = "合并相簿失败，请检查相簿状态后重试。"
        case .sourceDeletionFailed:
            message = "无法删除原相簿，请检查相簿状态。"
        }

        return VStack(alignment: .leading, spacing: 8) {
            Text(L10n.text(message))
                .foregroundStyle(Color.tidyInk)
            if case .fullPhotoAccessRequired = error {
                Button("打开设置") {
                    if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                }
                .foregroundStyle(Color.tidyAccent)
            }
        }
        .font(.system(.subheadline, design: .rounded).weight(.medium))
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 18)
        .padding(.vertical, 12)
        .background(Color.tidySurface.ignoresSafeArea(edges: .bottom))
    }

    private func merge(into destination: AlbumMergeDestination) {
        guard !isWorking else { return }
        isWorking = true
        mergeError = nil
        Task {
            do {
                result = try await onMerge(destination)
                onMerged()
            } catch {
                mergeError = error as? AlbumMergeError ?? .mergeFailed
            }
            isWorking = false
        }
    }

    private func deleteSources(of result: AlbumMergeResult) {
        guard !isWorking else { return }
        isWorking = true
        mergeError = nil
        Task {
            if await onDeleteSources(result) {
                dismiss()
            } else {
                mergeError = .sourceDeletionFailed
            }
            isWorking = false
        }
    }
}

/// 相册管理与添加相簿共用的预览列表。
private struct AlbumList: View {
    let albums: [PhotoAlbum]
    /// 传入勾选集合时显示多选控件。
    var selectedAlbumIDs: Set<String>? = nil
    var loadingAlbumID: String? = nil
    var canTapAlbum: (PhotoAlbum) -> Bool = { _ in true }
    let onTapAlbum: (PhotoAlbum) -> Void

    @Environment(\.displayScale) private var displayScale
    private let thumbnailSize: CGFloat = 42

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 24, style: .continuous)

        LazyVStack(spacing: 0) {
            ForEach(Array(albums.enumerated()), id: \.element.id) { index, album in
                if index > 0 {
                    Divider()
                        .overlay(Color.tidyHairline)
                        .padding(.horizontal, 14)
                }
                albumRow(album)
            }
        }
        .background(Color.tidySurface, in: shape)
        .overlay {
            shape.strokeBorder(Color.tidyHairline, lineWidth: 1)
                .allowsHitTesting(false)
        }
        .clipShape(shape)
    }

    private func albumRow(_ album: PhotoAlbum) -> some View {
        let isSelected = selectedAlbumIDs?.contains(album.id) == true
        let isEnabled = canTapAlbum(album)

        return Button {
            onTapAlbum(album)
        } label: {
            HStack(spacing: 12) {
                if selectedAlbumIDs != nil {
                    Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                        .font(.system(size: 22, weight: .medium))
                        .foregroundStyle(isSelected ? Color.tidyAccent : Color.tidyMuted)
                        .opacity(isEnabled ? 1 : 0.35)
                        .frame(width: 24)
                        .accessibilityHidden(true)
                }

                VStack(alignment: .leading, spacing: 3) {
                    Text(album.title)
                        .font(.system(.body, design: .rounded).weight(.bold))
                        .foregroundStyle(Color.tidyInk)
                        .lineLimit(2)
                    Text(L10n.format("%@ 项", album.count.formatted(.number.locale(L10n.locale))))
                        .font(.system(.footnote, design: .rounded).weight(.medium))
                        .foregroundStyle(Color.tidyMuted)
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                if !album.previewAssetIdentifiers.isEmpty {
                    HStack(spacing: 4) {
                        ForEach(album.previewAssetIdentifiers, id: \.self) { identifier in
                            PhotoThumbnail(assetIdentifier: identifier, targetPixelSize: thumbnailSize * displayScale) {
                                Color.tidyElevated
                                    .overlay {
                                        Image(systemName: "photo")
                                            .font(.system(size: 14, weight: .medium))
                                            .foregroundStyle(Color.tidyMuted)
                                    }
                            }
                            .frame(width: thumbnailSize, height: thumbnailSize)
                            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                        }
                    }
                    .fixedSize()
                    .overlay {
                        if loadingAlbumID == album.id {
                            ProgressView()
                                .tint(Color.tidyAccent)
                                .padding(6)
                                .background(Color.tidyBackground.opacity(0.85), in: Circle())
                        }
                    }
                    .accessibilityHidden(true)
                }
            }
            .frame(minHeight: thumbnailSize)
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .background(isSelected ? Color.tidyAccent.opacity(0.08) : .clear)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!isEnabled)
        .accessibilityLabel(L10n.format("%@，%lld 项", album.title, album.count))
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

/// 整理页里点「添加」后弹出的相簿选择表
struct AlbumPickerView: View {
    let albums: [PhotoAlbum]
    let onPick: (PhotoAlbum) -> Void
    let onCreate: (String) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var isNaming = false
    @State private var newAlbumName = ""

    var body: some View {
        NavigationStack {
            ScrollView(.vertical, showsIndicators: false) {
                Group {
                    if albums.isEmpty {
                        Text("还没有相簿，新建一个吧")
                            .font(.system(size: 14, weight: .medium, design: .rounded))
                            .foregroundStyle(Color.tidyMuted)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(18)
                            .background(Color.tidySurface, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
                    } else {
                        AlbumList(albums: albums, onTapAlbum: { album in
                            onPick(album)
                            dismiss()
                        })
                    }
                }
                .padding(.horizontal, 18)
                .padding(.top, 8)
                .padding(.bottom, 24)
            }
            .background(Color.tidyBackground.ignoresSafeArea())
            .navigationTitle("加入相簿")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button {
                        newAlbumName = ""
                        isNaming = true
                    } label: {
                        Image(systemName: "plus")
                    }
                    .accessibilityLabel("新建相簿")
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("取消") { dismiss() }
                }
            }
            .alert("新建相簿", isPresented: $isNaming) {
                TextField("相簿名称", text: $newAlbumName)
                Button("取消", role: .cancel) { }
                Button("创建") {
                    let name = newAlbumName.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !name.isEmpty else { return }
                    onCreate(name)
                    dismiss()
                }
            } message: {
                Text("会同时把当前这张照片放进去")
            }
        }
    }
}
