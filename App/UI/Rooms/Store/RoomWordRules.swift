//
//  RoomWordRules.swift
//  Greenroom Rooms
//
//  A sentence read by word lists alone, so that a setting nobody spoke of is never set. A sentence is cut into
//  clauses; a clause that names no screen of its own carries on the one before. Pure.
//

import Foundation

enum RoomWordRules {
    private enum Where { case audience, mine, recording, call }

    /// "The participants" said of something they do, not of the list of their names.
    /// Words that can mean a screen of the speaker\u{2019}s own.
    static let speakersOwn = "mine|my own|monitor|desk|for me|my (private |little )?(screen|display)"
        + "|give me|i see|i can see|i watch|keep an eye|i read|in front of me"
    static let participantsActing = "(remote|online) participants|participants (can|could|should be able|may|join|joining|will join|ask|send|who)|let (the )?participants|for (the )?participants"

    // MARK: Spelling

    /// The words the rules know, for putting a slip right.
    private static let known = [
        "background", "blur", "blurred", "question", "questions", "countdown", "recording", "record", "audience",
        "screen", "projector", "monitor", "everyone", "camera", "microphone", "share", "personal", "meeting", "forest",
        "sunset", "ocean", "slate", "studio", "backdrop", "picture", "photo", "layout", "corner", "circle", "bottom",
        "speaker", "people", "second", "seconds", "delete", "rename", "join", "remotely", "control", "laptop",
        "presenter", "include", "invite", "start", "subtitles", "bigger", "smaller", "bookshelf", "bookshelves",
        "terracotta",
    ]

    static func words(_ sentence: String) -> [String] {
        let flat = sentence.lowercased()
            .replacingOccurrences(of: "\u{2019}", with: "'")
            .replacingOccurrences(of: "'", with: "")
        return flat.split { !$0.isLetter && !$0.isNumber }.map { fix(String($0)) }
    }

    private static func fix(_ word: String) -> String {
        guard word.count >= 4, !known.contains(word) else { return word }
        // A real word one letter off a known one is left alone.
        if ["there", "where", "these", "start", "stare", "shore", "plate", "state", "boom", "blue", "lock", "book", "look",
            "cheat", "that", "chart", "quiet", "sample", "paper"].contains(word) { return word }
        let allowed = word.count >= 8 ? 2 : 1
        var best: (String, Int)?
        for candidate in known where abs(candidate.count - word.count) <= allowed && candidate.first == word.first {
            let d = distance(word, candidate)
            if d <= allowed, d < (best?.1 ?? 99) { best = (candidate, d) }
        }
        return best?.0 ?? word
    }

    private static func distance(_ a: String, _ b: String) -> Int {
        let x = Array(a), y = Array(b)
        var row = Array(0...y.count)
        for i in 1...max(x.count, 1) {
            var last = row[0]; row[0] = i
            for j in 1...max(y.count, 1) {
                let above = row[j]
                row[j] = min(row[j] + 1, row[j - 1] + 1, last + (x[i - 1] == y[j - 1] ? 0 : 1))
                last = above
            }
        }
        return row[y.count]
    }

    // MARK: Clauses

    /// Each clause as " word word ", so a phrase is found by whole words.
    static func clauses(_ sentence: String) -> [String] {
        var text = sentence
        for mark in [",", ";", ".", "!", "?", " - ", "\n"] { text = text.replacingOccurrences(of: mark, with: " | ") }
        var out: [[String]] = [[]]
        // "Screen and speaker" is one thing, not two clauses.
        text = text.replacingOccurrences(of: "(?i)screen (and|plus|with|n) (the )?speaker", with: "screen with speaker",
                                         options: .regularExpression)
        // So is "screen and camera".
        text = text.replacingOccurrences(of: "(?i)screen and camera", with: "screen with camera", options: .regularExpression)
        // The two ready-made ones by name: "screen and me" at the end of what is said, and you in the screen's corner.
        text = text.replacingOccurrences(of: "(?i)screen (and|plus|n) (me|myself)(?=\\s*($|\\|))", with: "screen with me",
                                         options: .regularExpression)
        text = text.replacingOccurrences(of: "(?i)(me|myself) (small )?in (the|a) corner of (the|my) screen", with: "mecorner",
                                         options: .regularExpression)
        for raw in text.components(separatedBy: "|") {
            for word in words(raw) {
                if ["and", "but", "also", "then", "plus", "n", "while"].contains(word) { out.append([]) }
                else { out[out.count - 1].append(word) }
            }
            out.append([])
        }
        return out.filter { !$0.isEmpty }.map { " " + $0.joined(separator: " ") + " " }
    }

    private static func has(_ clause: String, _ phrases: [String]) -> Bool {
        phrases.contains { clause.contains(" \($0) ") }
    }

    private static func match(_ clause: String, _ pattern: String) -> Bool {
        clause.range(of: pattern, options: .regularExpression) != nil
    }

    private static func isNo(_ clause: String) -> Bool {
        has(clause, ["no", "not", "dont", "do not", "without", "off", "remove", "disable", "stop", "hide", "never",
                     "none", "cant", "shouldnt", "nobody", "skip", "lose"])
    }

    // MARK: What no setting does

    /// Said plainly back, and the clause is read no further.
    private static func cannot(_ c: String) -> String? {
        let whenOpen = has(c, ["open", "opens", "opening", "as soon as", "automatically", "when i", "when the", "whenever", "every time"])
        if match(c, " (start|begin|resume|pause|stop|end) (the |my )?(recording|record) "), !whenOpen { return "Starting or stopping a recording is done with the record button" }
        if match(c, " (start|stop) (screen )?sharing (my |the )?(screen )?"), !whenOpen { return "Sharing is done with the share button" }
        if has(c, ["share my screen now", "share screen now", "share now"]) { return "Sharing is done with the share button" }
        if has(c, ["invite", "invitation", "send the link", "email", "mail the", "message the"]) { return "Inviting people is not done from here" }
        if has(c, ["kick", "kick out", "remove the person", "remove him", "remove her", "remove them", "mute", "unmute", "admit", "let them in", "let him in", "let her in", "block"]) { return "Letting in and removing people is done in the room" }
        if match(c, " (delete|close|remove|end) (this |the |my )?(whole )?(room|class|meeting|session|recordings?) ") { return "Closing or deleting is not done from here" }
        if has(c, ["sign in", "sign out", "log in", "log out", "login", "logout", "password"]) { return "Signing in is not done from here" }
        if has(c, ["4k", "1080p", "resolution", "subtitle", "subtitles", "captions", "caption", "transcript", "transcribe", "translate", "translation", "youtube", "livestream", "live stream", "stream it", "avatar", "filter", "filters", "zoom in", "volume", "louder", "brightness", "brighter", "lighting", "schedule", "remind", "reminder", "music", "poll", "polls", "quiz", "whiteboard", "breakout", "attendance", "grade them", "virtual hat", "touch up", "beauty"]) { return "Rooms have no setting for that" }
        return nil
    }

    // MARK: Reading

    static func heard(_ sentence: String, ownLayouts: [String] = []) -> RoomHeard {
        var out = RoomHeard()
        var place: Where? = nil
        var parts: [RoomLayoutWish.Part] = []
        for c in clauses(sentence) {
            if let why = cannot(c) { if !out.unplaced.contains(why) { out.unplaced.append(why) }; continue }

            let audience = has(c, ["audience", "projector", "tv", "television", "facing the class", "for the class", "big screen", "hall screen"])
            let mine = has(c, ["second monitor", "second screen", "second display", "extra screen", "extra monitor", "my monitor", "just for me", "only for me", "other screen of mine", "side monitor"])
            let call = has(c, ["the call", "on the call", "zoom people", "people on the call"])
            let recording = has(c, ["recording", "record", "recorded", "video"])
            if mine { place = .mine } else if audience { place = .audience } else if call { place = .call }
            else if recording { place = .recording }

            let no = isNo(c)
            let value = no ? "off" : "on"

            // Names and layouts of your own.
            if let name = renamed(c, sentence) { out.add(.rename, name); continue }
            if has(c, ["delete", "remove", "get rid of"]), has(c, ["layout"]) {
                out.add(.deleteLayout, ownLayouts.first { has(c, [$0.lowercased()]) } ?? "that"); continue
            }
            if has(c, ["record what the audience sees", "record the audience screen"]) {
                out.add(.separateRecording, "on"); out.add(.recordingShows, "audience"); continue
            }
            if has(c, ["show the recording on the audience screen", "show the audience the recording"]) {
                out.add(.audienceRecording, "on"); continue
            }
            if let own = ownLayouts.first(where: { has(c, [$0.lowercased() + " layout", "layout " + $0.lowercased(), "my " + $0.lowercased()]) }) {
                out.add(.recordingShows, own); continue
            }
            if has(c, ["swap", "switch the screens", "switch the two", "other way round"]), has(c, ["screens", "displays", "monitors", "two", "them"]) {
                out.add(.swapScreens, "on"); continue
            }

            // Screens there are.
            if audience, match(c, " (no|not|dont have|without|dont need|turn off|remove)( a| an| any| the)? (audience screen|audience display|projector|tv|second screen) ") {
                out.add(.audienceScreen, "off"); place = nil; continue
            }
            if mine, no, !has(c, ["chat", "question", "questions", "everyone", "people", "recording"]) { out.add(.mySecondScreen, "off"); continue }

            // Behind you.
            background(c, no, place, &out)

            // The count before a take.
            if has(c, ["countdown", "count down", "counting down", "count in", "timer before"]) || match(c, " [0-9a-z]+ (sec|secs|second|seconds) .*before ") {
                if let n = number(c) { out.add(.countdown, "\(n)") } else if no || has(c, ["just go", "straight away", "immediately"]) { out.add(.countdown, "0") }
            } else if let n = number(c), has(c, ["sec", "secs", "second count", "seconds count"]) { out.add(.countdown, "\(n)") }

            // Questions, and the code to ask one.
            if has(c, ["qr", "qr code", "code to ask", "join code", "the code"]) { out.add(.audienceCode, value) }
            else if has(c, ["question", "questions", "q a", "qna", "ask me things", "ask things", "ask doubts", "doubts"]) {
                if place == .audience { out.add(.audienceQuestions, value) }
                else if place == .mine { out.add(.secondQuestions, value) }
                else { out.add(.questions, value) }
            }

            // What a screen shows.
            if has(c, ["chat"]) {
                if place == .mine { out.add(.secondChat, value) } else if place == .audience { out.add(.audienceChat, value) }
            }
            if place == .audience {
                if has(c, ["slides", "my screen", "shared screen", "what i share", "presentation", "keynote", "my laptop screen"]) { out.add(.audienceSharedScreen, value) }
                if has(c, ["people", "faces", "students", "everyone", "participants"]), !has(c, ["so they", "people can", "people ask", "for everyone", "everyone sitting", "everyone in", "people send", "everyone can"]) { out.add(.audiencePeople, value) }
                if has(c, ["picture", "image", "poster", "logo"]) { out.add(.audiencePicture, value) }
                if has(c, ["same as the room", "same as my view", "what i see", "the room view"]) { out.add(.audienceRoom, value) }
                if has(c, ["the recording", "same as recording", "whats recorded"]) { out.add(.audienceRecording, value) }
            }
            if place == .mine {
                if has(c, ["everyone", "people", "faces", "students", "participants"]) { out.add(.secondEveryone, value) }
                if has(c, ["recording", "whats recorded"]) { out.add(.secondRecording, value) }
            }
            if has(c, ["laptop"]), has(c, ["presenter", "presenters", "guest", "speaker", "their own", "presenting"]) { out.add(.presenterLaptop, value) }

            // Cameras and microphones.
            devices(c, no, call, &out)

            // Doing things when the room opens.
            if has(c, ["open", "opens", "opening", "as soon as", "automatically"]) {
                if has(c, ["record", "recording"]) { out.add(.recordOnOpen, value) }
                if has(c, ["share", "sharing", "screen share", "screenshare"]) { out.add(.shareOnOpen, value) }
            }

            // The door.
            if has(c, ["let in", "let people in", "let everyone in", "let them in", "admit", "come straight in", "straight in", "waiting room"]),
               has(c, ["automatically", "by itself", "by themselves", "straight in", "as soon as", "on its own", "auto"]) {
                out.add(.autoAdmit, value)
            }
            if has(c, ["runs on greenroom", "feedback link"]) { out.add(.saysRunsOn, value) }

            // "Participants see".
            if has(c, ["one picture", "screen with camera", "as a share"]) {
                let one = has(c, ["one picture"])
                out.add(.onePicture, one != no ? "on" : "off")
                if one && !no, let layout = RoomWordRules.pictureLayout(c) { out.add(.pictureLayout, layout) }
            }

            if has(c, ["last five minutes", "last 5 minutes", "last few minutes"]), has(c, ["keep", "keeping", "hold", "holding", "save", "buffer"]) {
                out.add(.keepsLastFive, value)
            }

            // Who may come, and how the room is run.
            if match(c, " (join|joining|attend|come in|dial in) "), has(c, ["outside", "remote", "remotely", "online", "anyone", "people", "students", "guests", "nobody", "others", "participants", "home", "from"]) { out.add(.guests, value) }
            else if has(c, ["guests", "remote participants", "participants can", "online students"]), has(c, ["allow", "no", "dont", "let", "can", "off"]) { out.add(.guests, value) }
            if has(c, ["phone", "ipad", "tablet", "web", "browser", "other device", "other devices", "remote control"]), has(c, ["control", "run", "manage", "operate"]) { out.add(.webControl, value) }
            if has(c, ["personal meeting", "personal link", "personal zoom", "my own link", "same link every time"]) { out.add(.personalLink, value) }

            // The recording.
            let layoutParts = place == .audience || place == .mine || place == .call ? [] : RoomWordRules.parts(c)
            if !layoutParts.isEmpty {
                for part in layoutParts {
                    if let at = parts.firstIndex(where: { $0.who == part.who }) { parts[at] = part } else { parts.append(part) }
                }
            } else {
                mode(c, no, recording || place == .recording, &out)
            }
        }
        // "Beside" alone places nothing: it is one of the ready-made layouts, not one of your own.
        if !parts.isEmpty, parts.allSatisfy({ $0.at == .beside && $0.size == nil && $0.shape == nil }) {
            out.add(.recordingShows, parts.contains { $0.who == .screen } ? "screenAndSpeaker" : "sideBySide")
            parts = []
        }
        out.layout = laidOut(parts)
        out.suggestedName = suggested(sentence)
        return out
    }

    private static func background(_ c: String, _ no: Bool, _ place: Where?, _ out: inout RoomHeard) {
        let about = has(c, ["background", "behind me", "backdrop", "my back", "behind my back"])
        if has(c, ["blur", "blurred", "blurry", "blurring", "fuzzy"]) { out.add(.background, no ? "normal" : "blur"); return }
        for preset in CameraBackgroundPreset.allCases where preset != .studio {
            if has(c, [preset.rawValue]) && (about || has(c, [preset.rawValue + " picture", preset.rawValue + " one", preset.rawValue + " theme"])) {
                out.add(.background, preset.rawValue); return
            }
        }
        if let picture = picture(c, about), !no { out.add(.background, picture.rawValue); return }
        if has(c, ["backdrop", "studio"]) { out.add(.background, no ? "normal" : "studio"); return }
        if about, has(c, ["my photo", "my own photo", "my picture", "my own picture", "my image", "own photo", "own picture", "my own"]) { out.add(.background, "own"); return }
        if about, has(c, ["room picture", "rooms picture", "the picture", "uploaded picture", "that picture", "picture i added"]) { out.add(.background, "picture"); return }
        if has(c, ["actual room", "real room", "my real background", "normal background", "as it is", "no virtual background", "no background", "remove the background", "remove background", "remove my background"]) && !has(c, ["cut"]) { out.add(.background, "normal"); return }
        if about, has(c, ["messy", "mess", "untidy", "hide", "cover"]) { out.add(.background, "blur") }
    }

    /// Rooms\u{2019} own pictures by what is in them. A thing named is not yet a picture asked for: it takes "background",
    /// "behind me" or "in front of a \u{2026}" beside it, and never a thing that is theirs or really there.
    private static func picture(_ c: String, _ about: Bool) -> CameraBackgroundPreset? {
        let names: [(CameraBackgroundPreset, String)] = [
            (.greenroom, "green room|greenroom"), (.wood, "wood|wooden"),
            (.bookshelves, "bookshelf|bookshelves|book shelf|book shelves|bookcase|books|library"),
            (.brick, "brick|bricks"), (.terracotta, "terracotta|terra cotta"),
            (.garden, "garden window|garden"), (.plants, "plant wall|plants|plant"),
            (.meeting, "meeting room|conference room"),
            (.blue, "blue room|blue wall|blue background|blue backdrop|blue one|background blue|backdrop blue|background to blue|backdrop to blue|blue behind me"),
        ]
        let things = "(wood|wooden|book|books|bookshelf|bookshelves|bookcase|library|brick|bricks|garden|plant|plants)"
        if match(c, " (my|our|real|actual) (?!background |backdrop )([a-z]+ )?\(things) ")
            || match(c, " (hide|cover|remove|theres|there is|there are|ive got) ([a-z]+ ){0,2}\(things) ") {
            return nil
        }
        return names.first { _, words in
            let thing = "(\(words))"
            return about && match(c, " \(thing) ") || match(c, " \(thing) (one|picture|theme) ")
                || match(c, " (in front of|put me in|sit me in) ((a|an|the|some) )?([a-z]+ )?\(thing) ")
        }?.0
    }

    /// Which ready-made layout of One picture a clause names.
    static func pictureLayout(_ c: String) -> String? {
        if has(c, ["cutout", "cut out", "cut me out", "without my background"]) { return RoomPictureLayout.Preset.cutout.rawValue }
        if has(c, ["corner"]) { return RoomPictureLayout.Preset.corner.rawValue }
        if has(c, ["beside", "next to me", "side by side"]) { return RoomPictureLayout.Preset.beside.rawValue }
        if has(c, ["large", "big", "column"]) { return RoomPictureLayout.Preset.column.rawValue }
        if has(c, ["screen only", "only the screen", "only my screen", "without me"]) { return RoomPictureLayout.Preset.screenOnly.rawValue }
        if has(c, ["same as the recording", "same as recording"]) { return RoomPictureLayout.sameWord }
        return nil
    }

    static func number(_ c: String) -> Int? {
        let spelled = ["zero": 0, "one": 1, "two": 2, "three": 3, "four": 4, "five": 5, "six": 6, "seven": 7, "eight": 8,
                       "nine": 9, "ten": 10, "fifteen": 15, "twenty": 20, "thirty": 30]
        for word in c.split(separator: " ").map(String.init) {
            if let n = Int(word), n <= 60 { return n }
            if let n = spelled[word] { return n }
            if word.hasSuffix("s"), let n = Int(word.dropLast()), n <= 60 { return n }
        }
        return nil
    }

    private static func devices(_ c: String, _ no: Bool, _ call: Bool, _ out: inout RoomHeard) {
        let second = has(c, ["second camera", "second cam", "2nd camera", "another camera", "other camera", "extra camera", "both cameras", "two cameras"])
        if call, has(c, ["camera", "cameras", "cam", "me"]) {
            if has(c, ["first camera", "main camera", "only the first", "one camera"]) { out.add(.callSees, "firstOnly"); return }
            if has(c, ["side by side", "both"]) { out.add(.callSees, "sideBySide"); return }
            if has(c, ["corner"]) { out.add(.callSees, "corner"); return }
        }
        if second, no { out.add(.secondCamera, "off"); return }
        let named = ["logitech", "desk", "c920", "facetime", "iphone", "webcam", "builtin", "built in"]
        if has(c, ["camera", "cam"] + named), !has(c, ["control", "mic", "microphone"]) {
            if second { out.add(.secondCamera, c.trimmingCharacters(in: .whitespaces)) }
            else if has(c, ["as a second", "as second"]) { out.add(.secondCamera, c.trimmingCharacters(in: .whitespaces)) }
            else if has(c, ["use", "switch", "change", "film", "camera should", "with the"] + named), !no { out.add(.camera, c.trimmingCharacters(in: .whitespaces)) }
        }
        if has(c, ["mic", "microphone", "mike", "airpods", "yeti", "lapel", "headset"]) {
            let beside = has(c, ["too", "as well", "also", "both", "in addition", "extra", "separately"]) && has(c, ["record"])
            if !no { out.add(beside ? .alsoRecord : .microphone, c.trimmingCharacters(in: .whitespaces)) }
        }
    }

    /// What the recording shows, said without places.
    private static func mode(_ c: String, _ no: Bool, _ recording: Bool, _ out: inout RoomHeard) {
        if has(c, ["always include me", "always keep me", "keep me in", "include me", "always show me", "i should always", "me always"]) {
            out.add(.includeMe, no ? "off" : "on"); return
        }
        guard recording else { return }
        if has(c, ["mecorner", "me in the corner", "me in a corner", "myself in the corner", "me small in the corner"]) {
            out.add(.recordingShows, "meCorner")
        } else if has(c, ["screen and me", "screen with me", "screen plus me", "screen and myself"]) {
            out.add(.recordingShows, "screenAndMe")
        } else if match(c, " (same as|exactly what|just what|whatever) (i|my) (see|view|screen shows)") || has(c, ["same as my view", "what i see"]) {
            out.add(.recordingShows, "sameAsMyView")
        } else if has(c, ["screen and speaker", "screen plus speaker", "screen with the speaker", "screen with speaker", "screen and the speaker", "screen with whoever", "screen and whoever"]) {
            out.add(.recordingShows, "screenAndSpeaker")
        } else if has(c, ["only my screen", "just my screen", "only the screen", "just the screen", "screen only", "only slides", "just the slides", "only my slides", "just my slides"]) {
            out.add(.recordingShows, "screenOnly")
        } else if has(c, ["only me", "just me", "just my face", "only my face", "my own face only", "only my own face", "just my own face", "only my camera", "just my camera"]) {
            out.add(.recordingShows, "justMe")
        } else if has(c, ["whoever is talking", "whoever is speaking", "active speaker", "whos talking", "whos speaking", "person talking", "person speaking", "the speaker"]) {
            out.add(.recordingShows, "activeSpeaker")
        } else if has(c, ["side by side"]), !has(c, ["everyone", "everybody", "all of us"]) {
            out.add(.recordingShows, "sideBySide")
        } else if has(c, ["everyone", "everybody", "all of us", "all the people", "whole class", "all faces", "all participants", "the participants"]) {
            out.add(.recordingShows, "everyone")
        } else if has(c, ["auto", "automatic", "automatically choose", "decide itself"]) {
            out.add(.recordingShows, "auto")
        }
    }

    // MARK: Who is where

    private static func parts(_ c: String) -> [RoomLayoutWish.Part] {
        let places: [(RoomLayoutWish.Place, [String])] = [
            (.bottomRight, ["bottom right", "lower right"]), (.bottomLeft, ["bottom left", "lower left"]),
            (.topRight, ["top right", "upper right"]), (.topLeft, ["top left", "upper left"]),
            (.left, ["left"]), (.right, ["right"]), (.top, ["on top", "at the top", "up top"]),
            (.bottom, ["at the bottom", "on the bottom", "below"]),
            (.full, ["full screen", "fullscreen", "full", "whole picture", "fill"]),
            (.centre, ["centre", "center", "middle"]), (.bottomRight, ["corner"]),
            (.beside, ["beside", "next to", "alongside"]),
        ]
        let whos: [(RoomLayoutWish.Who, [String])] = [
            (.screen, ["screen", "slides", "presentation", "what i share"]),
            (.second, ["second camera", "desk camera", "other camera"]),
            (.me, ["me", "my face", "myself", "i", "my camera", "my video"]),
            // Before the active speaker: "second speaker" holds "speaker" too.
            (.person2, ["second speaker", "2nd speaker", "next speaker"]),
            (.person1, ["speaker", "whoever is talking", "whoever is speaking"]),
            (.everyone, ["everyone", "everybody", "participants"]),
            (.chat, ["chat"]),
            (.question, ["question", "questions"]),
        ]
        let sizes: [(RoomLayoutWish.Size, [String])] = [
            (.half, ["half"]), (.large, ["big", "bigger", "large", "larger", "huge"]),
            (.small, ["small", "smaller", "tiny", "little"]), (.medium, ["medium"]),
        ]
        let shapes: [(RoomLayoutWish.Shape, [String])] = [
            (.circle, ["circle", "circular", "round", "bubble"]), (.rounded, ["rounded"]), (.square, ["square"]),
            (.cutout, ["cutout", "cut out", "cut me out"]),
        ]
        func found<T>(_ list: [(T, [String])], _ text: String) -> T? { list.first { has(text, $0.1) }?.0 }
        // Cut where one who ends and the next begins: each piece keeps its own place and size.
        var pieces: [String] = [c]
        for mark in [" with ", " over "] {
            pieces = pieces.flatMap { piece -> [String] in
                let cut = piece.components(separatedBy: mark)
                return cut.enumerated().map { ($0.offset > 0 ? " " : "") + $0.element + ($0.offset < cut.count - 1 ? " " : "") }
            }
        }
        var out: [RoomLayoutWish.Part] = []
        for piece in pieces {
            let all = whos.filter { has(piece, $0.1) }.map(\.0)
            // "I want my face …": the "i" is not a part of its own.
            let who = all.first { $0 != .me } != nil && all.count > 1
                ? (found(whos, piece) ?? .me) : all.first
            guard let who else { continue }
            let at = found(places, piece), size = found(sizes, piece), shape = found(shapes, piece)
            if at == nil && size == nil && shape == nil { continue }
            out.append(.init(who: who, at: at ?? .beside, size: size, shape: shape))
        }
        // "Me in a circle over the screen": the screen is all of it.
        if !out.isEmpty, !out.contains(where: { $0.who == .screen }),
           has(c, ["over the screen", "over my screen", "over my slides", "over the slides", "on top of my screen"]) {
            out.insert(.init(who: .screen, at: .full), at: 0)
        }
        // "Screen big, me small in the corner" cut at the comma leaves each in its own clause: fine as it is.
        return out
    }

    private static func laidOut(_ parts: [RoomLayoutWish.Part]) -> [RoomLayoutWish.Part] {
        var parts = parts
        if parts.contains(where: { $0.at != .beside && $0.at != .full && $0.who == .me }),
           let i = parts.firstIndex(where: { $0.who == .screen && $0.at == .beside }) {
            // A big screen with you in a corner fills the picture.
            let corner: Set<RoomLayoutWish.Place> = [.topLeft, .topRight, .bottomLeft, .bottomRight]
            if parts.contains(where: { $0.who == .me && corner.contains($0.at) }) { parts[i].at = .full; parts[i].size = nil }
        }
        return parts
    }

    // MARK: Names

    private static func renamed(_ c: String, _ sentence: String) -> String? {
        guard match(c, " (call|name|rename) (this |the |my )?(room|it)( to| as)? ") else { return nil }
        let pattern = "(?i)\\b(?:call|name|rename)\\s+(?:this |the |my )?(?:room|it)(?:\\s+to|\\s+as)?\\s+[\"\u{201C}]?([^,.;!?\"\u{201D}]+)"
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let found = regex.firstMatch(in: sentence, range: NSRange(sentence.startIndex..., in: sentence)),
              let range = Range(found.range(at: 1), in: sentence) else { return nil }
        let name = String(sentence[range]).components(separatedBy: " and ")[0].trimmingCharacters(in: .whitespaces)
        return name.isEmpty ? nil : String(name.prefix(60))
    }

    /// "For my physics class": a name the room could have.
    static func suggested(_ sentence: String) -> String? {
        let pattern = "(?i)\\b(?:for|is|its|it's)\\s+(?:my|our|a|an|the)\\s+((?:[a-z0-9]+\\s+){0,3}?(?:class|lesson|standup|stand-up|review|lecture|webinar|workshop|interview|demo|seminar|meeting|podcast|tutorial|training|session))\\b"
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let found = regex.firstMatch(in: sentence, range: NSRange(sentence.startIndex..., in: sentence)),
              let range = Range(found.range(at: 1), in: sentence) else { return nil }
        let name = String(sentence[range])
        if ["class", "meeting", "session", "lesson"].contains(name.lowercased()) { return nil }
        // Who comes is not what it is for.
        let before = name.lowercased().split(separator: " ").dropLast().map(String.init)
        if before.contains(where: { ["people", "students", "guests", "everyone", "participants", "in", "of", "my", "our", "the", "whole", "other", "same"].contains($0) }) { return nil }
        return name.prefix(1).uppercased() + name.dropFirst()
    }
}
