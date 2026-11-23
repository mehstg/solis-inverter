//
//  ModbusTCPClientTests.swift
//  End-to-end tests of the transport against FakeModbusServer on 127.0.0.1.
//

import Foundation
import Testing
@testable import SolisMonitor

@Suite("Modbus TCP transport", .serialized, .timeLimit(.minutes(1)))
struct ModbusTCPClientTests {
    private func makeClient(port: UInt16, timeout: TimeInterval = 1) -> ModbusTCPClient {
        ModbusTCPClient(configuration: .init(host: "127.0.0.1", port: port, unitID: 1, timeout: timeout))
    }

    @Test func readsRegistersAndIncrementsTransactionIDs() async throws {
        let server = try FakeModbusServer(handler: FakeModbusServer.echoAddresses)
        let port = try await server.start()
        defer { server.stop() }
        let client = makeClient(port: port)

        let first = try await client.readInputRegisters(startAddress: 33049, count: 4)
        let second = try await client.readInputRegisters(startAddress: 33130, count: 2)
        await client.disconnect()

        #expect(first == [33049, 33050, 33051, 33052])
        #expect(second == [33130, 33131])
        let frames = server.stats.frames
        #expect(frames.count == 2)
        #expect(frames.map { UInt16($0[0]) << 8 | UInt16($0[1]) } == [1, 2])
        #expect(frames.allSatisfy { $0[7] == 0x04 })
        #expect(server.stats.connections == 1)
    }

    @Test func exceptionResponseKeepsConnection() async throws {
        let server = try FakeModbusServer { request in
            let start = UInt16(request[8]) << 8 | UInt16(request[9])
            return start == 40000 ? FakeModbusServer.exception(to: request, code: 0x02)
                                  : FakeModbusServer.echoAddresses(request)
        }
        let port = try await server.start()
        defer { server.stop() }
        let client = makeClient(port: port)

        await #expect(throws: ModbusError.exception(functionCode: 0x04, code: .illegalDataAddress)) {
            _ = try await client.readInputRegisters(startAddress: 40000, count: 1)
        }
        #expect(try await client.readInputRegisters(startAddress: 1, count: 1) == [1])
        await client.disconnect()
        #expect(server.stats.connections == 1)
    }

    @Test func timesOutAndReconnects() async throws {
        let server = try FakeModbusServer { request in
            let start = UInt16(request[8]) << 8 | UInt16(request[9])
            return start == 999 ? nil : FakeModbusServer.echoAddresses(request)
        }
        let port = try await server.start()
        defer { server.stop() }
        let client = makeClient(port: port, timeout: 0.5)

        let started = Date()
        await #expect(throws: ModbusError.timeout) {
            _ = try await client.readInputRegisters(startAddress: 999, count: 1)
        }
        #expect(Date().timeIntervalSince(started) < 3)

        // The timed-out connection is dropped; the next read opens a fresh one.
        #expect(try await client.readInputRegisters(startAddress: 5, count: 1) == [5])
        await client.disconnect()
        #expect(server.stats.connections == 2)
    }

    @Test func concurrentCallsAreSentOneAfterAnother() async throws {
        let server = try FakeModbusServer(responseDelay: 0.15, handler: FakeModbusServer.echoAddresses)
        let port = try await server.start()
        defer { server.stop() }
        let client = makeClient(port: port)

        async let a = client.readInputRegisters(startAddress: 100, count: 2)
        async let b = client.readInputRegisters(startAddress: 200, count: 2)
        async let c = client.readInputRegisters(startAddress: 300, count: 2)
        let results = try await [a, b, c]
        await client.disconnect()

        #expect(results.sorted { $0[0] < $1[0] } == [[100, 101], [200, 201], [300, 301]])
        #expect(server.stats.frames.count == 3)
        #expect(server.stats.maxOutstanding == 1)
    }

    @Test func refusesToSendWriteFrame() async throws {
        let server = try FakeModbusServer(handler: FakeModbusServer.echoAddresses)
        let port = try await server.start()
        defer { server.stop() }
        let client = makeClient(port: port)

        // FC 0x10 write multiple registers, built by hand and pushed at the lowest-level send path.
        let write = Data([0x00, 0x01, 0x00, 0x00, 0x00, 0x09, 0x01, 0x10, 0xA8, 0x66, 0x00, 0x01, 0x02, 0x00, 0x23])
        await #expect(throws: ModbusError.functionCodeRefused(0x10)) {
            _ = try await client.exchange(write)
        }
        await client.disconnect()
        #expect(server.stats.connections == 0)
        #expect(server.stats.frames.isEmpty)
    }

    @Test func reportsConnectionRefused() async throws {
        // Grab a free port, then close the listener so nothing is listening there.
        let server = try FakeModbusServer(handler: FakeModbusServer.echoAddresses)
        let port = try await server.start()
        server.stop()
        try await Task.sleep(for: .milliseconds(100))

        let client = makeClient(port: port)
        await #expect(throws: ModbusError.self) {
            _ = try await client.readInputRegisters(startAddress: 0, count: 1)
        }
    }

    @Test func rejectsEmptyHost() async {
        let client = ModbusTCPClient(configuration: .init(host: "  ", port: 502))
        await #expect(throws: ModbusError.invalidConfiguration("No inverter address set")) {
            try await client.connect()
        }
    }

    @Test func transactionIDsWrapAroundSkippingZero() async {
        let client = makeClient(port: 1)
        for _ in 1..<0xFFFF { _ = await client.takeTransactionID() }
        #expect(await client.takeTransactionID() == 0xFFFF)
        #expect(await client.takeTransactionID() == 1)
    }
}
