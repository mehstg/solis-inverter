//
//  RegisterDecodingTests.swift
//  Signed/unsigned values, 32-bit word order, scaling, missing values and the register table.
//

import Foundation
import Testing
@testable import SolisMonitor

@Suite("Raw register decoding")
struct RawRegisterDecodingTests {
    @Test func unsigned16() {
        #expect(RegisterDecoding.rawValue([0x0000], as: .u16) == 0)
        #expect(RegisterDecoding.rawValue([0x7FFF], as: .u16) == 32767)
        #expect(RegisterDecoding.rawValue([0x8000], as: .u16) == 32768)
        #expect(RegisterDecoding.rawValue([0xFFFF], as: .u16) == 65535)
    }

    @Test func signed16() {
        #expect(RegisterDecoding.rawValue([0x7FFF], as: .s16) == 32767)
        #expect(RegisterDecoding.rawValue([0x8000], as: .s16) == -32768)
        #expect(RegisterDecoding.rawValue([0xFFFF], as: .s16) == -1)
        #expect(RegisterDecoding.rawValue([0xFF9C], as: .s16) == -100)
    }

    @Test func unsigned32HighWordFirst() {
        #expect(RegisterDecoding.rawValue([0x0000, 0x0001], as: .u32) == 1)
        #expect(RegisterDecoding.rawValue([0x0001, 0x0000], as: .u32) == 65536)
        #expect(RegisterDecoding.rawValue([0x0001, 0x0002], as: .u32) == 65538)
        #expect(RegisterDecoding.rawValue([0xFFFF, 0xFFFF], as: .u32) == 4_294_967_295)
    }

    @Test func signed32HighWordFirst() {
        #expect(RegisterDecoding.rawValue([0x0000, 0x0555], as: .s32) == 1365)
        #expect(RegisterDecoding.rawValue([0xFFFF, 0xFFF1], as: .s32) == -15)
        #expect(RegisterDecoding.rawValue([0xFFFF, 0xFFFF], as: .s32) == -1)
        #expect(RegisterDecoding.rawValue([0x8000, 0x0000], as: .s32) == Int(Int32.min))
        #expect(RegisterDecoding.rawValue([0x7FFF, 0xFFFF], as: .s32) == Int(Int32.max))
        // The low word must not be sign-extended on its own.
        #expect(RegisterDecoding.rawValue([0x0000, 0xFFFF], as: .s32) == 65535)
        #expect(RegisterDecoding.rawValue([0x0001, 0x8000], as: .s32) == 98304)
    }

    @Test func wrongWordCountIsNil() {
        #expect(RegisterDecoding.rawValue([1, 2], as: .u16) == nil)
        #expect(RegisterDecoding.rawValue([1], as: .s32) == nil)
    }
}

@Suite("Scaled values from the register map")
struct ScaledValueTests {
    private func snapshot(_ registers: [UInt16: [UInt16]]) -> InverterSnapshot {
        var bank = RegisterBank()
        for (address, words) in registers { bank.store(words, startingAt: address) }
        return InverterSnapshot(bank: bank, serialNumber: nil, timestamp: .now)
    }

    @Test func scalingAndUnits() {
        let s = snapshot([
            33073: [2420],          // ×0.1 V
            33094: [4992],          // ×0.01 Hz
            33093: [336],           // ×0.1 °C
            33133: [523],           // ×0.1 V
            33139: [97],            // %
            33035: [124],           // ×0.1 kWh
            33057: [0x0000, 1365],  // U32 W
            33147: [2964],          // W
        ])
        #expect(close(s[.gridVoltage], 242.0))
        #expect(close(s[.gridFrequency], 49.92))
        #expect(close(s[.inverterTemperature], 33.6))
        #expect(close(s[.batteryVoltage], 52.3))
        #expect(s[.batterySOC] == 97)
        #expect(close(s[.todayPVEnergy], 12.4))
        #expect(s[.pvPower] == 1365)
        #expect(s[.houseLoadPower] == 2964)
    }

    @Test func negativeTemperature() {
        #expect(close(snapshot([33093: [0xFF9C]])[.inverterTemperature], -10.0))
    }

    /// Scales such as 0.1 and 0.01 aren't exact in binary floating point.
    private func close(_ value: Double?, _ expected: Double) -> Bool {
        guard let value else { return false }
        return abs(value - expected) < 1e-9
    }

    @Test func largePVPowerUsesBothWords() {
        // 70 000 W doesn't fit in 16 bits: high word 1, low word 4464.
        #expect(snapshot([33057: [0x0001, 0x1170]])[.pvPower] == 70_000)
    }

    @Test func gridPowerSignConvention() {
        // Map: positive = export, negative = import.
        #expect(snapshot([33130: [0xFFFF, 0xFFF1]]).gridFlow == -15)
        #expect(snapshot([33130: [0x0000, 0x0100]]).gridFlow == 256)
    }

    @Test(arguments: [
        // (raw power words, direction, expected flow; + = discharging)
        ([UInt16(0x0000), 0x0630], UInt16(1), 1584.0),
        ([0x0000, 0x0630], 0, -1584.0),
        ([0xFFFF, 0xF9D0], 1, 1584.0),   // firmware sending a signed value: magnitude still used
        ([0xFFFF, 0xF9D0], 0, -1584.0),
    ])
    func batteryFlowUsesDirectionRegister(power: [UInt16], direction: UInt16, expected: Double) {
        let s = snapshot([33149: power, 33135: [direction]])
        #expect(s.batteryFlow == expected)
    }

    @Test func missingRegistersDecodeAsNil() {
        // Only the high word of PV power was read: the value must be nil, not a wrong number.
        let s = snapshot([33057: [0x0000], 33149: [0, 500]])
        #expect(s[.pvPower] == nil)
        #expect(s[.gridVoltage] == nil)
        #expect(s.batteryFlow == nil)    // direction register missing
        #expect(s.statusText == nil)
    }

    @Test func zeroIsNotMissing() {
        let s = snapshot([33130: [0, 0], 33147: [0]])
        #expect(s.gridFlow == 0)
        #expect(s[.houseLoadPower] == 0)
    }

    @Test func statusText() {
        #expect(snapshot([33095: [0x0003]]).statusText == "Generating")
        #expect(snapshot([33095: [0x1015]]).statusText == "No grid")
        #expect(snapshot([33095: [0x1015]]).statusIsFault)
        #expect(snapshot([33095: [0x7777]]).statusText == "Code 0x7777")
        #expect(!snapshot([33095: [0x0003]]).statusIsFault)
        // Seen for ~15 s between No grid and Generating when the grid comes back.
        #expect(snapshot([33095: [0x0005]]).statusText == "Bypass inverter sync")
        #expect(!snapshot([33095: [0x0005]]).statusIsFault)
        #expect(snapshot([33095: [0x2011]]).statusIsFault)
    }

    @Test func flippingSignInTableFlipsValue() {
        let flipped = RegisterDefinition(.gridPower, 33130, .s32, sign: -1, unit: "W")
        var bank = RegisterBank()
        bank.store([0xFFFF, 0xFFF1], startingAt: 33130)
        #expect(RegisterDecoding.value(of: flipped, in: bank) == 15)
    }

    /// Raw registers read from the real SOL-S6-EH1P10K-L-PLUS-UK on 2026-11-23 (morning, low
    /// sun, battery discharging, small grid import, house on the backup port).
    @Test func liveReadingFromThisInverter() {
        let s = snapshot([
            33049: [1478, 9, 2592, 18],     // PV1 147.8 V 0.9 A, PV2 259.2 V 1.8 A
            33057: [0, 599],
            33095: [0x0003],
            33130: [0xFFFF, 0xFFBF],        // −65 W: importing
            33133: [530, 103, 1],           // 53.0 V, 10.3 A, direction 1 = discharging
            33139: [84, 100],
            33147: [0, 1040],               // house port 0 W, backup port 1040 W
            33149: [0, 545],                // magnitude only on this firmware
        ])
        #expect(s.solarFlow == 599)
        #expect(s.batteryFlow == 545)       // + = discharging
        #expect(s.batteryIsCharging == false)
        #expect(s.gridFlow == -65)          // − = importing
        #expect(s.houseFlow == 1040)        // includes the backup port
        #expect(s.statusText == "Generating")
        #expect(s.stringPower(voltage: .pv1Voltage, current: .pv1Current).map { $0.rounded() } == 133)
    }
}

@Suite("Register table and read planning")
struct RegisterTableTests {
    @Test func everyMetricIsDefinedExactlyOnce() {
        let metrics = RegisterMap.definitions.map(\.metric)
        #expect(Set(metrics).count == metrics.count)
        #expect(Set(metrics) == Set(Metric.allCases))
    }

    @Test func definitionsDoNotOverlap() {
        let sorted = RegisterMap.definitions.sorted { $0.address < $1.address }
        for (a, b) in zip(sorted, sorted.dropFirst()) {
            #expect(a.lastAddress < b.address, "\(a.metric) overlaps \(b.metric)")
        }
    }

    @Test func readBlocksCoverEveryRegisterWithinModbusLimits() {
        let blocks = RegisterMap.readBlocks
        for definition in RegisterMap.definitions {
            #expect(blocks.contains { $0.start <= definition.address && definition.lastAddress <= $0.end },
                    "\(definition.metric) at \(definition.address) is not read")
        }
        #expect(blocks.allSatisfy { $0.count >= 1 && $0.count <= ModbusFrame.maxRegistersPerRead })
        for (a, b) in zip(blocks, blocks.dropFirst()) { #expect(a.end < b.start) }
    }

    @Test func currentTablePlansTwoRequests() {
        #expect(RegisterMap.readBlocks == [
            RegisterBlock(start: 33035, count: 61),   // 33035–33095
            RegisterBlock(start: 33130, count: 50),   // 33130–33179
        ])
    }

    @Test func planningMergesSmallGapsAndSplitsLargeOnes() {
        let defs = [
            RegisterDefinition(.pvPower, 100, .u32, unit: "W"),        // 100–101
            RegisterDefinition(.gridVoltage, 105, .u16, unit: "V"),    // gap 3 → merge
            RegisterDefinition(.batterySOC, 200, .u16, unit: "%"),     // gap 94 → split
        ]
        #expect(RegisterMap.planBlocks(for: defs, maxGap: 10, maxLength: 100) == [
            RegisterBlock(start: 100, count: 6),
            RegisterBlock(start: 200, count: 1),
        ])
        // A length cap forces a split even when the gap is small.
        #expect(RegisterMap.planBlocks(for: defs, maxGap: 10, maxLength: 4).count == 3)
    }
}

@Suite("Serial number decoding")
struct SerialNumberTests {
    private func words(ascii: String, registers: Int = 16) -> [UInt16] {
        var bytes = Array(ascii.utf8)
        bytes += Array(repeating: 0, count: registers * 2 - bytes.count)
        return stride(from: 0, to: bytes.count, by: 2).map { UInt16(bytes[$0]) << 8 | UInt16(bytes[$0 + 1]) }
    }

    @Test func asciiTwoCharactersPerRegister() {
        #expect(RegisterDecoding.decodeSerialNumber(words(ascii: "1031220221050003")) == "1031220221050003")
        #expect(RegisterDecoding.decodeSerialNumber(words(ascii: "CE1234S678")) == "CE1234S678")
    }

    @Test func nibbleSwappedHexFallback() {
        // 0x10 → "01", 0x32 → "23", …
        let raw: [UInt16] = [0x1032, 0x5476, 0x98BA, 0xDCFE] + Array(repeating: 0, count: 12)
        #expect(RegisterDecoding.decodeSerialNumber(raw) == "0123456789ABCDEF")
    }

    @Test func blankIsNil() {
        #expect(RegisterDecoding.decodeSerialNumber(Array(repeating: 0, count: 16)) == nil)
    }
}

@Suite("Demo data")
struct DemoDataTests {
    @Test func encodeDecodeRoundTrip() {
        var generator = DemoDataGenerator(seed: 7)
        for _ in 0..<20 {
            let values = generator.nextValues(after: 5)
            let decoded = InverterSnapshot(bank: RegisterBank(encoding: values), serialNumber: nil, timestamp: .now)
            for definition in RegisterMap.definitions {
                let original = values[definition.metric]!
                let roundTripped = decoded[definition.metric]!
                #expect(abs(original - roundTripped) <= definition.scale / 2 + 1e-9,
                        "\(definition.metric): \(original) → \(roundTripped)")
            }
        }
    }

    @Test func powerBalancesAndAllDirectionsAppear() {
        var generator = DemoDataGenerator()
        var sawCharge = false, sawDischarge = false, sawImport = false, sawExport = false
        for _ in 0..<400 {
            let s = InverterSnapshot(bank: generator.next(after: 5), serialNumber: nil, timestamp: .now)
            let solar = s.solarFlow!, battery = s.batteryFlow!, grid = s.gridFlow!, house = s.houseFlow!
            #expect(solar + battery - grid == house)
            #expect(solar >= 0 && house >= 0)
            sawCharge = sawCharge || battery < 0
            sawDischarge = sawDischarge || battery > 0
            sawImport = sawImport || grid < 0
            sawExport = sawExport || grid > 0
        }
        #expect(sawCharge && sawDischarge && sawImport && sawExport)
    }
}

@Suite("Polling")
struct PollingTests {
    @Test func backoffDoublesAndCaps() {
        let delays = (1...8).map { SolisInverter.backoffDelay(afterFailures: $0) }
        #expect(delays == [2, 4, 8, 16, 32, 60, 60, 60])
    }

    @Test func settingsRoundTripThroughUserDefaults() throws {
        let defaults = try #require(UserDefaults(suiteName: "SolisMonitorTests.settings"))
        defaults.removePersistentDomain(forName: "SolisMonitorTests.settings")
        let settings = InverterSettings(host: "10.0.0.7", port: 8899, unitID: 3, pollInterval: 10, demoMode: false)
        settings.save(to: defaults)
        #expect(InverterSettings.load(from: defaults) == settings)
    }

    @Test func settingsDefaults() throws {
        let defaults = try #require(UserDefaults(suiteName: "SolisMonitorTests.empty"))
        defaults.removePersistentDomain(forName: "SolisMonitorTests.empty")
        let settings = InverterSettings.load(from: defaults)
        #expect(settings.host == "192.168.1.103")
        #expect(settings.port == 502)
        #expect(settings.unitID == 1)
        #expect(settings.pollInterval == 5)
    }
}
