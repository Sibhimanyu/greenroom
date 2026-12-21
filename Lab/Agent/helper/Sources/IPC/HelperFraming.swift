//
//  HelperFraming.swift
//
//  Message framing on the helper socket: the same as the network's (Lab/Agent/src/framing.rs):
//
//      u32 big-endian length N (kind byte + body, N >= 1) | u8 kind (1 text UTF-8 JSON, 2 binary) | body
//
//  Binary bodies on the helper socket are `u8 stream tag` + one WifiCamWire frame (src/helper_ipc.rs). The
//  frame itself is built with Greenroom's `WifiCamWire.frameHeaderBytes` (App/WifiCam/WifiCamWire.swift).
//  Pure Foundation.
//
import Foundation

enum HelperFrame: Equatable {
    case text(String)
    case binary(Data)
}

enum HelperFramingError: Error, Equatable { case badLength, badKind, notUTF8 }

enum HelperFraming {
    /// framing.rs MAX_MESSAGE_BYTES (the phone page's WebSocketParser.maxMessageBytes).
    static let maxMessageBytes = 8 * 1024 * 1024

    static func encode(_ frame: HelperFrame) -> Data {
        let kind: UInt8, body: Data
        switch frame {
        case .text(let s): kind = 1; body = Data(s.utf8)
        case .binary(let d): kind = 2; body = d
        }
        var out = Data(capacity: 5 + body.count)
        let n = UInt32(body.count + 1)
        out.append(contentsOf: [UInt8(n >> 24 & 0xFF), UInt8(n >> 16 & 0xFF), UInt8(n >> 8 & 0xFF), UInt8(n & 0xFF), kind])
        out.append(body)
        return out
    }

    /// `[stream tag][WifiCamWire frame]`
    static func media(_ stream: HelperStream, frame: Data) -> HelperFrame {
        var d = Data(capacity: 1 + frame.count)
        d.append(stream.rawValue)
        d.append(frame)
        return .binary(d)
    }

    static func unwrapMedia(_ body: Data) -> (stream: HelperStream, frame: Data)? {
        guard let tag = body.first, let stream = HelperStream(rawValue: tag) else { return nil }
        return (stream, body.dropFirst())
    }

    /// Feeds bytes as they arrive from the socket; returns every complete message. Throws on a corrupt stream
    /// (the connection must then be dropped).
    struct Decoder {
        private var buffer = Data()

        mutating func feed(_ bytes: Data) throws -> [HelperFrame] {
            buffer.append(bytes)
            var out: [HelperFrame] = []
            while buffer.count >= 4 {
                let b = buffer.startIndex
                let n = Int(buffer[b]) << 24 | Int(buffer[b + 1]) << 16 | Int(buffer[b + 2]) << 8 | Int(buffer[b + 3])
                guard n >= 1, n <= maxMessageBytes + 1 else { throw HelperFramingError.badLength }
                guard buffer.count >= 4 + n else { break }
                let kind = buffer[b + 4]
                let body = Data(buffer[(b + 5)..<(b + 4 + n)])
                buffer.removeFirst(4 + n)
                switch kind {
                case 1:
                    guard let s = String(data: body, encoding: .utf8) else { throw HelperFramingError.notUTF8 }
                    out.append(.text(s))
                case 2: out.append(.binary(body))
                default: throw HelperFramingError.badKind
                }
            }
            return out
        }
    }
}
