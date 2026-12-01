import AppKit
import ClarifyDomain
import ImageIO
import SwiftUI

// MARK: - Backward-Compatible ThemeStyle Facade

public struct ThemeStyle {
    public static let cardBackground = Palette.white08
    public static let accentColor = Palette.storageMapPink

    /// A count of items in the interface's language, in the singular for one.
    public static func itemCount(_ count: Int) -> String {
        count == 1 ? String(localized: "1 item") : String(localized: "\(count) items")
    }

    public static func formatBytes(_ bytes: Int64) -> String {
        if bytes <= 0 { return "0 KB" }
        let gb = Double(bytes) / 1_000_000_000.0
        if gb >= 1.0 {
            let formatted = String(format: "%.1f", gb)
            let clean = formatted.hasSuffix(".0") ? String(formatted.dropLast(2)) : formatted
            return "\(clean) GB"
        }
        let mb = Double(bytes) / 1_000_000.0
        if mb >= 100.0 {
            return String(format: "%.0f MB", mb)
        }
        if mb >= 1.0 {
            let formatted = String(format: "%.1f", mb)
            let clean = formatted.hasSuffix(".0") ? String(formatted.dropLast(2)) : formatted
            return "\(clean) MB"
        }
        let kb = max(1.0, Double(bytes) / 1_000.0)
        if kb < 100.0 {
            let formatted = String(format: "%.1f", kb)
            let clean = formatted.hasSuffix(".0") ? String(formatted.dropLast(2)) : formatted
            return "\(clean) KB"
        }
        return String(format: "%.0f KB", kb)
    }
}
