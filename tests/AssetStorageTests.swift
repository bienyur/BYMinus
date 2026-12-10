// swiftc -parse-as-library TidyAlbum/AssetStorage.swift tests/AssetStorageTests.swift -o /tmp/minus-storage-tests
import AVFoundation
import Foundation
import Photos

// Test doubles override every PhotoKit request used here; no access to the user's library.
private final class StorageTestInput: PHContentEditingInput, @unchecked Sendable {
    let imageURL: URL?
    let video: AVAsset?

    init(imageURL: URL? = nil, video: AVAsset? = nil) {
        self.imageURL = imageURL
        self.video = video
        super.init()
    }

    override var fullSizeImageURL: URL? { imageURL }
    override var audiovisualAsset: AVAsset? { video }
}

private final class StorageTestAsset: PHAsset, @unchecked Sendable {
    let kind: PHAssetMediaType
    let input: PHContentEditingInput?
    let resultInfo: [AnyHashable: Any]
    let waitsForCancellation: Bool
    let identifier: String
    let revision: Date?
    private let lock = NSLock()
    private var requests = 0
    private var cancellations = 0
    private var allowedNetwork = false

    init(kind: PHAssetMediaType = .image, input: PHContentEditingInput? = nil,
         info: [AnyHashable: Any] = [:], waitsForCancellation: Bool = false,
         identifier: String = UUID().uuidString, revision: Date? = nil) {
        self.kind = kind
        self.input = input
        self.resultInfo = info
        self.waitsForCancellation = waitsForCancellation
        self.identifier = identifier
        self.revision = revision
        super.init()
    }

    override var mediaType: PHAssetMediaType { kind }
    override var localIdentifier: String { identifier }
    override var modificationDate: Date? { revision }
    var requestCount: Int { lock.withLock { requests } }
    var cancellationCount: Int { lock.withLock { cancellations } }
    var networkWasAllowed: Bool { lock.withLock { allowedNetwork } }

    override func requestContentEditingInput(
        with options: PHContentEditingInputRequestOptions?,
        completionHandler: @escaping (PHContentEditingInput?, [AnyHashable: Any]) -> Void
    ) -> PHContentEditingInputRequestID {
        lock.withLock {
            requests += 1
            allowedNetwork = options?.isNetworkAccessAllowed ?? true
        }
        if !waitsForCancellation { completionHandler(input, resultInfo) }
        return 42
    }

    override func cancelContentEditingInputRequest(_ requestID: PHContentEditingInputRequestID) {
        precondition(requestID == 42)
        lock.withLock { cancellations += 1 }
    }
}

@main
enum AssetStorageTests {
    static func main() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let imageURL = directory.appendingPathComponent("image.jpg")
        let videoURL = directory.appendingPathComponent("video.mov")
        try Data(repeating: 1, count: 137).write(to: imageURL)
        try Data(repeating: 2, count: 291).write(to: videoURL)

        let image = StorageTestAsset(input: StorageTestInput(imageURL: imageURL))
        let metadataOnly = await AssetStorage.info(of: image, mode: .metadataOnly)
        precondition(metadataOnly.byteSize == 0 && image.requestCount == 0)
        let imageInfo = await AssetStorage.localInfo(of: image)
        precondition(imageInfo == .init(byteSize: 137, isInCloud: false))
        precondition(!image.networkWasAllowed)
        let video = StorageTestAsset(kind: .video, input: StorageTestInput(video: AVURLAsset(url: videoURL)))
        let videoInfo = await AssetStorage.localInfo(of: video)
        precondition(videoInfo == .init(byteSize: 291, isInCloud: false))
        precondition(!video.networkWasAllowed)

        let cloud = StorageTestAsset(info: [PHContentEditingInputResultIsInCloudKey: true])
        let cloudInfo = await AssetStorage.localInfo(of: cloud)
        precondition(cloudInfo == .init(byteSize: nil, isInCloud: true))
        precondition(!cloud.networkWasAllowed)
        // 系统可能只返回 3164，不返回 isInCloud 标记。重复查询不能再次探测原片。
        let networkRequired = StorageTestAsset(info: [
            PHContentEditingInputErrorKey: NSError(
                domain: PHPhotosErrorDomain, code: PHPhotosError.Code.networkAccessRequired.rawValue
            )
        ])
        let networkInfo = await AssetStorage.localInfo(of: networkRequired)
        precondition(networkInfo == .init(byteSize: nil, isInCloud: true))
        let cachedNetworkInfo = await AssetStorage.localInfo(of: networkRequired)
        precondition(cachedNetworkInfo == networkInfo && networkRequired.requestCount == 1)
        precondition(!networkRequired.networkWasAllowed)
        let cachedImageInfo = await AssetStorage.localInfo(of: image)
        precondition(cachedImageInfo == imageInfo && image.requestCount == 1)
        let editedImage = StorageTestAsset(input: StorageTestInput(imageURL: videoURL),
                                           identifier: image.identifier, revision: Date())
        let editedInfo = await AssetStorage.localInfo(of: editedImage)
        precondition(editedInfo?.byteSize == 291 && editedImage.requestCount == 1)
        precondition(AssetStorage.resolvedInfo(resourceByteSize: nil, local: cloudInfo)
            == AssetStorageInfo(byteSize: 0, isInCloud: true))
        precondition(AssetStorage.resolvedInfo(resourceByteSize: 4096, local: cloudInfo)
            == AssetStorageInfo(byteSize: 4096, isInCloud: true))
        precondition(AssetStorage.resolvedInfo(resourceByteSize: -1, local: imageInfo).byteSize == 137)
        precondition(AssetStorage.resolvedInfo(resourceByteSize: 512, local: imageInfo).byteSize == 512)
        precondition(AssetStorage.resolvedInfo(resourceByteSize: nil, local: nil).byteSize == 0)

        // 无法读取不等于在云端，也不能把未知大小当成估算大小。
        let failed = StorageTestAsset(info: [PHContentEditingInputErrorKey: CocoaError(.fileReadUnknown)])
        let failedInfo = await AssetStorage.localInfo(of: failed)
        precondition(failedInfo == .init(byteSize: nil, isInCloud: false))
        let cachedFailure = await AssetStorage.localInfo(of: failed)
        precondition(cachedFailure == failedInfo && failed.requestCount == 1)
        let cancelledBySystem = StorageTestAsset(info: [
            PHContentEditingInputErrorKey: NSError(domain: PHPhotosErrorDomain, code: PHPhotosError.Code.userCancelled.rawValue)
        ])
        let systemCancelledInfo = await AssetStorage.localInfo(of: cancelledBySystem)
        precondition(systemCancelledInfo == nil)
        let unavailable = StorageTestAsset(input: StorageTestInput(imageURL: directory.appendingPathComponent("missing")))
        let unavailableInfo = await AssetStorage.localInfo(of: unavailable)
        precondition(unavailableInfo?.byteSize == nil)

        // 离开卡片或取消批量查询会取消底层 PhotoKit 请求，不等待系统回调。
        let waiting = StorageTestAsset(waitsForCancellation: true)
        let task = Task { await AssetStorage.localInfo(of: waiting) }
        for _ in 0..<200 where waiting.requestCount == 0 {
            try await Task.sleep(for: .milliseconds(5))
        }
        precondition(waiting.requestCount == 1)
        task.cancel()
        let cancelledInfo = await task.value
        precondition(cancelledInfo == nil && waiting.cancellationCount == 1)
        precondition(!waiting.networkWasAllowed)
        let afterCancellation = StorageTestAsset(input: StorageTestInput(imageURL: imageURL), identifier: waiting.identifier)
        let retriedInfo = await AssetStorage.localInfo(of: afterCancellation)
        precondition(retriedInfo?.byteSize == 137 && afterCancellation.requestCount == 1)
        print("PASS: local file sizes, 3164 cloud state, repeated lookup caching, edited asset invalidation, no implicit downloads, cancellation and retry")
    }
}
