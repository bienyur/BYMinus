// swiftc TidyAlbum/PhotoDecisionState.swift tests/PhotoDecisionStateTests.swift -o /tmp/minus-decision-tests
import Foundation

@main
enum PhotoDecisionStateTests {
    static func main() {
        let saved = PhotoDecisionState(kept: ["kept-a", "kept-b", "hidden"], pending: ["pending-a", "pending-b"])
        // 完整权限改成部分权限、缩小选择、清空选择，都不能覆盖存档中的决定。
        var stored = saved
        for visibleIDs: Set<String> in [["kept-a", "pending-a", "new"], ["pending-a"], [], ["kept-b"]] {
            stored = stored.reconciled(existingIdentifiers: nil)
            precondition(stored == saved)
            let visible = stored.visible(in: visibleIDs)
            precondition(visible.reviewedCount <= visibleIDs.count)
            precondition(visible.kept == saved.kept.intersection(visibleIDs))
            precondition(visible.pending == saved.pending.intersection(visibleIDs))
        }

        // 恢复访问后，保留和待删除状态都能恢复，不会重新进入未整理队列。
        let restoredIDs = saved.kept.union(saved.pending).union(["new"])
        precondition(stored.visible(in: restoredIDs) == saved)
        precondition(stored.reconciled(existingIdentifiers: restoredIDs) == saved)

        // 只有完整权限确认不存在的记录才清理；仍存在的隐藏照片也保留。
        let existing: Set<String> = ["kept-a", "hidden", "pending-b"]
        let reconciled = stored.reconciled(existingIdentifiers: existing)
        precondition(reconciled == PhotoDecisionState(kept: ["kept-a", "hidden"], pending: ["pending-b"]))
        precondition(reconciled.visible(in: ["kept-a", "pending-b"]).reviewedCount == 2)
        precondition(stored.reconciled(existingIdentifiers: []).reviewedCount == 0)
        precondition(stored.visible(in: []).reviewedCount == 0)

        // 旧存档即使有重复状态，整体进度也不能重复计数。
        precondition(PhotoDecisionState(kept: ["same"], pending: ["same"]).reviewedCount == 1)
        print("PASS: limited/denied access preserves decisions, visible progress stays bounded, reauthorization restores decisions, full access prunes missing assets")
    }
}
