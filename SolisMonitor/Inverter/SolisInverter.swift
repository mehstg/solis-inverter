//
//  SolisInverter.swift
//  SolisMonitor
//
//  Owns the polling loop and publishes the latest snapshot and connection state to SwiftUI.
//  Live mode reads RegisterMap.readBlocks one after another (never in parallel) through
//  ModbusTCPClient; demo mode feeds DemoDataGenerator output through the same decoder.
//

import Foundation
import Observation

@MainActor
@Observable
final class SolisInverter {
    enum LinkState: Equatable {
        case idle
        case demo
        case connecting
        case connected
        /// Connected, but the inverter rejected some register blocks.
        case partial(String)
        /// Lost or couldn't open the connection; trying again at `retryAt`.
        case retrying(message: String, attempt: Int, retryAt: Date)
        /// Settings make a connection impossible (e.g. empty address). No retry until they change.
        case misconfigured(String)
    }

    private(set) var snapshot: InverterSnapshot?
    private(set) var lastSuccessfulRead: Date?
    private(set) var linkState: LinkState = .idle
    private(set) var settings: InverterSettings

    /// Each Modbus exchange (and the TCP connect) must finish within this. 5 s matches the
    /// solax_modbus default and leaves room to queue behind Home Assistant at a Modbus proxy.
    static let requestTimeout: TimeInterval = 5
    /// Keep showing the last good values for this long after reads start failing, then show "—".
    static let keepStaleValuesFor: TimeInterval = 60

    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private var pollTask: Task<Void, Never>?
    @ObservationIgnored private var demo = DemoDataGenerator()

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        self.settings = InverterSettings.load(from: defaults)
    }

    var isRunning: Bool { pollTask != nil }

    // MARK: Lifecycle

    func start() {
        guard pollTask == nil else { return }
        let settings = self.settings
        pollTask = Task { [weak self] in
            guard let self else { return }
            if settings.demoMode {
                await self.runDemo(settings)
            } else {
                await self.runLive(settings)
            }
        }
    }

    func stop() {
        pollTask?.cancel()
        pollTask = nil
        linkState = .idle
    }

    func apply(_ newSettings: InverterSettings) {
        guard newSettings != settings else { return }
        let wasRunning = isRunning
        stop()
        settings = newSettings
        settings.save(to: defaults)
        snapshot = nil
        lastSuccessfulRead = nil
        if wasRunning { start() }
    }

    // MARK: Demo

    private func runDemo(_ settings: InverterSettings) async {
        linkState = .demo
        while !Task.isCancelled {
            let bank = demo.next(after: settings.pollInterval)
            snapshot = InverterSnapshot(bank: bank, serialNumber: DemoDataGenerator.serialNumber, timestamp: .now)
            lastSuccessfulRead = .now
            try? await Task.sleep(for: .seconds(settings.pollInterval))
        }
    }

    // MARK: Live

    private func runLive(_ settings: InverterSettings) async {
        let client = ModbusTCPClient(configuration: .init(
            host: settings.host, port: settings.port, unitID: settings.unitID,
            timeout: Self.requestTimeout))
        var serialNumber: String?
        var serialAttempts = 0
        var consecutiveFailures = 0

        linkState = .connecting
        while !Task.isCancelled {
            let cycleStart = ContinuousClock.now
            do {
                // Best effort: some gateways time out rather than reject unknown registers,
                // so a failed serial read never fails the cycle, and we give up after 3 tries.
                if serialNumber == nil && serialAttempts < 3 {
                    serialAttempts += 1
                    serialNumber = try? await Self.readSerialNumber(client)
                }
                let (bank, rejectedBlocks) = try await Self.readBlocks(client)

                snapshot = InverterSnapshot(bank: bank, serialNumber: serialNumber, timestamp: .now)
                if !bank.isEmpty { lastSuccessfulRead = .now }
                linkState = rejectedBlocks.isEmpty ? .connected : .partial(rejectedBlocks.joined(separator: "; "))
                consecutiveFailures = 0

                let remaining = Duration.seconds(settings.pollInterval) - (ContinuousClock.now - cycleStart)
                if remaining > .zero { try? await Task.sleep(for: remaining) }
            } catch {
                if Task.isCancelled || error is CancellationError { break }
                await client.disconnect()

                if case .invalidConfiguration(let message)? = error as? ModbusError {
                    linkState = .misconfigured(message)
                    break
                }

                consecutiveFailures += 1
                let delay = Self.backoffDelay(afterFailures: consecutiveFailures)
                let message = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
                linkState = .retrying(message: message, attempt: consecutiveFailures, retryAt: .now + delay)
                if lastSuccessfulRead.map({ Date.now.timeIntervalSince($0) > Self.keepStaleValuesFor }) ?? true {
                    snapshot = nil
                }
                try? await Task.sleep(for: .seconds(delay))
            }
        }
        await client.disconnect()
    }

    /// Reads every block in turn. An exception reply (the inverter refusing a block) only
    /// blanks that block's values; a transport error aborts the cycle so we reconnect.
    private static func readBlocks(_ client: ModbusTCPClient) async throws -> (RegisterBank, [String]) {
        var bank = RegisterBank()
        var rejected: [String] = []
        for block in RegisterMap.readBlocks {
            try Task.checkCancellation()
            do {
                let words = try await client.readInputRegisters(startAddress: block.start, count: block.count)
                bank.store(words, startingAt: block.start)
            } catch let error as ModbusError {
                guard case .exception = error else { throw error }
                rejected.append("\(block): \(error.localizedDescription)")
            }
        }
        return (bank, rejected)
    }

    /// Returns nil if the inverter rejects the request; throws on transport errors.
    private static func readSerialNumber(_ client: ModbusTCPClient) async throws -> String? {
        let block = RegisterMap.serialNumberBlock
        do {
            let words = try await client.readInputRegisters(startAddress: block.start, count: block.count)
            return RegisterDecoding.decodeSerialNumber(words)
        } catch let error as ModbusError {
            if case .exception = error { return nil }
            throw error
        }
    }

    /// 2, 4, 8, 16, 32, 60, 60 … seconds.
    nonisolated static func backoffDelay(afterFailures failures: Int) -> TimeInterval {
        guard failures > 0 else { return 0 }
        return min(60, 2 * pow(2, Double(min(failures, 6) - 1)))
    }
}

// MARK: - Previews

extension SolisInverter {
    /// A demo-mode instance with data already loaded, backed by throwaway defaults.
    static func preview() -> SolisInverter {
        let defaults = UserDefaults(suiteName: "SolisMonitor.preview") ?? .standard
        var settings = InverterSettings()
        settings.demoMode = true
        settings.save(to: defaults)
        let inverter = SolisInverter(defaults: defaults)
        inverter.snapshot = DemoDataGenerator.previewSnapshot()
        inverter.lastSuccessfulRead = .now.addingTimeInterval(-5)
        inverter.linkState = .demo
        return inverter
    }
}
