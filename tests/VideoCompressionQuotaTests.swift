// Standalone: swiftc -parse-as-library -D DEBUG TidyAlbum/VideoCompressionQuota.swift tests/VideoCompressionQuotaTests.swift -o /tmp/minus-video-quota-tests
import Foundation

@main
enum VideoCompressionQuotaTests {
    @MainActor
    static func main() {
        let defaults = MemoryDefaults()
        let quota = VideoCompressionQuota(defaults: defaults)
        precondition(quota.usedCount == 0 && quota.remainingCount == 3)
        precondition(quota.reserve(0) == nil && quota.reserve(-1) == nil && quota.reserve(4) == nil)

        // Simultaneous batches cannot each claim all three free videos.
        let first = quota.reserve(2)!
        precondition(quota.remainingCount == 1 && quota.usedCount == 0)
        precondition(quota.reserve(2) == nil)
        let second = quota.reserve(1)!
        precondition(quota.remainingCount == 0 && quota.reserve(1) == nil)

        // One successful encode remains counted; failed/cancelled slots become available again.
        precondition(quota.recordSuccessfulCompression(for: first))
        precondition(quota.usedCount == 1 && quota.remainingCount == 0)
        quota.release(first)
        quota.release(second)
        precondition(quota.usedCount == 1 && quota.remainingCount == 2)
        precondition(!quota.recordSuccessfulCompression(for: first))
        quota.release(UUID())
        precondition(quota.usedCount == 1 && quota.remainingCount == 2)

        // Closing/reopening the feature does not restore the free allowance.
        let reopened = VideoCompressionQuota(defaults: defaults)
        precondition(reopened.usedCount == 1 && reopened.remainingCount == 2)
        let last = reopened.reserve(2)!
        precondition(reopened.recordSuccessfulCompression(for: last))
        precondition(reopened.recordSuccessfulCompression(for: last))
        precondition(!reopened.recordSuccessfulCompression(for: last))
        reopened.release(last)
        precondition(reopened.usedCount == 3 && reopened.remainingCount == 0)
        precondition(reopened.reserve(1) == nil)
        let exhausted = VideoCompressionQuota(defaults: defaults)
        precondition(exhausted.usedCount == 3 && exhausted.remainingCount == 0)

        // Releasing a batch with no successes does not consume any quota.
        let fresh = VideoCompressionQuota(defaults: MemoryDefaults())
        let cancelled = fresh.reserve(3)!
        fresh.release(cancelled)
        precondition(fresh.usedCount == 0 && fresh.remainingCount == 3)

        #if DEBUG
        exhausted.reset()
        precondition(exhausted.usedCount == 0 && exhausted.remainingCount == 3)
        precondition(VideoCompressionQuota(defaults: defaults).remainingCount == 3)
        #endif
        print("PASS: cumulative three-video cap, cross-session persistence, concurrent reservations, partial failures/cancellation, duplicate completions, exhausted quota, debug reset")
    }
}

private final class MemoryDefaults: UserDefaults {
    private var values: [String: Int] = [:]
    override func integer(forKey key: String) -> Int { values[key] ?? 0 }
    override func set(_ value: Int, forKey key: String) { values[key] = value }
    override func removeObject(forKey key: String) { values.removeValue(forKey: key) }
}
