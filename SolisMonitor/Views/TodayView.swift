//
//  TodayView.swift
//  SolisMonitor
//
//  Second page (the ‹ › arrows): today's energy totals and the readings that have no
//  place on the power-flow screen. Laid out on the same 640 × 512 reference screen,
//  between the corner texts and clear of the arrows.
//

import SwiftUI

struct TodayView: View {
    let snapshot: InverterSnapshot?
    /// Points per reference-screen unit (see `ReferenceScreen`).
    let scale: CGFloat

    var body: some View {
        VStack(alignment: .leading, spacing: 22 * scale) {
            HStack(alignment: .top, spacing: 44 * scale) {
                section("Today") {
                    row("Solar", Format.kWh(snapshot?[.todayPVEnergy]), dot: Palette.solar)
                    row("Battery in", Format.kWh(snapshot?[.todayBatteryCharge]), dot: Palette.battery)
                    row("Battery out", Format.kWh(snapshot?[.todayBatteryDischarge]), dot: Palette.battery)
                    row("Grid import", Format.kWh(snapshot?[.todayGridImport]), dot: Palette.grid)
                    row("Grid export", Format.kWh(snapshot?[.todayGridExport]), dot: Palette.grid)
                    row("House", Format.kWh(snapshot?[.todayLoadEnergy]), dot: Palette.house)
                }
                VStack(alignment: .leading, spacing: 22 * scale) {
                    section("Battery") {
                        row("Charge", Format.percent(snapshot?[.batterySOC]))
                        row("Health", Format.percent(snapshot?[.batterySOH]))
                        row("Voltage", Format.volts(snapshot?[.batteryVoltage]))
                        row("Current", batteryCurrentText)
                    }
                    section("Loads") {
                        row("House port", Format.watts(snapshot?[.houseLoadPower]))
                        row("Backup port", Format.watts(snapshot?[.backupLoadPower]))
                    }
                }
            }
            section("Solar strings") {
                Grid(alignment: .trailing, horizontalSpacing: 36 * scale, verticalSpacing: 7 * scale) {
                    stringRow("PV1", voltage: .pv1Voltage, current: .pv1Current)
                    stringRow("PV2", voltage: .pv2Voltage, current: .pv2Current)
                }
            }
        }
        .font(.system(size: ReferenceScreen.fontSize * scale))
        .monospacedDigit()
        .lineLimit(1)
        .minimumScaleFactor(0.7)
        .padding(.horizontal, 44 * scale)    // clear of the ‹ › arrows
        .padding(.top, ReferenceScreen.topStrip * scale)
        .padding(.bottom, ReferenceScreen.bottomStrip * scale)
        .frame(width: ReferenceScreen.width * scale, height: ReferenceScreen.height * scale)
    }

    private var batteryCurrentText: String {
        let amps = Format.amps(snapshot?.batteryCurrentMagnitude)
        guard let charging = snapshot?.batteryIsCharging, let current = snapshot?.batteryCurrentMagnitude,
              current >= 0.1 else { return amps }
        return "\(amps) \(charging ? "in" : "out")"
    }

    private func section<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 7 * scale) {
            Text(title.uppercased())
                .font(.system(size: 15 * scale, weight: .semibold))
                .foregroundStyle(Palette.secondaryText)
            content()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func row(_ label: String, _ value: String, dot: Color? = nil) -> some View {
        HStack(spacing: 8 * scale) {
            if let dot {
                Circle().fill(dot).frame(width: 10 * scale, height: 10 * scale)
            }
            Text(label)
            Spacer(minLength: 10 * scale)
            Text(value)
        }
    }

    private func stringRow(_ name: String, voltage: Metric, current: Metric) -> some View {
        GridRow {
            Text(name).gridColumnAlignment(.leading)
            Text(Format.volts(snapshot?[voltage]))
            Text(Format.amps(snapshot?[current]))
            Text(Format.watts(snapshot?.stringPower(voltage: voltage, current: current)))
        }
    }
}

#Preview {
    TodayView(snapshot: DemoDataGenerator.previewSnapshot(), scale: 0.6)
        .foregroundStyle(.white)
        .background(.black)
}
