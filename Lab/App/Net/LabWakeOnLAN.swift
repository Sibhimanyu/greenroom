//
//  LabWakeOnLAN.swift
//
//  Waking a sleeping Mac (PROTOCOL.md 6.17): a magic packet to the MAC address kept from its `device.info`, sent by UDP
//  broadcast to ports 9 and 7 on each of this Mac's broadcast addresses and on 255.255.255.255. There is no reply: watch
//  for the device to come back.
//
import Darwin
import Foundation

enum LabWakeOnLAN {
    static let ports: [UInt16] = [9, 7]
    static let limitedBroadcast = "255.255.255.255"

    /// Six bytes from "aa:bb:cc:dd:ee:ff" (or with dashes), nil for anything else.
    static func macBytes(_ mac: String) -> [UInt8]? {
        let parts = mac.split(whereSeparator: { $0 == ":" || $0 == "-" })
        guard parts.count == 6 else { return nil }
        let bytes = parts.compactMap { $0.count <= 2 ? UInt8($0, radix: 16) : nil }
        return bytes.count == 6 ? bytes : nil
    }

    /// 6 bytes 0xFF, then the MAC 16 times (102 bytes).
    static func magicPacket(mac: String) -> Data? {
        guard let bytes = macBytes(mac) else { return nil }
        var packet = Data(repeating: 0xFF, count: 6)
        for _ in 0..<16 { packet.append(contentsOf: bytes) }
        return packet
    }

    /// The broadcast addresses of the interfaces that are up (not loopback).
    static func interfaceBroadcasts() -> [String] {
        var list: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&list) == 0 else { return [] }
        defer { freeifaddrs(list) }
        var found: [String] = []
        var cursor = list
        while let entry = cursor {
            cursor = entry.pointee.ifa_next
            let flags = Int32(entry.pointee.ifa_flags)
            guard flags & IFF_UP != 0, flags & IFF_BROADCAST != 0, flags & IFF_LOOPBACK == 0,
                  let address = entry.pointee.ifa_addr, address.pointee.sa_family == UInt8(AF_INET),
                  let broadcast = entry.pointee.ifa_dstaddr else { continue }
            var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            guard getnameinfo(broadcast, socklen_t(broadcast.pointee.sa_len), &host, socklen_t(host.count), nil, 0, NI_NUMERICHOST) == 0 else { continue }
            let text = String(cString: host)
            if !found.contains(text) { found.append(text) }
        }
        return found
    }

    /// Sends the packet everywhere it might be heard. False when the address is not a MAC or nothing could be sent.
    @discardableResult
    static func wake(mac: String, broadcasts: [String] = interfaceBroadcasts(),
                     send: (Data, String, UInt16) -> Bool = udpBroadcast) -> Bool {
        guard let packet = magicPacket(mac: mac) else { return false }
        var sent = false
        for address in broadcasts.filter({ $0 != limitedBroadcast }) + [limitedBroadcast] {
            for port in ports where send(packet, address, port) { sent = true }
        }
        return sent
    }

    static func udpBroadcast(_ data: Data, to host: String, port: UInt16) -> Bool {
        let fd = socket(AF_INET, SOCK_DGRAM, IPPROTO_UDP)
        guard fd >= 0 else { return false }
        defer { close(fd) }
        var on: Int32 = 1
        guard setsockopt(fd, SOL_SOCKET, SO_BROADCAST, &on, socklen_t(MemoryLayout<Int32>.size)) == 0 else { return false }
        var address = sockaddr_in()
        address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        address.sin_family = sa_family_t(AF_INET)
        address.sin_port = port.bigEndian
        guard inet_pton(AF_INET, host, &address.sin_addr) == 1 else { return false }
        let count = data.withUnsafeBytes { bytes in
            withUnsafePointer(to: &address) {
                $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                    sendto(fd, bytes.baseAddress, bytes.count, 0, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
                }
            }
        }
        return count == data.count
    }
}
