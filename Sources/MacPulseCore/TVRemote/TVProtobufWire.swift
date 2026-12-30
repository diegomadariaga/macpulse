import Foundation

/// Codificador/decodificador Protobuf minimalista (varint y length-delimited)
/// sin dependencias externas para Android TV Remote Protocol v2.
public struct TVProtobufWriter: Sendable {
    public private(set) var data = Data()

    public init() {}

    public mutating func writeVarint(_ value: UInt64) {
        var v = value
        while v >= 0x80 {
            data.append(UInt8((v & 0x7F) | 0x80))
            v >>= 7
        }
        data.append(UInt8(v))
    }

    public mutating func writeTag(fieldNumber: Int, wireType: Int) {
        writeVarint(UInt64((fieldNumber << 3) | wireType))
    }

    public mutating func writeInt32(fieldNumber: Int, value: Int32, omitIfZero: Bool = false) {
        if omitIfZero && value == 0 { return }
        writeTag(fieldNumber: fieldNumber, wireType: 0)
        // Protobuf encodes negative int32 as 10-byte two's complement varint
        writeVarint(UInt64(bitPattern: Int64(value)))
    }

    public mutating func writeUInt32(fieldNumber: Int, value: UInt32, omitIfZero: Bool = false) {
        if omitIfZero && value == 0 { return }
        writeTag(fieldNumber: fieldNumber, wireType: 0)
        writeVarint(UInt64(value))
    }

    public mutating func writeBool(fieldNumber: Int, value: Bool, omitIfFalse: Bool = false) {
        if omitIfFalse && !value { return }
        writeTag(fieldNumber: fieldNumber, wireType: 0)
        data.append(value ? 1 : 0)
    }

    public mutating func writeBytes(fieldNumber: Int, value: Data, omitIfEmpty: Bool = false) {
        if omitIfEmpty && value.isEmpty { return }
        writeTag(fieldNumber: fieldNumber, wireType: 2)
        writeVarint(UInt64(value.count))
        data.append(value)
    }

    public mutating func writeString(fieldNumber: Int, value: String, omitIfEmpty: Bool = false) {
        if omitIfEmpty && value.isEmpty { return }
        writeBytes(fieldNumber: fieldNumber, value: Data(value.utf8), omitIfEmpty: omitIfEmpty)
    }

    public mutating func writeMessage(fieldNumber: Int, _ body: (inout TVProtobufWriter) -> Void) {
        var nested = TVProtobufWriter()
        body(&nested)
        writeBytes(fieldNumber: fieldNumber, value: nested.data, omitIfEmpty: false)
    }

    /// Antepone la longitud como varint base-128 según el framing de Android TV Remote v2.
    public func framed() -> Data {
        var header = TVProtobufWriter()
        header.writeVarint(UInt64(data.count))
        header.data.append(data)
        return header.data
    }
}

public enum TVProtobufFieldValue: Sendable, Equatable {
    case varint(UInt64)
    case lengthDelimited(Data)
    case fixed64(Data)
    case fixed32(Data)
}

public struct TVProtobufField: Sendable, Equatable {
    public let number: Int
    public let value: TVProtobufFieldValue

    public var varintValue: UInt64? {
        if case .varint(let v) = value { return v }
        return nil
    }

    public var int32Value: Int32? {
        guard let v = varintValue else { return nil }
        return Int32(truncatingIfNeeded: v)
    }

    public var uint32Value: UInt32? {
        guard let v = varintValue else { return nil }
        return UInt32(truncatingIfNeeded: v)
    }

    public var boolValue: Bool? {
        guard let v = varintValue else { return nil }
        return v != 0
    }

    public var bytesValue: Data? {
        if case .lengthDelimited(let d) = value { return d }
        return nil
    }

    public var stringValue: String? {
        guard let d = bytesValue else { return nil }
        return String(data: d, encoding: .utf8)
    }
}

public enum TVProtobufReader {
    public static func readVarint(from data: Data, at index: inout Int) -> UInt64? {
        var result: UInt64 = 0
        var shift: UInt64 = 0
        while index < data.count {
            let byte = data[data.startIndex + index]
            index += 1
            if shift == 63 && byte > 0x01 {
                return nil
            }
            result |= UInt64(byte & 0x7F) << shift
            if (byte & 0x80) == 0 {
                return result
            }
            shift += 7
            if shift >= 64 {
                return nil
            }
        }
        return nil
    }

    public static func parseFields(from data: Data) throws -> [TVProtobufField] {
        var fields: [TVProtobufField] = []
        var index = 0
        while index < data.count {
            guard let tag = readVarint(from: data, at: &index) else {
                throw TVRemoteError.protocolError("Varint de etiqueta truncado")
            }
            let fieldNumber = Int(tag >> 3)
            let wireType = Int(tag & 0x07)
            guard fieldNumber > 0 else {
                throw TVRemoteError.protocolError("Número de campo Protobuf inválido")
            }

            switch wireType {
            case 0:
                guard let value = readVarint(from: data, at: &index) else {
                    throw TVRemoteError.protocolError("Varint truncado en campo \(fieldNumber)")
                }
                fields.append(TVProtobufField(number: fieldNumber, value: .varint(value)))
            case 1:
                guard index + 8 <= data.count else {
                    throw TVRemoteError.protocolError("Campo fixed64 truncado en \(fieldNumber)")
                }
                let start = data.startIndex + index
                fields.append(TVProtobufField(number: fieldNumber, value: .fixed64(Data(data[start..<(start + 8)]))))
                index += 8
            case 2:
                guard let length64 = readVarint(from: data, at: &index),
                    length64 <= UInt64(data.count - index)
                else {
                    throw TVRemoteError.protocolError("Campo length-delimited truncado en \(fieldNumber)")
                }
                let length = Int(length64)
                let start = data.startIndex + index
                fields.append(TVProtobufField(number: fieldNumber, value: .lengthDelimited(Data(data[start..<(start + length)]))))
                index += length
            case 5:
                guard index + 4 <= data.count else {
                    throw TVRemoteError.protocolError("Campo fixed32 truncado en \(fieldNumber)")
                }
                let start = data.startIndex + index
                fields.append(TVProtobufField(number: fieldNumber, value: .fixed32(Data(data[start..<(start + 4)]))))
                index += 4
            default:
                throw TVRemoteError.protocolError("Wire type Protobuf no soportado: \(wireType)")
            }
        }
        return fields
    }
}

/// Acumulador de frames con prefijo varint sobre un stream TLS/TCP.
public struct TVMessageFramer: Sendable {
    private var buffer = Data()
    private let maxMessageSize: Int

    public init(maxMessageSize: Int = 1_048_576) {
        self.maxMessageSize = maxMessageSize
    }

    public mutating func append(_ chunk: Data) throws -> [Data] {
        guard !chunk.isEmpty else { return [] }
        buffer.append(chunk)
        var messages: [Data] = []

        while !buffer.isEmpty {
            var cursor = 0
            guard let length64 = TVProtobufReader.readVarint(from: buffer, at: &cursor) else {
                // Varint incompleto; esperar más bytes (o fallar si excede longitud máxima de varint)
                if buffer.count >= 10 {
                    throw TVRemoteError.protocolError("Prefijo de longitud varint inválido")
                }
                break
            }
            guard length64 <= UInt64(maxMessageSize) else {
                throw TVRemoteError.protocolError("Mensaje excede el tamaño máximo permitido (\(length64) bytes)")
            }
            let length = Int(length64)
            guard buffer.count - cursor >= length else {
                break
            }
            let payloadStart = buffer.startIndex + cursor
            let payloadEnd = payloadStart + length
            messages.append(Data(buffer[payloadStart..<payloadEnd]))
            buffer.removeSubrange(buffer.startIndex..<payloadEnd)
        }

        return messages
    }

    public mutating func reset() {
        buffer.removeAll(keepingCapacity: false)
    }
}
