//
//  InverterSettings.swift
//  SolisMonitor
//

import Foundation

struct InverterSettings: Equatable, Sendable {
    /// The Modbus proxy on Home Assistant (192.168.1.103), which forwards to the S2-WL-ST
    /// logger at 192.168.3.193. The logger accepts only one client, and HA uses it too.
    static let defaultHost = "192.168.1.103"
    static let pollIntervalRange: ClosedRange<TimeInterval> = 2...60

    var host: String = defaultHost
    var port: UInt16 = 502
    var unitID: UInt8 = 1
    var pollInterval: TimeInterval = 5
    var demoMode: Bool = InverterSettings.demoModeByDefault

    /// The simulator starts in demo mode; a real phone starts talking to the inverter.
    static var demoModeByDefault: Bool {
        #if targetEnvironment(simulator)
        true
        #else
        false
        #endif
    }

    /// Plain keys, so a launch argument such as `-demoMode YES` overrides the stored value.
    private enum Key {
        static let host = "host"
        static let port = "port"
        static let unitID = "unitID"
        static let pollInterval = "pollInterval"
        static let demoMode = "demoMode"
    }

    static func load(from defaults: UserDefaults) -> InverterSettings {
        var settings = InverterSettings()
        if let host = defaults.string(forKey: Key.host) {
            settings.host = host
        }
        if defaults.object(forKey: Key.port) != nil {
            let port = defaults.integer(forKey: Key.port)
            settings.port = (1...65535).contains(port) ? UInt16(port) : 502
        }
        if defaults.object(forKey: Key.unitID) != nil {
            settings.unitID = UInt8(clamping: defaults.integer(forKey: Key.unitID))
        }
        if defaults.object(forKey: Key.pollInterval) != nil {
            settings.pollInterval = defaults.double(forKey: Key.pollInterval)
                .clamped(to: pollIntervalRange)
        }
        if defaults.object(forKey: Key.demoMode) != nil {
            settings.demoMode = defaults.bool(forKey: Key.demoMode)
        }
        return settings
    }

    func save(to defaults: UserDefaults) {
        defaults.set(host, forKey: Key.host)
        defaults.set(Int(port), forKey: Key.port)
        defaults.set(Int(unitID), forKey: Key.unitID)
        defaults.set(pollInterval, forKey: Key.pollInterval)
        defaults.set(demoMode, forKey: Key.demoMode)
    }
}

extension Comparable {
    func clamped(to range: ClosedRange<Self>) -> Self {
        min(max(self, range.lowerBound), range.upperBound)
    }
}
