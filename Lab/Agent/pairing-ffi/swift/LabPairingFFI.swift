//
//  LabPairingFFI.swift
//
//  Swift face of the C ABI in ../include/labpairing.h (Rust, ../src/lib.rs). The host app compiles this file
//  in and puts `#include "labpairing.h"` in its bridging header (or imports a module map for that folder),
//  and links liblabpairing.a (Lab/Agent/pairing-ffi/build-universal.sh).
//
//  One `LabPairingSession` is one attempt, host side (the agent role is for tests):
//
//      let p = LabPairingSession(role: .host, code: "123456")!      // nil unless exactly six digits
//      send(pair.spake: p.message.base64EncodedString(), fingerprint: myFingerprint)
//      try p.finish(agentMessage: agentSpake, hostFingerprint: myFingerprint, agentFingerprint: observedInTLS)
//      send(pair.confirm: p.mac)
//      if p.verifyPeerMAC(agentMac) { send(pair.done) }
//
//  The fingerprints are the 64-character lowercase hex SHA-256 of each DER certificate, as THIS side observed
//  them in the TLS handshake. Foundation only.
//
import Foundation

final class LabPairingSession {
    enum Role: Int32 { case host = 0, agent = 1 }

    enum Failure: Error, Equatable {
        case badArgument, outOfOrder, badPeerMessage, bufferTooSmall, internalError
        init(code: Int32) {
            switch code {
            case -1: self = .badArgument
            case -2: self = .outOfOrder
            case -3: self = .badPeerMessage
            case -4: self = .bufferTooSmall
            default: self = .internalError
            }
        }
    }

    private var handle: OpaquePointer?
    /// This side's SPAKE2 message (33 bytes), what goes in `pair.spake` (base64).
    let message: Data

    /// Nil unless `code` is exactly six ASCII digits.
    init?(role: Role, code: String) {
        guard let h = code.withCString({ lab_pairing_new(role.rawValue, $0) }) else { return nil }
        handle = h
        var buf = [UInt8](repeating: 0, count: Int(LAB_PAIRING_MESSAGE_LEN) + 8)
        var n = 0
        let rc = lab_pairing_message(h, &buf, buf.count, &n)
        guard rc == LAB_PAIRING_OK else { lab_pairing_free(h); return nil }
        message = Data(buf[0..<n])
    }

    deinit { lab_pairing_free(handle) }

    // The C type is an incomplete struct, which Swift imports as OpaquePointer.
    private var raw: OpaquePointer { handle! }

    /// Combines the other side's message. A wrong code still succeeds here; only the MACs show it.
    func finish(agentMessage peer: Data, hostFingerprint: String, agentFingerprint: String) throws {
        let rc = peer.withUnsafeBytes { p in
            lab_pairing_finish(raw, p.bindMemory(to: UInt8.self).baseAddress, peer.count, hostFingerprint, agentFingerprint)
        }
        if rc != LAB_PAIRING_OK { throw Failure(code: rc) }
    }

    /// This side's confirmation MAC, 64 lowercase hex characters. Call after `finish`.
    func mac() throws -> String {
        var buf = [CChar](repeating: 0, count: Int(LAB_PAIRING_MAC_HEX_LEN) + 1)
        let rc = lab_pairing_my_mac(raw, &buf, buf.count)
        if rc != LAB_PAIRING_OK { throw Failure(code: rc) }
        return String(cString: buf)
    }

    /// Does the other side's MAC verify (constant time)? False for a wrong code or a man in the middle.
    func verifyPeerMAC(_ hex: String) -> Bool { lab_pairing_verify_peer_mac(raw, hex) == 1 }
}
