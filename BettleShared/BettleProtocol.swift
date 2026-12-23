import Foundation

/// Fellow Stagg EKG+ (Enzytek / Acaia SPS) BLE protocol encoder & streaming frame parser.
/// Tested against Stagg EKG+ hardware (BTA-C1010-2, SDK 2.3.0, F-SnowRex-SPS-v009).
public enum BettleProtocol {
    public static let serviceUUIDString = "1820"
    public static let characteristicUUIDString = "2A80"

    /// 20-byte Acaia IDENTIFY handshake (`ef dd 0b "012345678901234" 9a 6d`).
    public static let identifyPacket = Data([
        0xef, 0xdd, 0x0b,
        0x30, 0x31, 0x32, 0x33, 0x34, 0x35, 0x36, 0x37,
        0x38, 0x39, 0x30, 0x31, 0x32, 0x33, 0x34,
        0x9a, 0x6d
    ])

    public enum CommandType: UInt8, Sendable {
        case power = 0x00
        case targetTemp = 0x01
    }

    /// 8-byte command packet: `ef dd 0a <seq> <type> <value> <cs0=(seq+val)&0xFF> <cs1=type>`
    public static func commandPacket(sequence: UInt8, type: CommandType, value: UInt8) -> Data {
        let cs0 = sequence &+ value
        let cs1 = type.rawValue
        return Data([0xef, 0xdd, 0x0a, sequence, type.rawValue, value, cs0, cs1])
    }

    public static func powerPacket(sequence: UInt8, on: Bool) -> Data {
        commandPacket(sequence: sequence, type: .power, value: on ? 0x01 : 0x00)
    }

    public static func targetTempPacket(sequence: UInt8, temp: Int, unit: TempUnit) -> Data {
        let clamped = max(unit.minTarget, min(unit.maxTarget, temp))
        return commandPacket(sequence: sequence, type: .targetTemp, value: UInt8(clamped))
    }

    /// Standard Acaia 2-byte checksum: `(sum(even indices) & 0xFF, sum(odd indices) & 0xFF)`.
    public static func acaiaChecksum(_ payload: ArraySlice<UInt8>) -> (UInt8, UInt8) {
        var even: UInt8 = 0
        var odd: UInt8 = 0
        for (idx, byte) in payload.enumerated() {
            if idx % 2 == 0 {
                even &+= byte
            } else {
                odd &+= byte
            }
        }
        return (even, odd)
    }
}

public enum KettleEvent: Equatable, Sendable {
    case power(Bool)
    case holdSwitch(Bool)
    case targetTemp(Int, TempUnit)
    case currentTemp(Int, TempUnit)
    case holdSeconds(Int)
    case auxTimer(UInt16)
    case isHolding(Bool)
    case auxFlag(UInt8)
    case onBase(Bool)
    case statusAck
    case preAuthInfo
}

/// Stateful streaming parser for fragmented BLE notification chunks on characteristic `2A80`.
public struct StaggFrameParser: Sendable {
    private var buffer: [UInt8] = []

    /// Payload length (excluding `ef dd <type>`, including 2-byte checksum) for telemetry frames `0x00...0x08`.
    private static let fixedLengths: [UInt8: Int] = [
        0x00: 3, // [power, cs0, cs1]
        0x01: 3, // [holdSwitch, cs0, cs1]
        0x02: 4, // [targetTemp, unit, cs0, cs1]
        0x03: 4, // [currentTemp, unit, cs0, cs1]
        0x04: 4, // [holdSecLo, holdSecHi, cs0, cs1]
        0x05: 4, // [auxLo, auxHi, cs0, cs1]
        0x06: 3, // [isHolding, cs0, cs1]
        0x07: 3, // [auxFlag, cs0, cs1]
        0x08: 3  // [onBase, cs0, cs1]
    ]

    public init() {}

    public mutating func reset() {
        buffer.removeAll(keepingCapacity: true)
    }

    public mutating func feed(_ data: Data) -> [KettleEvent] {
        buffer.append(contentsOf: data)
        if buffer.count > 512 {
            buffer.removeFirst(buffer.count - 256)
        }

        var events: [KettleEvent] = []

        while buffer.count >= 3 {
            // Align to frame separator `0xef 0xdd`
            if buffer[0] != 0xef || buffer[1] != 0xdd {
                buffer.removeFirst()
                continue
            }

            let frameType = buffer[2]

            // Variable-length Acaia post-auth STATUS reply: `ef dd 08 09 <8 bytes> <cs0> <cs1>` (14 bytes total)
            if frameType == 0x08 && buffer.count >= 4 && buffer[3] == 0x09 {
                let total = 14
                if buffer.count < total { break }
                let body = buffer[3..<12]
                let (cs0, cs1) = BettleProtocol.acaiaChecksum(body)
                if cs0 == buffer[12] && cs1 == buffer[13] {
                    events.append(.statusAck)
                    buffer.removeFirst(total)
                    continue
                }
            }

            // Variable-length Acaia pre-auth INFO frame: `ef dd 07 07 <6 bytes> <cs0> <cs1>` (12 bytes total)
            if frameType == 0x07 && buffer.count >= 4 && buffer[3] == 0x07 {
                let total = 12
                if buffer.count < total { break }
                let body = buffer[3..<10]
                let (cs0, cs1) = BettleProtocol.acaiaChecksum(body)
                if cs0 == buffer[10] && cs1 == buffer[11] {
                    events.append(.preAuthInfo)
                    buffer.removeFirst(total)
                    continue
                }
            }

            guard let payloadWithChecksumLen = Self.fixedLengths[frameType] else {
                // Unknown frame type — drop magic header and resync
                buffer.removeFirst(2)
                continue
            }

            let total = 3 + payloadWithChecksumLen
            if buffer.count < total { break }

            let payloadEnd = total - 2
            let body = buffer[3..<payloadEnd]
            let (cs0, cs1) = BettleProtocol.acaiaChecksum(body)

            if cs0 != buffer[payloadEnd] || cs1 != buffer[payloadEnd + 1] {
                // Checksum mismatch (corrupted BLE packet or partial boundary) — resync past `ef dd`
                buffer.removeFirst(2)
                continue
            }

            let p0 = buffer[3]
            let p1 = payloadEnd > 4 ? buffer[4] : 0
            buffer.removeFirst(total)

            switch frameType {
            case 0x00:
                if p0 <= 1 { events.append(.power(p0 == 1)) }
            case 0x01:
                if p0 <= 1 { events.append(.holdSwitch(p0 == 1)) }
            case 0x02:
                let unit: TempUnit = (p1 == 1) ? .fahrenheit : .celsius
                events.append(.targetTemp(Int(p0), unit))
            case 0x03:
                let unit: TempUnit = (p1 == 1) ? .fahrenheit : .celsius
                events.append(.currentTemp(Int(p0), unit))
            case 0x04:
                let secs = Int(UInt16(p0) | (UInt16(p1) << 8))
                events.append(.holdSeconds(secs))
            case 0x05:
                let raw = UInt16(p0) | (UInt16(p1) << 8)
                events.append(.auxTimer(raw))
            case 0x06:
                if p0 <= 1 { events.append(.isHolding(p0 == 1)) }
            case 0x07:
                events.append(.auxFlag(p0))
            case 0x08:
                if p0 <= 1 { events.append(.onBase(p0 == 1)) }
            default:
                break
            }
        }

        return events
    }
}
