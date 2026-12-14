import SwiftUI
import UIKit

// Adaptive native design tokens shared by all Pulse screens.
// A colour keeps one meaning everywhere: strain blue, recovery green/yellow/red,
// sleep violet, heart rate red, calories amber.

extension Color {
    init(hex: UInt32, opacity: Double = 1) {
        self.init(.sRGB,
                  red: Double((hex >> 16) & 0xFF) / 255,
                  green: Double((hex >> 8) & 0xFF) / 255,
                  blue: Double(hex & 0xFF) / 255,
                  opacity: opacity)
    }
}

/// Pulse is dark-first: deep near-black surfaces so the coloured scores carry the screen.
enum Palette {
    static let background = Color(hex: 0x05070A)
    static let card = Color(hex: 0x0F1318)
    static let raised = Color(hex: 0x181D24)
    static let track = Color.white.opacity(0.07)
    static let hairline = Color.white.opacity(0.07)
    static let border = Color.white.opacity(0.12)

    static let text = Color(hex: 0xF4F6F8)
    static let secondary = Color(hex: 0xA3ACB7)
    static let muted = Color(hex: 0x6E7884)
    static let onAccent = Color.black

    static let strain = Color(hex: 0x2E9BFF)
    static let strainEnd = Color(hex: 0x00E0FF)
    static let green = Color(hex: 0x1FE07A)
    static let yellow = Color(hex: 0xFFD23F)
    static let orange = Color(hex: 0xFF9F0A)
    static let red = Color(hex: 0xFF3B5C)
    static let heart = Color(hex: 0xFF3B5C)
    static let calories = Color(hex: 0xFF9F0A)
    static let restingCalories = Color(hex: 0xFF9F0A).opacity(0.45)

    static let sleep = Color(hex: 0x8B7CFF)
    static let sleepEnd = Color(hex: 0xC26BFF)
    static let rem = Color(hex: 0xC26BFF)
    static let deep = Color(hex: 0x5B4BFF)
    static let awake = Color(hex: 0x6E7884)

    static let zone1 = Color(hex: 0x2E9BFF)
    static let zone2 = Color(hex: 0x1FE07A)
    static let zone3 = Color(hex: 0xFFD23F)
    static let zone4 = Color(hex: 0xFF9F0A)
    static let zone5 = Color(hex: 0xFF3B5C)

    /// The ring's second stop: each score sweeps from its colour into a lighter neighbour.
    static func sweepEnd(for color: Color) -> Color {
        if color == strain { return strainEnd }
        if color == sleep { return sleepEnd }
        if color == green { return Color(hex: 0x9BFF5C) }
        if color == yellow { return Color(hex: 0xFFF27A) }
        if color == red { return Color(hex: 0xFF7A59) }
        return color.opacity(0.75)
    }
}

enum Typo {
    /// Scalable system numerals for health metrics and durations.
    static func number(_ size: CGFloat) -> Font {
        .system(size: UIFontMetrics(forTextStyle: .title1).scaledValue(for: size), weight: .bold, design: .rounded).monospacedDigit()
    }
    /// Scalable section and control labels.
    static func label(_ size: CGFloat = 12, weight: Font.Weight = .semibold) -> Font {
        .system(size: UIFontMetrics(forTextStyle: .subheadline).scaledValue(for: size), weight: weight)
    }
    static func body(_ size: CGFloat = 14, weight: Font.Weight = .regular) -> Font {
        .system(size: UIFontMetrics(forTextStyle: .body).scaledValue(for: size), weight: weight)
    }
}

extension View {
    /// Semantic section heading. Tracking is retained in the API for source compatibility.
    func sectionLabel(size: CGFloat = 12, color: Color = Palette.muted, tracking: CGFloat = 1.6) -> some View {
        self.font(Typo.label(max(size, 13),weight: .semibold)).foregroundStyle(color)
    }
}

enum Format {
    /// 1450 -> "24:10"; 3725 -> "1:02:05"
    static func clock(_ seconds: TimeInterval) -> String {
        let total = max(0, Int(seconds.rounded()))
        let h = total / 3600, m = (total % 3600) / 60, s = total % 60
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, s) : String(format: "%d:%02d", m, s)
    }
    /// 27720 -> "7h 42m"
    static func hoursMinutes(_ seconds: TimeInterval) -> String {
        let total = max(0, Int((seconds / 60).rounded()))
        let h = total / 60, m = total % 60
        if h == 0 { return "\(m)m" }
        return String(format: "%dh %02dm", h, m)
    }
    /// 27720 -> "7:42"
    static func hoursColonMinutes(_ seconds: TimeInterval) -> String {
        let total = max(0, Int((seconds / 60).rounded()))
        return String(format: "%d:%02d", total / 60, total % 60)
    }
    /// Short minutes text for time in zone: "1h 12m", "38 min", "2 min", "<1 min"
    static func zoneTime(_ seconds: TimeInterval) -> String {
        if seconds < 30 { return seconds <= 0 ? "0 min" : "<1 min" }
        let minutes = Int((seconds / 60).rounded())
        if minutes >= 60 { return "\(minutes / 60)h \(minutes % 60)m" }
        return "\(minutes) min"
    }
    static func time(_ date: Date) -> String { date.formatted(date: .omitted, time: .shortened) }
    static func kcal(_ value: Double) -> String { value.formatted(.number.precision(.fractionLength(0))) }
}
