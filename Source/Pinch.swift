import CoreGraphics

/// A mark requires a fresh open hand and two closed samples. A held pinch,
/// including one held past the display timeout, cannot produce another mark.
struct Pinch {
    private var openCount = 0
    private var closedCount = 0
    private var anchor: CGPoint?
    var isArmed: Bool { anchor != nil }

    mutating func update(gap: CGFloat?, aim: CGPoint) -> CGPoint? {
        guard let gap, gap.isFinite else {
            self = Pinch()
            return nil
        }
        if gap >= 0.72 {
            closedCount = 0
            openCount = min(3, openCount + 1)
            if openCount == 3 || isArmed { anchor = aim }
            return nil
        }
        openCount = 0
        guard let anchor else { return nil }
        closedCount = gap <= 0.32 ? closedCount + 1 : 0
        guard closedCount == 2 else { return nil }
        self = Pinch()
        return anchor
    }
}
