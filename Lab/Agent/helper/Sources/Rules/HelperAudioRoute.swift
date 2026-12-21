//
//  HelperAudioRoute.swift
//
//  Does the tester need echo cancellation while the control room talks? Yes when the sound comes out of loudspeakers
//  (the built-in ones, a monitor over HDMI or DisplayPort, AirPlay) because the microphone then hears it; no for
//  headphones, a headset or an earpiece. Pure: the CoreAudio facts go in as four-character codes.
//
import Foundation

enum HelperAudioRoute {
    /// kAudioDeviceTransportType... values as four-character codes.
    static let builtIn: UInt32 = fourCC("bltn")
    static let bluetooth: UInt32 = fourCC("blue")
    static let bluetoothLE: UInt32 = fourCC("blea")
    static let usb: UInt32 = fourCC("usb ")
    static let hdmi: UInt32 = fourCC("hdmi")
    static let displayPort: UInt32 = fourCC("dprt")
    static let airPlay: UInt32 = fourCC("airp")
    /// kIOAudioOutputPortSubTypeHeadphones: the built-in output's data source when something is in the jack.
    static let headphonesSource: UInt32 = fourCC("hdpn")

    static func fourCC(_ s: String) -> UInt32 { s.utf8.prefix(4).reduce(0) { $0 << 8 | UInt32($1) } }

    static func needsEchoCancellation(transport: UInt32, dataSource: UInt32?) -> Bool {
        switch transport {
        case builtIn: return dataSource != headphonesSource
        case bluetooth, bluetoothLE, usb: return false      // headsets and headphones; a USB speaker is a rarer guess
        case hdmi, displayPort, airPlay: return true
        default: return true                                 // unknown: assume loudspeakers, cancel
        }
    }
}
