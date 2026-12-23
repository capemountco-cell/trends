import SwiftUI
import UIKit
import ForecastCore

/// Omegle's black-and-white capsule language in dark mode; Forecast's own near-white baseline in light mode.
enum Theme {
    static let canvas = dynamic(0xF7F7F7, 0x000000)
    static let card = dynamic(0xFFFFFF, 0x0D0D0D)
    static let field = dynamic(0xF2F2F2, 0x1A1A1A)
    static let border = dynamic(0xE2E2E2, 0x2A2A2A)
    static let ink = dynamic(0x0D0D0D, 0xFFFFFF)
    static let inkSecondary = dynamic(0x5C5C5C, 0xA6A6A6)
    static let onInk = dynamic(0xFFFFFF, 0x000000)
    static let green = dynamic(0x007A39, 0x3CC47C)
    static let purple = dynamic(0x7A4DB0, 0xB794E0)
    static let danger = dynamic(0xB3261E, 0xFF8A80)
    static let warningFill = dynamic(0xFFF4DE, 0x2A2008)

    static let cardRadius: CGFloat = 24
    static let hit: CGFloat = 44
    static let exportBackground = rgb(0xF9F9F9)

    static func rgb(_ v: UInt32) -> Color {
        Color(.sRGB, red: Double(v >> 16 & 255) / 255, green: Double(v >> 8 & 255) / 255, blue: Double(v & 255) / 255)
    }
    static func dynamic(_ light: UInt32, _ dark: UInt32) -> Color {
        Color(uiColor: UIColor { UIColor(rgb($0.userInterfaceStyle == .dark ? dark : light)) })
    }

    /// Chart hues, each step checked for colorblind separation against its own background.
    private static let series: [String: (light: UInt32, dark: UInt32)] = [
        "green": (0x009445, 0x1FA35C), "purple": (0x8A5CC0, 0x9970C8), "orange": (0xD9742B, 0xD9742B),
        "blue": (0x2F6FDB, 0x4A84E0), "pink": (0xD0487A, 0xD65C85), "amber": (0xC98A00, 0xBC8400),
        "ink": (0x1A1A1A, 0xF2F2F2), "gray": (0x8A8A8A, 0x8A8A8A),
    ]
    static func seriesColor(_ slot: String, dark: Bool) -> Color {
        if let c = series[slot] { return rgb(dark ? c.dark : c.light) }
        if slot.hasPrefix("#"), let v = UInt32(slot.dropFirst(), radix: 16) { return rgb(v) }
        return rgb(0x8A8A8A)
    }
    static func hex(_ color: Color) -> String {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        UIColor(color).getRed(&r, green: &g, blue: &b, alpha: &a)
        func byte(_ v: CGFloat) -> Int { Int((min(max(v, 0), 1) * 255).rounded()) }
        return String(format: "#%02X%02X%02X", byte(r), byte(g), byte(b))
    }
}
