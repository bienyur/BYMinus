import CoreLocation
import ImageIO
import Photos
import SwiftUI

struct PhotoCaptureMetadata: Sendable {
    private final class CachedValue {
        let metadata: PhotoCaptureMetadata

        init(_ metadata: PhotoCaptureMetadata) { self.metadata = metadata }
    }

    private struct OriginalImageResponse {
        let data: Data?
        let isInCloud: Bool
    }

    private static let cache: NSCache<NSString, CachedValue> = {
        let cache = NSCache<NSString, CachedValue>()
        cache.countLimit = 64
        return cache
    }()

    let date: Date?
    let location: CLLocationCoordinate2D?
    let camera: String?
    let lens: String?
    let focalLength: Double?
    let aperture: Double?
    let exposureTime: Double?
    let iso: Double?

    var hasCameraParameters: Bool {
        camera != nil || lens != nil || focalLength != nil || aperture != nil || exposureTime != nil || iso != nil
    }

    init?(data: Data) {
        guard let source = CGImageSourceCreateWithData(
            data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary
        ), let properties = CGImageSourceCopyPropertiesAtIndex(
            source, CGImageSourceGetPrimaryImageIndex(source), nil
        ) as? [String: Any] else { return nil }

        let exif = properties[kCGImagePropertyExifDictionary as String] as? [String: Any] ?? [:]
        let auxiliary = properties[kCGImagePropertyExifAuxDictionary as String] as? [String: Any] ?? [:]
        let tiff = properties[kCGImagePropertyTIFFDictionary as String] as? [String: Any] ?? [:]
        date = Self.captureDate(from: exif)
        location = Self.captureLocation(from: properties)

        let make = Self.string(tiff[kCGImagePropertyTIFFMake as String])
        let model = Self.string(tiff[kCGImagePropertyTIFFModel as String])
        if let make, let model, !model.lowercased().hasPrefix(make.lowercased()) {
            camera = "\(make) \(model)"
        } else {
            camera = model ?? make
        }
        lens = Self.string(exif[kCGImagePropertyExifLensModel as String])
            ?? Self.string(auxiliary[kCGImagePropertyExifAuxLensModel as String])
        focalLength = Self.positiveNumber(exif[kCGImagePropertyExifFocalLength as String])
        aperture = Self.positiveNumber(exif[kCGImagePropertyExifFNumber as String])
        exposureTime = Self.positiveNumber(exif[kCGImagePropertyExifExposureTime as String])
        let ratings = exif[kCGImagePropertyExifISOSpeedRatings as String] as? [NSNumber]
        iso = Self.positiveNumber(exif[kCGImagePropertyExifISOSpeed as String])
            ?? Self.positiveNumber(ratings?.first)
    }

    static func loadOriginal(for asset: PHAsset) async -> Self? {
        let revision = asset.modificationDate?.timeIntervalSinceReferenceDate ?? 0
        let key = "\(asset.localIdentifier):\(revision)" as NSString
        if let metadata = cache.object(forKey: key)?.metadata { return metadata }

        guard var response = await requestOriginalData(for: asset, networkAccess: false) else { return nil }
        if response.data == nil, response.isInCloud {
            guard let downloaded = await requestOriginalData(for: asset, networkAccess: true) else { return nil }
            response = downloaded
        }

        guard !Task.isCancelled, let data = response.data, let metadata = Self(data: data) else { return nil }
        cache.setObject(CachedValue(metadata), forKey: key)
        return metadata
    }

    private static func requestOriginalData(for asset: PHAsset, networkAccess: Bool) async -> OriginalImageResponse? {
        guard !Task.isCancelled else { return nil }
        let manager = PHImageManager.default()
        let imageData = AsyncStream<OriginalImageResponse>(bufferingPolicy: .bufferingNewest(1)) { continuation in
            let options = PHImageRequestOptions()
            options.version = .original
            options.isNetworkAccessAllowed = networkAccess
            let requestID = manager.requestImageDataAndOrientation(for: asset, options: options) { data, _, _, info in
                let isInCloud = (info?[PHImageResultIsInCloudKey] as? Bool) == true
                continuation.yield(OriginalImageResponse(data: data, isInCloud: isInCloud))
                continuation.finish()
            }
            continuation.onTermination = { termination in
                if case .cancelled = termination { manager.cancelImageRequest(requestID) }
            }
        }

        var iterator = imageData.makeAsyncIterator()
        let response = await iterator.next()
        return Task.isCancelled ? nil : response
    }

    private static func string(_ value: Any?) -> String? {
        guard let text = (value as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
              !text.isEmpty else { return nil }
        return text
    }

    private static func positiveNumber(_ value: Any?) -> Double? {
        guard let number = (value as? NSNumber)?.doubleValue, number.isFinite, number > 0 else { return nil }
        return number
    }

    private static func captureDate(from exif: [String: Any]) -> Date? {
        guard let date = string(exif[kCGImagePropertyExifDateTimeOriginal as String]) else { return nil }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        if let offset = string(exif[kCGImagePropertyExifOffsetTimeOriginal as String]) {
            formatter.dateFormat = "yyyy:MM:dd HH:mm:ssXXXXX"
            if let timestamp = formatter.date(from: date + offset) { return timestamp }
        }
        formatter.dateFormat = "yyyy:MM:dd HH:mm:ss"
        return formatter.date(from: date)
    }

    private static func captureLocation(from properties: [String: Any]) -> CLLocationCoordinate2D? {
        guard let gps = properties[kCGImagePropertyGPSDictionary as String] as? [String: Any],
              let latitude = (gps[kCGImagePropertyGPSLatitude as String] as? NSNumber)?.doubleValue,
              let longitude = (gps[kCGImagePropertyGPSLongitude as String] as? NSNumber)?.doubleValue,
              let latitudeRef = string(gps[kCGImagePropertyGPSLatitudeRef as String])?.uppercased(),
              let longitudeRef = string(gps[kCGImagePropertyGPSLongitudeRef as String])?.uppercased(),
              ["N", "S"].contains(latitudeRef), ["E", "W"].contains(longitudeRef) else { return nil }
        let coordinate = CLLocationCoordinate2D(
            latitude: latitudeRef == "S" ? -abs(latitude) : abs(latitude),
            longitude: longitudeRef == "W" ? -abs(longitude) : abs(longitude)
        )
        return CLLocationCoordinate2DIsValid(coordinate) ? coordinate : nil
    }
}

struct OrganizePhotoInfo: Identifiable {
    let photo: PhotoItem
    let date: Date?
    let location: CLLocationCoordinate2D?
    let storage: AssetStorageInfo?
    let metadata: PhotoCaptureMetadata?

    var id: String { photo.id }

    var cameraStatus: String? {
        guard !photo.isVideo else { return nil }
        guard let metadata else { return "暂时无法读取相机参数" }
        return metadata.hasCameraParameters ? nil : "原片未记录相机参数"
    }

    static func prepare(_ photo: PhotoItem) async -> Self {
        let asset = photo.assetIdentifier.flatMap { identifier in
            PHAsset.fetchAssets(withLocalIdentifiers: [identifier], options: nil).firstObject
        }
        async let storage = resolveStorage(for: photo)

        let metadata: PhotoCaptureMetadata?
        if let original = photo.importedCaptureMetadata {
            metadata = original
        } else if let asset, !photo.isVideo {
            metadata = await PhotoCaptureMetadata.loadOriginal(for: asset)
        } else {
            metadata = nil
        }

        // 图库资产的位置以系统照片里当前显示的为准，包括用户手动移除的位置。
        let location = asset == nil ? photo.importedCaptureMetadata?.location : asset?.location?.coordinate
        return await Self(
            photo: photo, date: asset?.creationDate ?? photo.capturedAt ?? metadata?.date,
            location: location, storage: storage, metadata: metadata
        )
    }

    /// 图库已提供的体积可以直接使用。视频的位置与预览所用的那份资源一致。
    private static func resolveStorage(for photo: PhotoItem) async -> AssetStorageInfo? {
        guard let identifier = photo.assetIdentifier else {
            return photo.byteSize > 0 ? AssetStorageInfo(byteSize: photo.byteSize, isInCloud: false) : nil
        }
        var info = photo.byteSize > 0
            ? AssetStorageInfo(byteSize: photo.byteSize, isInCloud: photo.isInCloud)
            : await AssetStorage.info(forAssetIdentifier: identifier)
        if photo.isVideo, let current = info {
            let inCloud = await AssetStorage.isCurrentMediaInCloud(forAssetIdentifier: identifier)
            info = AssetStorageInfo(byteSize: current.byteSize, isInCloud: inCloud)
        }
        return info
    }
}

/// 点按只记录展示意图，资料读取由当前卡片的任务负责。
struct OrganizePhotoInfoPresentation {
    private(set) var prepared: OrganizePhotoInfo?
    private(set) var requestedPhotoID: String?
    var presented: OrganizePhotoInfo?

    mutating func request(for identifier: String) {
        if let prepared, prepared.id == identifier {
            presented = prepared
        } else {
            requestedPhotoID = identifier
        }
    }

    mutating func finish(_ info: OrganizePhotoInfo) {
        prepared = info
        if requestedPhotoID == info.id {
            requestedPhotoID = nil
            presented = info
        }
    }

    mutating func reset(for identifier: String?) {
        if prepared?.id != identifier { prepared = nil }
        if presented?.id != identifier { presented = nil }
        if requestedPhotoID != identifier { requestedPhotoID = nil }
    }

    mutating func cancelRequest() {
        requestedPhotoID = nil
    }
}

struct OrganizePhotoInfoSheet: View {
    private struct InfoRow: Identifiable {
        let label: String
        let value: String
        var id: String { label }
    }

    let info: OrganizePhotoInfo

    @Environment(\.dismiss) private var dismiss

    private var rows: [InfoRow] {
        let photo = info.photo
        let metadata = info.metadata
        let dateStyle = Date.FormatStyle(date: .abbreviated, time: .shortened).locale(L10n.locale)
        let values: [(String, String?)] = [
            ("拍摄时间", info.date?.formatted(dateStyle)),
            ("相机", metadata?.camera),
            ("镜头", metadata?.lens),
            ("焦距", metadata?.focalLength.map { "\(decimal($0, digits: 1)) mm" }),
            ("光圈", metadata?.aperture.map { "ƒ/\(decimal($0, digits: 2))" }),
            ("快门速度", metadata?.exposureTime.map(shutterSpeed)),
            ("ISO", metadata?.iso.map { decimal($0, digits: 0) }),
            ("时长", photo.isVideo && photo.duration > 0 ? photo.durationText : nil),
            ("分辨率", photo.pixelWidth > 0 && photo.pixelHeight > 0 ? photo.resolutionText : nil),
            ("文件大小", info.storage.flatMap { $0.byteSize > 0 ? ByteSizeText.full($0.byteSize) : nil }),
            ("存储位置", info.storage.map { $0.isInCloud ? "iCloud" : L10n.text("本机") }),
            ("拍摄位置", info.location.map { "\(decimal($0.latitude, digits: 4))° / \(decimal($0.longitude, digits: 4))°" })
        ]
        return values.compactMap { label, value in value.map { InfoRow(label: label, value: $0) } }
    }

    var body: some View {
        let infoRows = rows

        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 12) {
                Text(L10n.text("拍摄信息"))
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(Color.tidyInk)
                    .accessibilityAddTraits(.isHeader)

                Spacer(minLength: 0)

                Button { dismiss() } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(Color.tidyInk)
                        .frame(width: 32, height: 32)
                        .background(Color.tidyElevated, in: Circle())
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(L10n.text("关闭"))
            }
            .padding(.horizontal, 20)
            .padding(.top, 16)

            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(infoRows) { row in
                        if row.id != infoRows.first?.id {
                            Rectangle().fill(Color.tidyHairline).frame(height: 1)
                        }
                        LabeledContent {
                            Text(row.value)
                                .fontWeight(.medium)
                                .foregroundStyle(Color.tidyInk)
                                .multilineTextAlignment(.trailing)
                        } label: {
                            Text(L10n.text(row.label))
                                .foregroundStyle(Color.tidyMuted)
                        }
                        .padding(.vertical, 9)
                    }

                    if let message = info.cameraStatus ?? (infoRows.isEmpty ? "暂无拍摄信息" : nil) {
                        Text(L10n.text(message))
                            .foregroundStyle(Color.tidyMuted)
                            .padding(.vertical, 12)
                    }
                }
                .font(.subheadline)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 20)
                .padding(.bottom, 16)
            }
        }
        .background(Color.tidySurface.ignoresSafeArea())
        .presentationDetents([.large])
        .presentationDragIndicator(.visible)
    }

    private func decimal(_ value: Double, digits: Int) -> String {
        value.formatted(.number.precision(.fractionLength(0...digits)).locale(L10n.locale))
    }

    private func shutterSpeed(_ seconds: Double) -> String {
        let reciprocal = (1 / seconds).rounded()
        if (2...1_000_000).contains(reciprocal), abs(seconds * reciprocal - 1) < 0.03 {
            return "1/\(Int(reciprocal)) s"
        }
        return "\(decimal(seconds, digits: 6)) s"
    }
}
