import Photos
import SwiftUI
import UIKit

/// 左边一列按月还是按年定位：按月时右边是那个月的每一天，按年时右边是那一年的每个月
enum TimeGranularity: String, CaseIterable, Identifiable {
    case month
    case year

    var id: String { rawValue }

    var title: String {
        switch self {
        case .month: L10n.text("按月")
        case .year: L10n.text("按年")
        }
    }

    /// 汇总文案里的单位，说的是左边一列
    var unit: String {
        switch self {
        case .month: L10n.text("个月")
        case .year: L10n.text("年")
        }
    }
}

/// 按时间整理：上面选按月还是按年，左边选具体的月／年，右边是下一级列表，点进去才是图片
struct TimeGroupsView: View {
    @Binding var granularity: TimeGranularity
    /// 左边一列：按月时是各个月，按年时是各年
    let parents: [TimeBucket]
    /// 右边一列：左边选中项下面的天或月
    let children: [TimeBucket]
    @Binding var selectedParentID: String?
    let isLibraryAuthorized: Bool
    let isLibraryAccessDenied: Bool
    let isLibraryLoading: Bool
    let loadingBucketID: String?
    let onOpenBucket: (TimeBucket) -> Void
    let onRequestAccess: () -> Void

    /// 左边一列的宽度：放得下「2018年3月」和英文的「Mar 2018」，剩下的都留给右边。
    /// 调整这里要同时确认窄屏下右边还能排两个方块（tileColumns 的 minimum 是 104）。
    private static let parentColumnWidth: CGFloat = 118
    /// 右边一列剩下的宽度大概能排两个方块，窄屏时自动退成一个
    private static let tileColumns = [GridItem(.adaptive(minimum: 104), spacing: 10)]

    private var totalPhotoCount: Int {
        parents.reduce(0) { $0 + $1.count }
    }

    private var summary: String {
        guard !parents.isEmpty else { return L10n.text("还没有可归档的照片") }
        return L10n.format("%@ %@ · %@ 项", parents.count.formatted(), granularity.unit, totalPhotoCount.formatted())
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            pageHeader
            granularityPicker
            content
        }
        .padding(.top, 18)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        // 粒度一变、或者归档结果变了，就自动选中最新的那个，右边不留空
        .task(id: autoSelectKey) { ensureSelection() }
    }

    private var autoSelectKey: String {
        "\(granularity.rawValue)|\(parents.count)|\(parents.first?.id ?? "")"
    }

    private func ensureSelection() {
        guard let first = parents.first else { return }
        if let selectedParentID, parents.contains(where: { $0.id == selectedParentID }) { return }
        selectedParentID = first.id
    }

    private var pageHeader: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text("按时间整理")
                .font(.system(size: 32, weight: .bold, design: .rounded))
                .foregroundStyle(Color.tidyInk)
            Text(summary)
                .font(.system(size: 14, weight: .medium, design: .rounded))
                .foregroundStyle(Color.tidyMuted)
        }
        .padding(.horizontal, 18)
    }

    /// 左右两列：左边定位到月或年，右边列出它下面的天或月
    private var columns: some View {
        HStack(spacing: 0) {
            ScrollView(.vertical, showsIndicators: false) {
                LazyVStack(spacing: 4) {
                    ForEach(parents) { bucket in
                        parentRow(bucket)
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
            }
            .frame(width: Self.parentColumnWidth)

            Rectangle()
                .fill(Color.tidyHairline)
                .frame(width: 1)

            ScrollView(.vertical, showsIndicators: false) {
                LazyVGrid(columns: Self.tileColumns, spacing: 10) {
                    ForEach(children) { bucket in
                        TimeBucketTile(
                            bucket: bucket,
                            isLoading: loadingBucketID == bucket.id,
                            action: { onOpenBucket(bucket) }
                        )
                    }
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
            }
            // 换一个月／一年就回到顶部，不然会停在上一次滚过的位置
            .id(selectedParentID ?? "")
            .frame(maxWidth: .infinity)
        }
    }

    private func parentRow(_ bucket: TimeBucket) -> some View {
        let isActive = bucket.id == selectedParentID

        return Button {
            guard !isActive else { return }
            UISelectionFeedbackGenerator().selectionChanged()
            selectedParentID = bucket.id
        } label: {
            VStack(alignment: .leading, spacing: 2) {
                Text(bucket.label)
                    .font(.system(size: 15, weight: .bold, design: .rounded))
                    // 选中态是亮色填充，文字必须换成深色才看得清
                    .foregroundStyle(isActive ? Color.tidyOnAccent : Color.tidyInk)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                Text(L10n.format("%@ 项", bucket.count.formatted()))
                    .font(.system(size: 11, weight: .semibold, design: .rounded))
                    .foregroundStyle(isActive ? Color.tidyOnAccent.opacity(0.75) : Color.tidyMuted)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 10)
            .padding(.vertical, 10)
            .background(
                isActive ? Color.tidyAccent : Color.clear,
                in: RoundedRectangle(cornerRadius: 14, style: .continuous)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(L10n.format("%@，%lld 项", bucket.label, bucket.count))
        .accessibilityAddTraits(isActive ? [.isSelected] : [])
    }

    private var granularityPicker: some View {
        HStack(spacing: 8) {
            ForEach(TimeGranularity.allCases) { item in
                let isActive = item == granularity

                Button {
                    guard !isActive else { return }
                    UISelectionFeedbackGenerator().selectionChanged()
                    withAnimation(.easeInOut(duration: 0.2)) {
                        granularity = item
                    }
                } label: {
                    Text(item.title)
                        .font(.system(size: 15, weight: .bold, design: .rounded))
                        // 选中态是亮色填充，文字必须换成深色才看得清
                        .foregroundStyle(isActive ? Color.tidyOnAccent : Color.tidyMuted)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 11)
                        .background(isActive ? Color.tidyAccent : Color.tidySurface, in: Capsule())
                        .overlay(
                            Capsule().stroke(isActive ? .clear : Color.tidyHairline, lineWidth: 1)
                        )
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(isActive ? [.isSelected] : [])
            }
        }
        .padding(.horizontal, 18)
    }

    @ViewBuilder
    private var content: some View {
        if !isLibraryAuthorized {
            LibraryConnectionView(
                isLoading: isLibraryLoading,
                isAccessDenied: isLibraryAccessDenied,
                contentHeight: 320,
                onRequestAccess: onRequestAccess
            )
            .padding(.horizontal, 18)
        } else if parents.isEmpty {
            Group {
                if isLibraryLoading {
                    loadingRow
                } else {
                    emptyStateCard
                }
            }
            .padding(.horizontal, 18)
        } else {
            columns
        }
    }

    private var loadingRow: some View {
        HStack(spacing: 12) {
            ProgressView()
                .tint(Color.tidyAccent)
            Text("正在按时间归档…")
                .font(.system(size: 15, weight: .semibold, design: .rounded))
                .foregroundStyle(Color.tidyMuted)
            Spacer()
        }
        .padding(18)
        .background(Color.tidySurface, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
    }

    private var emptyStateCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label("相册里还没有照片", systemImage: "calendar.badge.exclamationmark")
                .font(.system(size: 17, weight: .bold, design: .rounded))
            Text("导入或拍摄照片后，这里会按拍摄时间自动归档。")
                .font(.system(size: 14, weight: .medium, design: .rounded))
                .foregroundStyle(Color.tidyMuted)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.tidySurface, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
    }
}

/// 时间页右边一列的方块：封面是这一组最新的一张，日期压在图上
private struct TimeBucketTile: View {
    let bucket: TimeBucket
    let isLoading: Bool
    let action: () -> Void

    @State private var cover: UIImage?
    @State private var requestID: PHImageRequestID?

    var body: some View {
        Button(action: action) {
            ZStack(alignment: .bottomLeading) {
                coverLayer
                // 照片亮的时候日期会糊在里面，压一层由下往上的黑到透明
                LinearGradient(
                    colors: [.black.opacity(0.72), .black.opacity(0.28), .clear],
                    startPoint: .bottom,
                    endPoint: .center
                )
                caption

                if isLoading {
                    ZStack {
                        Color.black.opacity(0.4)
                        ProgressView()
                            .tint(.white)
                    }
                }
            }
            .aspectRatio(1, contentMode: .fit)
            .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .stroke(Color.tidyHairline, lineWidth: 1)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onAppear(perform: loadCoverIfNeeded)
        .onDisappear(perform: cancelRequest)
        .accessibilityLabel(L10n.format("%@，%lld 项", bucket.label, bucket.count))
    }

    @ViewBuilder
    private var coverLayer: some View {
        if let cover {
            // 由 Color.clear 定尺寸，图片铺满后裁掉溢出，只留中间那块
            Color.clear
                .overlay {
                    Image(uiImage: cover)
                        .resizable()
                        .scaledToFill()
                }
                .clipped()
        } else {
            Color.tidyElevated
                .overlay {
                    Image(systemName: "photo")
                        .font(.system(size: 22, weight: .semibold))
                        .foregroundStyle(Color.tidyMuted.opacity(0.6))
                }
        }
    }

    private var caption: some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(bucket.shortLabel)
                .font(.system(size: 17, weight: .bold, design: .rounded))
                .foregroundStyle(.white)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
            Text(L10n.format("%@ 项", bucket.count.formatted()))
                .font(.system(size: 12, weight: .semibold, design: .rounded))
                .foregroundStyle(.white.opacity(0.82))
        }
        .shadow(color: .black.opacity(0.35), radius: 4, y: 1)
        .padding(.horizontal, 10)
        .padding(.bottom, 9)
    }

    private func loadCoverIfNeeded() {
        guard cover == nil,
              requestID == nil,
              let identifier = bucket.coverIdentifier,
              let asset = PHAsset.fetchAssets(withLocalIdentifiers: [identifier], options: nil).firstObject
        else { return }

        let options = PHImageRequestOptions()
        options.deliveryMode = .opportunistic
        options.resizeMode = .fast
        options.isNetworkAccessAllowed = true

        requestID = PHImageManager.default().requestImage(
            for: asset,
            targetSize: CGSize(width: 320, height: 320),
            contentMode: .aspectFill,
            options: options
        ) { image, info in
            guard let image,
                  (info?[PHImageCancelledKey] as? Bool) != true else { return }
            DispatchQueue.main.async { cover = image }
        }
    }

    private func cancelRequest() {
        guard let requestID else { return }
        PHImageManager.default().cancelImageRequest(requestID)
        self.requestID = nil
    }
}
