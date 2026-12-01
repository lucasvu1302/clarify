import AppKit
import ClarifyDomain
import ImageIO
import SwiftUI

// MARK: - Exact Extracted ColorPalette from Clarify Clarify ClarifyDesignSystem

public enum Palette {
    /// The red, green and blue of `value`, written 0xRRGGBB, each from 0 to 1.
    static func components(hex value: UInt32) -> (red: Double, green: Double, blue: Double) {
        (Double((value >> 16) & 0xFF) / 255.0, Double((value >> 8) & 0xFF) / 255.0, Double(value & 0xFF) / 255.0)
    }

    public static func hex(_ value: UInt32, alpha: Double = 1.0) -> Color {
        let rgb = components(hex: value)
        return Color(.sRGB, red: rgb.red, green: rgb.green, blue: rgb.blue, opacity: alpha)
    }

    public static func nsColor(hex value: UInt32, alpha: CGFloat = 1.0) -> NSColor {
        let rgb = components(hex: value)
        return NSColor(srgbRed: CGFloat(rgb.red), green: CGFloat(rgb.green), blue: CGFloat(rgb.blue), alpha: alpha)
    }

    // Pink tokens
    public static let pink1 = hex(0xCC31B2)

    // Storage Map tokens
    public static let storageMapPink = hex(0xFF38DE)

    // Yellow & Green tokens
    public static let yellow1 = hex(0xFFD02C)
    public static let green1 = hex(0x6DFF73)

    // White opacity ramp (ClarifyPalette.white0_*)
    public static let white05 = Color.white.opacity(0.05)
    public static let white06 = Color.white.opacity(0.06)
    public static let white07 = Color.white.opacity(0.07)
    public static let white08 = Color.white.opacity(0.08)
    public static let white10 = Color.white.opacity(0.10)
    public static let white12 = Color.white.opacity(0.12)
    public static let white15 = Color.white.opacity(0.15)
    public static let white16 = Color.white.opacity(0.16)
    public static let white18 = Color.white.opacity(0.18)
    public static let white20 = Color.white.opacity(0.20)
    public static let white25 = Color.white.opacity(0.25)
    public static let white30 = Color.white.opacity(0.30)
    public static let white40 = Color.white.opacity(0.40)
    public static let white60 = Color.white.opacity(0.60)
    public static let white72 = Color.white.opacity(0.72)
    public static let white75 = Color.white.opacity(0.75)
    public static let white90 = Color.white.opacity(0.90)
    public static let white92Header = Color.white.opacity(0.92)

    // Black opacity ramp (ClarifyPalette.black0_*)
    public static let black30 = Color.black.opacity(0.30)
}

extension Palette {
    /// White's contrast ratio with `color`, by WCAG's relative luminance.
    static func contrastWithWhite(_ color: Color) -> Double {
        contrastWithWhite(NSColor(color).usingColorSpace(.sRGB) ?? .black)
    }

    static func contrastWithWhite(_ ns: NSColor) -> Double {
        func linear(_ c: CGFloat) -> Double {
            let v = Double(c)
            return v <= 0.03928 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4)
        }
        let luminance =
            0.2126 * linear(ns.redComponent) + 0.7152 * linear(ns.greenComponent)
            + 0.0722 * linear(ns.blueComponent)
        return 1.05 / (luminance + 0.05)
    }

    /// `color`, darkened just enough that white text on it reads at 4.5:1 (WCAG AA), as on the action capsule's pill
    /// and the managers' action buttons (DS12, UF11).
    static func legibleFill(behindWhiteText color: Color) -> Color {
        Color(nsColor: legibleFill(behindWhiteText: NSColor(color)))
    }

    static func legibleFill(behindWhiteText color: NSColor) -> NSColor {
        guard let srgb = color.usingColorSpace(.sRGB) else { return color }
        var candidate = srgb
        var factor: CGFloat = 1
        while contrastWithWhite(candidate) < 4.5 && factor > 0.05 {
            factor -= 0.02
            candidate = NSColor(
                srgbRed: srgb.redComponent * factor, green: srgb.greenComponent * factor,
                blue: srgb.blueComponent * factor, alpha: srgb.alphaComponent)
        }
        return candidate
    }
}
