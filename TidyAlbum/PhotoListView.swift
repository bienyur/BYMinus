import Photos
import SwiftUI
import UIKit

struct PhotoDetailView: View {
    let photo: PhotoItem
    @Environment(\.dismiss) private var dismiss
    @State private var fullImage: UIImage?

    init(photo: PhotoItem) {
        self.photo = photo
        _fullImage = State(initialValue: photo.image)
    }

    var body: some View {
        Group {
            if photo.isVideo {
                VideoPreviewView(photo: photo)
            } else {
                imagePreview
            }
        }
    }

    private var imagePreview: some View {
        ZStack(alignment: .topTrailing) {
            Color.black.ignoresSafeArea()
            if let fullImage {
                Image(uiImage: fullImage)
                    .resizable()
                    .scaledToFit()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .padding(.horizontal, 16)
            } else {
                ProgressView()
                    .tint(.white)
            }

            Button { dismiss() } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 15, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(width: 40, height: 40)
                    .background(.black.opacity(0.40), in: Circle())
            }
            .buttonStyle(.plain)
            .padding(.top, 12)
            .padding(.trailing, 16)
        }
        .presentationDragIndicator(.visible)
        .task { await loadFullResolutionImage() }
    }

    private func loadFullResolutionImage() async {
        guard let identifier = photo.assetIdentifier else { return }
        let assets = PHAsset.fetchAssets(withLocalIdentifiers: [identifier], options: nil)
        guard let asset = assets.firstObject else { return }

        let image: UIImage? = await withCheckedContinuation { continuation in
            let options = PHImageRequestOptions()
            options.deliveryMode = .highQualityFormat
            options.resizeMode = .none
            options.isNetworkAccessAllowed = true
            PHImageManager.default().requestImage(
                for: asset,
                targetSize: PHImageManagerMaximumSize,
                contentMode: .aspectFit,
                options: options
            ) { image, _ in
                continuation.resume(returning: image)
            }
        }

        if let image {
            fullImage = image
        }
    }
}

/// 通用图片列表：任何一批照片都能用它浏览、勾选、放大整理
struct PhotoListView: View {
    let title: String
    /// 标题下面的一行说明，比如被加载上限截断时的提示
    let notice: String?
    let photos: [PhotoItem]
    /// 完全重复的组才需要预选和推荐星标
    let allowsDuplicateRecommendation: Bool
    let displayLimit: Int?
    /// 内嵌在别的页面里时传 nil，不显示返回按钮
    let onBack: (() -> Void)?
    let onStageForDeletion: ([PhotoItem]) -> Void

    @State private var selectedPhotoIDs: Set<String>
    @State private var reviewStart: GroupReviewStart?
    @State private var mediaFilter: MediaFilter = .all
    private let recommendedPhotoID: String?
    private let columns = [
        GridItem(.flexible(minimum: 0), spacing: 6),
        GridItem(.flexible(minimum: 0), spacing: 6),
        GridItem(.flexible(minimum: 0), spacing: 6)
    ]

    init(
        title: String,
        notice: String? = nil,
        photos: [PhotoItem],
        allowsDuplicateRecommendation: Bool,
        displayLimit: Int? = nil,
        onBack: (() -> Void)? = nil,
        onStageForDeletion: @escaping ([PhotoItem]) -> Void
    ) {
        self.title = title
        self.notice = notice
        self.photos = photos
        self.allowsDuplicateRecommendation = allowsDuplicateRecommendation
        self.displayLimit = displayLimit
        self.onBack = onBack
        self.onStageForDeletion = onStageForDeletion

        let recommendedID = allowsDuplicateRecommendation ? Self.recommendedPhotoID(in: photos) : nil
        self.recommendedPhotoID = recommendedID
        let initialSelection = allowsDuplicateRecommendation
            ? Set(photos.lazy.filter { $0.id != recommendedID }.map(\.id))
            : []
        _selectedPhotoIDs = State(initialValue: initialSelection)
    }

    private var selectedPhotos: [PhotoItem] {
        visiblePhotos.filter { selectedPhotoIDs.contains($0.id) }
    }

    private var filteredPhotos: [PhotoItem] {
        photos.filter { mediaFilter.includes($0) }
    }

    private var visiblePhotos: [PhotoItem] {
        Array(filteredPhotos.prefix(displayLimit ?? photos.count))
    }

    private var displayNotice: String? {
        if visiblePhotos.count < filteredPhotos.count {
            return L10n.format("当前筛选共 %@ 项，显示最新 %@ 项 · 可在设置里调高上限", filteredPhotos.count.formatted(), visiblePhotos.count.formatted())
        }
        return notice.map(L10n.text)
    }

    var body: some View {
        VStack(spacing: 0) {
            listHeader

            if !allowsDuplicateRecommendation {
                Picker("筛选类型", selection: $mediaFilter) {
                    ForEach(MediaFilter.allCases) { filter in
                        Text(filter.title).tag(filter)
                    }
                }
                .pickerStyle(.segmented)
                .padding(.horizontal, 18)
                .padding(.bottom, 10)
            }

            if let notice = displayNotice {
                HStack(spacing: 7) {
                    Image(systemName: "info.circle")
                    Text(notice)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                }
                .font(.system(size: 13, weight: .medium, design: .rounded))
                .foregroundStyle(Color.tidyMuted)
                .padding(.horizontal, 18)
                .padding(.bottom, 10)
            }

            if allowsDuplicateRecommendation {
                DuplicateRecommendationBar(
                    selectedCount: selectedPhotoIDs.count,
                    onKeepRecommendedOnly: selectAllExceptRecommended,
                    onClearAll: { selectedPhotoIDs = Set(photos.map(\.id)) }
                )
            }

            ScrollView(.vertical, showsIndicators: false) {
                LazyVGrid(columns: columns, spacing: 6) {
                    ForEach(Array(visiblePhotos.enumerated()), id: \.element.id) { index, photo in
                        PhotoListCell(
                            photo: photo,
                            isSelected: selectedPhotoIDs.contains(photo.id),
                            isRecommended: allowsDuplicateRecommendation && photo.id == recommendedPhotoID,
                            onOpen: { reviewStart = GroupReviewStart(id: index) },
                            onToggleSelection: { toggleSelection(for: photo) }
                        )
                        .id(photo.id)
                    }
                }
                .padding(.horizontal, 12)
                .padding(.top, 12)
                .padding(.bottom, 24)
            }
            .background(Color.tidyBackground)
            .overlay {
                if visiblePhotos.isEmpty {
                    TidyEmptyStateView(
                        title: mediaFilter.emptyTitle,
                        systemImage: mediaFilter == .videos ? "video.slash" : "photo"
                    )
                        .allowsHitTesting(false)
                }
            }
        }
        // 盖在首页之上，必须撑满并且不透明，否则会漏出下层内容
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.tidyBackground)
        .onChange(of: mediaFilter) { _ in
            // 切换类型后不保留隐藏勾选，预览与网格共用同一份排序。
            selectedPhotoIDs.removeAll()
        }
        .fullScreenCover(item: $reviewStart) { start in
            GroupReviewView(
                photos: visiblePhotos,
                startIndex: start.id,
                selectedPhotoIDs: $selectedPhotoIDs,
                onClose: { reviewStart = nil }
            )
        }
    }

    @ViewBuilder
    private var listHeader: some View {
        Group {
            if let onBack {
                // 独立成页时标题居中，两侧留给返回和操作按钮
                ZStack {
                    Text(title)
                        .font(.system(size: 24, weight: .bold, design: .rounded))
                        .foregroundStyle(Color.tidyInk)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                        .padding(.horizontal, 116)

                    HStack {
                        Button(action: onBack) {
                            Image(systemName: "chevron.left")
                                .font(.system(size: 23, weight: .bold))
                                .foregroundStyle(Color.tidyInk)
                                .frame(width: 54, height: 54)
                                .background(Color.tidySurface, in: Circle())
                                .shadow(color: Color.black.opacity(0.07), radius: 16, y: 8)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("返回")

                        Spacer()

                        actionCluster
                    }
                }
            } else {
                // 内嵌时没有返回按钮，标题靠左排更省地方
                HStack(spacing: 12) {
                    Text(title)
                        .font(.system(size: 20, weight: .bold, design: .rounded))
                        .foregroundStyle(Color.tidyInk)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)

                    Spacer(minLength: 0)

                    actionCluster
                }
            }
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 10)
        .background(Color.tidyBackground)
    }

    private var actionCluster: some View {
        HStack(spacing: 0) {
            Button(action: stageSelectedPhotos) {
                Image(systemName: "trash")
                    .font(.system(size: 21, weight: .semibold))
                    // 按选中的照片判断而不是选中的 id：处理过的照片移出列表后 id 会留着
                    .foregroundStyle(Color.tidyAccent.opacity(selectedPhotos.isEmpty ? 0.38 : 1))
                    .frame(width: 50, height: 48)
            }
            .buttonStyle(.plain)
            .disabled(selectedPhotos.isEmpty)
            .accessibilityLabel("将选中项目加入待删除")

            Divider()
                .frame(height: 28)

            Menu {
                Button("全选", systemImage: "checkmark.circle") {
                    selectedPhotoIDs = Set(visiblePhotos.map(\.id))
                }
                Button("取消全选", systemImage: "circle") {
                    selectedPhotoIDs.removeAll()
                }
                if allowsDuplicateRecommendation {
                    Divider()
                    Button("仅保留推荐照片", systemImage: "star.fill") {
                        selectAllExceptRecommended()
                    }
                }
            } label: {
                Image(systemName: "ellipsis.circle")
                    .font(.system(size: 23, weight: .semibold))
                    .foregroundStyle(Color.tidyAccent)
                    .frame(width: 50, height: 48)
            }
            .accessibilityLabel("更多选择操作")
        }
        .padding(.horizontal, 4)
        .background(Color.tidySurface, in: Capsule())
        .shadow(color: Color.black.opacity(0.07), radius: 16, y: 8)
    }

    private func toggleSelection(for photo: PhotoItem) {
        if selectedPhotoIDs.contains(photo.id) {
            selectedPhotoIDs.remove(photo.id)
        } else {
            selectedPhotoIDs.insert(photo.id)
        }
        UISelectionFeedbackGenerator().selectionChanged()
    }

    private func selectAllExceptRecommended() {
        selectedPhotoIDs = Set(photos.lazy.filter { $0.id != recommendedPhotoID }.map(\.id))
    }

    private func stageSelectedPhotos() {
        guard !selectedPhotos.isEmpty else { return }
        onStageForDeletion(selectedPhotos)
    }

    private static func recommendedPhotoID(in photos: [PhotoItem]) -> String? {
        photos.max { $0.pixelArea < $1.pixelArea }?.id
    }
}

private struct DuplicateRecommendationBar: View {
    let selectedCount: Int
    let onKeepRecommendedOnly: () -> Void
    let onClearAll: () -> Void

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 10) {
                recommendationText
                Spacer(minLength: 8)
                actions
            }
            VStack(alignment: .leading, spacing: 10) {
                recommendationText
                actions
            }
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 12)
        .background(Color.tidyMuted.opacity(0.07))
    }

    private var recommendationText: some View {
        HStack(spacing: 7) {
            Image(systemName: "star.fill")
                .foregroundStyle(Color.tidyAmber)
            Text(L10n.format("已为你预选 %lld 张（保留★最佳）", selectedCount))
                .font(.system(size: 14, weight: .medium, design: .rounded))
                .foregroundStyle(Color.tidyMuted)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var actions: some View {
        HStack(spacing: 8) {
            Button("仅留★", action: onKeepRecommendedOnly)
            Button("清空", action: onClearAll)
        }
        .font(.system(size: 14, weight: .bold, design: .rounded))
        .foregroundStyle(Color.tidyAccent)
        .buttonStyle(.bordered)
        .buttonBorderShape(.capsule)
        .tint(Color.tidyAccent.opacity(0.14))
    }
}

private struct PhotoListCell: View {
    let photo: PhotoItem
    let isSelected: Bool
    let isRecommended: Bool
    let onOpen: () -> Void
    let onToggleSelection: () -> Void

    var body: some View {
        Button(action: onOpen) {
            ZStack {
                Color.clear

                ArtworkView(photo: photo)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .clipped()

                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .stroke(
                        isSelected ? Color.tidyAccent : isRecommended ? Color.tidyAmber : Color.tidyHairline,
                        lineWidth: isRecommended || isSelected ? 3 : 1
                    )
            }
            .frame(maxWidth: .infinity)
            .aspectRatio(1, contentMode: .fit)
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(photo.title)
        .accessibilityHint("放大整理")
        .overlay(alignment: .bottomTrailing) {
            if photo.isVideo {
                Label(photo.durationText, systemImage: "video.fill")
                    .font(.system(size: 12, weight: .semibold, design: .rounded))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 5)
                    .background(.black.opacity(0.6), in: Capsule())
                    .padding(8)
                    .allowsHitTesting(false)
            }
        }
        // 勾选框独立成一个按钮：点图片是放大整理，点这里才是选中
        .overlay(alignment: .topTrailing) {
            Button(action: onToggleSelection) {
                selectionIndicator
                    .frame(width: 30, height: 30)
                    .padding(9)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            // 三元表达式的结果是 String 而非 LocalizedStringKey，不会自动查表，显式走 L10n
            .accessibilityLabel(L10n.text(photo.isVideo ? "选择视频" : "选择照片"))
            .accessibilityValue(L10n.text(isRecommended ? "推荐保留" : isSelected ? "已选中" : "未选中"))
        }
    }

    @ViewBuilder
    private var selectionIndicator: some View {
        if isSelected {
            ZStack {
                Circle()
                    .fill(Color.tidyAccent)
                Circle()
                    .stroke(Color.white, lineWidth: 2)
                Image(systemName: "checkmark")
                    .font(.system(size: 13, weight: .bold))
                    // 勾落在柠檬色圆点上，必须用深色
                    .foregroundStyle(Color.tidyOnAccent)
            }
        } else if isRecommended {
            Image(systemName: "star.fill")
                .font(.system(size: 15, weight: .bold))
                .foregroundStyle(Color.tidyAmber)
                .background(Color.black.opacity(0.48), in: Circle())
        } else {
            ZStack {
                Circle()
                    .fill(Color.black.opacity(0.18))
                Circle()
                    .stroke(Color.white, lineWidth: 2)
            }
        }
    }
}

/// 全屏整理的起始位置，包一层 Identifiable 方便直接绑定 fullScreenCover
private struct GroupReviewStart: Identifiable {
    let id: Int
}

/// 单组最多加载多少张照片。设置页可改，默认 300
enum PhotoListLimit {
    static let key = "tidyAlbum.photoListLimit"
    static let defaultValue = 300
    static let options = [100, 300, 500, 1000, 2000]

    static func label(_ value: Int) -> String {
        L10n.format("%@ 张", value.formatted())
    }
}
