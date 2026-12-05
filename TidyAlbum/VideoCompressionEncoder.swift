import AVFoundation
import VideoToolbox

enum VideoCompressionEncoder {
    static let audioBitRate = 128_000

    private struct TrackTransfer {
        let output: AVAssetReaderOutput
        let input: AVAssetWriterInput
        var finished = false

        mutating func appendNextSample() throws -> CMTime? {
            try autoreleasepool {
                guard let sample = output.copyNextSampleBuffer() else {
                    input.markAsFinished()
                    finished = true
                    return nil
                }
                guard input.append(sample) else { throw VideoCompression.Failure.exportFailed }
                return sample.presentationTimeStamp
            }
        }
    }

    private struct ColorSettings {
        var primaries = AVVideoColorPrimaries_ITU_R_709_2
        var transferFunction = AVVideoTransferFunction_ITU_R_709_2
        var matrix = AVVideoYCbCrMatrix_ITU_R_709_2
        var pixelFormat = kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
        var isHDR = false

        init(format: CMFormatDescription?, codec: VideoCompression.Codec) {
            guard codec == .hevc, let format,
                  let primaries = CMFormatDescriptionGetExtension(format, extensionKey: kCMFormatDescriptionExtension_ColorPrimaries) as? String,
                  let transfer = CMFormatDescriptionGetExtension(format, extensionKey: kCMFormatDescriptionExtension_TransferFunction) as? String,
                  transfer == AVVideoTransferFunction_ITU_R_2100_HLG || transfer == AVVideoTransferFunction_SMPTE_ST_2084_PQ else {
                return
            }
            self.primaries = primaries
            transferFunction = transfer
            matrix = (CMFormatDescriptionGetExtension(format, extensionKey: kCMFormatDescriptionExtension_YCbCrMatrix) as? String)
                ?? AVVideoYCbCrMatrix_ITU_R_2020
            pixelFormat = kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange
            isHDR = true
        }
    }

    static func write(
        _ asset: AVAsset,
        to url: URL,
        options: VideoCompression.Options,
        metadata: [AVMetadataItem],
        progress: @MainActor (Double) -> Void
    ) async throws -> (originalSize: CGSize, compressedSize: CGSize) {
        try Task.checkCancellation()
        let duration = try await asset.load(.duration)
        let seconds = duration.seconds
        guard seconds.isFinite, seconds > 0,
              let video = try await asset.loadTracks(withMediaType: .video).first else {
            throw VideoCompression.Failure.readFailed
        }

        let (naturalSize, transform, nominalRate, formats) = try await video.load(
            .naturalSize, .preferredTransform, .nominalFrameRate, .formatDescriptions
        )
        let sourceBounds = CGRect(origin: .zero, size: naturalSize).applying(transform).standardized
        let size = options.resolution.outputSize(for: sourceBounds.size)
        guard size.width > 0, size.height > 0 else { throw VideoCompression.Failure.readFailed }

        let nominal = Double(nominalRate)
        let sourceRate = nominal.isFinite && nominal > 0 ? nominal : (options.frameRate.limit ?? 30)
        let frameRate = min(sourceRate, options.frameRate.limit ?? sourceRate)
        let color = ColorSettings(format: formats.first, codec: options.codec)

        let reader = try AVAssetReader(asset: asset)
        reader.timeRange = CMTimeRange(start: .zero, duration: duration)
        let writer = try AVAssetWriter(url: url, fileType: .mov)
        writer.metadata = metadata
        writer.shouldOptimizeForNetworkUse = true
        defer {
            if reader.status == .reading { reader.cancelReading() }
            if writer.status == .writing { writer.cancelWriting() }
        }

        let videoOutput = AVAssetReaderVideoCompositionOutput(
            videoTracks: [video],
            videoSettings: [kCVPixelBufferPixelFormatTypeKey as String: color.pixelFormat]
        )
        videoOutput.alwaysCopiesSampleData = false
        videoOutput.videoComposition = composition(
            for: video, transform: transform, bounds: sourceBounds, size: size,
            duration: duration, frameRate: frameRate, keepFrameTiming: options.frameRate == .original, color: color
        )

        var compression: [String: Any] = [
            AVVideoAverageBitRateKey: options.videoBitRate(size: size, framesPerSecond: frameRate),
            AVVideoExpectedSourceFrameRateKey: Int(frameRate.rounded())
        ]
        if color.isHDR {
            compression[AVVideoProfileLevelKey] = kVTProfileLevel_HEVC_Main10_AutoLevel as String
        }
        let videoSettings: [String: Any] = [
            AVVideoCodecKey: options.codec.avCodec,
            AVVideoWidthKey: Int(size.width),
            AVVideoHeightKey: Int(size.height),
            AVVideoCompressionPropertiesKey: compression,
            AVVideoColorPropertiesKey: [
                AVVideoColorPrimariesKey: color.primaries,
                AVVideoTransferFunctionKey: color.transferFunction,
                AVVideoYCbCrMatrixKey: color.matrix
            ]
        ]
        guard writer.canApply(outputSettings: videoSettings, forMediaType: .video) else {
            throw VideoCompression.Failure.exportFailed
        }
        let videoInput = AVAssetWriterInput(mediaType: .video, outputSettings: videoSettings)
        guard reader.canAdd(videoOutput), writer.canAdd(videoInput) else { throw VideoCompression.Failure.exportFailed }
        reader.add(videoOutput)
        writer.add(videoInput)
        var tracks = [TrackTransfer(output: videoOutput, input: videoInput)]

        if let audio = try await asset.loadTracks(withMediaType: .audio).first {
            let audioOutput = AVAssetReaderAudioMixOutput(audioTracks: [audio], audioSettings: [
                AVFormatIDKey: kAudioFormatLinearPCM,
                AVSampleRateKey: 48_000,
                AVNumberOfChannelsKey: 2
            ])
            audioOutput.alwaysCopiesSampleData = false
            let audioInput = AVAssetWriterInput(mediaType: .audio, outputSettings: [
                AVFormatIDKey: kAudioFormatMPEG4AAC,
                AVSampleRateKey: 48_000,
                AVNumberOfChannelsKey: 2,
                AVEncoderBitRateKey: audioBitRate
            ])
            guard reader.canAdd(audioOutput), writer.canAdd(audioInput) else { throw VideoCompression.Failure.exportFailed }
            reader.add(audioOutput)
            writer.add(audioInput)
            tracks.append(TrackTransfer(output: audioOutput, input: audioInput))
        }

        try Task.checkCancellation()
        guard reader.startReading(), writer.startWriting() else { throw VideoCompression.Failure.exportFailed }
        writer.startSession(atSourceTime: .zero)

        var lastReported = 0.0
        while tracks.contains(where: { !$0.finished }) {
            try Task.checkCancellation()
            guard reader.status != .failed, reader.status != .cancelled, writer.status == .writing else {
                throw VideoCompression.Failure.exportFailed
            }
            var advanced = false
            for index in tracks.indices where !tracks[index].finished && tracks[index].input.isReadyForMoreMediaData {
                let time = try tracks[index].appendNextSample()
                advanced = true
                if index == 0, let time {
                    let fraction = time.seconds / seconds
                    if fraction.isFinite, fraction - lastReported >= 0.01 {
                        lastReported = fraction
                        await progress(min(fraction, 0.99))
                    }
                }
            }
            if !advanced { try await Task.sleep(for: .milliseconds(10)) }
        }

        try Task.checkCancellation()
        guard reader.status == .completed else { throw VideoCompression.Failure.exportFailed }
        writer.endSession(atSourceTime: duration)
        await writer.finishWriting()
        try Task.checkCancellation()
        guard writer.status == .completed else { throw VideoCompression.Failure.exportFailed }

        let output = AVURLAsset(url: url)
        let outputDuration = try await output.load(.duration).seconds
        guard outputDuration.isFinite, abs(outputDuration - seconds) <= max(0.25, 2 / frameRate),
              try await !output.loadTracks(withMediaType: .video).isEmpty else {
            throw VideoCompression.Failure.exportFailed
        }
        if tracks.count > 1, try await output.loadTracks(withMediaType: .audio).isEmpty {
            throw VideoCompression.Failure.exportFailed
        }
        return (sourceBounds.size, size)
    }

    private static func composition(
        for video: AVAssetTrack,
        transform: CGAffineTransform,
        bounds: CGRect,
        size: CGSize,
        duration: CMTime,
        frameRate: Double,
        keepFrameTiming: Bool,
        color: ColorSettings
    ) -> AVVideoComposition {
        let layer = AVMutableVideoCompositionLayerInstruction(assetTrack: video)
        let translate = CGAffineTransform(translationX: -bounds.minX, y: -bounds.minY)
        let scale = CGAffineTransform(scaleX: size.width / bounds.width, y: size.height / bounds.height)
        // Photos requires the intended orientation to be built into the video frames.
        layer.setTransform(transform.concatenating(translate).concatenating(scale), at: .zero)

        let instruction = AVMutableVideoCompositionInstruction()
        instruction.timeRange = CMTimeRange(start: .zero, duration: duration)
        instruction.layerInstructions = [layer]

        let composition = AVMutableVideoComposition()
        composition.instructions = [instruction]
        composition.renderSize = size
        composition.frameDuration = CMTime(seconds: 1 / frameRate, preferredTimescale: 60_000)
        if keepFrameTiming { composition.sourceTrackIDForFrameTiming = video.trackID }
        composition.colorPrimaries = color.primaries
        composition.colorTransferFunction = color.transferFunction
        composition.colorYCbCrMatrix = color.matrix
        return composition
    }
}
