//
//  FakeModbusServer.swift
//  A tiny Modbus TCP server on 127.0.0.1 for exercising ModbusTCPClient end to end.
//

import Foundation
import Network
@testable import SolisMonitor

final class FakeModbusServer: @unchecked Sendable {
    /// Returns the full response ADU for a request ADU, or nil to stay silent.
    typealias Handler = @Sendable (_ request: [UInt8]) -> [UInt8]?

    struct Stats {
        var frames: [[UInt8]] = []
        var connections = 0
        var maxOutstanding = 0
    }

    private let listener: NWListener
    private let queue = DispatchQueue(label: "FakeModbusServer")
    private let handler: Handler
    private let responseDelay: TimeInterval

    // Mutated only on `queue`.
    private var state = Stats()
    private var outstanding = 0
    private var connections: [NWConnection] = []

    init(responseDelay: TimeInterval = 0, handler: @escaping Handler) throws {
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
        listener = try NWListener(using: parameters)
        self.handler = handler
        self.responseDelay = responseDelay
    }

    /// Starts listening and returns the port the OS assigned.
    func start() async throws -> UInt16 {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<UInt16, Error>) in
            let resumed = Flag()   // only touched on `queue`
            listener.stateUpdateHandler = { [listener] state in
                guard !resumed.isSet else { return }
                switch state {
                case .ready:
                    resumed.isSet = true
                    continuation.resume(returning: listener.port?.rawValue ?? 0)
                case .failed(let error):
                    resumed.isSet = true
                    continuation.resume(throwing: error)
                default:
                    break
                }
            }
            listener.newConnectionHandler = { [weak self] connection in self?.accept(connection) }
            listener.start(queue: queue)
        }
    }

    func stop() {
        queue.sync {
            connections.forEach { $0.cancel() }
            connections.removeAll()
        }
        listener.cancel()
    }

    var stats: Stats { queue.sync { state } }

    private func accept(_ connection: NWConnection) {
        state.connections += 1
        connections.append(connection)
        connection.start(queue: queue)
        receiveFrame(on: connection)
    }

    private func receiveFrame(on connection: NWConnection) {
        connection.receive(minimumIncompleteLength: 7, maximumLength: 7) { [weak self] header, _, _, error in
            guard let self, let header, header.count == 7, error == nil else { return }
            let headerBytes = [UInt8](header)
            let length = Int(headerBytes[4]) << 8 | Int(headerBytes[5])
            connection.receive(minimumIncompleteLength: length - 1, maximumLength: length - 1) { body, _, _, error in
                guard let body, error == nil else { return }
                let frame = headerBytes + [UInt8](body)
                self.state.frames.append(frame)
                self.outstanding += 1
                self.state.maxOutstanding = max(self.state.maxOutstanding, self.outstanding)
                // Keep reading immediately so a pipelined second request would be noticed.
                self.receiveFrame(on: connection)

                let response = self.handler(frame)
                self.queue.asyncAfter(deadline: .now() + self.responseDelay) {
                    guard let response else { return }   // stay silent: request stays outstanding
                    self.outstanding -= 1
                    connection.send(content: Data(response), completion: .contentProcessed { _ in })
                }
            }
        }
    }

    private final class Flag: @unchecked Sendable {
        var isSet = false
    }

    // MARK: Canned responses

    /// Replies to FC 04 with register values equal to their own addresses (low 16 bits).
    static func echoAddresses(_ request: [UInt8]) -> [UInt8]? {
        let start = UInt16(request[8]) << 8 | UInt16(request[9])
        let count = UInt16(request[10]) << 8 | UInt16(request[11])
        let registers = (0..<count).map { start &+ $0 }
        return response(to: request, registers: registers)
    }

    static func response(to request: [UInt8], registers: [UInt16]) -> [UInt8] {
        var pdu: [UInt8] = [request[7], UInt8(registers.count * 2)]
        for r in registers { pdu += [UInt8(r >> 8), UInt8(r & 0xFF)] }
        let header = MBAPHeader(transactionID: UInt16(request[0]) << 8 | UInt16(request[1]),
                                length: UInt16(pdu.count + 1), unitID: request[6])
        return header.encoded + pdu
    }

    static func exception(to request: [UInt8], code: UInt8) -> [UInt8] {
        let header = MBAPHeader(transactionID: UInt16(request[0]) << 8 | UInt16(request[1]),
                                length: 3, unitID: request[6])
        return header.encoded + [request[7] | 0x80, code]
    }
}
