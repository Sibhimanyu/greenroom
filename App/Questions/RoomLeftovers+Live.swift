//
//  RoomLeftovers+Live.swift
//  Greenroom Rooms
//
//  The app's keeper: the Keychain, the last-alive time in the defaults, and the close kept until the service has it.
//
import Foundation

extension RoomLeftovers {
    private static let secretKey = "roomLeftover"
    private static let aliveKey = "rooms.leftoverAlive"

    static let shared = RoomLeftovers(
        secret: SecretStore.get(secretKey),
        setSecret: { if let text = $0 { SecretStore.set(text, forKey: secretKey) } else { SecretStore.remove(secretKey) } },
        alive: UserDefaults.standard.object(forKey: aliveKey) as? Date,
        setAlive: { UserDefaults.standard.set($0, forKey: aliveKey) },
        close: { old in
            // In the background: it never holds up the room being opened.
            PendingCloses.queue.add(PendingCloseRules.Item(code: old.code, hostKey: old.hostKey, at: Date()))
            Task { await PendingCloses.queue.kick() }
        })
}
