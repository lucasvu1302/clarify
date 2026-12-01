import CoreGraphics

/// The menu bar panel's sizes, shared by the panel and the controller that places it under the status item.
enum MenuBarPanelMetrics {
    /// The panel's height, with or without a detail open.
    static let height: CGFloat = 708
    /// The panel's width with the main panel alone.
    static let collapsedWidth: CGFloat = 432
    /// The panel's width with a detail open beside the main panel.
    static let expandedWidth: CGFloat = 888
    /// The main panel's size.
    static let mainPanelSize = CGSize(width: 416, height: 538)
    /// A detail panel's size.
    static let detailPanelSize = CGSize(width: 448, height: 692)
    /// How far right of the status item's middle the panel's right edge sits, half the collapsed width.
    static let anchorOffset: CGFloat = 216
}
