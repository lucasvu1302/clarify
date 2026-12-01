import CoreGraphics

/// The sizes of Checkup's five-card grid, three cards over two: while a scan runs, the scanning card's row is the
/// taller and that card the wider; the grid is at least 320 points high and 300 wide.
struct CheckupBentoLayout {
    static let spacing: CGFloat = 14

    let topRowHeight: CGFloat
    let bottomRowHeight: CGFloat
    let activeTopWidth: CGFloat
    let inactiveTopWidth: CGFloat
    let equalTopWidth: CGFloat
    let activeBottomWidth: CGFloat
    let inactiveBottomWidth: CGFloat
    let equalBottomWidth: CGFloat

    init(size: CGSize, isScanning: Bool, topRowHasActive: Bool) {
        let spacing = Self.spacing
        let totalH = max(320, size.height)
        topRowHeight =
            isScanning
            ? (topRowHasActive ? round(totalH * 0.675) : round(totalH * 0.42))
            : round(totalH * 0.54)
        bottomRowHeight = max(120, totalH - topRowHeight - spacing)

        let availTopW = max(300, size.width - spacing * 2)
        activeTopWidth = round(availTopW * 0.545)
        inactiveTopWidth = floor((availTopW - activeTopWidth) * 0.5)
        equalTopWidth = floor(availTopW / 3.0)

        let availBotW = max(300, size.width - spacing)
        activeBottomWidth = round(availBotW * 0.58)
        inactiveBottomWidth = availBotW - activeBottomWidth
        equalBottomWidth = floor(availBotW * 0.5)
    }

    /// A top-row card's width: the scanning card's, another's in a row that has it, or an equal share.
    func topWidth(isCurrent: Bool, rowHasActive: Bool) -> CGFloat {
        rowHasActive ? (isCurrent ? activeTopWidth : inactiveTopWidth) : equalTopWidth
    }

    /// A bottom-row card's width: the scanning card's, another's in a row that has it, or an equal share.
    func bottomWidth(isCurrent: Bool, rowHasActive: Bool) -> CGFloat {
        rowHasActive ? (isCurrent ? activeBottomWidth : inactiveBottomWidth) : equalBottomWidth
    }
}
