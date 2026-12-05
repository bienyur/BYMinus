import Combine
import Foundation

/// Successful free encodes count across sessions, even if the original is kept after comparison.
@MainActor
final class VideoCompressionQuota: ObservableObject {
    nonisolated static let freeLimit = 3
    private static let storageKey = "tidyAlbum.quota.compressedVideoCount"

    @Published private(set) var usedCount: Int
    @Published private var reservations: [UUID: Int] = [:]
    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        usedCount = min(Self.freeLimit, max(0, defaults.integer(forKey: Self.storageKey)))
    }

    var remainingCount: Int {
        max(0, Self.freeLimit - usedCount - reservations.values.reduce(0, +))
    }

    /// Reserve before starting work so overlapping batches share the same three slots.
    func reserve(_ count: Int) -> UUID? {
        guard count > 0, count <= remainingCount else { return nil }
        let identifier = UUID()
        reservations[identifier] = count
        return identifier
    }

    @discardableResult
    func recordSuccessfulCompression(for reservation: UUID) -> Bool {
        guard let remaining = reservations[reservation], remaining > 0,
              usedCount < Self.freeLimit else { return false }
        reservations[reservation] = remaining - 1
        usedCount += 1
        defaults.set(usedCount, forKey: Self.storageKey)
        return true
    }

    /// Failed or cancelled encodes return their unused slots; completed encodes stay counted.
    func release(_ reservation: UUID) {
        reservations.removeValue(forKey: reservation)
    }

    #if DEBUG
    func reset() {
        usedCount = 0
        defaults.removeObject(forKey: Self.storageKey)
    }
    #endif
}
