// Standalone on macOS:
// swiftc -parse-as-library TidyAlbum/VideoCompression.swift TidyAlbum/VideoCompressionEncoder.swift tests/VideoCompressionReviewTests.swift -o /tmp/minus-video-review-tests
import AVFoundation
import Photos

// The standalone suite never fetches or modifies the user's photo library.
enum AssetStorage {
    static func videoRenditionSize(of asset: PHAsset) async -> Int64? {
        preconditionFailure("Review tests must not read the photo library")
    }
}

private final class ReviewTestAsset: PHAsset, @unchecked Sendable {
    private let identifier: String

    init(identifier: String) {
        self.identifier = identifier
        super.init()
    }

    override var localIdentifier: String { identifier }
}

@main
enum VideoCompressionReviewTests {
    @MainActor
    static func main() async throws {
        try await checkOriginalsAndUnreviewedVideosAreNeverSaved()
        try checkCleanup()
        await checkPreparationCancellation()
        await checkPreparationLimits()
        print("PASS: original/unreviewed choices never save, unknown IDs ignored, failures preserved, staged previews retained until discard, cleanup on discard/deinit, cancelled preparation, execution quota guards, unlimited batches")
    }

    @MainActor
    private static func checkOriginalsAndUnreviewedVideosAreNeverSaved() async throws {
        let batch = VideoCompression.PreparedBatch()
        try FileManager.default.createDirectory(at: batch.directory, withIntermediateDirectories: true)
        defer { batch.discard() }
        for identifier in ["keep-original", "unreviewed"] {
            let url = batch.directory.appendingPathComponent(identifier + ".mov")
            try Data([1, 2, 3]).write(to: url)
            batch.videos.append(VideoCompression.PreparedVideo(
                source: ReviewTestAsset(identifier: identifier),
                input: PHContentEditingInput(),
                originalAsset: AVMutableComposition(),
                url: url,
                previousBytes: 100,
                compressedBytes: 3,
                originalSize: CGSize(width: 1920, height: 1080),
                compressedSize: CGSize(width: 1280, height: 720)
            ))
        }
        batch.failures["skipped"] = .notSmaller
        batch.cancelled = true

        let choices: [[String: VideoCompression.RetentionChoice]] = [
            [:],
            ["keep-original": .original],
            ["unknown-id": .compressed],
            ["keep-original": .original, "unknown-id": .compressed],
            ["keep-original": .original, "unreviewed": .original]
        ]
        for deleteOriginals in [false, true] {
            var options = VideoCompression.Options()
            options.deleteOriginals = deleteOriginals
            for choice in choices {
                var progressCalls = 0
                let report = await VideoCompression.save(batch, choices: choice, options: options) { _, _ in
                    progressCalls += 1
                }
                precondition(report.saved.isEmpty && progressCalls == 0)
                precondition(report.failures == ["skipped": .notSmaller] && report.cancelled)
                precondition(report.previousBytes == 0 && report.compressedBytes == 0)
                for video in batch.videos {
                    let contents = try Data(contentsOf: video.url)
                    precondition(contents == Data([1, 2, 3]))
                }
            }
        }
    }

    private static func checkCleanup() throws {
        let sentinel = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try Data([42]).write(to: sentinel)
        defer { try? FileManager.default.removeItem(at: sentinel) }

        let batch = VideoCompression.PreparedBatch()
        try FileManager.default.createDirectory(at: batch.directory, withIntermediateDirectories: true)
        try Data([1]).write(to: batch.directory.appendingPathComponent("preview.mov"))
        batch.discard()
        batch.discard()
        precondition(!FileManager.default.fileExists(atPath: batch.directory.path))

        func releasedDirectory() throws -> URL {
            let batch = VideoCompression.PreparedBatch()
            try FileManager.default.createDirectory(at: batch.directory, withIntermediateDirectories: true)
            try Data([2]).write(to: batch.directory.appendingPathComponent("preview.mov"))
            return batch.directory
        }
        let released = try releasedDirectory()
        precondition(!FileManager.default.fileExists(atPath: released.path))
        let sentinelContents = try Data(contentsOf: sentinel)
        precondition(sentinelContents == Data([42]))
    }

    @MainActor
    private static func checkPreparationCancellation() async {
        let task = Task {
            await VideoCompression.prepare(identifiers: ["must-not-fetch"], options: .init()) { _, _ in
                preconditionFailure("Cancelled preparation must not start reading or encoding")
            }
        }
        task.cancel()
        let batch = await task.value
        precondition(batch.cancelled && batch.videos.isEmpty && batch.failures.isEmpty)
        batch.discard()
        precondition(!FileManager.default.fileExists(atPath: batch.directory.path))
    }

    @MainActor
    private static func checkPreparationLimits() async {
        for limit in [-1, 0, 1, 3] {
            let batch = await VideoCompression.prepare(
                identifiers: ["a", "b", "c", "d"], options: .init(), maximumVideoCount: limit,
                onPrepared: { preconditionFailure("Over-quota batches must not encode") }
            ) { _, _ in
                preconditionFailure("Over-quota batches must not access the photo library")
            }
            precondition(batch.videos.isEmpty && !batch.cancelled)
            precondition(batch.failures.count == 4 && batch.failures.values.allSatisfy { $0 == .freeQuotaExceeded })
            precondition(!FileManager.default.fileExists(atPath: batch.directory.path))
        }
        let unlimited = Task {
            await VideoCompression.prepare(identifiers: ["a", "b", "c", "d"], options: .init()) { _, _ in
                preconditionFailure("Cancelled unlimited batch must not start reading")
            }
        }
        unlimited.cancel()
        let result = await unlimited.value
        precondition(result.cancelled && result.failures.isEmpty)
        result.discard()
    }
}
