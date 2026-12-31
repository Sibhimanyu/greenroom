//
//  RoomPartsRead.swift
//  Greenroom Rooms
//
//  Which parts each picture is made of, from words: "the recording is screen, chat and me", "the same on the
//  projector but without my camera", "no, that was for the recording". The whole text is read in one pass, so a
//  correction or a "same as that" can reach back across sentences, with or without punctuation. What it finds is put
//  over the word lists\u{2019} and the model\u{2019}s reading by `RoomPartsRules`. Pure.
//

import Foundation

struct RoomPartsRead: Equatable {
    enum Place: Equatable, Hashable { case recording, audience, mine }
    /// In the order a combination is said.
    enum Part: Int, CaseIterable, Comparable {
        case screen, second, talking, everyone, chat, question, code, picture, me
        static func < (a: Part, b: Part) -> Bool { a.rawValue < b.rawValue }
    }

    struct Spec: Equatable {
        var parts: Set<Part> = []
        var removed: Set<Part> = []
        /// "The same as that": the other place\u{2019}s parts, then these.
        var copies: Place? = nil
        /// Nothing but these: said with "only", by taking away, by copying, or after a correction.
        var exact = false
        var empty: Bool { parts.isEmpty && removed.isEmpty && copies == nil }
    }

    var specs: [Place: Spec] = [:]
    /// A place a correction took everything from.
    var emptied: Set<Place> = []
    /// How the camera is to look, if said.
    var shape: RoomLayoutWish.Shape? = nil
    /// The sentence a place was spoken of in, for one that says what it shows.
    var spoken: [Place: String] = [:]
    /// Every place named at all.
    var named: Set<Place> = []

    /// The parts of a place, its copies followed.
    func parts(_ place: Place) -> Set<Part> {
        guard let spec = specs[place] else { return [] }
        var base: Set<Part> = []
        if let from = spec.copies, from != place, var source = specs[from] {
            source.copies = source.copies == place ? nil : source.copies
            var other = self
            other.specs[from] = source
            other.specs[place] = nil
            base = other.parts(from)
        }
        return base.union(spec.parts).subtracting(spec.removed)
    }

    // MARK: Words

    private enum Kind: Equatable {
        case place(Place), part(Part), same, negate, correct, verb, only, stop, comma, other
    }

    private struct Token {
        var kind: Kind
        var words: [String]
        var sentence: Int
    }

    private static func lexicon() -> [(String, Kind)] {
        func all(_ kind: Kind, _ phrases: String) -> [(String, Kind)] {
            phrases.split(separator: "|").map { (String($0), kind) }
        }
        var out: [(String, Kind)] = []
        out += all(.place(.audience), RoomHearing.audiencePlaces)
        out += all(.place(.recording), "recording layout|for recording purposes|recording purposes|i want recorded|the file afterwards|file afterwards|thing i keep|i keep afterwards|recordings|recording|recorded|record|saved video|the video|video you save|replay|footage|what gets saved|gets saved|gets recorded|saved copy|captured|capture")
        out += all(.place(.mine), "second monitor|second screen|second display|my monitor|extra monitor|extra screen|side monitor")
        out += all(.part(.screen), "screen share|screenshare|screen sharing|shared screen|my screen|the screen|screen|my slides|the slides|slides|presentation|keynote|slide deck|deck|what i share|whatever i share|what im sharing|desktop|the share")
        out += all(.part(.chat), "chat|messages|comments")
        out += all(.part(.me), "cutout of my own face|cut out of my own face|cutout of my face|cut out of my face|cutout of my camera|cut out of my camera|cutout of me|cut out of me|bubble of me|bubble of my face|circle of me|my own face|my face|my own camera view|my camera view|camera view|my own camera|my camera|my cam|my webcam|face cam|facecam|my video|video of me|video of myself|shot of me|picture of me|the bubble|tiny me|talking head|headshot|head shot|webcam|camera feed|my feed|camera|myself|me")
        out += all(.part(.second), "second camera|desk camera|other camera|second cam")
        out += all(.part(.talking), "active speaker|the person speaking|the person talking|whoevers talking|whoevers speaking|whoever is talking|whoever is speaking|whos talking|whos speaking|the speaker|speaker")
        out += all(.part(.everyone), "faces of everyone|faces of everybody|everyones faces|everybodys faces|all the faces|all faces|all of us|everyone|everybody|participants|their faces|the faces|faces|the people|people")
        out += all(.part(.question), "whats been asked|questions|question")
        out += all(.part(.code), "qr code|qr|the code|a code|join code")
        out += all(.part(.picture), "logo|poster|still picture")
        out += all(.same, "same as that|same as this|same as it|the same thing as|the same as|same thing|same as|the same|same but|like that|like this|just like|like the|identical to|a copy of|copy of|all of that|all that|that minus|that but|that without|that plus|that except|that apart|that too|that as well|starts from that|from that|take that|everything in|everything on|everything from|mirrors|mirror")
        out += all(.negate, "but without|without|but not|but no|no|not|minus|except|excluding|instead of|drops|apart from|other than|leave out|leaving out|dont show|do not show|dont include|do not include|dont put|do not put|hide|skip|remove|drop")
        out += all(.correct, "scratch that|no hang on|hang on|no i mean|no i meant|i meant|i mean|no wait|wait|actually|sorry|or rather|rather|correction")
        out += all(.verb, "put|show|shows|showing|display|displays")
        out += all(.only, "only|just|nothing but|nothing else")
        // Words that hold a part or a place and mean neither.
        out += all(.other, "in front of me|for me|give me|gimme|tell me|ask me|let me|send me|to me|behind me|call me|see me|follow me|bear with me|record button|room screen")
        return out.sorted { $0.0.split(separator: " ").count > $1.0.split(separator: " ").count }
    }

    private static let entries: [(words: [String], kind: Kind)] = lexicon().map { ($0.0.split(separator: " ").map(String.init), $0.1) }

    private static func tokens(_ text: String) -> [Token] {
        var flat = text.lowercased().replacingOccurrences(of: "\u{2019}", with: "").replacingOccurrences(of: "'", with: "")
        for mark in [".", "!", "?", "\n", ";"] { flat = flat.replacingOccurrences(of: mark, with: " . ") }
        for mark in [",", ":"] { flat = flat.replacingOccurrences(of: mark, with: " , ") }
        let words = flat.split { !$0.isLetter && !$0.isNumber && $0 != "." && $0 != "," }.map(String.init)
        var out: [Token] = [], at = 0, sentence = 0
        while at < words.count {
            if words[at] == "." { out.append(Token(kind: .stop, words: ["."], sentence: sentence)); sentence += 1; at += 1; continue }
            if words[at] == "," { out.append(Token(kind: .comma, words: [","], sentence: sentence)); at += 1; continue }
            if let found = entries.first(where: { at + $0.words.count <= words.count && Array(words[at..<at + $0.words.count]) == $0.words }) {
                out.append(Token(kind: found.kind, words: found.words, sentence: sentence))
                at += found.words.count
            } else {
                out.append(Token(kind: .other, words: [words[at]], sentence: sentence))
                at += 1
            }
        }
        return out
    }

    // MARK: Reading

    /// What has been listed and not yet given to a place.
    private struct Run {
        var parts: [Part] = []
        var removed: [Part] = []
        var copies: Place? = nil
        var same = false
        var only = false
        /// Began with "also": what the other picture has, and these.
        var also = false
        var empty: Bool { parts.isEmpty && removed.isEmpty && !same }
    }

    static func read(_ text: String) -> RoomPartsRead {
        var reader = Reader(tokens: tokens(text))
        reader.walk()
        var out = reader.out
        let sentences = RoomLongText.sentences(text)
        for (place, index) in reader.spokenAt {
            // The tokens\u{2019} sentences and these can differ by a cut; the nearest one will do.
            if !sentences.isEmpty { out.spoken[place] = sentences[min(index, sentences.count - 1)] }
        }
        return out
    }

    private struct Reader {
        var tokens: [Token]
        var out = RoomPartsRead()
        var spokenAt: [Place: Int] = [:]
        private var run = Run()
        /// The place being spoken about: what is listed next is its.
        private var subject: Place? = nil
        /// What was given last, for a correction to move.
        private var last: (place: Place?, run: Run)? = nil
        private var negating = false
        /// "Both the recording and the projector": the other one named with the subject.
        private var beside: Place? = nil
        /// Where a listing was taken back: what is listed next is all of it.
        private var redone: Set<Place> = []

        init(tokens: [Token]) { self.tokens = tokens }

        mutating func walk() {
            var at = 0
            while at < tokens.count {
                at = step(at) + 1
            }
            give(to: subject)
        }

        private func word(_ at: Int) -> String { tokens.indices.contains(at) ? tokens[at].words.joined(separator: " ") : "" }

        private mutating func step(_ at: Int) -> Int {
            let token = tokens[at], said = word(at)
            switch token.kind {
            case .stop:
                give(to: subject)
                negating = false
                // A new sentence is about something new, unless it carries on.
                if !["also", "and", "plus", "then", "it", "there", "oh"].contains(word(at + 1)) { subject = nil }
            case .comma:
                break
            case .correct:
                negating = false
                if said == "scratch that" { discard() }
                else if let moved = retarget(after: at) { return moved }
            case .verb:
                if !run.empty, !run.same { give(to: subject) }
                negating = false
                if said == "show" || said == "put" { run.only = false }
            case .only:
                run.only = true
            case .negate:
                negating = true
                // "No projector": the place is turned away, not spoken about.
                var next = at + 1
                while ["a", "an", "the", "any", "my"].contains(word(next)) { next += 1 }
                if tokens.indices.contains(next), case .place = tokens[next].kind { negating = false; return next }
            case .same:
                return same(at)
            case .part(let part):
                list(part, at)
            case .place(let place):
                return speak(of: place, at)
            case .other:
                if ["this", "that", "those", "it", "thats"].contains(said), let moved = pointed(at) { return moved }
                if said == "also", run.empty { run.also = true }
                if !["the", "a", "an", "my", "of", "own", "and", "or", "any", "cutout", "bubble", "camera", "view", "small", "little", "cut", "out", "either", "nor"].contains(said) {
                    negating = false
                }
            }
            return at
        }

        private mutating func list(_ part: Part, _ at: Int) {
            let said = word(at), before = word(at - 1), after = word(at + 1)
            // "Share my screen when the room opens" is a switch, not a part.
            if part == .screen, ["share", "sharing"].contains(before), (1...5).contains(where: { ["when", "opens", "open", "automatically", "soon"].contains(word(at + $0)) }) { return }
            if said == "screen", ["a", "one", "this", "each", "which", "two", "another", "that", "own", "wall", "other"].contains(before) { return }
            if said == "camera", !["and", "plus", ",", "with", "chat"].contains(before), !negating { return }
            if said == "me" {
                let led = ["and", "plus", "with", "of", "show", "shows", "showing", "just", "only", ",", "have", "a", "little", "small", "minus", "without", "no", "not", "but", "keep", "include", "put"]
                let follows = ["in", "small", "on", "at", "too", "as"]
                let negated = negating
                guard negated || led.contains(before) || follows.contains(after) || tokens.indices.contains(at - 1) && tokens[at - 1].kind != .other else { return }
            }
            if said == "people" || said == "the people" {
                guard ["show", "shows", "and", "with", "of", ",", "see"].contains(before), !["can", "to", "ask", "will", "may", "join", "who", "in", "at", "on", "are"].contains(after) else { return }
            }
            // "So everyone can see it" is who it is for.
            if said == "everyone", ["can", "will", "to", "knows"].contains(after) { return }
            if part == .question {
                // "Questions off", "let them ask questions": the switch, not a card on a picture.
                if ["can", "stay", "stays", "off", "are", "should"].contains(after) || ["ask", "asking", "no", "allow", "take", "taking", "send"].contains(before) { return }
            }
            if part == .me {
                if said.contains("cut") { out.shape = .cutout }
                else if said.contains("bubble") || said.contains("circle") || (1...4).contains(where: { ["bubble", "circle"].contains(word(at + $0)) }) { out.shape = .circle }
            }
            if negating { run.removed.append(part); run.parts.removeAll { $0 == part } }
            else { run.parts.append(part) }
        }

        /// The place named just after "same as", within a few words.
        private func place(within count: Int, after at: Int) -> (Place, Int)? {
            for next in (at + 1)..<min(at + 1 + count, tokens.count) {
                if case .place(let place) = tokens[next].kind { return (place, next) }
                if tokens[next].kind == .stop { break }
            }
            return nil
        }

        private mutating func same(_ at: Int) -> Int {
            // The same as the room, or as their view: those are settings of their own.
            for next in (at + 1)...(at + 4) {
                if ["room", "view", "see", "mine"].contains(word(next)) { return at }
                if tokens.indices.contains(next), tokens[next].kind == .stop { break }
            }
            let named = ["same as", "the same as", "the same thing as", "like the", "just like", "identical to", "copy of", "a copy of", "mirrors", "mirror", "everything in", "everything on", "everything from"].contains(word(at))
            var source: Place? = nil, end = at
            if named, let found = place(within: 3, after: at) { source = found.0; end = found.1 }
            else if word(at) == "like the" { return at }
            // "I\u{2019}d like the recording to\u{2026}" is a wish, not a likeness.
            if word(at) == "like the", ["id", "i", "we", "would", "wed"].contains(word(at - 1)) { return at }
            // "That" is the other picture: the one not being spoken of, else the one listed last.
            run.same = true
            run.copies = source
            // "That minus me": what follows is taken away.
            negating = ["that minus", "that without", "that except", "that apart"].contains(word(at))
            return end
        }

        /// What is listed after this, before the sentence ends or another place is named.
        private func listsAfter(_ at: Int) -> Bool {
            for next in (at + 1)..<tokens.count {
                switch tokens[next].kind {
                case .part, .same: return true
                case .stop, .place, .correct: return false
                default: continue
                }
            }
            return false
        }

        private mutating func speak(of place: Place, _ at: Int) -> Int {
            negating = false
            out.named.insert(place)
            if spokenAt[place] == nil, describes(at) { spokenAt[place] = tokens[at].sentence }
            var back = at - 1
            // "The recording and the projector": both.
            var joined = at - 1
            while ["the", "my", "a"].contains(word(joined)) { joined -= 1 }
            if run.empty, let first = subject, first != place, word(joined) == "and", tokens.indices.contains(joined - 1),
               tokens[joined - 1].kind == .place(first), (2...5).contains(where: { word(at - $0) == "both" }) {
                beside = first
                subject = place
                return at
            }
            while ["the", "my", "a", "both", "of", "only", "just"].contains(word(back)) { back -= 1 }
            let pointing = ["for", "on", "onto", "to", "in", "into", "is", "are", "be", "get", "gets", "goes"].contains(word(back))
                || word(at) == "recorded" && ["are", "is", "be", "get", "gets"].contains(word(at - 1))
            if !run.empty, pointing, subject == nil || subject == place || !listsAfter(at) {
                give(to: place)
                subject = nil
                return at
            }
            if !run.empty { give(to: subject) }
            subject = place
            return at
        }

        /// Spoken of as a picture with something in it, not only as a button or a time.
        private func describes(_ at: Int) -> Bool {
            let verbs: Set<String> = ["show", "shows", "showing", "have", "has", "include", "includes", "contain", "be", "look", "see", "sees", "want", "wants", "get", "gets"]
            let sentence = tokens[at].sentence
            return tokens.contains { $0.sentence == sentence && $0.words.contains(where: verbs.contains) }
        }

        /// "Scratch that": what was just listed was not meant.
        private mutating func discard() {
            if run.empty, let place = last?.place { out.specs[place] = nil; last = nil }
            if let subject { redone.insert(subject) }
            run = Run()
        }

        private mutating func give(to place: Place?) {
            if let other = beside, !run.empty {
                beside = nil
                let kept = run
                give(to: other)
                run = kept
            }
            defer { run = Run() }
            guard !run.empty else { return }
            guard let place else { last = (nil, run); return }
            var spec = out.specs[place] ?? Spec()
            if run.also, !run.same, spec.empty {
                let other: Place = place == .audience ? .recording : .audience
                if out.specs[other]?.empty == false { run.same = true; run.copies = other }
            }
            if run.same {
                let other: Place = run.copies ?? (last?.place.flatMap { $0 == place ? nil : $0 }
                    ?? (place == .audience ? .recording : .audience))
                if other != place {
                    spec = Spec(copies: other)
                    spec.exact = true
                }
            }
            if run.only { spec = Spec(copies: spec.copies, exact: true) }
            if redone.contains(place) { spec.exact = true }
            spec.parts.formUnion(run.parts)
            spec.parts.subtract(run.removed)
            spec.removed.subtract(run.parts)
            spec.removed.formUnion(run.removed)
            if !run.removed.isEmpty { spec.exact = true }
            out.specs[place] = spec
            out.emptied.remove(place)
            last = (place, run)
        }

        /// What was just listed goes to another place, and the first is empty until it is spoken of again.
        private mutating func move(to place: Place) {
            out.named.insert(place)
            var moving = run
            var from = subject
            if moving.empty, let last { moving = last.run; from = last.place }
            guard !moving.empty else { subject = place; return }
            if let from, from != place {
                out.specs[from] = nil
                out.emptied.insert(from)
            }
            run = moving
            give(to: place)
            out.specs[place]?.exact = true
            subject = place
        }

        /// "No, that was for the recording": the words after a correction, up to the place they name.
        private mutating func retarget(after at: Int) -> Int? {
            var pointing = word(at).contains("mean")
            var next = at + 1
            while next < tokens.count, next <= at + 9 {
                switch tokens[next].kind {
                case .place(let place):
                    guard pointing else { return nil }
                    move(to: place)
                    return next
                case .part, .same, .stop: return nil
                default:
                    if ["this", "that", "those", "it", "thats"].contains(word(next)) { pointing = true }
                    next += 1
                }
            }
            return nil
        }

        /// "This is for the recording", said with no other correcting word.
        private mutating func pointed(_ at: Int) -> Int? {
            var next = at + 1
            var linked = word(at) == "thats"
            while ["is", "was", "should", "be", "all", "actually", "meant", "one"].contains(word(next)) { linked = true; next += 1 }
            guard linked, ["for", "on"].contains(word(next)) else { return nil }
            next += 1
            while ["the", "my"].contains(word(next)) { next += 1 }
            guard tokens.indices.contains(next), case .place(let place) = tokens[next].kind, !listsAfter(next) else { return nil }
            move(to: place)
            return next
        }
    }
}
