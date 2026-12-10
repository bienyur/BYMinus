// swiftc -parse-as-library TidyAlbum/PhotoLibraryTimeIndex.swift tests/PhotoLibraryTimeIndexTests.swift -o /tmp/minus-time-index-tests
import Foundation
import Photos

private final class IndexTestAsset: PHAsset, @unchecked Sendable {
    private let identifier: String
    private let date: Date?
    init(_ identifier: String, _ date: Date?) {
        self.identifier = identifier
        self.date = date
        super.init()
    }
    override var localIdentifier: String { identifier }
    override var creationDate: Date? { date }
}

private final class IndexTestFetch: PHFetchResult<PHAsset>, @unchecked Sendable {
    let items: [PHAsset]
    init(_ items: [PHAsset]) { self.items = items; super.init() }
    override var count: Int { items.count }
    override func enumerateObjects(_ block: @escaping (PHAsset, Int, UnsafeMutablePointer<ObjCBool>) -> Void) {
        var stop: ObjCBool = false
        for (index, asset) in items.enumerated() {
            block(asset, index, &stop)
            if stop.boolValue { break }
        }
    }
}

@main
enum PhotoLibraryTimeIndexTests {
    @MainActor
    static func main() async throws {
        let calendar = Calendar.current
        let dates = [(2026, 12, 5), (2026, 12, 5), (2026, 11, 2), (2025, 1, 1)].map {
            calendar.date(from: DateComponents(year: $0.0, month: $0.1, day: $0.2))!
        }
        let assets = IndexTestFetch(dates.enumerated().map { IndexTestAsset("asset-\($0.offset)", $0.element) }
            + [IndexTestAsset("undated", nil)])
        let index = PhotoLibraryTimeIndex.build(from: assets, locale: Locale(identifier: "en"))
        precondition(index.days.map(\.count) == [2, 1, 1])
        precondition(index.months.map(\.id) == ["2026-12", "2026-11", "2025-1"])
        precondition(index.years.map(\.id) == ["2026", "2025"])
        precondition(index.months.first?.assetIdentifiers == ["asset-0", "asset-1"])
        precondition(index.monthKeys["asset-2"] == "2026-11")
        precondition(index.monthKeys["undated"] == nil)
        precondition(index.days.first?.parentID == "2026-12")
        precondition(index.months.first?.parentID == "2026")
        let japanese = PhotoLibraryTimeIndex.build(from: assets, locale: Locale(identifier: "ja"))
        precondition(japanese.months.first?.label != index.months.first?.label)
        precondition(PhotoLibraryTimeIndex.build(from: IndexTestFetch([]), locale: .current).days.isEmpty)

        // 大图库归档在后台执行时，MainActor 必须仍能响应，不访问真实照片图库。
        let manyAssets = IndexTestFetch((0..<30_000).map { index in
            IndexTestAsset("large-\(index)", dates[index % dates.count])
        })
        let started = ContinuousClock.now
        let work = Task.detached(priority: .utility) {
            PhotoLibraryTimeIndex.build(from: manyAssets, locale: Locale(identifier: "en"))
        }
        var ticks = 0
        let heartbeat = Task { @MainActor in
            while !Task.isCancelled {
                ticks += 1
                try? await Task.sleep(for: .milliseconds(5))
            }
        }
        let largeIndex = await work.value
        heartbeat.cancel()
        precondition(largeIndex.months.reduce(0) { $0 + $1.count } == 30_000)
        precondition(largeIndex.monthKeys.count == 30_000)
        precondition(ticks > 1, "Metadata work must leave MainActor responsive")
        print("PASS: archive dates/IDs/counts/locales preserved; 30,000 items indexed in \(ContinuousClock.now - started), MainActor heartbeat ticks=\(ticks)")
    }
}
