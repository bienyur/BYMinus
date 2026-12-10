import Foundation

/// 存档保留全部决定；当前进度只统计仍然可见的照片。
struct PhotoDecisionState: Equatable {
    let kept: Set<String>
    let pending: Set<String>

    var reviewedCount: Int { kept.union(pending).count }

    /// nil 表示无法确认完整图库，不能把无权访问的照片当成已删除。
    func reconciled(existingIdentifiers: Set<String>?) -> Self {
        guard let existingIdentifiers else { return self }
        return visible(in: existingIdentifiers)
    }

    func visible(in identifiers: Set<String>) -> Self {
        Self(kept: kept.intersection(identifiers), pending: pending.intersection(identifiers))
    }
}
