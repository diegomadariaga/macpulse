import Foundation

// MARK: - Mensajes del protocolo de emparejamiento Polo (puerto 6467)

public enum TVPairingStatus: UInt32, Sendable {
    case ok = 200
    case error = 400
    case badConfiguration = 401
    case badSecret = 402
}

public enum TVPairingEncodingType: UInt32, Sendable {
    case unknown = 0
    case alphanumeric = 1
    case numeric = 2
    case hexadecimal = 3
    case qrCode = 4
}

public enum TVPairingRoleType: UInt32, Sendable {
    case unknown = 0
    case input = 1
    case output = 2
}

public enum TVPairingPayload: Sendable, Equatable {
    case pairingRequestAck(serverName: String?)
    case options
    case configurationAck
    case secretAck(Data)
    case unknown
}

public struct TVPairingMessage: Sendable, Equatable {
    public let protocolVersion: UInt32
    public let status: UInt32
    public let payload: TVPairingPayload

    public static func encodePairingRequest(serviceName: String = "atvremote", clientName: String = "MacPulse") -> Data {
        var writer = TVProtobufWriter()
        writer.writeUInt32(fieldNumber: 1, value: 2)
        writer.writeUInt32(fieldNumber: 2, value: TVPairingStatus.ok.rawValue)
        writer.writeMessage(fieldNumber: 10) { req in
            req.writeString(fieldNumber: 1, value: serviceName)
            req.writeString(fieldNumber: 2, value: clientName)
        }
        return writer.framed()
    }

    public static func encodeOptions(symbolLength: UInt32 = 6) -> Data {
        var writer = TVProtobufWriter()
        writer.writeUInt32(fieldNumber: 1, value: 2)
        writer.writeUInt32(fieldNumber: 2, value: TVPairingStatus.ok.rawValue)
        writer.writeMessage(fieldNumber: 20) { opts in
            opts.writeMessage(fieldNumber: 1) { enc in
                enc.writeUInt32(fieldNumber: 1, value: TVPairingEncodingType.hexadecimal.rawValue)
                enc.writeUInt32(fieldNumber: 2, value: symbolLength)
            }
            opts.writeUInt32(fieldNumber: 3, value: TVPairingRoleType.input.rawValue)
        }
        return writer.framed()
    }

    public static func encodeConfiguration(symbolLength: UInt32 = 6) -> Data {
        var writer = TVProtobufWriter()
        writer.writeUInt32(fieldNumber: 1, value: 2)
        writer.writeUInt32(fieldNumber: 2, value: TVPairingStatus.ok.rawValue)
        writer.writeMessage(fieldNumber: 30) { cfg in
            cfg.writeMessage(fieldNumber: 1) { enc in
                enc.writeUInt32(fieldNumber: 1, value: TVPairingEncodingType.hexadecimal.rawValue)
                enc.writeUInt32(fieldNumber: 2, value: symbolLength)
            }
            cfg.writeUInt32(fieldNumber: 2, value: TVPairingRoleType.input.rawValue)
        }
        return writer.framed()
    }

    public static func encodeSecret(_ hash: Data) -> Data {
        var writer = TVProtobufWriter()
        writer.writeUInt32(fieldNumber: 1, value: 2)
        writer.writeUInt32(fieldNumber: 2, value: TVPairingStatus.ok.rawValue)
        writer.writeMessage(fieldNumber: 40) { sec in
            sec.writeBytes(fieldNumber: 1, value: hash)
        }
        return writer.framed()
    }

    public static func decode(from data: Data) throws -> TVPairingMessage {
        let fields = try TVProtobufReader.parseFields(from: data)
        var protocolVersion: UInt32 = 2
        var status: UInt32 = 0
        var payload: TVPairingPayload = .unknown

        for field in fields {
            switch field.number {
            case 1:
                protocolVersion = field.uint32Value ?? protocolVersion
            case 2:
                status = field.uint32Value ?? status
            case 11:
                var serverName: String?
                if let subData = field.bytesValue {
                    let subFields = try TVProtobufReader.parseFields(from: subData)
                    serverName = subFields.first(where: { $0.number == 1 })?.stringValue
                }
                payload = .pairingRequestAck(serverName: serverName)
            case 20:
                payload = .options
            case 31:
                payload = .configurationAck
            case 41:
                var secret = Data()
                if let subData = field.bytesValue {
                    let subFields = try TVProtobufReader.parseFields(from: subData)
                    secret = subFields.first(where: { $0.number == 1 })?.bytesValue ?? Data()
                }
                payload = .secretAck(secret)
            default:
                break
            }
        }

        return TVPairingMessage(protocolVersion: protocolVersion, status: status, payload: payload)
    }
}

// MARK: - Mensajes del protocolo de control remoto (puerto 6466)

public struct TVRemoteDeviceInfo: Sendable, Equatable {
    public let model: String
    public let vendor: String
    public let packageName: String
    public let appVersion: String
}

public struct TVRemoteTextFieldStatus: Sendable, Equatable {
    public let counterField: Int32
    public let value: String
    public let start: Int32
    public let end: Int32
    public let label: String
}

public enum TVIncomingRemoteMessage: Sendable, Equatable {
    case configure(supportedFeatures: Int32, deviceInfo: TVRemoteDeviceInfo)
    case setActive(Int32)
    case error(value: Bool)
    case pingRequest(val1: Int32)
    case imeKeyInject(appPackage: String, appLabel: String, imeCounter: Int32, textField: TVRemoteTextFieldStatus?)
    case imeBatchEdit(imeCounter: Int32, fieldCounter: Int32)
    case imeShowRequest(textField: TVRemoteTextFieldStatus?)
    case start(isPoweredOn: Bool)
    case setVolumeLevel(level: Int, max: Int, muted: Bool)
    case unknown
}

public enum TVRemoteMessageCodec {
    public static func encodeConfigure(
        features: TVRemoteFeature,
        packageName: String = "atvremote",
        appVersion: String = "1.0.0"
    ) -> Data {
        var writer = TVProtobufWriter()
        writer.writeMessage(fieldNumber: 1) { cfg in
            cfg.writeInt32(fieldNumber: 1, value: features.rawValue)
            cfg.writeMessage(fieldNumber: 2) { info in
                info.writeInt32(fieldNumber: 3, value: 1)
                info.writeString(fieldNumber: 4, value: "1")
                info.writeString(fieldNumber: 5, value: packageName)
                info.writeString(fieldNumber: 6, value: appVersion)
            }
        }
        return writer.framed()
    }

    public static func encodeSetActive(_ features: TVRemoteFeature) -> Data {
        var writer = TVProtobufWriter()
        writer.writeMessage(fieldNumber: 2) { active in
            active.writeInt32(fieldNumber: 1, value: features.rawValue)
        }
        return writer.framed()
    }

    public static func encodePingResponse(val1: Int32) -> Data {
        var writer = TVProtobufWriter()
        writer.writeMessage(fieldNumber: 9) { pong in
            pong.writeInt32(fieldNumber: 1, value: val1, omitIfZero: true)
        }
        return writer.framed()
    }

    public static func encodeKeyInject(keyCode: TVKeyCode, direction: TVKeyDirection = .short) -> Data {
        var writer = TVProtobufWriter()
        writer.writeMessage(fieldNumber: 10) { inject in
            inject.writeInt32(fieldNumber: 1, value: keyCode.rawValue, omitIfZero: true)
            inject.writeInt32(fieldNumber: 2, value: direction.rawValue, omitIfZero: true)
        }
        return writer.framed()
    }

    public static func encodeImeBatchEdit(
        imeCounter: Int32,
        fieldCounter: Int32,
        text: String,
        start: Int32 = 0,
        end: Int32? = nil
    ) -> Data {
        let resolvedEnd = end ?? Int32(text.utf16.count)
        var writer = TVProtobufWriter()
        writer.writeMessage(fieldNumber: 21) { batch in
            batch.writeInt32(fieldNumber: 1, value: imeCounter, omitIfZero: true)
            batch.writeInt32(fieldNumber: 2, value: fieldCounter, omitIfZero: true)
            batch.writeMessage(fieldNumber: 3) { edit in
                edit.writeInt32(fieldNumber: 1, value: 1)
                edit.writeMessage(fieldNumber: 2) { obj in
                    obj.writeInt32(fieldNumber: 1, value: start, omitIfZero: true)
                    obj.writeInt32(fieldNumber: 2, value: resolvedEnd, omitIfZero: true)
                    obj.writeString(fieldNumber: 3, value: text, omitIfEmpty: true)
                }
            }
        }
        return writer.framed()
    }

    public static func encodeAppLinkLaunch(_ appLink: String) -> Data {
        var writer = TVProtobufWriter()
        writer.writeMessage(fieldNumber: 90) { req in
            req.writeString(fieldNumber: 1, value: appLink, omitIfEmpty: true)
        }
        return writer.framed()
    }

    public static func decode(from data: Data) throws -> TVIncomingRemoteMessage {
        let fields = try TVProtobufReader.parseFields(from: data)
        for field in fields {
            guard let subData = field.bytesValue else { continue }
            switch field.number {
            case 1:
                let cfgFields = try TVProtobufReader.parseFields(from: subData)
                let code1 = cfgFields.first(where: { $0.number == 1 })?.int32Value ?? 0
                var model = ""
                var vendor = ""
                var pkg = ""
                var ver = ""
                if let infoData = cfgFields.first(where: { $0.number == 2 })?.bytesValue {
                    let infoFields = try TVProtobufReader.parseFields(from: infoData)
                    model = infoFields.first(where: { $0.number == 1 })?.stringValue ?? ""
                    vendor = infoFields.first(where: { $0.number == 2 })?.stringValue ?? ""
                    pkg = infoFields.first(where: { $0.number == 5 })?.stringValue ?? ""
                    ver = infoFields.first(where: { $0.number == 6 })?.stringValue ?? ""
                }
                return .configure(
                    supportedFeatures: code1,
                    deviceInfo: TVRemoteDeviceInfo(model: model, vendor: vendor, packageName: pkg, appVersion: ver)
                )
            case 2:
                let sub = try TVProtobufReader.parseFields(from: subData)
                return .setActive(sub.first(where: { $0.number == 1 })?.int32Value ?? 0)
            case 3:
                let sub = try TVProtobufReader.parseFields(from: subData)
                return .error(value: sub.first(where: { $0.number == 1 })?.boolValue ?? false)
            case 8:
                let sub = try TVProtobufReader.parseFields(from: subData)
                return .pingRequest(val1: sub.first(where: { $0.number == 1 })?.int32Value ?? 0)
            case 20:
                let sub = try TVProtobufReader.parseFields(from: subData)
                var appPackage = ""
                var appLabel = ""
                var imeCounter: Int32 = 0
                if let appData = sub.first(where: { $0.number == 1 })?.bytesValue {
                    let appFields = try TVProtobufReader.parseFields(from: appData)
                    imeCounter = appFields.first(where: { $0.number == 1 })?.int32Value ?? 0
                    appLabel = appFields.first(where: { $0.number == 10 })?.stringValue ?? ""
                    appPackage = appFields.first(where: { $0.number == 12 })?.stringValue ?? ""
                }
                let textField = try sub.first(where: { $0.number == 2 })?.bytesValue.map(parseTextFieldStatus)
                return .imeKeyInject(
                    appPackage: appPackage,
                    appLabel: appLabel,
                    imeCounter: imeCounter,
                    textField: textField
                )
            case 21:
                let sub = try TVProtobufReader.parseFields(from: subData)
                let imeCounter = sub.first(where: { $0.number == 1 })?.int32Value ?? 0
                let fieldCounter = sub.first(where: { $0.number == 2 })?.int32Value ?? 0
                return .imeBatchEdit(imeCounter: imeCounter, fieldCounter: fieldCounter)
            case 22:
                let sub = try TVProtobufReader.parseFields(from: subData)
                let textField = try sub.first(where: { $0.number == 2 })?.bytesValue.map(parseTextFieldStatus)
                return .imeShowRequest(textField: textField)
            case 40:
                let sub = try TVProtobufReader.parseFields(from: subData)
                return .start(isPoweredOn: sub.first(where: { $0.number == 1 })?.boolValue ?? false)
            case 50:
                let sub = try TVProtobufReader.parseFields(from: subData)
                let maxVol = Int(sub.first(where: { $0.number == 6 })?.uint32Value ?? 0)
                let level = Int(sub.first(where: { $0.number == 7 })?.uint32Value ?? 0)
                let muted = sub.first(where: { $0.number == 8 })?.boolValue ?? false
                return .setVolumeLevel(level: level, max: maxVol, muted: muted)
            default:
                continue
            }
        }
        return .unknown
    }

    private static func parseTextFieldStatus(_ data: Data) throws -> TVRemoteTextFieldStatus {
        let fields = try TVProtobufReader.parseFields(from: data)
        return TVRemoteTextFieldStatus(
            counterField: fields.first(where: { $0.number == 1 })?.int32Value ?? 0,
            value: fields.first(where: { $0.number == 2 })?.stringValue ?? "",
            start: fields.first(where: { $0.number == 3 })?.int32Value ?? 0,
            end: fields.first(where: { $0.number == 4 })?.int32Value ?? 0,
            label: fields.first(where: { $0.number == 6 })?.stringValue ?? ""
        )
    }
}
