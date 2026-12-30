//
//  SampleState.swift
//  Greenroom Rooms
//
//  The mockups' own state (plans/rooms/states.json and the `base` in mockups.js): every named screen as a
//  small set of values. SampleRoomStore turns one into the room layer's values. Field names follow the
//  mockups so the two can be compared; Tests/RoomsStoreTests.swift checks them against states.json.
//

import Foundation

struct SampleState: Equatable {
    var v = "room"          // home, recs, set, room, past, watch, rset, fold, two
    var watching = "r1"     // the recording on the Watch page
    var watchProblem = ""   // saving, missing, damaged, cloudOnly, downloading
    var send = ""           // the Send card: people, new, uploading, connect, signedOut, blocked
    var r = "mine"          // a room of SampleData
    var ppl = ["you"]       // ids of SampleData.people
    var aud = 0             // audience count
    var scr = ""            // audience screen: "", mac, lap, hop
    var q = 0               // questions on
    var qs = 0              // 9: no questions yet
    var rec = 0             // recording
    var t = 0               // its seconds
    var mic = 1
    var cam = 1
    var sh = 0              // you share your screen
    var tab = "people"      // people, chat, q, fb
    var what = 0            // "What is being recorded?" is open
    var card = 0            // the People card is open (another tab opens it by itself)
    var lay: Int? = nil     // the recording's layout
    var out = "rec"         // shown output: rec, zoom, aud
    var add = ""            // stage, remote, crew, last
    var warn = ""           // mirror, offline, phone, disk, zoom
    var saved = 0           // seconds of the recording just saved
    var toast = ""
    var empty = 0           // first time
    var many = 0            // many rooms
    var dark = 0
    var sheet = ""          // screen, plug, close
    var menu = 0
    var zl = 0              // what remote people see
    var al: Int? = nil      // the audience screen's layout
    var show = 0            // a question is on screen
    var knock = 0
    var wait = 0            // 1 waiting for a share, 2 opening
    var block = 0           // camera blocked
    var nozoom = 0
    var copied = 0
    var invited = 0         // someone to help has been invited; no mockup state uses it
    var name = ""           // a new room's name
    var barMenu = ""        // a bar menu drawn open
    var micID = "macbook"
    var cameraID = "macbook"
    var countdown = 0       // seconds left before recording; no mockup state uses it
    var busy = ""           // why Record and Stop wait; no mockup state uses it
    var countdownOn = 0     // the Record menu's tick
    var onePicture = 0      // "Participants see" One picture
    var pictureLayout = ""  // its layout; "" is the recording's
    var unread = 0          // chat lines not yet seen; no mockup state uses the next three
    var chatOut = 0         // chat in its own window
    var peopleOut = 0       // people in their own window
    var windows = ""        // other panels in windows of their own, "questions audience"
    var doorClosed = 0      // the door's card was closed with its X

    /// Every named state of the mockups but the case studies and the general Settings page.
    static let names: [String] = Array(all.keys).sorted()

    static func named(_ name: String) -> SampleState? { all[name] }

    private static func make(_ change: (inout SampleState) -> Void) -> SampleState {
        var state = SampleState()
        change(&state)
        return state
    }

    /// The hall talk under way, which many states start from.
    private static func hall(_ change: (inout SampleState) -> Void = { _ in }) -> SampleState {
        make { s in
            s.r = "hall"; s.ppl = ["you", "phone", "maya", "lee"]; s.scr = "mac"; s.q = 1
            s.aud = 42; s.rec = 1; s.t = 1265
            change(&s)
        }
    }

    private static let all: [String: SampleState] = [
        "open-a-few-rooms": make { $0.v = "home" },
        "open-first-time": make { $0.v = "home"; $0.empty = 1 },
        "open-many-rooms": make { $0.v = "home"; $0.many = 1 },
        "open-dark": make { $0.v = "home"; $0.dark = 1 },
        "room-on-your-own": make { $0.r = "mine" },
        "room-remote-people": make { $0.r = "off"; $0.ppl = ["you", "nila"]; $0.knock = 1 },
        "room-add-people": make { $0.r = "hall"; $0.add = "who"; $0.ppl = ["you", "phone"]; $0.scr = "mac"; $0.q = 1 },
        "room-hall-with-questions": hall { $0.tab = "q"; $0.show = 1; $0.out = "aud" },
        "room-recording": make { $0.r = "mine"; $0.rec = 1; $0.t = 312 },
        "room-recording-what": make { $0.r = "mine"; $0.rec = 1; $0.t = 12; $0.what = 1 },
        "room-just-stopped": make { $0.r = "mine"; $0.saved = 312 },
        "room-folded": make { $0.v = "fold"; $0.r = "hall"; $0.rec = 1; $0.t = 912; $0.q = 1; $0.sh = 1; $0.scr = "mac" },
        "see-recording": hall { $0.ppl = ["you", "phone", "maya", "nila"]; $0.out = "rec" },
        "see-remote-people": hall { $0.ppl = ["you", "phone", "maya", "nila"]; $0.out = "zoom" },
        "see-audience-screen": hall { $0.ppl = ["you", "phone", "maya", "nila"]; $0.out = "aud" },
        "see-you": hall { $0.ppl = ["you", "phone", "maya", "nila"]; $0.card = 1 },
        "displays-laptop-only": make { $0.r = "cls"; $0.ppl = ["you", "nila", "omar"] },
        "displays-you-share-your-screen": make { $0.v = "fold"; $0.r = "cls"; $0.rec = 1; $0.t = 700; $0.sh = 1; $0.scr = "mac" },
        "trouble-camera-blocked": make { $0.r = "mine"; $0.block = 1 },
        "trouble-no-account": make { $0.r = "off"; $0.add = "guest"; $0.nozoom = 1 },
        "trouble-waiting": make { $0.r = "hall"; $0.ppl = ["you", "phone"]; $0.wait = 1; $0.scr = "mac"; $0.q = 1 },
        "trouble-no-internet": make { $0.r = "off"; $0.ppl = ["you", "nila", "omar"]; $0.rec = 1; $0.t = 640; $0.warn = "offline" },
        "trouble-phone-dropped": hall { $0.ppl = ["you", "maya", "lee"]; $0.warn = "phone" },
        "trouble-screen-mirrored": hall { $0.warn = "mirror" },
        "trouble-disk-nearly-full": make { $0.r = "mine"; $0.rec = 1; $0.t = 4210; $0.warn = "disk" },
        "after-past-sessions": make { $0.v = "past"; $0.r = "hall" },
        "after-all-recordings": make { $0.v = "recs" },
        "after-room-settings": make { $0.v = "rset"; $0.r = "hall" },
        "room-close-sheet": make { $0.r = "off"; $0.ppl = ["you", "nila", "omar"]; $0.sheet = "close" },
        "room-more-menu": make { $0.r = "mine"; $0.menu = 1 },
        "room-more-menu-on-a-call": make { $0.r = "off"; $0.ppl = ["you", "nila"]; $0.menu = 1 },
        "room-feedback": hall { $0.tab = "fb" },
        "room-chat": make { $0.r = "off"; $0.ppl = ["you", "nila", "omar"]; $0.tab = "chat" },
        "room-questions-before-recording": hall { $0.rec = 0; $0.tab = "q" },
        "room-add-guest": make { $0.r = "mine"; $0.add = "guest" },
        "room-add-guest-getting": make { $0.r = "mine"; $0.add = "guest"; $0.wait = 3 },
        "room-add-helper": make { $0.r = "mine"; $0.add = "helper" },
        "room-add-blocked": make { $0.r = "mine"; $0.add = "who"; $0.rec = 1; $0.t = 312 },
        "room-nobody-yet": make { $0.r = "off"; $0.wait = 4; $0.card = 1 },
        "room-laptop-screen": make { $0.r = "mine"; $0.add = "presenter" },
        "room-camera-menu": make { $0.r = "mine"; $0.barMenu = "camera" },
        "room-share-menu": make { $0.r = "mine"; $0.barMenu = "share" },
        "room-mic-menu": make { $0.r = "mine"; $0.barMenu = "mic" },
        "room-record-menu": make { $0.r = "mine"; $0.rec = 1; $0.t = 312; $0.barMenu = "record" },
        "room-everyone": make { $0.r = "off"; $0.ppl = ["you", "nila", "omar"]; $0.lay = 3 },
        "room-code-only": hall { $0.out = "aud"; $0.al = 2 },
        "after-nothing-here": make { $0.v = "past"; $0.r = "mine" },
    ]
}
