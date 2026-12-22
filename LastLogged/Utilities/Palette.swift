import SwiftUI
import UIKit

/// A color as numbers, so contrast can be worked out and tested.
struct RGB: Equatable, Sendable {
    var red: Double
    var green: Double
    var blue: Double

    static let white = RGB(red: 1, green: 1, blue: 1)
    static let black = RGB(red: 0, green: 0, blue: 0)

    init(red: Double, green: Double, blue: Double) {
        self.red = red
        self.green = green
        self.blue = blue
    }

    init(_ value: UInt32) {
        red = Double((value >> 16) & 0xFF) / 255
        green = Double((value >> 8) & 0xFF) / 255
        blue = Double(value & 0xFF) / 255
    }

    init?(hex: String) {
        let digits = hex.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "#", with: "")
        guard digits.count == 6, let value = UInt32(digits, radix: 16) else { return nil }
        self.init(value)
    }

    /// As WCAG defines it.
    var luminance: Double {
        func linear(_ part: Double) -> Double {
            part <= 0.03928 ? part / 12.92 : pow((part + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * linear(red) + 0.7152 * linear(green) + 0.0722 * linear(blue)
    }

    /// From 1 to 21.
    func contrast(with other: RGB) -> Double {
        let pair = [luminance, other.luminance].sorted()
        return (pair[1] + 0.05) / (pair[0] + 0.05)
    }

    func mixed(with other: RGB, amount: Double) -> RGB {
        RGB(
            red: red + (other.red - red) * amount,
            green: green + (other.green - green) * amount,
            blue: blue + (other.blue - blue) * amount
        )
    }

    /// This color moved towards black or white only as far as it takes to be read.
    func readable(on background: RGB, ratio: Double = 4.5) -> RGB {
        let target = background.luminance > 0.18 ? RGB.black : .white
        for step in 0...20 {
            let candidate = mixed(with: target, amount: Double(step) / 20)
            if candidate.contrast(with: background) >= ratio { return candidate }
        }
        return target
    }

    var uiColor: UIColor { UIColor(red: red, green: green, blue: blue, alpha: 1) }
}

/// A color with a version for each appearance.
struct AdaptiveColor: Equatable, Sendable {
    let light: RGB
    let dark: RGB

    var color: Color {
        let light = light, dark = dark
        return Color(uiColor: UIColor { $0.userInterfaceStyle == .dark ? dark.uiColor : light.uiColor })
    }
}

enum Palette {
    /// What rows sit on, in an inset grouped list.
    static let row = AdaptiveColor(light: .white, dark: RGB(0x1C1C1E))
    /// What the list itself sits on.
    static let background = AdaptiveColor(light: RGB(0xF2F2F7), dark: .black)

    /// The brand teal #1A8A7A, a shade deeper in light mode: white on the original is only
    /// 4.2:1. The same pair as Android and as the AccentColor asset.
    static let brand = AdaptiveColor(light: RGB(0x137465), dark: RGB(0x5CC9B8))

    static func urgency(_ level: UrgencyLevel) -> AdaptiveColor {
        switch level {
        case .onSchedule: return AdaptiveColor(light: RGB(0x1B6B3A), dark: RGB(0x7FD6A2))
        case .approaching: return AdaptiveColor(light: RGB(0x7A5200), dark: RGB(0xF2C063))
        case .overdue: return AdaptiveColor(light: RGB(0xB3261E), dark: RGB(0xFFB4AB))
        case .neutral: return AdaptiveColor(light: RGB(0x5A6461), dark: RGB(0xAEB8B5))
        }
    }

    // MARK: - Categories

    /// The first six are the starter categories'. The same choices as Android.
    static let categoryChoices = [
        "#4A90D9", "#E74C3C", "#F39C12", "#9B59B6", "#2ECC71", "#1ABC9C", "#1A8A7A", "#E0699F", "#7F8C8D", "#8D6E4A",
    ]
    static let defaultCategory = "#1A8A7A"

    /// A pale wash of the category's color, and that color deep enough to read on it.
    static func tile(hex: String?) -> (fill: AdaptiveColor, symbol: AdaptiveColor) {
        let base = hex.flatMap(RGB.init(hex:)) ?? RGB(0x7F8C8D)
        let fill = AdaptiveColor(
            light: base.mixed(with: row.light, amount: 0.82), dark: base.mixed(with: row.dark, amount: 0.72)
        )
        return (fill, AdaptiveColor(light: base.readable(on: fill.light), dark: base.readable(on: fill.dark)))
    }

    /// The category's color for a heading on the list's background.
    static func heading(hex: String?) -> AdaptiveColor {
        let base = hex.flatMap(RGB.init(hex:)) ?? RGB(0x7F8C8D)
        return AdaptiveColor(light: base.readable(on: background.light), dark: base.readable(on: background.dark))
    }
}

extension UrgencyLevel {
    var color: Color { Palette.urgency(self).color }
}
