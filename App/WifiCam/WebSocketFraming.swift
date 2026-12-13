//
//  WebSocketFraming.swift
//  Greenroom
//
//  Phone over wifi (R35): the server side of RFC 6455 by hand. The handshake answer, frames out (never masked),
//  and a reader for frames in (always masked by a browser) that joins fragments, answers nothing itself, and
//  refuses anything bigger than `maxMessageBytes`. Foundation and CryptoKit only; the tests compile this file
//  as it is.
//

import CryptoKit
import Foundation

enum WebSocketHandshake {
    static let guid = "258EAFA5-E914-47DA-95CA-C5AB0DC85B11"

    /// Sec-WebSocket-Accept for a client's Sec-WebSocket-Key.
    static func acceptKey(for clientKey: String) -> String {
        let digest = Insecure.SHA1.hash(data: Data((clientKey + guid).utf8))
        return Data(digest).base64EncodedString()
    }

    static func upgradeResponse(clientKey: String) -> Data {
        Data(("HTTP/1.1 101 Switching Protocols\r\nUpgrade: websocket\r\nConnection: Upgrade\r\n"
              + "Sec-WebSocket-Accept: \(acceptKey(for: clientKey))\r\n\r\n").utf8)
    }
}

enum WebSocketOpcode: UInt8 {
    case continuation = 0x0, text = 0x1, binary = 0x2, close = 0x8, ping = 0x9, pong = 0xA
    var isControl: Bool { rawValue >= 0x8 }
}

enum WebSocketEncoder {
    /// One unmasked server frame (lengths of 125, 16-bit and 64-bit forms as needed).
    static func frame(_ opcode: WebSocketOpcode, _ payload: Data = Data(), fin: Bool = true) -> Data {
        var d = Data()
        d.append((fin ? 0x80 : 0x00) | opcode.rawValue)
        let n = payload.count
        if n < 126 {
            d.append(UInt8(n))
        } else if n <= 0xFFFF {
            d.append(126); d.append(UInt8(n >> 8)); d.append(UInt8(n & 0xFF))
        } else {
            d.append(127)
            for shift in stride(from: 56, through: 0, by: -8) { d.append(UInt8((UInt64(n) >> UInt64(shift)) & 0xFF)) }
        }
        d.append(payload)
        return d
    }

    static func text(_ s: String) -> Data { frame(.text, Data(s.utf8)) }

    static func close(code: UInt16, reason: String = "") -> Data {
        var p = Data([UInt8(code >> 8), UInt8(code & 0xFF)])
        p.append(Data(reason.utf8.prefix(120)))
        return frame(.close, p)
    }
}

struct WebSocketParser {
    static let maxMessageBytes = 8 * 1024 * 1024

    enum Message: Equatable {
        case text(String)
        case binary(Data)
        case ping(Data)
        case pong(Data)
        case close(code: UInt16?, reason: String)
    }

    enum Output: Equatable {
        case needMore
        case message(Message)
        /// A protocol violation or a frame too large: close the socket.
        case failure(String)
    }

    private var buffer = [UInt8]()
    private var read = 0
    private var fragments = Data()
    private var fragmentOpcode: WebSocketOpcode?
    private var failed: String?

    init() {}

    mutating func append(_ data: Data) {
        if read > 0, read == buffer.count { buffer.removeAll(keepingCapacity: true); read = 0 }
        else if read > 1 << 20 { buffer.removeFirst(read); read = 0 }
        buffer.append(contentsOf: data)
    }

    /// The next whole message, or `.needMore`. Call again until it says `.needMore`.
    mutating func next() -> Output {
        if let failed { return .failure(failed) }
        while true {
            let avail = buffer.count - read
            guard avail >= 2 else { return .needMore }
            let b0 = buffer[read], b1 = buffer[read + 1]
            let fin = b0 & 0x80 != 0
            if b0 & 0x70 != 0 { return fail("reserved bits set") }
            guard let opcode = WebSocketOpcode(rawValue: b0 & 0x0F) else { return fail("unknown opcode") }
            let masked = b1 & 0x80 != 0
            if !masked { return fail("client frame not masked") }
            var length = UInt64(b1 & 0x7F)
            var pos = 2
            if length == 126 {
                guard avail >= 4 else { return .needMore }
                length = UInt64(buffer[read + 2]) << 8 | UInt64(buffer[read + 3]); pos = 4
            } else if length == 127 {
                guard avail >= 10 else { return .needMore }
                length = 0
                for i in 2..<10 { length = length << 8 | UInt64(buffer[read + i]) }
                pos = 10
                if length >> 63 != 0 { return fail("bad length") }
            }
            if opcode.isControl, (length > 125 || !fin) { return fail("bad control frame") }
            if length > UInt64(Self.maxMessageBytes) { return fail("frame too large") }
            let n = Int(length)
            guard avail >= pos + 4 + n else { return .needMore }
            let mask = Array(buffer[(read + pos)..<(read + pos + 4)])
            let start = read + pos + 4
            var payload = Data(count: n)
            payload.withUnsafeMutableBytes { raw in
                for i in 0..<n { raw[i] = buffer[start + i] ^ mask[i & 3] }
            }
            read += pos + 4 + n

            if opcode.isControl {
                switch opcode {
                case .ping: return .message(.ping(payload))
                case .pong: return .message(.pong(payload))
                default:
                    let code: UInt16? = payload.count >= 2 ? UInt16(payload[payload.startIndex]) << 8 | UInt16(payload[payload.startIndex + 1]) : nil
                    let reason = payload.count > 2 ? String(decoding: payload.dropFirst(2), as: UTF8.self) : ""
                    return .message(.close(code: code, reason: reason))
                }
            }
            if opcode == .continuation {
                guard let first = fragmentOpcode else { return fail("stray continuation") }
                if fragments.count + n > Self.maxMessageBytes { return fail("message too large") }
                fragments.append(payload)
                if fin {
                    let whole = fragments; fragments = Data(); fragmentOpcode = nil
                    return .message(make(first, whole))
                }
            } else {
                if fragmentOpcode != nil { return fail("new message inside a fragmented one") }
                if fin { return .message(make(opcode, payload)) }
                fragmentOpcode = opcode; fragments = payload
            }
        }
    }

    private func make(_ opcode: WebSocketOpcode, _ payload: Data) -> Message {
        opcode == .text ? .text(String(decoding: payload, as: UTF8.self)) : .binary(payload)
    }

    private mutating func fail(_ why: String) -> Output { failed = why; return .failure(why) }
}
