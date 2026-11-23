//
//  Theme.swift
//  SolisMonitor
//
//  Colours sampled from the reference screenshot, the reference screen's coordinate
//  system, and number formatting.
//

import SwiftUI

/// The reference program draws on a fixed 640 × 512 screen. The app keeps that screen's
/// proportions rather than stretching to fill the phone: everything is placed in these
/// units and multiplied by one uniform scale.
enum ReferenceScreen {
    static let width: CGFloat = 640
    static let height: CGFloat = 512
    /// Text size on the reference screen, in its own units.
    static let fontSize: CGFloat = 20
    /// Gap between the corner texts and the screen edge.
    static let edgeMargin: CGFloat = 6
    /// Height of the strips holding the corner texts.
    static let topStrip: CGFloat = 40
    static let bottomStrip: CGFloat = 34

    /// The largest scale at which the screen fits in `size`.
    static func scale(toFit size: CGSize) -> CGFloat {
        max(0.1, min(size.width / width, size.height / height))
    }
}

enum Palette {
    // Flow lines. Each line keeps its colour; only the direction of the moving dashes changes.
    static let solar   = Color(.sRGB, red: 1.0, green: 1.0, blue: 0.0)                       // #FFFF00
    static let battery = Color(.sRGB, red: 0x52 / 255.0, green: 0x52 / 255.0, blue: 1.0)     // #5252FF
    static let grid    = Color(.sRGB, red: 1.0, green: 0x20 / 255.0, blue: 0x20 / 255.0)     // #FF2020
    static let house   = Color(.sRGB, red: 0.0, green: 1.0, blue: 0.0)                       // #00FF00

    static let chevron = Color(white: 0.6)
    static let secondaryText = Color(white: 0.6)
    static let amber = Color(.sRGB, red: 1.0, green: 0.75, blue: 0.0)
    static let ok = house
    static let error = grid
    static let demo = Color.cyan

    /// Battery fill: green normally, amber below 30 %, red below 15 %.
    static func batteryFill(soc: Double?) -> Color {
        guard let soc else { return house }
        if soc < 15 { return grid }
        if soc < 30 { return amber }
        return house
    }
}

/// Number formatting matching the reference screen: "1365 W", "242.0 V", "49.92 Hz",
/// "33.6°C", "97%". Missing values are shown as "—", never as 0.
enum Format {
    static let missing = "—"

    /// Whole watts, no sign (direction is shown by the moving dashes), no thousands separator.
    static func watts(_ value: Double?) -> String {
        guard let value, value.isFinite else { return missing }
        return "\(Int(abs(value).rounded())) W"
    }

    static func volts(_ value: Double?) -> String { fixed(value, digits: 1, unit: " V") }
    static func amps(_ value: Double?) -> String { fixed(value, digits: 1, unit: " A") }
    static func hertz(_ value: Double?) -> String { fixed(value, digits: 2, unit: " Hz") }
    static func celsius(_ value: Double?) -> String { fixed(value, digits: 1, unit: "°C") }
    static func kWh(_ value: Double?) -> String { fixed(value, digits: 1, unit: " kWh") }

    static func percent(_ value: Double?) -> String {
        guard let value, value.isFinite else { return missing }
        return "\(Int(value.rounded()))%"
    }

    /// "1 sec", "5 secs", "3 mins".
    static func age(seconds: Int) -> String {
        if seconds < 120 { return seconds == 1 ? "1 sec" : "\(seconds) secs" }
        return "\(seconds / 60) mins"
    }

    static func fixed(_ value: Double?, digits: Int, unit: String) -> String {
        guard let value, value.isFinite else { return missing }
        let factor = pow(10, Double(digits))
        var rounded = (value * factor).rounded() / factor
        if rounded == 0 { rounded = 0 }   // avoid "-0.0"
        return String(format: "%.\(digits)f", rounded) + unit
    }
}
