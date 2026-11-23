//
//  ModbusFrameTests.swift
//  Encoding and decoding of Modbus TCP frames, plus the read-only policy.
//

import Foundation
import Testing
@testable import SolisMonitor

@Suite("Modbus frame encoding")
struct ModbusFrameEncodingTests {
    @Test func readInputRegistersRequestBytes() throws {
        // 33049 = 0x8119, read 4 registers, transaction 0x1234, unit 1
        let frame = try ModbusFrame.readInputRegistersRequest(
            transactionID: 0x1234, unitID: 1, startAddress: 33049, count: 4)
        #expect([UInt8](frame) == [
            0x12, 0x34,  // transaction ID
            0x00, 0x00,  // protocol ID
            0x00, 0x06,  // length: unit + FC + address(2) + count(2)
            0x01,        // unit ID
            0x04,        // FC 04 read input registers
            0x81, 0x19,  // start address
            0x00, 0x04,  // quantity
        ])
    }

    @Test func requestUsesGivenUnitAndMaxCount() throws {
        let frame = [UInt8](try ModbusFrame.readInputRegistersRequest(
            transactionID: 0xFFFF, unitID: 247, startAddress: 0, count: 125))
        #expect(frame[0...1] == [0xFF, 0xFF])
        #expect(frame[6] == 247)
        #expect(frame[10...11] == [0x00, 0x7D])
    }

    @Test(arguments: [UInt16(0), 126, 1000])
    func rejectsInvalidCounts(count: UInt16) {
        #expect(throws: ModbusError.self) {
            _ = try ModbusFrame.readInputRegistersRequest(transactionID: 1, unitID: 1, startAddress: 0, count: count)
        }
    }

    @Test func rejectsRangePastEndOfAddressSpace() {
        #expect(throws: ModbusError.self) {
            _ = try ModbusFrame.readInputRegistersRequest(transactionID: 1, unitID: 1, startAddress: 65535, count: 2)
        }
        #expect(throws: Never.self) {
            _ = try ModbusFrame.readInputRegistersRequest(transactionID: 1, unitID: 1, startAddress: 65535, count: 1)
        }
    }

    @Test func mbapHeaderRoundTrip() throws {
        let header = MBAPHeader(transactionID: 0xBEEF, length: 0x0107, unitID: 9)
        #expect(try MBAPHeader(decoding: header.encoded) == header)
        #expect(header.encoded == [0xBE, 0xEF, 0x00, 0x00, 0x01, 0x07, 0x09])
    }
}

@Suite("Modbus frame decoding")
struct ModbusFrameDecodingTests {
    /// Builds a well-formed FC 04 response.
    static func response(tid: UInt16, unit: UInt8 = 1, fc: UInt8 = 0x04, registers: [UInt16]) -> Data {
        var pdu: [UInt8] = [fc, UInt8(registers.count * 2)]
        for r in registers { pdu += [UInt8(r >> 8), UInt8(r & 0xFF)] }
        let header = MBAPHeader(transactionID: tid, length: UInt16(pdu.count + 1), unitID: unit)
        return Data(header.encoded + pdu)
    }

    @Test func decodesRegistersBigEndian() throws {
        let frame = Self.response(tid: 7, registers: [0x0102, 0xFFFE, 0x0000])
        let values = try ModbusFrame.decodeReadRegistersResponse(frame, transactionID: 7, unitID: 1, expectedCount: 3)
        #expect(values == [0x0102, 0xFFFE, 0x0000])
    }

    @Test func decodesFrameFromSlicedData() throws {
        // Data slices keep their parent's indices; decoding must not assume startIndex == 0.
        let padded = Data([0xAA, 0xBB]) + Self.response(tid: 3, registers: [42])
        let slice = padded[2...]
        #expect(try ModbusFrame.decodeReadRegistersResponse(slice, transactionID: 3, unitID: 1, expectedCount: 1) == [42])
    }

    @Test func decodesExceptionResponse() {
        // FC 0x84 = 0x04 | 0x80, exception code 0x02 (illegal data address)
        let frame = Data([0x00, 0x05, 0x00, 0x00, 0x00, 0x03, 0x01, 0x84, 0x02])
        #expect(throws: ModbusError.exception(functionCode: 0x04, code: .illegalDataAddress)) {
            _ = try ModbusFrame.decodeReadRegistersResponse(frame, transactionID: 5, unitID: 1, expectedCount: 2)
        }
    }

    @Test(arguments: [
        (UInt8(0x01), ModbusExceptionCode.illegalFunction),
        (0x03, .illegalDataValue),
        (0x04, .serverDeviceFailure),
        (0x06, .serverDeviceBusy),
        (0x0A, .gatewayPathUnavailable),
        (0x0B, .gatewayTargetFailedToRespond),
        (0x42, .unknown(0x42)),
    ])
    func exceptionCodeMapping(raw: UInt8, expected: ModbusExceptionCode) {
        #expect(ModbusExceptionCode(rawValue: raw) == expected)
        #expect(expected.rawValue == raw)
    }

    @Test func rejectsWrongTransactionID() {
        let frame = Self.response(tid: 9, registers: [1])
        #expect(throws: ModbusError.transactionMismatch(expected: 8, received: 9)) {
            _ = try ModbusFrame.decodeReadRegistersResponse(frame, transactionID: 8, unitID: 1, expectedCount: 1)
        }
    }

    @Test func rejectsWrongUnitID() {
        let frame = Self.response(tid: 1, unit: 2, registers: [1])
        #expect(throws: ModbusError.self) {
            _ = try ModbusFrame.decodeReadRegistersResponse(frame, transactionID: 1, unitID: 1, expectedCount: 1)
        }
    }

    @Test func rejectsNonZeroProtocolID() {
        var bytes = [UInt8](Self.response(tid: 1, registers: [1]))
        bytes[3] = 0x01
        #expect(throws: ModbusError.self) {
            _ = try ModbusFrame.decodeReadRegistersResponse(Data(bytes), transactionID: 1, unitID: 1, expectedCount: 1)
        }
    }

    @Test func rejectsLengthFieldMismatch() {
        var bytes = [UInt8](Self.response(tid: 1, registers: [1, 2]))
        bytes[5] += 1
        #expect(throws: ModbusError.self) {
            _ = try ModbusFrame.decodeReadRegistersResponse(Data(bytes), transactionID: 1, unitID: 1, expectedCount: 2)
        }
    }

    @Test func rejectsUnexpectedRegisterCount() {
        let frame = Self.response(tid: 1, registers: [1, 2])
        #expect(throws: ModbusError.self) {
            _ = try ModbusFrame.decodeReadRegistersResponse(frame, transactionID: 1, unitID: 1, expectedCount: 3)
        }
    }

    @Test func rejectsWrongFunctionCode() {
        let frame = Self.response(tid: 1, fc: 0x03, registers: [1])
        #expect(throws: ModbusError.self) {
            _ = try ModbusFrame.decodeReadRegistersResponse(frame, transactionID: 1, unitID: 1, expectedCount: 1)
        }
    }

    @Test func rejectsTruncatedFrames() {
        let full = [UInt8](Self.response(tid: 1, registers: [1, 2]))
        for length in 0..<full.count {
            #expect(throws: ModbusError.self) {
                _ = try ModbusFrame.decodeReadRegistersResponse(Data(full.prefix(length)), transactionID: 1,
                                                                unitID: 1, expectedCount: 2)
            }
        }
    }
}

@Suite("Read-only policy")
struct ModbusReadOnlyPolicyTests {
    @Test(arguments: [UInt8(0x05), 0x06, 0x0F, 0x10, 0x16, 0x17])
    func refusesWriteFunctionCodes(code: UInt8) {
        #expect(throws: ModbusError.functionCodeRefused(code)) {
            try ModbusReadOnlyPolicy.validate(functionCode: code)
        }
    }

    @Test func refusesEverythingNotAllowListed() {
        for code in UInt8.min...UInt8.max where !ModbusReadOnlyPolicy.permittedFunctionCodes.contains(code) {
            #expect(throws: ModbusError.functionCodeRefused(code)) {
                try ModbusReadOnlyPolicy.validate(functionCode: code)
            }
        }
        #expect(ModbusReadOnlyPolicy.permittedFunctionCodes.isDisjoint(with: ModbusReadOnlyPolicy.writeFunctionCodes))
    }

    @Test func refusesHandBuiltWriteFrame() {
        // FC 06 write single register 43110 = 0x0023: must never reach the wire.
        let frame = Data([0x00, 0x01, 0x00, 0x00, 0x00, 0x06, 0x01, 0x06, 0xA8, 0x66, 0x00, 0x23])
        #expect(throws: ModbusError.functionCodeRefused(0x06)) {
            try ModbusReadOnlyPolicy.validate(outgoingFrame: frame)
        }
    }

    @Test func allowsReadInputRegistersFrame() throws {
        let frame = try ModbusFrame.readInputRegistersRequest(transactionID: 1, unitID: 1, startAddress: 33000, count: 10)
        #expect(throws: Never.self) { try ModbusReadOnlyPolicy.validate(outgoingFrame: frame) }
    }
}
