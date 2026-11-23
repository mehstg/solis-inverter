//
//  InverterSnapshot.swift
//  SolisMonitor
//
//  One decoded poll. Every value is optional: nil means "couldn't read it" and is shown as "—".
//

import Foundation

struct InverterSnapshot: Equatable, Sendable {
    var values: [Metric: Double]
    var serialNumber: String?
    var timestamp: Date

    init(values: [Metric: Double], serialNumber: String?, timestamp: Date) {
        self.values = values
        self.serialNumber = serialNumber
        self.timestamp = timestamp
    }

    /// Decodes every register in `RegisterMap.definitions` from a bank of raw registers.
    init(bank: RegisterBank, serialNumber: String?, timestamp: Date) {
        var values: [Metric: Double] = [:]
        for definition in RegisterMap.definitions {
            values[definition.metric] = RegisterDecoding.value(of: definition, in: bank)
        }
        self.init(values: values, serialNumber: serialNumber, timestamp: timestamp)
    }

    subscript(_ metric: Metric) -> Double? { values[metric] }

    // MARK: Flows, in the app's sign conventions

    /// Solar → hub. Always ≥ 0.
    var solarFlow: Double? { self[.pvPower] }

    /// Positive = battery discharging (battery → hub), negative = charging (hub → battery).
    var batteryFlow: Double? {
        RegisterMap.signedBatteryPower(power: self[.batteryPower], direction: self[.batteryDirection])
    }

    /// Positive = exporting (hub → grid), negative = importing (grid → hub).
    var gridFlow: Double? { self[.gridPower] }

    /// Hub → house. Always ≥ 0.
    var houseFlow: Double? {
        guard let house = self[.houseLoadPower] else { return nil }
        guard RegisterMap.houseFigureIncludesBackupLoad else { return house }
        guard let backup = self[.backupLoadPower] else { return nil }
        return house + backup
    }

    /// Battery current as a magnitude, with direction taken from 33135.
    var batteryCurrentMagnitude: Double? { self[.batteryCurrent].map(abs) }

    var batteryIsCharging: Bool? {
        self[.batteryDirection].map { Int($0) == RegisterMap.batteryDirectionCharging }
    }

    var statusCode: Int? { self[.inverterStatus].map { Int($0) } }
    var statusText: String? { statusCode.map(RegisterMap.statusText(code:)) }
    var statusIsFault: Bool { statusCode.map(RegisterMap.statusIsFault(code:)) ?? false }

    /// PV string power, derived from V × A (the inverter doesn't report it per string).
    func stringPower(voltage: Metric, current: Metric) -> Double? {
        guard let v = self[voltage], let a = self[current] else { return nil }
        return v * a
    }
}
