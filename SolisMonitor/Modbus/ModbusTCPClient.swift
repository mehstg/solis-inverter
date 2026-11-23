//
//  ModbusTCPClient.swift
//  SolisMonitor
//
//  A small, read-only Modbus TCP client built on Network.framework.
//
//  An application data unit (ADU) on TCP is a 7-byte MBAP header followed by the PDU:
//
//     0      2      4      6     7      8 …
//     ┌──────┬──────┬──────┬─────┬──────┬───────────────┐
//     │ TID  │ PID  │ LEN  │ UID │ FC   │ data …        │
//     └──────┴──────┴──────┴─────┴──────┴───────────────┘
//     TID  transaction ID (echoed back by the server)
//     PID  protocol ID, always 0 for Modbus
//     LEN  number of bytes that follow LEN (UID + PDU)
//     UID  unit / slave ID
//     FC   function code; the server sets bit 7 (FC | 0x80) to signal an exception
//     All multi-byte fields are big-endian.
//
//  Read-only: the only way to build a request is `ModbusFrame.readInputRegistersRequest`,
//  and every frame is checked against `ModbusReadOnlyPolicy` again right before it is
//  written to the socket. Write function codes (0x05, 0x06, 0x0F, 0x10, …) are refused.
//

import Foundation
import Network

// MARK: - Exception codes

/// Exception codes a Modbus server may return (Modbus Application Protocol v1.1b3, §7).
enum ModbusExceptionCode: Equatable, Sendable, CustomStringConvertible {
    case illegalFunction
    case illegalDataAddress
    case illegalDataValue
    case serverDeviceFailure
    case acknowledge
    case serverDeviceBusy
    case memoryParityError
    case gatewayPathUnavailable
    case gatewayTargetFailedToRespond
    case unknown(UInt8)

    init(rawValue: UInt8) {
        switch rawValue {
        case 0x01: self = .illegalFunction
        case 0x02: self = .illegalDataAddress
        case 0x03: self = .illegalDataValue
        case 0x04: self = .serverDeviceFailure
        case 0x05: self = .acknowledge
        case 0x06: self = .serverDeviceBusy
        case 0x08: self = .memoryParityError
        case 0x0A: self = .gatewayPathUnavailable
        case 0x0B: self = .gatewayTargetFailedToRespond
        default: self = .unknown(rawValue)
        }
    }

    var rawValue: UInt8 {
        switch self {
        case .illegalFunction: 0x01
        case .illegalDataAddress: 0x02
        case .illegalDataValue: 0x03
        case .serverDeviceFailure: 0x04
        case .acknowledge: 0x05
        case .serverDeviceBusy: 0x06
        case .memoryParityError: 0x08
        case .gatewayPathUnavailable: 0x0A
        case .gatewayTargetFailedToRespond: 0x0B
        case .unknown(let code): code
        }
    }

    var description: String {
        switch self {
        case .illegalFunction: "illegal function"
        case .illegalDataAddress: "illegal data address"
        case .illegalDataValue: "illegal data value"
        case .serverDeviceFailure: "server device failure"
        case .acknowledge: "acknowledge (busy processing)"
        case .serverDeviceBusy: "server device busy"
        case .memoryParityError: "memory parity error"
        case .gatewayPathUnavailable: "gateway path unavailable"
        case .gatewayTargetFailedToRespond: "inverter did not respond to the gateway"
        case .unknown(let code): String(format: "exception 0x%02X", code)
        }
    }
}

// MARK: - Errors

enum ModbusError: Error, Equatable, Sendable, LocalizedError {
    case invalidConfiguration(String)
    case invalidRequest(String)
    /// The client refused to send a function code that is not on the read-only allow-list.
    case functionCodeRefused(UInt8)
    case connectionFailed(String)
    case connectionClosed
    /// The TCP connection was never accepted. On an S2-WL-ST this usually means another
    /// client (typically Home Assistant) already holds its one Modbus TCP connection: the
    /// logger silently drops new connection attempts rather than refusing them.
    case connectTimeout
    /// Connected, but the reply didn't arrive in time.
    case timeout
    /// The server answered with an exception response.
    case exception(functionCode: UInt8, code: ModbusExceptionCode)
    case transactionMismatch(expected: UInt16, received: UInt16)
    case malformedResponse(String)

    var errorDescription: String? {
        switch self {
        case .invalidConfiguration(let reason): reason
        case .invalidRequest(let reason): "Invalid request: \(reason)"
        case .functionCodeRefused(let code):
            String(format: "Refused to send function code 0x%02X: this app is read-only", code)
        case .connectionFailed(let reason): reason
        case .connectionClosed: "Connection closed by the datalogger"
        case .connectTimeout: "Datalogger not accepting connections: it allows only one Modbus client"
        case .timeout: "No response (timed out)"
        case .exception(let functionCode, let code):
            String(format: "Inverter rejected request (FC 0x%02X): %@", functionCode, code.description)
        case .transactionMismatch(let expected, let received):
            "Reply was for transaction \(received), expected \(expected)"
        case .malformedResponse(let reason): "Malformed reply: \(reason)"
        }
    }
}

// MARK: - Read-only policy

/// The single place that decides which function codes may leave the device.
enum ModbusReadOnlyPolicy {
    /// Allow-list: both are register *reads*. The app itself only uses 0x04.
    static let permittedFunctionCodes: Set<UInt8> = [0x03, 0x04]

    /// Write codes, listed so tests can prove each is refused. Anything outside
    /// `permittedFunctionCodes` is refused whether or not it appears here.
    static let writeFunctionCodes: Set<UInt8> = [0x05, 0x06, 0x0F, 0x10, 0x16, 0x17]

    static func validate(functionCode: UInt8) throws {
        guard permittedFunctionCodes.contains(functionCode) else {
            throw ModbusError.functionCodeRefused(functionCode)
        }
    }

    /// Checks the function code byte of a fully encoded ADU.
    static func validate(outgoingFrame frame: Data) throws {
        let bytes = [UInt8](frame)
        guard bytes.count > MBAPHeader.size else {
            throw ModbusError.invalidRequest("frame is only \(bytes.count) bytes")
        }
        try validate(functionCode: bytes[MBAPHeader.size])
    }
}

// MARK: - MBAP header

struct MBAPHeader: Equatable, Sendable {
    static let size = 7

    var transactionID: UInt16
    var protocolID: UInt16
    /// Number of bytes that follow this field: unit ID + PDU.
    var length: UInt16
    var unitID: UInt8

    init(transactionID: UInt16, protocolID: UInt16 = 0, length: UInt16, unitID: UInt8) {
        self.transactionID = transactionID
        self.protocolID = protocolID
        self.length = length
        self.unitID = unitID
    }

    init(decoding bytes: [UInt8]) throws {
        guard bytes.count >= Self.size else {
            throw ModbusError.malformedResponse("header is \(bytes.count) bytes, expected \(Self.size)")
        }
        transactionID = UInt16(bytes[0]) << 8 | UInt16(bytes[1])
        protocolID = UInt16(bytes[2]) << 8 | UInt16(bytes[3])
        length = UInt16(bytes[4]) << 8 | UInt16(bytes[5])
        unitID = bytes[6]
    }

    var encoded: [UInt8] {
        [UInt8(transactionID >> 8), UInt8(transactionID & 0xFF),
         UInt8(protocolID >> 8), UInt8(protocolID & 0xFF),
         UInt8(length >> 8), UInt8(length & 0xFF),
         unitID]
    }
}

// MARK: - Frame encoding / decoding (pure functions, unit tested)

enum ModbusFrame {
    static let readInputRegisters: UInt8 = 0x04
    /// Modbus limit for one read-registers request.
    static let maxRegistersPerRead: UInt16 = 125

    /// Encodes a complete FC 04 request ADU.
    static func readInputRegistersRequest(
        transactionID: UInt16, unitID: UInt8, startAddress: UInt16, count: UInt16
    ) throws -> Data {
        try readRegistersRequest(functionCode: readInputRegisters, transactionID: transactionID,
                                 unitID: unitID, startAddress: startAddress, count: count)
    }

    private static func readRegistersRequest(
        functionCode: UInt8, transactionID: UInt16, unitID: UInt8, startAddress: UInt16, count: UInt16
    ) throws -> Data {
        try ModbusReadOnlyPolicy.validate(functionCode: functionCode)
        guard (1...maxRegistersPerRead).contains(count) else {
            throw ModbusError.invalidRequest("register count \(count) must be 1–\(maxRegistersPerRead)")
        }
        guard Int(startAddress) + Int(count) <= 0x1_0000 else {
            throw ModbusError.invalidRequest("registers \(startAddress)+\(count) run past 65535")
        }
        let header = MBAPHeader(transactionID: transactionID, length: 6, unitID: unitID)
        let pdu: [UInt8] = [functionCode,
                            UInt8(startAddress >> 8), UInt8(startAddress & 0xFF),
                            UInt8(count >> 8), UInt8(count & 0xFF)]
        return Data(header.encoded + pdu)
    }

    /// Validates a complete response ADU and returns the register values.
    ///
    /// Throws `ModbusError.exception` for an exception response, and
    /// `transactionMismatch` / `malformedResponse` for anything that doesn't match the request.
    static func decodeReadRegistersResponse(
        _ frame: Data, transactionID: UInt16, unitID: UInt8,
        functionCode: UInt8 = readInputRegisters, expectedCount: UInt16
    ) throws -> [UInt16] {
        let bytes = [UInt8](frame)
        let header = try MBAPHeader(decoding: bytes)

        guard header.protocolID == 0 else {
            throw ModbusError.malformedResponse("protocol ID is \(header.protocolID), expected 0")
        }
        guard Int(header.length) == bytes.count - 6 else {
            throw ModbusError.malformedResponse("length field says \(header.length) bytes, frame has \(bytes.count - 6)")
        }
        guard header.transactionID == transactionID else {
            throw ModbusError.transactionMismatch(expected: transactionID, received: header.transactionID)
        }
        guard header.unitID == unitID else {
            throw ModbusError.malformedResponse("unit ID is \(header.unitID), expected \(unitID)")
        }
        guard bytes.count >= MBAPHeader.size + 2 else {
            throw ModbusError.malformedResponse("PDU is too short")
        }

        let returnedFunction = bytes[7]
        if returnedFunction == functionCode | 0x80 {
            guard bytes.count == MBAPHeader.size + 2 else {
                throw ModbusError.malformedResponse("exception reply has \(bytes.count) bytes, expected 9")
            }
            throw ModbusError.exception(functionCode: functionCode, code: ModbusExceptionCode(rawValue: bytes[8]))
        }
        guard returnedFunction == functionCode else {
            throw ModbusError.malformedResponse(String(format: "function code 0x%02X, expected 0x%02X",
                                                       returnedFunction, functionCode))
        }

        let byteCount = Int(bytes[8])
        guard byteCount == Int(expectedCount) * 2 else {
            throw ModbusError.malformedResponse("\(byteCount) data bytes, expected \(Int(expectedCount) * 2)")
        }
        guard bytes.count == MBAPHeader.size + 2 + byteCount else {
            throw ModbusError.malformedResponse("byte count \(byteCount) doesn't match frame size \(bytes.count)")
        }

        let data = bytes[(MBAPHeader.size + 2)...]
        return stride(from: data.startIndex, to: data.endIndex, by: 2).map {
            UInt16(data[$0]) << 8 | UInt16(data[$0 + 1])
        }
    }
}

// MARK: - Transport

/// A Modbus TCP client for one host/port/unit.
///
/// Requests are strictly sequential: a second call waits until the first has completed,
/// because many dataloggers can only handle one request at a time. After a timeout or any
/// framing problem the TCP connection is dropped, so a late reply can never be mistaken
/// for the answer to a later request; the next call reconnects.
actor ModbusTCPClient {
    struct Configuration: Equatable, Sendable {
        var host: String
        var port: UInt16 = 502
        var unitID: UInt8 = 1
        /// Applies to connecting, and separately to each request/response exchange.
        var timeout: TimeInterval = 3
    }

    nonisolated let configuration: Configuration

    private var connection: NWConnection?
    private var nextTransactionID: UInt16 = 1
    private let queue = DispatchQueue(label: "SolisMonitor.ModbusTCPClient")

    private var exchangeInProgress = false
    private var waitingForTurn: [CheckedContinuation<Void, Never>] = []

    init(configuration: Configuration) {
        self.configuration = configuration
    }

    // MARK: Public API

    /// Opens the TCP connection if it isn't already open. Reads connect on demand,
    /// so calling this is optional.
    func connect() async throws {
        await waitForTurn()
        defer { finishTurn() }
        _ = try await readyConnection()
    }

    /// Closes the connection. Safe to call at any time; an in-flight request fails immediately.
    func disconnect() {
        connection?.stateUpdateHandler = nil
        connection?.cancel()
        connection = nil
    }

    /// FC 04: read `count` input registers starting at the 0-based `startAddress`.
    func readInputRegisters(startAddress: UInt16, count: UInt16) async throws -> [UInt16] {
        await waitForTurn()
        defer { finishTurn() }

        let transactionID = takeTransactionID()
        let request = try ModbusFrame.readInputRegistersRequest(
            transactionID: transactionID, unitID: configuration.unitID,
            startAddress: startAddress, count: count)
        let response = try await exchange(request)
        do {
            return try ModbusFrame.decodeReadRegistersResponse(
                response, transactionID: transactionID, unitID: configuration.unitID,
                expectedCount: count)
        } catch let error as ModbusError {
            // An exception reply is a well-formed answer: the stream is still in sync.
            if case .exception = error { throw error }
            disconnect()
            throw error
        }
    }

    // MARK: Internals (internal rather than private so tests can reach them)

    /// Sends one ADU and returns the complete response ADU.
    /// This is the only path to the socket, and it re-checks the read-only policy.
    func exchange(_ request: Data) async throws -> Data {
        try ModbusReadOnlyPolicy.validate(outgoingFrame: request)

        let connection = try await readyConnection()
        let queue = self.queue
        let deadline = DispatchTime.now() + configuration.timeout
        do {
            return try await withTaskCancellationHandler {
                try await Self.send(request, on: connection, queue: queue, deadline: deadline)
                let headerBytes = try await Self.receive(exactly: MBAPHeader.size, on: connection,
                                                         queue: queue, deadline: deadline)
                let header = try MBAPHeader(decoding: [UInt8](headerBytes))
                guard header.protocolID == 0, (2...254).contains(header.length) else {
                    throw ModbusError.malformedResponse("bad MBAP header (protocol \(header.protocolID), length \(header.length))")
                }
                let body = try await Self.receive(exactly: Int(header.length) - 1, on: connection,
                                                  queue: queue, deadline: deadline)
                return headerBytes + body
            } onCancel: {
                connection.cancel()
            }
        } catch {
            disconnect()
            if Task.isCancelled { throw CancellationError() }
            throw error
        }
    }

    func takeTransactionID() -> UInt16 {
        let id = nextTransactionID
        nextTransactionID &+= 1
        if nextTransactionID == 0 { nextTransactionID = 1 }
        return id
    }

    // MARK: One request at a time

    private func waitForTurn() async {
        if !exchangeInProgress {
            exchangeInProgress = true
            return
        }
        await withCheckedContinuation { waitingForTurn.append($0) }
        // `finishTurn` handed the turn straight to us; `exchangeInProgress` is still true.
    }

    private func finishTurn() {
        if waitingForTurn.isEmpty {
            exchangeInProgress = false
        } else {
            waitingForTurn.removeFirst().resume()
        }
    }

    // MARK: Connection

    private func readyConnection() async throws -> NWConnection {
        if let connection, case .ready = connection.state {
            return connection
        }
        disconnect()

        let host = configuration.host.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !host.isEmpty else {
            throw ModbusError.invalidConfiguration("No inverter address set")
        }
        guard configuration.port != 0, let port = NWEndpoint.Port(rawValue: configuration.port) else {
            throw ModbusError.invalidConfiguration("Port \(configuration.port) is not valid")
        }

        let tcp = NWProtocolTCP.Options()
        tcp.noDelay = true
        tcp.connectionTimeout = max(1, Int(configuration.timeout.rounded(.up)))
        tcp.enableKeepalive = true
        tcp.keepaliveIdle = 30
        let newConnection = NWConnection(host: NWEndpoint.Host(host), port: port,
                                         using: NWParameters(tls: nil, tcp: tcp))
        connection = newConnection

        let queue = self.queue
        let deadline = DispatchTime.now() + configuration.timeout
        do {
            try await withTaskCancellationHandler {
                try await Self.waitUntilReady(newConnection, queue: queue, deadline: deadline)
            } onCancel: {
                newConnection.cancel()
            }
        } catch {
            disconnect()
            if Task.isCancelled { throw CancellationError() }
            if case ModbusError.timeout = error { throw ModbusError.connectTimeout }
            throw error
        }
        return newConnection
    }

    private static func waitUntilReady(_ connection: NWConnection, queue: DispatchQueue,
                                       deadline: DispatchTime) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            let once = ResumeOnce(continuation)
            connection.stateUpdateHandler = { state in
                switch state {
                case .ready:
                    once.resume(returning: ())
                case .waiting(let error), .failed(let error):
                    // `.waiting` means "can't connect right now" (refused, unreachable,
                    // local-network permission denied). We handle retries ourselves.
                    if case .posix(.ETIMEDOUT) = error {
                        once.resume(throwing: ModbusError.connectTimeout)
                    } else {
                        once.resume(throwing: ModbusError.connectionFailed(describe(error)))
                    }
                case .cancelled:
                    once.resume(throwing: ModbusError.connectionClosed)
                default:
                    break
                }
            }
            once.timeOut(at: deadline, on: queue, cancelling: connection)
            connection.start(queue: queue)
        }
    }

    private static func send(_ data: Data, on connection: NWConnection, queue: DispatchQueue,
                             deadline: DispatchTime) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            let once = ResumeOnce(continuation)
            once.timeOut(at: deadline, on: queue, cancelling: connection)
            connection.send(content: data, completion: .contentProcessed { error in
                if let error {
                    once.resume(throwing: ModbusError.connectionFailed(describe(error)))
                } else {
                    once.resume(returning: ())
                }
            })
        }
    }

    private static func receive(exactly count: Int, on connection: NWConnection, queue: DispatchQueue,
                                deadline: DispatchTime) async throws -> Data {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Data, Error>) in
            let once = ResumeOnce(continuation)
            once.timeOut(at: deadline, on: queue, cancelling: connection)
            connection.receive(minimumIncompleteLength: count, maximumLength: count) { data, _, isComplete, error in
                if let data, data.count == count {
                    once.resume(returning: data)
                } else if let error {
                    once.resume(throwing: ModbusError.connectionFailed(describe(error)))
                } else if isComplete {
                    once.resume(throwing: ModbusError.connectionClosed)
                } else {
                    once.resume(throwing: ModbusError.malformedResponse("short read (\(data?.count ?? 0) of \(count) bytes)"))
                }
            }
        }
    }

    /// Human-readable text for Network.framework errors.
    static func describe(_ error: NWError) -> String {
        switch error {
        case .posix(let code):
            switch code {
            case .ECONNREFUSED:
                return "Connection refused: is Modbus TCP enabled on the datalogger?"
            case .EHOSTUNREACH, .ENETUNREACH:
                return "Can't reach the inverter: check Wi-Fi, and Local Network access in Settings"
            case .ETIMEDOUT:
                return "Connection timed out"
            default:
                return String(cString: strerror(code.rawValue))
            }
        case .dns(let code):
            // kDNSServiceErr_PolicyDenied: the user declined local network access.
            if code == -65570 {
                return "Local network access is off: Settings › Privacy & Security › Local Network"
            }
            return "Couldn't resolve the inverter address (DNS error \(code))"
        default:
            return error.localizedDescription
        }
    }
}

/// Lets a continuation be resumed from whichever of several callbacks fires first.
private final class ResumeOnce<Value: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<Value, Error>?

    init(_ continuation: CheckedContinuation<Value, Error>) {
        self.continuation = continuation
    }

    func resume(returning value: Value) {
        take()?.resume(returning: value)
    }

    /// Returns true if this call resumed the continuation (i.e. it won the race).
    @discardableResult
    func resume(throwing error: Error) -> Bool {
        guard let continuation = take() else { return false }
        continuation.resume(throwing: error)
        return true
    }

    /// At `deadline`, fails with `ModbusError.timeout` and cancels `connection`, unless the
    /// operation has already finished. Cancelling makes NWConnection complete any pending
    /// send/receive with an error, so nothing is left waiting.
    func timeOut(at deadline: DispatchTime, on queue: DispatchQueue, cancelling connection: NWConnection) {
        queue.asyncAfter(deadline: deadline) { [self] in
            if resume(throwing: ModbusError.timeout) {
                connection.cancel()
            }
        }
    }

    private func take() -> CheckedContinuation<Value, Error>? {
        lock.lock()
        defer { lock.unlock() }
        let taken = continuation
        continuation = nil
        return taken
    }
}
