import ImageIO
import Photos
import SwiftUI
import UIKit
import UniformTypeIdentifiers

struct OrganizeShareButton: View {
    let photo: PhotoItem
    let isAnimatingOut: Bool
    let onPresent: () -> Void
    let onFailure: () -> Void

    @State private var anchor = UIViewController()
    @State private var isPreparing = false
    @State private var isSharing = false

    var body: some View {
        Button {
            isPreparing = true
        } label: {
            Group {
                if isPreparing {
                    ProgressView().tint(.white)
                } else {
                    Image(systemName: "square.and.arrow.up")
                        .font(.system(size: 16, weight: .bold))
                }
            }
            .foregroundStyle(.white)
            .frame(width: 40, height: 40)
            .background(.ultraThinMaterial, in: Circle())
            .overlay(Circle().strokeBorder(.white.opacity(0.1), lineWidth: 1))
            .frame(width: 44, height: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(SwipePressStyle())
        .accessibilityLabel("分享")
        .accessibilityValue(isPreparing ? Text("正在加载…") : Text(""))
        .disabled(isAnimatingOut || isPreparing || isSharing)
        .background {
            SharePresentationAnchor(controller: anchor)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
        .task(id: isPreparing && !isAnimatingOut) {
            guard isPreparing, !isAnimatingOut else { return }
            await presentShare()
        }
    }

    private func presentShare() async {
        defer { isPreparing = false }
        do {
            let media = try await PreparedShareMedia.prepare(photo)
            let hierarchy = sequence(first: anchor, next: { $0.parent })
            guard !Task.isCancelled, let source = anchor.viewIfLoaded, source.window != nil,
                  hierarchy.allSatisfy({ $0.presentedViewController == nil && !$0.isBeingDismissed }) else {
                media.removeTemporaryFiles()
                return
            }

            let controller = UIActivityViewController(activityItems: [media.item], applicationActivities: nil)
            if anchor.traitCollection.userInterfaceIdiom == .pad {
                controller.modalPresentationStyle = .popover
            }
            controller.popoverPresentationController?.sourceView = source
            controller.popoverPresentationController?.sourceRect = source.bounds
            controller.completionWithItemsHandler = { _, _, _, error in
                media.removeTemporaryFiles()
                Task { @MainActor in
                    isSharing = false
                    if error != nil { onFailure() }
                }
            }
            onPresent()
            isSharing = true
            anchor.present(controller, animated: true)
        } catch {
            if !Task.isCancelled { onFailure() }
        }
    }
}

private struct SharePresentationAnchor: UIViewControllerRepresentable {
    let controller: UIViewController

    func makeUIViewController(context: Context) -> UIViewController { controller }

    func updateUIViewController(_ uiViewController: UIViewController, context: Context) { }
}

private struct PreparedShareMedia {
    let item: Any
    var temporaryDirectory: URL? = nil

    static func prepare(_ photo: PhotoItem) async throws -> Self {
        try Task.checkCancellation()

        if let url = photo.localVideoURL, FileManager.default.isReadableFile(atPath: url.path) {
            return Self(item: url)
        }

        if let identifier = photo.assetIdentifier,
           let asset = PHAsset.fetchAssets(withLocalIdentifiers: [identifier], options: nil).firstObject,
           let resource = AssetStorage.currentMediaResource(of: asset) {
            let options = PHAssetResourceRequestOptions()
            options.isNetworkAccessAllowed = true
            // PhotoKit 直接把完整资源写到磁盘，适合分享较大的媒体文件。
            return try await makeFile(named: resource.originalFilename) { url in
                try await PHAssetResourceManager.default().writeData(for: resource, toFile: url, options: options)
            }
        }

        if let data = photo.animatedImageData,
           let source = CGImageSourceCreateWithData(data as CFData, nil),
           let identifier = CGImageSourceGetType(source),
           let fileExtension = UTType(identifier as String)?.preferredFilenameExtension {
            return try await makeFile(named: "image.\(fileExtension)") { url in
                try data.write(to: url)
            }
        }

        // 选择器导入的静态照片在内存里保留了完整图像。
        if !photo.isVideo, photo.tag == "新导入", let image = photo.image {
            return Self(item: image)
        }

        throw CocoaError(.fileReadNoSuchFile)
    }

    private static func makeFile(named name: String, write: (URL) async throws -> Void) async throws -> Self {
        let filename = (name as NSString).lastPathComponent
        guard !filename.isEmpty, filename != ".", filename != "..", filename != "/" else {
            throw CocoaError(.fileWriteInvalidFileName)
        }
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let url = directory.appendingPathComponent(filename)
        let media = Self(item: url, temporaryDirectory: directory)
        do {
            try await write(url)
            try Task.checkCancellation()
            return media
        } catch {
            media.removeTemporaryFiles()
            throw error
        }
    }

    func removeTemporaryFiles() {
        if let temporaryDirectory { try? FileManager.default.removeItem(at: temporaryDirectory) }
    }
}
