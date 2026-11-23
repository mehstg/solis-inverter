//
//  DemoDataGenerator.swift
//  SolisMonitor
//
//  Plausible fake data for a single-phase 10 kW hybrid with a 48 V battery. It produces raw
//  registers, encoded through RegisterMap, so demo mode runs the same decoding path as live data.
//
//  Power balance holds every step:  solar + battery + grid import = house load.
//  Over a few minutes the battery swaps between charging and discharging and the grid between
//  small import and export, so every flow direction gets shown.
//

import Foundation

struct DemoDataGenerator: Sendable {
    static let serialNumber = "DEMO-S6EH1P10K"

    private static let batteryCapacityWh = 10_240.0
    private static let maxBatteryPower = 5_000.0

    private var rng: SplitMix64
    private var elapsed: TimeInterval = 0
    private var soc = 64.0
    private var cloudUntil: TimeInterval = -1
    private var kettleUntil: TimeInterval = -1
    // Today's running totals, kWh
    private var pvToday = 9.6, chargeToday = 4.1, dischargeToday = 2.3
    private var importToday = 3.4, exportToday = 1.2, loadToday = 11.8

    init(seed: UInt64 = 0x5_01_15) {
        rng = SplitMix64(seed: seed)
    }

    /// Advances the simulation by `interval` seconds and returns the registers an inverter would hold.
    mutating func next(after interval: TimeInterval) -> RegisterBank {
        RegisterBank(encoding: nextValues(after: interval))
    }

    /// Advances the simulation and returns physical values in each register's own units and
    /// sign conventions (the same as `InverterSnapshot.values`).
    mutating func nextValues(after interval: TimeInterval) -> [Metric: Double] {
        elapsed += interval
        let t = elapsed

        // Solar: a slow swell between ~0.6 and ~4.6 kW, with passing clouds.
        if t > cloudUntil, rng.chance(0.06) { cloudUntil = t + rng.uniform(15...45) }
        var pv = 2_600 + 2_000 * sin(t / 70) + rng.uniform(-60...60)
        if t < cloudUntil { pv *= 0.35 }
        pv = max(0, pv).rounded()

        // House: a base load with drift, plus the occasional kettle.
        if t > kettleUntil, rng.chance(0.05) { kettleUntil = t + rng.uniform(20...45) }
        var house = 900 + 700 * sin(t / 41 + 1.3) + rng.uniform(-50...50)
        if t < kettleUntil { house += 2_800 }
        house = max(150, house).rounded()

        // Battery covers the difference, leaving a few watts of grid either way, within limits.
        // Everything is whole watts, so the displayed figures balance exactly.
        let residual = rng.uniform(-35...35).rounded()
        var battery = house - pv - residual            // + discharge, − charge
        battery = battery.clamped(to: -Self.maxBatteryPower...Self.maxBatteryPower)
        if soc >= 100 && battery < 0 { battery = 0 }
        if soc <= 10 && battery > 0 { battery = 0 }
        let grid = pv + battery - house                // + export, − import

        soc = (soc - battery * interval / 3600 / Self.batteryCapacityWh * 100).clamped(to: 0...100)

        let batteryVoltage = 49.2 + 0.045 * soc - battery * 0.0002
        let batteryCurrent = abs(battery) / batteryVoltage

        let kWh = interval / 3_600_000
        pvToday += pv * kWh
        loadToday += house * kWh
        if battery > 0 { dischargeToday += battery * kWh } else { chargeToday += -battery * kWh }
        if grid > 0 { exportToday += grid * kWh } else { importToday += -grid * kWh }

        let pv1Share = 0.56
        let pv1Voltage = 372 + rng.uniform(-4...4)
        let pv2Voltage = 341 + rng.uniform(-4...4)

        return [
            .pvPower: pv,
            .pv1Voltage: pv1Voltage,
            .pv1Current: pv * pv1Share / pv1Voltage,
            .pv2Voltage: pv2Voltage,
            .pv2Current: pv * (1 - pv1Share) / pv2Voltage,
            .gridVoltage: 241.5 + 2.5 * sin(t / 300) + rng.uniform(-0.4...0.4),
            .gridFrequency: 50 + 0.05 * sin(t / 37) + rng.uniform(-0.01...0.01),
            .inverterTemperature: 31 + (pv + abs(battery)) / 600 + rng.uniform(-0.2...0.2),
            .inverterStatus: 3,
            .gridPower: grid,
            .batteryVoltage: batteryVoltage,
            .batteryCurrent: batteryCurrent,
            .batteryDirection: Double(battery > 0 ? RegisterMap.batteryDirectionDischarging
                                                  : RegisterMap.batteryDirectionCharging),
            .batterySOC: soc.rounded(),
            .batterySOH: 98,
            .houseLoadPower: house,
            .backupLoadPower: 0,
            .batteryPower: abs(battery),
            .todayPVEnergy: pvToday,
            .todayBatteryCharge: chargeToday,
            .todayBatteryDischarge: dischargeToday,
            .todayGridImport: importToday,
            .todayGridExport: exportToday,
            .todayLoadEnergy: loadToday,
        ]
    }

    /// A ready-made snapshot for SwiftUI previews.
    static func previewSnapshot(steps: Int = 3) -> InverterSnapshot {
        var generator = DemoDataGenerator()
        var bank = RegisterBank()
        for _ in 0..<steps { bank = generator.next(after: 5) }
        return InverterSnapshot(bank: bank, serialNumber: serialNumber, timestamp: .now)
    }
}

extension RegisterBank {
    /// Encodes physical values into registers using RegisterMap's scales and signs.
    init(encoding values: [Metric: Double]) {
        self.init()
        for definition in RegisterMap.definitions {
            guard let value = values[definition.metric] else { continue }
            store(RegisterDecoding.words(for: value, of: definition), startingAt: definition.address)
        }
    }
}

/// Small deterministic RNG so demo data and previews are repeatable.
struct SplitMix64: Sendable {
    private var state: UInt64

    init(seed: UInt64) { state = seed }

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }

    mutating func uniform(_ range: ClosedRange<Double>) -> Double {
        let unit = Double(next() >> 11) / Double(1 << 53)
        return range.lowerBound + unit * (range.upperBound - range.lowerBound)
    }

    mutating func chance(_ probability: Double) -> Bool {
        uniform(0...1) < probability
    }
}
