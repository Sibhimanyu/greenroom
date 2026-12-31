//
//  RoomHearing.swift
//  Greenroom Rooms
//
//  What the word lists heard and what the on-device model made of the same sentence, put together. The lists come
//  first; the model only fills a gap, and only about something the sentence speaks of. Pure.
//

import Foundation

enum RoomHearing {
    static func together(_ words: RoomHeard, _ model: RoomHeard?, _ sentence: String) -> RoomHeard {
        var out = words
        guard let model else { return out }
        let checked = grounded(model, sentence)
        // Something no setting does was asked for: the model is not let turn it into one.
        guard words.unplaced.isEmpty else { return out }
        // Where the lists have already placed a thing, the model does not place it somewhere else too.
        let placed = Set(words.items.map { family($0.setting) })
        for item in checked.items where !placed.contains(family(item.setting)) { out.add(item.setting, item.value) }
        if out.layout.isEmpty { out.layout = checked.layout }
        return out
    }

    /// Only what the sentence speaks of is kept: a small model fills fields nobody asked about.
    static func grounded(_ heard: RoomHeard, _ sentence: String) -> RoomHeard {
        let text = " " + RoomWordRules.words(sentence).joined(separator: " ") + " "
        func speaks(_ words: [String]) -> Bool { words.contains { text.contains(" \($0) ") } }
        var out = heard
        out.items = heard.items.filter { speaks(cues($0.setting)) }
        if !speaks(["left", "right", "corner", "top", "bottom", "middle", "centre", "center", "beside", "next to", "big",
                    "bigger", "small", "smaller", "large", "larger", "half", "full", "circle", "round", "side"]) {
            out.layout = []
        }
        return out
    }

    /// `more` only where `heard` says nothing about that thing, and nothing about a screen that was turned away.
    static func filling(_ heard: RoomHeard, with more: RoomHeard) -> RoomHeard {
        var out = heard
        let placed = Set(heard.items.map { family($0.setting) })
        for item in more.items where !placed.contains(family(item.setting)) {
            if heard[.audienceScreen] == "off", item.setting.rawValue.hasPrefix("audience") { continue }
            out.add(item.setting, item.value)
        }
        return out
    }

    /// Settings that are one thing in different places.
    private static func family(_ setting: RoomHeard.Setting) -> String {
        switch setting {
        case .camera, .secondCamera, .callSees: return "camera"
        case .onePicture, .pictureLayout: return "participants see"
        case .microphone, .alsoRecord: return "microphone"
        case .questions, .audienceQuestions, .secondQuestions, .audienceCode: return "questions"
        case .audienceChat, .secondChat: return "chat"
        case .audiencePeople, .secondEveryone: return "people"
        case .recordingShows, .separateRecording, .audienceRecording, .secondRecording: return "recording"
        default: return setting.rawValue
        }
    }

    /// What people call the audience screen, as `RoomPartsRead` listens for it.
    static let audiencePlaces = "audience side|front of the room|the front screen|front screen|the big display|big display|the audience screen|the audience display|the audience view|audience screen|audience display|audience view|the audience|projector screen|tv screen|audience|projector|tv|telly|television|big screen|wall screen|hall screen|screen at the front|screen on the wall|screen in the room|screen facing them|screen facing the class|screen they see|the screen in the hall|the screen at the front|the screen on the wall|the screen in the room|screen in the hall|students in the room|people in the room|the class sees|class sees|students see|the room sees"

    /// Words of which at least one is said when the setting is meant.
    static func cues(_ setting: RoomHeard.Setting) -> [String] {
        let audience = ["audience", "projector", "tv", "television", "class", "hall", "big screen", "they can see", "them"]
        let mine = ["monitor", "second screen", "second display", "extra screen", "my screen", "just for me", "other screen"]
        switch setting {
        case .rename: return ["call", "name", "rename", "title"]
        case .camera, .secondCamera: return ["camera", "cameras", "cam", "webcam", "logitech", "facetime", "desk", "c920", "iphone", "lens"]
        case .callSees: return ["call", "zoom"]
        case .microphone, .alsoRecord: return ["mic", "mike", "microphone", "airpods", "yeti", "headset", "lapel", "audio", "sound", "voice"]
        case .background: return ["background", "behind", "backdrop", "blur", "blurred", "blurry", "wall", "kitchen", "bedroom", "messy", "mess", "room behind"]
        case .countdown: return ["countdown", "count", "seconds", "second", "sec", "secs", "timer", "before recording", "get ready"]
        case .audienceScreen: return ["audience", "projector", "tv", "television", "big screen", "second screen"]
        case .mySecondScreen: return mine
        case .swapScreens: return ["swap", "switch", "other way", "round"]
        case .audienceRoom, .audienceRecording: return audience
        case .audienceSharedScreen: return ["slides", "presentation", "what i share", "shared screen", "my screen", "keynote", "deck"]
        case .audiencePicture: return ["picture", "image", "poster", "logo", "photo"]
        case .audiencePeople: return ["people", "faces", "students", "everyone", "participants", "who joined"]
        case .audienceChat, .secondChat: return ["chat", "messages", "comments"]
        case .audienceQuestions, .secondQuestions: return ["question", "questions", "doubts", "ask", "q a"]
        case .audienceCode: return ["code", "qr", "scan"]
        case .secondEveryone: return ["everyone", "people", "faces", "students", "participants", "class"]
        case .secondRecording: return ["recording", "record", "recorded"]
        case .separateRecording: return ["recording", "record", "recorded"]
        case .recordingShows: return ["recording", "record", "recorded", "video"]
        case .includeMe: return ["include", "keep me", "show me", "always", "me in"]
        case .deleteLayout: return ["delete", "remove", "rid"]
        case .questions: return ["question", "questions", "doubts", "ask", "q a", "qna"]
        case .guests: return ["join", "joining", "guests", "remote", "remotely", "online", "outside", "attend", "dial in"]
        case .webControl: return ["phone", "web", "browser", "ipad", "tablet", "remote control", "other device", "other devices"]
        case .recordOnOpen: return ["open", "opens", "opening", "as soon as", "automatically", "start"]
        case .autoAdmit: return ["let in", "let people in", "waiting room", "straight in", "admit"]
        case .saysRunsOn: return ["runs on greenroom", "feedback link", "say it runs"]
        case .keepsLastFive: return ["last five", "last 5", "five minutes", "5 minutes", "last few minutes", "clip"]
        case .onePicture, .pictureLayout: return ["one picture", "screen and camera", "screen with camera", "as a share"]
        case .shareOnOpen: return ["share", "sharing", "screenshare"]
        case .presenterLaptop: return ["laptop"]
        case .personalLink: return ["personal", "link"]
        }
    }
}
