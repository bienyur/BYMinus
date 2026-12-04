import Photos
import SwiftUI
import UIKit

/// iOS 16 兼容的空状态，代替 iOS 17 才提供的 ContentUnavailableView。
struct TidyEmptyStateView: View {
    let title: String
    let systemImage: String
    var description: String? = nil

    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: systemImage)
                .font(.system(size: 42, weight: .medium))
                .foregroundStyle(Color.tidyMuted)

            Text(title)
                .font(.system(size: 18, weight: .bold, design: .rounded))
                .foregroundStyle(Color.tidyInk)
                .multilineTextAlignment(.center)

            if let description, !description.isEmpty {
                Text(description)
                    .font(.system(size: 14, weight: .medium, design: .rounded))
                    .foregroundStyle(Color.tidyMuted)
                    .multilineTextAlignment(.center)
            }
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// 隐私说明，首页底部和统计页底部共用
struct PrivacyFootnote: View {
    var body: some View {
        HStack(spacing: 9) {
            Image(systemName: "lock.fill")
            Text("所有分析都在本机完成 · 不上传照片 · 支持 iCloud")
        }
        .font(.system(size: 12, weight: .medium, design: .rounded))
        .foregroundStyle(Color.tidyMuted)
        .frame(maxWidth: .infinity)
        .padding(.vertical, 12)
    }
}

struct ArtworkView: View {
    let photo: PhotoItem
    var onImageReady: () -> Void = { }
    var allowsNetworkAccess = true

    var body: some View {
        PhotoThumbnail(
            assetIdentifier: photo.assetIdentifier,
            targetPixelSize: 420,
            image: photo.image,
            allowsNetworkAccess: allowsNetworkAccess,
            onImageReady: onImageReady
        ) {
            SampleArtwork(kind: photo.artwork)
                .overlay {
                    if photo.assetIdentifier != nil, allowsNetworkAccess {
                        ProgressView()
                            .tint(.white)
                    }
                }
        }
    }
}

struct PhotoThumbnail<Placeholder: View>: View {
    let assetIdentifier: String?
    let targetPixelSize: CGFloat
    var image: UIImage? = nil
    var allowsNetworkAccess = true
    var onImageReady: () -> Void = { }
    @ViewBuilder let placeholder: () -> Placeholder

    @State private var loadedImage: UIImage?
    @State private var imageRequestID: PHImageRequestID?

    var body: some View {
        Group {
            if let image = image ?? loadedImage {
                // 由 Color.clear 决定布局尺寸，图片以 overlay 居中铺满后裁掉溢出，保证只显示中间部分
                Color.clear
                    .overlay {
                        Image(uiImage: image)
                            .resizable()
                            .scaledToFill()
                    }
                    .clipped()
            } else {
                placeholder()
            }
        }
        .onAppear {
            if image != nil { onImageReady() }
            requestThumbnailIfNeeded()
        }
        .onDisappear {
            if let imageRequestID {
                PHImageManager.default().cancelImageRequest(imageRequestID)
                self.imageRequestID = nil
            }
        }
    }

    private func requestThumbnailIfNeeded() {
        guard image == nil,
              loadedImage == nil,
              imageRequestID == nil,
              let identifier = assetIdentifier else { return }

        let assets = PHAsset.fetchAssets(withLocalIdentifiers: [identifier], options: nil)
        guard let asset = assets.firstObject else { return }

        let options = PHImageRequestOptions()
        options.deliveryMode = .opportunistic
        options.resizeMode = .fast
        options.isNetworkAccessAllowed = allowsNetworkAccess
        imageRequestID = PHImageManager.default().requestImage(
            for: asset,
            targetSize: CGSize(width: targetPixelSize, height: targetPixelSize),
            contentMode: .aspectFill,
            options: options
        ) { image, info in
            guard let image,
                  (info?[PHImageCancelledKey] as? Bool) != true else { return }
            DispatchQueue.main.async {
                loadedImage = image
                onImageReady()
            }
        }
    }
}

private struct SampleArtwork: View {
    let kind: ArtworkKind

    var body: some View {
        GeometryReader { proxy in
            ZStack {
                switch kind {
                case .bedroom:
                    LinearGradient(colors: [Color(red: 0.38, green: 0.33, blue: 0.26), Color(red: 0.78, green: 0.70, blue: 0.58)], startPoint: .top, endPoint: .bottom)
                    Image(systemName: "bed.double.fill")
                        .font(.system(size: proxy.size.width * 0.52, weight: .black))
                        .foregroundStyle(.white.opacity(0.74))
                        .rotationEffect(.degrees(-8))
                    Circle()
                        .fill(Color(red: 0.94, green: 0.66, blue: 0.44).opacity(0.88))
                        .frame(width: proxy.size.width * 0.20)
                        .offset(x: proxy.size.width * 0.22, y: proxy.size.height * 0.16)

                case .mountain:
                    LinearGradient(colors: [Color(red: 0.24, green: 0.54, blue: 0.86), Color(red: 0.13, green: 0.25, blue: 0.48)], startPoint: .topLeading, endPoint: .bottomTrailing)
                    Circle()
                        .fill(Color.yellow.opacity(0.80))
                        .frame(width: proxy.size.width * 0.24)
                        .offset(x: proxy.size.width * 0.22, y: -proxy.size.height * 0.20)
                    Image(systemName: "mountain.2.fill")
                        .font(.system(size: proxy.size.width * 0.62, weight: .black))
                        .foregroundStyle(Color.white.opacity(0.82))
                        .offset(y: proxy.size.height * 0.12)

                case .cafe:
                    LinearGradient(colors: [Color(red: 0.90, green: 0.56, blue: 0.30), Color(red: 0.38, green: 0.17, blue: 0.12)], startPoint: .top, endPoint: .bottom)
                    Circle()
                        .fill(Color.orange.opacity(0.85))
                        .frame(width: proxy.size.width * 0.35)
                        .offset(x: -proxy.size.width * 0.23, y: -proxy.size.height * 0.22)
                    Image(systemName: "cup.and.saucer.fill")
                        .font(.system(size: proxy.size.width * 0.46, weight: .black))
                        .foregroundStyle(.white.opacity(0.86))
                        .offset(y: proxy.size.height * 0.08)

                case .plant:
                    LinearGradient(colors: [Color(red: 0.45, green: 0.70, blue: 0.47), Color(red: 0.09, green: 0.29, blue: 0.22)], startPoint: .topLeading, endPoint: .bottomTrailing)
                    Image(systemName: "leaf.fill")
                        .font(.system(size: proxy.size.width * 0.58, weight: .black))
                        .foregroundStyle(Color.white.opacity(0.80))
                        .rotationEffect(.degrees(-22))
                    Circle()
                        .fill(Color.yellow.opacity(0.42))
                        .frame(width: proxy.size.width * 0.18)
                        .offset(x: proxy.size.width * 0.27, y: -proxy.size.height * 0.28)

                case .city:
                    LinearGradient(colors: [Color(red: 0.39, green: 0.68, blue: 0.91), Color(red: 0.13, green: 0.27, blue: 0.43)], startPoint: .top, endPoint: .bottom)
                    Image(systemName: "building.2.fill")
                        .font(.system(size: proxy.size.width * 0.60, weight: .black))
                        .foregroundStyle(.white.opacity(0.76))
                        .offset(y: proxy.size.height * 0.08)
                    Circle()
                        .fill(Color.yellow.opacity(0.70))
                        .frame(width: proxy.size.width * 0.18)
                        .offset(x: -proxy.size.width * 0.28, y: -proxy.size.height * 0.28)

                case .food:
                    LinearGradient(colors: [Color(red: 0.96, green: 0.79, blue: 0.48), Color(red: 0.69, green: 0.28, blue: 0.16)], startPoint: .topLeading, endPoint: .bottomTrailing)
                    Image(systemName: "fork.knife")
                        .font(.system(size: proxy.size.width * 0.55, weight: .black))
                        .foregroundStyle(.white.opacity(0.84))
                        .rotationEffect(.degrees(-18))
                    Circle()
                        .fill(.white.opacity(0.60))
                        .frame(width: proxy.size.width * 0.20)
                        .offset(x: proxy.size.width * 0.26, y: proxy.size.height * 0.24)

                case .screenshot:
                    LinearGradient(colors: [Color(red: 0.90, green: 0.88, blue: 0.94), Color(red: 0.66, green: 0.65, blue: 0.74)], startPoint: .top, endPoint: .bottom)
                    RoundedRectangle(cornerRadius: 10)
                        .fill(.white.opacity(0.88))
                        .frame(width: proxy.size.width * 0.62, height: proxy.size.height * 0.48)
                        .rotationEffect(.degrees(-6))
                    RoundedRectangle(cornerRadius: 10)
                        .fill(.white)
                        .frame(width: proxy.size.width * 0.62, height: proxy.size.height * 0.48)
                        .overlay {
                            VStack(spacing: 7) {
                                ForEach(0..<5, id: \.self) { index in
                                    Capsule()
                                        .fill(Color.tidyMuted.opacity(0.22))
                                        .frame(width: proxy.size.width * (index == 2 ? 0.34 : 0.46), height: 5)
                                }
                            }
                        }
                        .rotationEffect(.degrees(5))

                case .car:
                    LinearGradient(colors: [Color(red: 0.20, green: 0.22, blue: 0.24), Color(red: 0.72, green: 0.49, blue: 0.27)], startPoint: .topLeading, endPoint: .bottomTrailing)
                    Image(systemName: "car.fill")
                        .font(.system(size: proxy.size.width * 0.56, weight: .black))
                        .foregroundStyle(.white.opacity(0.76))
                        .rotationEffect(.degrees(-6))
                    Circle()
                        .fill(Color.white.opacity(0.48))
                        .frame(width: proxy.size.width * 0.16)
                        .offset(x: proxy.size.width * 0.28, y: -proxy.size.height * 0.28)

                case .game:
                    LinearGradient(colors: [Color(red: 0.20, green: 0.35, blue: 0.76), Color(red: 0.37, green: 0.15, blue: 0.56)], startPoint: .topLeading, endPoint: .bottomTrailing)
                    Image(systemName: "gamecontroller.fill")
                        .font(.system(size: proxy.size.width * 0.52, weight: .black))
                        .foregroundStyle(.white.opacity(0.86))
                    Circle()
                        .fill(Color.cyan.opacity(0.68))
                        .frame(width: proxy.size.width * 0.16)
                        .offset(x: -proxy.size.width * 0.27, y: -proxy.size.height * 0.24)

                case .shipping:
                    LinearGradient(colors: [Color(red: 0.92, green: 0.90, blue: 0.86), Color(red: 0.62, green: 0.67, blue: 0.70)], startPoint: .top, endPoint: .bottom)
                    Image(systemName: "shippingbox.fill")
                        .font(.system(size: proxy.size.width * 0.54, weight: .black))
                        .foregroundStyle(Color.white.opacity(0.92))
                        .offset(y: proxy.size.height * 0.06)
                    Text("快递")
                        // 这层是模拟照片，底色固定是浅灰，文字不能跟着主题走
                        .foregroundStyle(Color(red: 0.18, green: 0.19, blue: 0.22).opacity(0.72))
                        .font(.system(size: proxy.size.width * 0.15, weight: .black, design: .rounded))

                case .imported:
                    LinearGradient(colors: [Color(red: 0.38, green: 0.62, blue: 0.92), Color(red: 0.18, green: 0.20, blue: 0.44)], startPoint: .topLeading, endPoint: .bottomTrailing)
                    Image(systemName: "photo.fill")
                        .font(.system(size: proxy.size.width * 0.50, weight: .bold))
                        .foregroundStyle(.white.opacity(0.86))
                }
            }
            .frame(width: proxy.size.width, height: proxy.size.height)
        }
        .clipped()
    }
}
