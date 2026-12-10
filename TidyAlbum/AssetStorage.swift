import AVFoundation
import Foundation
import Photos

struct AssetStorageInfo: Equatable, Sendable {
    /// 0 表示大小未知，不使用像素面积估算删除额度。
    let byteSize: Int64
    let isInCloud: Bool
}

enum AssetStorage {
    enum LookupMode: Sendable {
        /// 扫描、分组等后台统计不打开原片，也不探测云端文件。
        case metadataOnly
        /// 用户查看详情或确认删除时，允许读取本机原片的文件属性。
        case localFile
    }

    struct LocalInfo: Equatable, Sendable {
        let byteSize: Int64?
        let isInCloud: Bool
    }

    private final class CachedLocalInfo {
        let info: LocalInfo
        let expiresAt = Date().addingTimeInterval(30)

        init(_ info: LocalInfo) { self.info = info }
    }

    private static let localInfoCache: NSCache<NSString, CachedLocalInfo> = {
        let cache = NSCache<NSString, CachedLocalInfo>()
        cache.countLimit = 256
        return cache
    }()

    static func currentMediaResource(of asset: PHAsset) -> PHAssetResource? {
        let resources = PHAssetResource.assetResources(for: asset)
        let currentType: PHAssetResourceType = asset.mediaType == .video ? .fullSizeVideo : .fullSizePhoto
        let originalType: PHAssetResourceType = asset.mediaType == .video ? .video : .photo
        return resources.first { $0.type == currentType }
            ?? resources.first { $0.type == originalType }
    }

    private static func resourceByteSize(of asset: PHAsset) -> Int64? {
        if #available(iOS 27, macOS 27, *),
           let bytes = currentMediaResource(of: asset)?.dataSize, bytes > 0 {
            return Int64(bytes)
        }
        return nil
    }

    static func videoRenditionSize(of asset: PHAsset) async -> Int64? {
        guard !Task.isCancelled, asset.mediaType == .video else { return nil }
        if let bytes = resourceByteSize(of: asset) { return bytes }
        return await localInfo(of: asset)?.byteSize
    }

    static func info(of asset: PHAsset, mode: LookupMode = .localFile) async -> AssetStorageInfo {
        let bytes = resourceByteSize(of: asset)
        guard mode == .localFile else {
            return resolvedInfo(resourceByteSize: bytes, local: nil)
        }
        let local = await localInfo(of: asset)
        return resolvedInfo(resourceByteSize: bytes, local: local)
    }

    static func resolvedInfo(resourceByteSize: Int64?, local: LocalInfo?) -> AssetStorageInfo {
        let bytes = [resourceByteSize, local?.byteSize].compactMap { $0 }.first { $0 > 0 }
        return AssetStorageInfo(byteSize: bytes ?? 0, isInCloud: local?.isInCloud ?? false)
    }

    /// 公开的编辑输入接口返回本机文件 URL 和云端状态。只读取文件属性，不下载原片。
    /// 老系统或云端未下载资源可能没有大小，保持未知，待用户下载原片后重新读取。
    static func localInfo(of asset: PHAsset) async -> LocalInfo? {
        guard !Task.isCancelled else { return nil }
        let revision = asset.modificationDate?.timeIntervalSinceReferenceDate ?? 0
        let key = "\(asset.localIdentifier):\(revision)" as NSString
        if let cached = localInfoCache.object(forKey: key), cached.expiresAt > Date() {
            return cached.info
        }
        let results = AsyncStream<LocalInfo>(bufferingPolicy: .bufferingNewest(1)) { continuation in
            let options = PHContentEditingInputRequestOptions()
            options.canHandleAdjustmentData = { _ in false }
            options.isNetworkAccessAllowed = false
            if #available(iOS 27, macOS 27, *) { options.skipsDisplaySizeImage = true }
            let requestID = asset.requestContentEditingInput(with: options) { input, info in
                defer { continuation.finish() }
                let error = info[PHContentEditingInputErrorKey] as? NSError
                guard (info[PHContentEditingInputCancelledKey] as? Bool) != true,
                      !(error?.domain == PHPhotosErrorDomain && error?.code == PHPhotosError.Code.userCancelled.rawValue) else { return }
                let url = asset.mediaType == .video
                    ? (input?.audiovisualAsset as? AVURLAsset)?.url
                    : input?.fullSizeImageURL
                continuation.yield(LocalInfo(
                    byteSize: fileSize(of: url),
                    isInCloud: input == nil && (
                        (info[PHContentEditingInputResultIsInCloudKey] as? Bool) == true
                            || (error?.domain == PHPhotosErrorDomain && error?.code == PHPhotosError.Code.networkAccessRequired.rawValue)
                    )
                ))
            }
            continuation.onTermination = { termination in
                if case .cancelled = termination { asset.cancelContentEditingInputRequest(requestID) }
            }
        }
        for await result in results {
            guard !Task.isCancelled else { return nil }
            // 云端和失败结果也短暂缓存，避免卡片重建时反复发出同一个失败请求。
            localInfoCache.setObject(CachedLocalInfo(result), forKey: key)
            return result
        }
        return nil
    }

    private static func fileSize(of url: URL?) -> Int64? {
        guard let url, url.isFileURL,
              let bytes = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize,
              bytes > 0 else { return nil }
        return Int64(bytes)
    }

    static func isCurrentMediaInCloud(forAssetIdentifier identifier: String) async -> Bool {
        await info(forAssetIdentifier: identifier)?.isInCloud ?? false
    }

    static func info(forAssetIdentifier identifier: String) async -> AssetStorageInfo? {
        let work = Task.detached(priority: .userInitiated) {
            guard !Task.isCancelled,
                  let asset = PHAsset.fetchAssets(withLocalIdentifiers: [identifier], options: nil).firstObject else { return nil as AssetStorageInfo? }
            let result = await info(of: asset)
            return Task.isCancelled ? nil : result
        }
        return await withTaskCancellationHandler { await work.value } onCancel: { work.cancel() }
    }

    /// 串行、可取消的后台查询，避免同时打开上千份媒体或阻塞主线程。
    static func infos(
        forAssetIdentifiers identifiers: [String], mode: LookupMode = .localFile
    ) async -> [String: AssetStorageInfo] {
        guard !identifiers.isEmpty, !Task.isCancelled else { return [:] }
        let work = Task.detached(priority: .utility) {
            let assets = PHAsset.fetchAssets(withLocalIdentifiers: identifiers, options: nil)
            var result: [String: AssetStorageInfo] = [:]
            result.reserveCapacity(assets.count)
            for index in 0..<assets.count {
                guard !Task.isCancelled else { break }
                let asset = assets.object(at: index)
                let storage = await info(of: asset, mode: mode)
                guard !Task.isCancelled else { break }
                result[asset.localIdentifier] = storage
            }
            return result
        }
        return await withTaskCancellationHandler { await work.value } onCancel: { work.cancel() }
    }
}
