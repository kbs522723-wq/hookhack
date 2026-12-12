import Foundation

public enum SkeletonPresentation: Equatable, Sendable {
    // 読み込み完了時刻がまだ分からない間は、残り秒数も未定。
    case skeleton(remaining: TimeInterval?)
    case content
}

public enum SkeletonPolicy: Sendable {
    public static let minimumVisible: TimeInterval = 0.28

    public static func presentation(isFirstOpen: Bool, openedAt: Date, loadedAt: Date?,
                                    now: Date) -> SkeletonPresentation {
        guard isFirstOpen else { return .content }
        guard let loadedAt else { return .skeleton(remaining: nil) }
        let revealAt = max(openedAt.addingTimeInterval(minimumVisible), loadedAt)
        let remaining = revealAt.timeIntervalSince(now)
        return remaining > 0 ? .skeleton(remaining: remaining) : .content
    }
}
