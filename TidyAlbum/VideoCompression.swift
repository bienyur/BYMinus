import AVFoundation
import CoreLocation
import Photos
import os

enum VideoCompression {
    enum Resolution: String, CaseIterable, Identifiable, Codable {
        case original = "原分辨率"
        case p2160 = "4K"
        case p1080 = "1080p"
        case p720 = "720p"
        case p480 = "480p"

        var id: Self { self }

        func outputSize(for source: CGSize) -> CGSize {
            let limits: CGSize? = switch self {
            case .original: nil
            case .p2160: CGSize(width: 3840, height: 2160)
            case .p1080: CGSize(width: 1920, height: 1080)
            case .p720: CGSize(width: 1280, height: 720)
            case .p480: CGSize(width: 854, height: 480)
            }
            guard source.width.isFinite, source.height.isFinite,
                  source.width > 0, source.height > 0 else { return .zero }
            let scale = limits.map {
                min(1, $0.width / max(source.width, source.height), $0.height / min(source.width, source.height))
            } ?? 1
            return CGSize(
                width: max(2, (source.width * scale / 2).rounded(.down) * 2),
                height: max(2, (source.height * scale / 2).rounded(.down) * 2)
            )
        }
    }

    enum Quality: String, CaseIterable, Identifiable, Codable {
        case low = "省空间"
        case balanced = "标准"
        case high = "高画质"

        var id: Self { self }

        var multiplier: Double {
            switch self {
            case .low: 0.62
            case .balanced: 1
            case .high: 1.55
            }
        }
    }

    enum FrameRate: String, CaseIterable, Identifiable, Codable {
        case original = "原帧率"
        case fps24 = "24 fps"
        case fps30 = "30 fps"
        case fps60 = "60 fps"

        var id: Self { self }

        var limit: Double? {
            switch self {
            case .original: nil
            case .fps24: 24
            case .fps30: 30
            case .fps60: 60
            }
        }
    }

    enum Codec: String, CaseIterable, Identifiable, Codable {
        case hevc = "HEVC"
        case h264 = "H.264"

        var id: Self { self }
        var avCodec: AVVideoCodecType { self == .hevc ? .hevc : .h264 }
    }

    struct Options: Codable {
        var resolution: Resolution = .p1080
        var quality: Quality = .balanced
        var frameRate: FrameRate = .original
        var codec: Codec = .hevc
        var deleteOriginals = false

        func videoBitRate(size: CGSize, framesPerSecond: Double) -> Int {
            let bitsPerPixel = codec == .hevc ? 0.052 : 0.076
            let target = size.width * size.height * framesPerSecond * bitsPerPixel * quality.multiplier
            return Int(min(80_000_000, max(100_000, target)))
        }

        func estimatedBytes(size: CGSize, duration: TimeInterval) -> Int64 {
            guard duration.isFinite, duration > 0, duration < 1_000_000 else { return 0 }
            let dimensions = resolution.outputSize(for: size)
            let video = videoBitRate(size: dimensions, framesPerSecond: frameRate.limit ?? 30)
            return Int64((Double(video + VideoCompressionEncoder.audioBitRate) * duration / 8 * 1.015).rounded(.up))
        }
    }

    enum Progress: Equatable {
        case reading(Double?)
        case compressing(Double?)
        case saving
    }

    struct SavedVideo {
        let originalID: String
        let currentID: String
        let previousBytes: Int64
        let compressedBytes: Int64
    }

    struct BatchReport {
        var saved: [SavedVideo] = []
        var failures: [String: Failure] = [:]
        var cancelled = false

        var previousBytes: Int64 { saved.reduce(0) { $0 + $1.previousBytes } }
        var compressedBytes: Int64 { saved.reduce(0) { $0 + $1.compressedBytes } }
    }

    enum RetentionChoice {
        case original
        case compressed
    }

    /// Owns the previews until the user saves or discards their choices.
    final class PreparedBatch {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("MinusVideoCompression-\(UUID().uuidString)", isDirectory: true)
        var videos: [PreparedVideo] = []
        var failures: [String: Failure] = [:]
        var cancelled = false

        func discard() {
            try? FileManager.default.removeItem(at: directory)
        }

        deinit { discard() }
    }

    enum Failure: String, Error, CaseIterable {
        case fullAccessRequired
        case videoUnavailable
        case editingUnavailable
        case albumUnavailable
        case readFailed
        case sizeUnknown
        case exportFailed
        case notSmaller
        case sourceChanged
        case saveFailed
        case filePreparationFailed
        case freeQuotaExceeded
    }

    struct PreparedVideo: Identifiable {
        let source: PHAsset
        let input: PHContentEditingInput
        let originalAsset: AVAsset
        let url: URL
        let previousBytes: Int64
        let compressedBytes: Int64
        let originalSize: CGSize
        let compressedSize: CGSize

        var id: String { source.localIdentifier }

        func saved(as identifier: String) -> SavedVideo {
            SavedVideo(
                originalID: source.localIdentifier,
                currentID: identifier,
                previousBytes: previousBytes,
                compressedBytes: compressedBytes
            )
        }
    }

    private struct AlbumEdit {
        let collection: PHAssetCollection
        let snapshot: PHFetchResult<PHAsset>
        var positions: [String: Int] = [:]
    }

    private enum EditingInputEvent {
        case progress(Double)
        case loaded(PHContentEditingInput)
    }

    static func prepare(
        identifiers: [String],
        options: Options,
        maximumVideoCount: Int? = nil,
        onPrepared: @escaping @MainActor () -> Void = {},
        progress: @escaping @MainActor (Int, Progress) -> Void
    ) async -> PreparedBatch {
        let batch = PreparedBatch()
        if let maximumVideoCount, identifiers.count > max(0, maximumVideoCount) {
            for id in identifiers { batch.failures[id] = .freeQuotaExceeded }
            return batch
        }
        do {
            try FileManager.default.createDirectory(at: batch.directory, withIntermediateDirectories: true)
        } catch {
            for id in identifiers { batch.failures[id] = .filePreparationFailed }
            return batch
        }

        for (index, identifier) in identifiers.enumerated() {
            do {
                try Task.checkCancellation()
                let original = try fetchVideo(identifier)
                let input = try await requestEditingInput(for: original) { stage in progress(index, stage) }
                guard let video = input.audiovisualAsset else { throw Failure.readFailed }
                var measuredBytes = fileSize(of: (video as? AVURLAsset)?.url)
                if measuredBytes == nil { measuredBytes = await AssetStorage.videoRenditionSize(of: original) }
                guard let previousBytes = measuredBytes else { throw Failure.sizeUnknown }

                let url = batch.directory.appendingPathComponent("\(index).mov")
                var retainFile = false
                defer { if !retainFile { try? FileManager.default.removeItem(at: url) } }
                await progress(index, .compressing(nil))
                let dimensions = try await VideoCompressionEncoder.write(
                    video, to: url, options: options,
                    metadata: captureMetadata(date: original.creationDate, location: original.location)
                ) { fraction in progress(index, .compressing(fraction)) }
                guard let compressedBytes = fileSize(of: url) else { throw Failure.exportFailed }
                guard compressedBytes < previousBytes else { throw Failure.notSmaller }
                try Task.checkCancellation()

                _ = try unchangedAsset(original)
                batch.videos.append(PreparedVideo(
                    source: original, input: input, originalAsset: video, url: url,
                    previousBytes: previousBytes, compressedBytes: compressedBytes,
                    originalSize: dimensions.originalSize, compressedSize: dimensions.compressedSize
                ))
                retainFile = true
                await onPrepared()
            } catch is CancellationError {
                batch.cancelled = true
                return batch
            } catch {
                batch.failures[identifier] = (error as? Failure) ?? .exportFailed
            }
        }
        return batch
    }

    /// Only explicitly accepted compressed versions may mutate the photo library.
    static func save(
        _ batch: PreparedBatch,
        choices: [String: RetentionChoice],
        options: Options,
        progress: @escaping @MainActor (Int, Progress) -> Void
    ) async -> BatchReport {
        var report = BatchReport(failures: batch.failures, cancelled: batch.cancelled)
        let prepared = batch.videos.filter { choices[$0.id] == .compressed }
        guard !prepared.isEmpty else { return report }

        if !options.deleteOriginals {
            for (index, video) in prepared.enumerated() {
                do {
                    try Task.checkCancellation()
                    _ = try unchangedAsset(video.source)
                    let output = PHContentEditingOutput(contentEditingInput: video.input)
                    output.adjustmentData = PHAdjustmentData(
                        formatIdentifier: "com.bieny.minus.video-compression",
                        formatVersion: "2",
                        data: try JSONEncoder().encode(options)
                    )
                    defer { try? FileManager.default.removeItem(at: output.renderedContentURL) }
                    do {
                        try FileManager.default.copyItem(at: video.url, to: output.renderedContentURL)
                    } catch {
                        throw Failure.filePreparationFailed
                    }
                    await progress(index, .saving)
                    try Task.checkCancellation()
                    let latest = try unchangedAsset(video.source)
                    try await saveChanges {
                        PHAssetChangeRequest(for: latest).contentEditingOutput = output
                    }
                    report.saved.append(video.saved(as: video.id))
                } catch is CancellationError {
                    report.cancelled = true
                    return report
                } catch {
                    report.failures[video.id] = (error as? Failure) ?? .saveFailed
                }
            }
            return report
        }

        do {
            try Task.checkCancellation()
            let plan = planReplacements(prepared, failures: &report.failures)
            try Task.checkCancellation()
            if !plan.videos.isEmpty {
                await progress(0, .saving)
                try Task.checkCancellation()
                let identifiersByOriginal = try await replace(plan.videos, albumEdits: plan.albums)
                report.saved = plan.videos.compactMap { video in
                    identifiersByOriginal[video.source.localIdentifier].map { video.saved(as: $0) }
                }
            }
        } catch is CancellationError {
            report.cancelled = true
        } catch {
            for video in prepared where report.failures[video.source.localIdentifier] == nil {
                report.failures[video.source.localIdentifier] = (error as? Failure) ?? .saveFailed
            }
        }
        return report
    }

    private static func fetchVideo(_ identifier: String) throws -> PHAsset {
        let options = PHFetchOptions()
        options.includeHiddenAssets = true
        guard let asset = PHAsset.fetchAssets(withLocalIdentifiers: [identifier], options: options).firstObject,
              asset.mediaType == .video else { throw Failure.videoUnavailable }
        guard asset.canPerform(.content) else { throw Failure.editingUnavailable }
        return asset
    }

    private static func unchangedAsset(_ source: PHAsset) throws -> PHAsset {
        let latest = try fetchVideo(source.localIdentifier)
        guard latest.modificationDate == source.modificationDate else { throw Failure.sourceChanged }
        return latest
    }

    private static func planReplacements(
        _ prepared: [PreparedVideo],
        failures: inout [String: Failure]
    ) -> (videos: [PreparedVideo], albums: [AlbumEdit]) {
        var ready: [PreparedVideo] = []
        var albums: [String: AlbumEdit] = [:]
        let fetchOptions = PHFetchOptions()
        fetchOptions.includeHiddenAssets = true

        for video in prepared {
            let id = video.source.localIdentifier
            do {
                try Task.checkCancellation()
                let asset = try unchangedAsset(video.source)
                guard PHPhotoLibrary.authorizationStatus(for: .readWrite) == .authorized else {
                    throw Failure.fullAccessRequired
                }
                guard asset.canPerform(.delete) else { throw Failure.editingUnavailable }
                let collections = PHAssetCollection.fetchAssetCollectionsContaining(asset, with: .album, options: nil)
                var positions: [String: Int] = [:]
                for index in 0..<collections.count {
                    let collection = collections.object(at: index)
                    guard collection.canPerform(.addContent), collection.canPerform(.removeContent) else {
                        throw Failure.albumUnavailable
                    }
                    let albumID = collection.localIdentifier
                    let edit = albums[albumID] ?? AlbumEdit(
                        collection: collection,
                        snapshot: PHAsset.fetchAssets(in: collection, options: fetchOptions)
                    )
                    let position = edit.snapshot.index(of: asset)
                    guard position != NSNotFound else { throw Failure.albumUnavailable }
                    albums[albumID] = edit
                    positions[albumID] = position
                }
                for (albumID, position) in positions { albums[albumID]?.positions[id] = position }
                ready.append(video)
            } catch is CancellationError {
                break
            } catch {
                failures[id] = (error as? Failure) ?? .saveFailed
            }
        }

        return (ready, albums.values.filter { !$0.positions.isEmpty })
    }

    private static func replace(_ videos: [PreparedVideo], albumEdits: [AlbumEdit]) async throws -> [String: String] {
        let created = OSAllocatedUnfairLock<[String: String]?>(initialState: nil)
        try await saveChanges {
            let albumRequests = albumEdits.compactMap { edit in
                PHAssetCollectionChangeRequest(for: edit.collection, assets: edit.snapshot)
            }
            guard albumRequests.count == albumEdits.count else { return }

            let requests = videos.map { _ in PHAssetCreationRequest.forAsset() }
            let placeholders = requests.compactMap(\.placeholderForCreatedAsset)
            guard placeholders.count == videos.count else { return }
            let byOriginal = Dictionary(uniqueKeysWithValues: zip(videos.map { $0.source.localIdentifier }, placeholders))

            for (video, request) in zip(videos, requests) {
                let resource = PHAssetResourceCreationOptions()
                resource.shouldMoveFile = true
                request.addResource(with: .video, fileURL: video.url, options: resource)
                request.creationDate = video.source.creationDate
                request.location = video.source.location
                request.isFavorite = video.source.isFavorite
                request.isHidden = video.source.isHidden
            }

            for (edit, request) in zip(albumEdits, albumRequests) {
                let ordered = edit.positions.sorted { $0.value < $1.value }
                // Inserting before each original keeps the placement when Photos removes it.
                let indexes = IndexSet(ordered.enumerated().map { offset, entry in entry.value + offset })
                let assets = ordered.compactMap { byOriginal[$0.key] }
                request.insertAssets(assets as NSArray, at: indexes)
            }

            // A single Photos transaction creates and places every copy before requesting deletion.
            PHAssetChangeRequest.deleteAssets(videos.map(\.source) as NSArray)
            created.withLock { $0 = byOriginal.mapValues(\.localIdentifier) }
        }
        guard let result = created.withLock({ $0 }) else { throw Failure.saveFailed }
        return result
    }

    private static func saveChanges(_ changes: @escaping () -> Void) async throws {
        do {
            try await PHPhotoLibrary.shared().performChanges(changes)
        } catch let error as PHPhotosError where error.code == .userCancelled {
            throw CancellationError()
        } catch {
            throw Failure.saveFailed
        }
    }

    private static func requestEditingInput(
        for asset: PHAsset,
        progress: @MainActor (Progress) -> Void
    ) async throws -> PHContentEditingInput {
        try Task.checkCancellation()
        await progress(.reading(nil))
        let events = AsyncThrowingStream<EditingInputEvent, Error>(bufferingPolicy: .bufferingNewest(2)) { continuation in
            let options = PHContentEditingInputRequestOptions()
            options.canHandleAdjustmentData = { _ in false }
            options.isNetworkAccessAllowed = true
            options.progressHandler = { fraction, _ in continuation.yield(.progress(fraction)) }
            let requestID = asset.requestContentEditingInput(with: options) { input, info in
                if (info[PHContentEditingInputCancelledKey] as? Bool) == true {
                    continuation.finish(throwing: CancellationError())
                } else if let input {
                    continuation.yield(.loaded(input))
                    continuation.finish()
                } else {
                    continuation.finish(throwing: Failure.readFailed)
                }
            }
            continuation.onTermination = { termination in
                if case .cancelled = termination { asset.cancelContentEditingInputRequest(requestID) }
            }
        }

        for try await event in events {
            try Task.checkCancellation()
            switch event {
            case .progress(let fraction): await progress(.reading(fraction))
            case .loaded(let input): return input
            }
        }
        throw CancellationError()
    }

    private static func fileSize(of url: URL?) -> Int64? {
        guard let url, url.isFileURL,
              let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize,
              size > 0 else { return nil }
        return Int64(size)
    }

    private static func captureMetadata(date: Date?, location: CLLocation?) -> [AVMetadataItem] {
        var items: [AVMetadataItem] = []

        if let date {
            let formatter = ISO8601DateFormatter()
            formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            let item = AVMutableMetadataItem()
            item.identifier = .quickTimeMetadataCreationDate
            item.value = formatter.string(from: date) as NSString
            item.dataType = kCMMetadataBaseDataType_UTF8 as String
            items.append(item)
        }

        if let location {
            let coordinate = location.coordinate
            let locale = Locale(identifier: "en_US_POSIX")
            let position = String(format: "%+010.6f%+011.6f", locale: locale, coordinate.latitude, coordinate.longitude)
            let altitude = location.verticalAccuracy >= 0
                ? String(format: "%+.2f", locale: locale, location.altitude)
                : ""
            let item = AVMutableMetadataItem()
            item.identifier = .quickTimeMetadataLocationISO6709
            item.value = "\(position)\(altitude)/" as NSString
            item.dataType = kCMMetadataBaseDataType_UTF8 as String
            items.append(item)
        }

        return items
    }
}
