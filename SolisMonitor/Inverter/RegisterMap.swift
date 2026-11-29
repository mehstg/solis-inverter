//
//  RegisterMap.swift
//  SolisMonitor
//
//  Every Solis register the app reads, with its scaling and sign convention, in ONE table.
//  To fix an address, scale or sign, edit `RegisterMap.definitions`. The read blocks are
//  worked out from the table automatically, and demo mode encodes through the same table.
//
//  Input registers, function code 04, 0-based addresses as printed in Solis'
//  "RS485_MODBUS energy storage inverter communication protocol" (ESINV-33000ID).
//
//  Decoding:  value = raw × scale × sign
//             32-bit values are two registers, HIGH word first (at the lower address).
//

import Foundation

// MARK: - Types

/// How a value is laid out in registers.
enum RegisterType: String, Sendable {
    case u16, s16, u32, s32

    var wordCount: Int {
        switch self {
        case .u16, .s16: 1
        case .u32, .s32: 2
        }
    }
}

/// Every quantity the app knows about.
enum Metric: String, CaseIterable, Sendable {
    // Live power
    case pvPower, houseLoadPower, backupLoadPower, batteryPower, gridPower
    // PV strings
    case pv1Voltage, pv1Current, pv2Voltage, pv2Current
    // Grid / inverter
    case gridVoltage, gridFrequency, inverterTemperature, inverterStatus
    // Battery
    case batteryVoltage, batteryCurrent, batteryDirection, batterySOC, batterySOH
    // Today's energy
    case todayPVEnergy, todayBatteryCharge, todayBatteryDischarge
    case todayGridImport, todayGridExport, todayLoadEnergy
}

struct RegisterDefinition: Sendable {
    let metric: Metric
    /// First (or only) register, 0-based.
    let address: UInt16
    let type: RegisterType
    /// Multiply the raw integer by this, e.g. 0.1 for "0.1 V".
    let scale: Double
    /// +1 or −1. Flip to invert a sign convention without touching any other code.
    let sign: Double
    let unit: String
    let note: String

    init(_ metric: Metric, _ address: UInt16, _ type: RegisterType, scale: Double = 1,
         sign: Double = 1, unit: String, note: String = "") {
        self.metric = metric
        self.address = address
        self.type = type
        self.scale = scale
        self.sign = sign
        self.unit = unit
        self.note = note
    }

    var lastAddress: UInt16 { address + UInt16(type.wordCount - 1) }
}

/// A contiguous range of registers fetched with one FC 04 request.
struct RegisterBlock: Equatable, Sendable, CustomStringConvertible {
    let start: UInt16
    let count: UInt16
    var end: UInt16 { start + count - 1 }
    var description: String { "\(start)–\(end)" }
}

// MARK: - The table

enum RegisterMap {
    // ┌──────────────────────────────────────────────────────────────────────────────────┐
    // │ Metric                  Addr   Type  Scale  Sign  Unit   Notes                    │
    // └──────────────────────────────────────────────────────────────────────────────────┘
    static let definitions: [RegisterDefinition] = [
        // PV
        .init(.todayPVEnergy,         33035, .u16, scale: 0.1, unit: "kWh",
              note: "\"Inverter power generation today\". This is the inverter's own counter."),
        .init(.pv1Voltage,            33049, .u16, scale: 0.1, unit: "V", note: "DC voltage 1"),
        .init(.pv1Current,            33050, .u16, scale: 0.1, unit: "A", note: "DC current 1"),
        .init(.pv2Voltage,            33051, .u16, scale: 0.1, unit: "V", note: "DC voltage 2"),
        .init(.pv2Current,            33052, .u16, scale: 0.1, unit: "A", note: "DC current 2"),
        .init(.pvPower,               33057, .u32,             unit: "W", note: "Total DC output power (33057–33058)"),

        // Grid side of the inverter
        .init(.gridVoltage,           33073, .u16, scale: 0.1, unit: "V", note: "Phase A voltage"),
        .init(.inverterTemperature,   33093, .s16, scale: 0.1, unit: "°C",
              note: "Map says U16; read as S16 so temperatures below 0 °C decode correctly"),
        .init(.gridFrequency,         33094, .u16, scale: 0.01, unit: "Hz"),
        .init(.inverterStatus,        33095, .u16,             unit: "",
              note: "Status code, see `statusNames` (map Appendix II)"),

        // Meter: positive = export to grid, negative = import from grid (stated in the map)
        .init(.gridPower,             33130, .s32,             unit: "W",
              note: "Meter active power (33130–33131). + export, − import. Flip `sign` if your meter disagrees."),

        // Battery
        .init(.batteryVoltage,        33133, .u16, scale: 0.1, unit: "V"),
        .init(.batteryCurrent,        33134, .s16, scale: 0.1, unit: "A",
              note: "Map says signed, + charging; many firmwares send a magnitude. The app uses 33135 for direction."),
        .init(.batteryDirection,      33135, .u16,             unit: "", note: "0 = charging, 1 = discharging"),
        .init(.batterySOC,            33139, .u16,             unit: "%"),
        .init(.batterySOH,            33140, .u16,             unit: "%"),

        // Loads
        .init(.houseLoadPower,        33147, .u16,             unit: "W"),
        .init(.backupLoadPower,       33148, .s16,             unit: "W", note: "Bypass (backup/EPS port) load power; S16, negative = flowing into the port"),
        .init(.batteryPower,          33149, .s32,             unit: "W",
              note: "33149–33150. The map gives no sign convention; the app uses |value| with direction from 33135."),

        // Today's energy
        .init(.todayBatteryCharge,    33163, .u16, scale: 0.1, unit: "kWh"),
        .init(.todayBatteryDischarge, 33167, .u16, scale: 0.1, unit: "kWh"),
        .init(.todayGridImport,       33171, .u16, scale: 0.1, unit: "kWh"),
        .init(.todayGridExport,       33175, .u16, scale: 0.1, unit: "kWh",
              note: "Map labels this \"imported today\", a typo: it sits in the export group 33173–33176"),
        .init(.todayLoadEnergy,       33179, .u16, scale: 0.1, unit: "kWh"),
    ]

    // MARK: Interpretation switches

    /// Values of register 33135.
    static let batteryDirectionCharging = 0
    static let batteryDirectionDischarging = 1

    /// When true, the house figure on the main screen is house load (33147) + backup
    /// load (33148). On this installation the house is wired to the backup/EPS port:
    /// a live read on 2026-11-23 gave 33147 = 0 W and 33148 = 1040 W. With nothing on the
    /// backup port 33148 reads 0, so true is harmless there too.
    static let houseFigureIncludesBackupLoad = true

    /// Serial number: 16 registers, read once per connection.
    static let serialNumberBlock = RegisterBlock(start: 33004, count: 16)

    // MARK: Read planning

    /// Neighbouring registers closer than this are fetched in the same request,
    /// reading the unused registers in between rather than making another round trip.
    static let maxGapToBridge = 24
    /// Stay well under the Modbus limit of 125 registers per request.
    static let maxBlockLength = 100

    /// The requests made every poll. With the table above that is 33035–33095 and 33130–33179.
    static let readBlocks: [RegisterBlock] = planBlocks(for: definitions)

    static func planBlocks(for definitions: [RegisterDefinition],
                           maxGap: Int = maxGapToBridge,
                           maxLength: Int = maxBlockLength) -> [RegisterBlock] {
        let ranges = definitions
            .map { (start: Int($0.address), end: Int($0.lastAddress)) }
            .sorted { $0.start < $1.start }
        guard var current = ranges.first else { return [] }

        var blocks: [RegisterBlock] = []
        for range in ranges.dropFirst() {
            let gap = range.start - current.end - 1
            let mergedEnd = max(current.end, range.end)
            if gap <= maxGap && mergedEnd - current.start + 1 <= maxLength {
                current.end = mergedEnd
            } else {
                blocks.append(RegisterBlock(start: UInt16(current.start), count: UInt16(current.end - current.start + 1)))
                current = range
            }
        }
        blocks.append(RegisterBlock(start: UInt16(current.start), count: UInt16(current.end - current.start + 1)))
        return blocks
    }

    static func definition(for metric: Metric) -> RegisterDefinition? {
        definitions.first { $0.metric == metric }
    }

    // MARK: Inverter status (register 33095, map Appendix II)

    /// Appendix II, plus codes that only the solax_modbus `solis_fb00` plugin lists
    /// (0x0004–0x000F, 0x1028/29, 0x1058, 0x2010–0x2021, 0xF010/11).
    /// Seen live on 2026-11-23: No grid → Bypass inverter sync (~15 s) → Generating as the grid returned.
    static let statusNames: [Int: String] = [
        0x0000: "Waiting",
        0x0001: "Open loop",
        0x0002: "Soft start",
        0x0003: "Generating",
        0x0004: "Bypass inverter running",
        0x0005: "Bypass inverter sync",
        0x0006: "Bypass grid running",
        0x000F: "Normal running",
        0x1004: "Off-grid",
        0x1010: "Grid overvoltage",
        0x1011: "Grid undervoltage",
        0x1012: "Grid overfrequency",
        0x1013: "Grid underfrequency",
        0x1014: "Grid impedance high",
        0x1015: "No grid",
        0x1016: "Grid imbalance",
        0x1017: "Grid freq. jitter",
        0x1018: "Grid overcurrent",
        0x1019: "Grid current fault",
        0x1020: "DC overvoltage",
        0x1021: "DC bus overvoltage",
        0x1022: "DC bus unbalanced",
        0x1023: "DC bus undervoltage",
        0x1024: "DC bus unbalanced 2",
        0x1025: "DC A overcurrent",
        0x1026: "DC B overcurrent",
        0x1027: "DC input interference",
        0x1028: "DC reversed",
        0x1029: "PV midpoint grounding",
        0x1030: "Grid interference",
        0x1031: "DSP init fault",
        0x1032: "Over temperature",
        0x1033: "PV insulation fault",
        0x1034: "Leakage current fault",
        0x1035: "Relay fault",
        0x1036: "DSP B fault",
        0x1037: "DC injection high",
        0x1038: "12 V undervoltage",
        0x1039: "Leakage self-test",
        0x103A: "Under temperature",
        0x1040: "Arc self-test",
        0x1041: "Arc fault",
        0x1042: "DSP RAM fault",
        0x1043: "DSP flash fault",
        0x1044: "DSP PC fault",
        0x1045: "DSP register fault",
        0x1046: "Grid interference 2",
        0x1047: "Grid current sampling",
        0x1048: "IGBT overcurrent",
        0x1050: "Grid transient overcurrent",
        0x1051: "Battery overvoltage (HW)",
        0x1052: "LLC overcurrent",
        0x1053: "Battery overvoltage",
        0x1054: "Battery undervoltage",
        0x1055: "No battery",
        0x1056: "Backup overvoltage",
        0x1057: "Backup overload",
        0x1058: "DSP self-check fault",
        0x2010: "Fail safe",
        0x2011: "Meter comms fail",
        0x2012: "Battery comms fail",
        0x2014: "DSP comms fail",
        0x2015: "BMS alarm",
        0x2016: "Battery type fail",
        0x2017: "BMS alarm 2",
        0x2018: "DRM connect fail",
        0x2019: "Meter select fail",
        0x2020: "Lead-acid battery hot",
        0x2021: "Lead-acid battery cold",
        0xF010: "Grid surge",
        0xF011: "Fan fault",
    ]

    static func statusText(code: Int) -> String {
        statusNames[code] ?? String(format: "Code 0x%04X", code)
    }

    /// Codes 0x1010 and above are faults, protections or alarms. The bypass states
    /// (0x0004–0x0006) are normal transitions on and off the grid, so they stay white.
    static func statusIsFault(code: Int) -> Bool {
        code >= 0x1010
    }

    // MARK: Derived values

    /// Battery power in the app's convention: positive = discharging (battery → house),
    /// negative = charging. Uses the magnitude of 33149–33150 and the direction register 33135,
    /// so it works whether the firmware sends a signed or an unsigned value.
    static func signedBatteryPower(power: Double?, direction: Double?) -> Double? {
        guard let power, let direction else { return nil }
        let magnitude = abs(power)
        return Int(direction) == batteryDirectionDischarging ? magnitude : -magnitude
    }
}

// MARK: - Decoding

/// Register values gathered from one poll, keyed by address. A missing address means it
/// wasn't read successfully, and anything that depends on it decodes as nil ("—").
struct RegisterBank: Equatable, Sendable {
    private(set) var words: [UInt16: UInt16] = [:]

    var isEmpty: Bool { words.isEmpty }

    mutating func store(_ values: [UInt16], startingAt start: UInt16) {
        for (offset, value) in values.enumerated() {
            words[start &+ UInt16(offset)] = value
        }
    }

    func words(from address: UInt16, count: Int) -> [UInt16]? {
        var result: [UInt16] = []
        result.reserveCapacity(count)
        for offset in 0..<count {
            guard let word = words[address &+ UInt16(offset)] else { return nil }
            result.append(word)
        }
        return result
    }
}

enum RegisterDecoding {
    /// Raw integer from register words. 32-bit types are high word first.
    static func rawValue(_ words: [UInt16], as type: RegisterType) -> Int? {
        guard words.count == type.wordCount else { return nil }
        switch type {
        case .u16:
            return Int(words[0])
        case .s16:
            return Int(Int16(bitPattern: words[0]))
        case .u32:
            return Int(UInt32(words[0]) << 16 | UInt32(words[1]))
        case .s32:
            return Int(Int32(bitPattern: UInt32(words[0]) << 16 | UInt32(words[1])))
        }
    }

    /// Scaled, signed value of one definition, or nil if any of its registers is missing.
    static func value(of definition: RegisterDefinition, in bank: RegisterBank) -> Double? {
        guard let words = bank.words(from: definition.address, count: definition.type.wordCount),
              let raw = rawValue(words, as: definition.type) else { return nil }
        return Double(raw) * definition.scale * definition.sign
    }

    /// The inverse of `value(of:in:)`, used by demo mode and tests.
    static func words(for value: Double, of definition: RegisterDefinition) -> [UInt16] {
        let raw = Int((value / (definition.scale * definition.sign)).rounded())
        switch definition.type {
        case .u16:
            return [UInt16(clamping: raw)]
        case .s16:
            return [UInt16(bitPattern: Int16(clamping: raw))]
        case .u32:
            let v = UInt32(clamping: raw)
            return [UInt16(truncatingIfNeeded: v >> 16), UInt16(truncatingIfNeeded: v)]
        case .s32:
            let v = UInt32(bitPattern: Int32(clamping: raw))
            return [UInt16(truncatingIfNeeded: v >> 16), UInt16(truncatingIfNeeded: v)]
        }
    }

    /// Serial number from registers 33004–33019.
    ///
    /// The map says each register holds "ASCII code value literal translation", e.g.
    /// 33004 = '01', 33005 = '23' → "0123". Firmware varies, so try two readings:
    ///  1. two ASCII characters per register, high byte first;
    ///  2. otherwise hex digits with each byte's nibbles swapped (the reading used by the
    ///     hn/ginlong-solis ESPHome config), taken from the first four registers.
    static func decodeSerialNumber(_ words: [UInt16]) -> String? {
        let bytes = words.flatMap { [UInt8($0 >> 8), UInt8($0 & 0xFF)] }
        let meaningful = bytes.filter { $0 != 0x00 && $0 != 0x20 }
        guard !meaningful.isEmpty else { return nil }

        let isPrintable: (UInt8) -> Bool = { (0x30...0x39).contains($0) || (0x41...0x5A).contains($0)
                                             || (0x61...0x7A).contains($0) || $0 == 0x2D }
        if meaningful.count >= 6, meaningful.allSatisfy(isPrintable) {
            return String(decoding: meaningful, as: UTF8.self)
        }

        let nibbleSwapped = words.prefix(4)
            .flatMap { [UInt8($0 >> 8), UInt8($0 & 0xFF)] }
            .map { String(format: "%X%X", $0 & 0x0F, $0 >> 4) }
            .joined()
        return nibbleSwapped.allSatisfy({ $0 == "0" }) ? nil : nibbleSwapped
    }
}
