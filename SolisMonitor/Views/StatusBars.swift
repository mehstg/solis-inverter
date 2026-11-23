//
//  StatusBars.swift
//  SolisMonitor
//
//  The texts in the corners of the reference screen: serial number top left; connection
//  dot, seconds since the last read and settings top right; inverter status bottom left;
//  inverter temperature bottom right.
//

import SwiftUI

/// Top strip of the screen. The left and right texts stay clear of the solar panel
/// (x 250–371 on the reference screen).
struct TopCorners: View {
    let inverter: SolisInverter
    let scale: CGFloat
    let onSettings: () -> Void

    var body: some View {
        HStack(spacing: 8 * scale) {
            Text(identity)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
                .frame(maxWidth: 236 * scale, alignment: .leading)
            Spacer(minLength: 0)
            TimelineView(.periodic(from: .now, by: 1)) { context in
                let age = ageSeconds(at: context.date)
                HStack(spacing: 7 * scale) {
                    Circle()
                        .fill(inverter.linkState.dotColor)
                        .frame(width: 11 * scale, height: 11 * scale)
                    Text(age.map(Format.age(seconds:)) ?? Format.missing)
                        .foregroundStyle(isStale(age) ? Palette.amber : .white)
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(accessibilityAge(age))
            }
            Button(action: onSettings) {
                Image(systemName: "gearshape")
                    .font(.system(size: 22 * scale))
                    // A comfortable touch target even though the icon is small.
                    .frame(width: 40, height: 40)
                    .contentShape(Rectangle())
            }
            .foregroundStyle(.white)
            .padding(.trailing, -12)
            .accessibilityLabel("Settings")
        }
        .font(.system(size: ReferenceScreen.fontSize * scale))
        .monospacedDigit()
        .padding(.horizontal, ReferenceScreen.edgeMargin * scale)
        .frame(height: ReferenceScreen.topStrip * scale)
    }

    /// Serial number when we have it; otherwise the address being polled.
    private var identity: String {
        if let serial = inverter.snapshot?.serialNumber { return serial }
        return inverter.settings.demoMode ? DemoDataGenerator.serialNumber : inverter.settings.host
    }

    private func ageSeconds(at date: Date) -> Int? {
        inverter.lastSuccessfulRead.map { max(0, Int(date.timeIntervalSince($0))) }
    }

    private func isStale(_ age: Int?) -> Bool {
        guard let age else { return false }
        return Double(age) > max(3 * inverter.settings.pollInterval, 15)
    }

    private func accessibilityAge(_ age: Int?) -> String {
        let state = inverter.linkState.shortDescription
        guard let age else { return "No data yet, \(state)" }
        return "Last read \(age) seconds ago, \(state)"
    }
}

/// A line under the screen whenever things aren't simply "connected".
struct StatusBanner: View {
    let inverter: SolisInverter

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            if let message = message(at: context.date) {
                Text(message.text)
                    .font(.footnote)
                    .foregroundStyle(message.color)
                    .lineLimit(2)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: .infinity)
            }
        }
    }

    private func message(at now: Date) -> (text: String, color: Color)? {
        let settings = inverter.settings
        switch inverter.linkState {
        case .idle, .connected:
            return nil
        case .demo:
            return ("Demo mode: simulated data", Palette.secondaryText)
        case .connecting:
            return ("Connecting to \(settings.host):\(settings.port)…", Palette.secondaryText)
        case .partial(let detail):
            return ("Some registers unavailable: \(detail)", Palette.amber)
        case .retrying(let message, let attempt, let retryAt):
            let seconds = max(0, Int(retryAt.timeIntervalSince(now).rounded(.up)))
            let when = seconds > 0 ? "retrying in \(seconds) s" : "retrying…"
            return ("\(message) (\(when))", attempt >= 3 ? Palette.error : Palette.amber)
        case .misconfigured(let message):
            return ("\(message). Check Settings.", Palette.error)
        }
    }
}

/// Bottom strip of the screen. Each text stays clear of the house (x 270–370).
struct BottomCorners: View {
    let snapshot: InverterSnapshot?
    let scale: CGFloat

    var body: some View {
        HStack(spacing: 0) {
            Text("Inverter status: \(snapshot?.statusText ?? Format.missing)")
                .foregroundStyle(snapshot?.statusIsFault == true ? Palette.error : .white)
                .frame(maxWidth: 256 * scale, alignment: .leading)
            Spacer(minLength: 0)
            Text("Inverter temp: \(Format.celsius(snapshot?[.inverterTemperature]))")
                .frame(maxWidth: 256 * scale, alignment: .trailing)
        }
        .lineLimit(1)
        .minimumScaleFactor(0.6)
        .font(.system(size: ReferenceScreen.fontSize * scale))
        .monospacedDigit()
        .padding(.horizontal, ReferenceScreen.edgeMargin * scale)
        .frame(height: ReferenceScreen.bottomStrip * scale)
    }
}

extension SolisInverter.LinkState {
    var dotColor: Color {
        switch self {
        case .idle: Palette.secondaryText
        case .demo: Palette.demo
        case .connected: Palette.ok
        case .connecting, .partial: Palette.amber
        case .retrying(_, let attempt, _): attempt >= 3 ? Palette.error : Palette.amber
        case .misconfigured: Palette.error
        }
    }

    var shortDescription: String {
        switch self {
        case .idle: "paused"
        case .demo: "demo mode"
        case .connecting: "connecting"
        case .connected: "connected"
        case .partial: "connected, some registers unavailable"
        case .retrying(let message, _, _): "retrying: \(message)"
        case .misconfigured(let message): message
        }
    }
}
