//
//  RoomSituations.swift
//  Greenroom Rooms
//
//  What people do, rather than which switches: "half the class is at home" lets guests in, "in a hall" is an
//  audience screen. A small table over the words of a sentence. `plain` is what the words say outright; `guessed`
//  only follows from them, so the builder sets the card and still asks, with that answer chosen. Pure.
//

import Foundation

enum RoomSituations {
    struct Found: Equatable {
        var plain = RoomHeard()
        var guessed = RoomHeard()
    }

    private struct Rule {
        var setting: RoomHeard.Setting
        var value: String
        var plain: Bool
        /// All must match the clause or, with `whole`, the sentence.
        var all: [String]
        var unless: String? = nil
        var whole = false
    }

    private static let filmed = "video|recording|recorded|record|episode|replay|footage|afterwards|watch it back|the tape"
    private static let denial = "no|not|dont|never|without|nobody|cant|shouldnt|stop|hate|keep that shut|keep it shut"
    private static let asking = "questions?|quer(y|ies)|doubts?|interrupt(ing|ions?|s)?|q and a|q a"
    private static let wall = "projector|telly|tv|television|big screen|lecture hall|auditorium|(in|to) (a|the) hall|on the wall|in front of (a |the |my )?(class|room|audience|group|crowd)"
    private static let screenThings = "slides|deck|presentation|keynote|screen|desktop|dashboard"
    /// Not the bare word "screen", which is also the big one in the room.
    private static let shownThings = "slides|deck|presentation|keynote|dashboard|my screen|my desktop|my computer"

    private static let rules: [Rule] = [
        // Who comes in from elsewhere.
        .init(setting: .guests, value: "off", plain: true,
              all: ["nobody (else )?(is )?(joining|coming|else)|no one else|just me (here|talking)|on my own|by myself|alone|solo"]),
        .init(setting: .guests, value: "on", plain: true,
              all: ["(at|from) home|from their (own )?(house|houses|home|homes|place|places|desks)|remote|remotely|online|(dial|dials|dialling|dialing|log|logs|logging) (in|on)|hop in|abroad|overseas|(another|other) (city|cities|country|office|offices|town|site)|(two|three|four|several|different) (cities|countries|offices|places|sites|towns)|over (video|zoom|a call)|on (a|the) call"],
              unless: "nobody|no one|alone|by myself|solo"),
        // Alone in front of the camera.
        .init(setting: .recordingShows, value: "justMe", plain: false,
              all: ["nobody else|no one else|just me|only me|on my own|by myself|alone|solo|(into|to) (the )?camera"],
              unless: "(just|only) (my )?(\(screenThings))", whole: true),
        // An audience in the room.
        .init(setting: .audienceScreen, value: "on", plain: false, all: [wall], unless: "no (projector|tv|television)"),
        .init(setting: .audienceSharedScreen, value: "on", plain: false, all: [wall, shownThings], whole: true),
        .init(setting: .audienceChat, value: "on", plain: false,
              all: ["chat|messages|comments", "audience|\(wall)|(they|people|everyone|class) can (see|read)"], whole: true),
        // The screen.
        .init(setting: .shareOnOpen, value: "on", plain: false,
              all: ["(show|shows|showing|share|sharing) (them |him |her |people )?(my|the) (own )?(screen|desktop|computer|slides|deck|dashboard)|(go|going|goes|walk|walking|talk|talking) (them |him |her )?through (my |the |a |our )?(slides|deck|screen|dashboard|code|app|presentation)|(demo|demonstrate|demoing) (the|my|our|a)|(desktop|screen) visible|my slides"],
              unless: "\(filmed)|\(wall)|audience", whole: true),
        // Questions.
        .init(setting: .questions, value: "off", plain: true, all: [asking, denial]),
        .init(setting: .questions, value: "on", plain: false,
              all: ["(ask|asks|asking) (me )?(things|lots|questions|stuff|anything)|(loads|lots|plenty|things|something) to ask|(raise|raises|type|types|send|sends|post) (me )?(their |in )?(questions|queries|doubts)|(they|people|folks) (will |can |may )?ask|doubts|q and a|taking questions"],
              unless: denial),
        // What the recording shows.
        .init(setting: .recordingShows, value: "screenOnly", plain: false,
              all: [filmed, "(just|only) (be |show |shows )?(the )?((stuff|things) (that is )?on |what (was|is) on )?(my |the )?(\(screenThings)|display)"], whole: true),
        .init(setting: .recordingShows, value: "activeSpeaker", plain: false,
              all: ["(whoever|whichever|who ever) (of us |one )?(happens to be |is |has )?(talking|speaking|the floor)|has the floor|active speaker"], whole: true),
        .init(setting: .recordingShows, value: "everyone", plain: false,
              all: [filmed, "all (of )?(us|our faces|the faces)|everyone|everybody|every (single )?(person|one of us|face)|(see|show) us all|round ?table|panel"], unless: "for (everyone|everybody)", whole: true),
        .init(setting: .recordingShows, value: "justMe", plain: false,
              all: [filmed, "(only|just) (want )?(my (own )?(face|camera)|me)|my (own )?face only"], unless: "slides|screen|deck", whole: true),
        .init(setting: .recordingShows, value: "sideBySide", plain: false,
              all: [filmed, "both (of us|faces)|(the )?two of us|us both|side by side"], unless: "everyone|everybody", whole: true),
        .init(setting: .recordingShows, value: "sideBySide", plain: false, all: ["podcast|interview|interviewing"], whole: true),
        .init(setting: .includeMe, value: "on", plain: true,
              all: ["keep (my face|me) (in|on) (the )?(shot|frame|picture|video|recording)"], whole: true),
        .init(setting: .includeMe, value: "on", plain: true,
              all: ["keep (my face|me) (in|on)", filmed], unless: denial, whole: true),
        // Behind you.
        .init(setting: .background, value: "normal", plain: true,
              all: ["show (my |the )?(real|actual) |(room|it) as it (really )?is|(my )?real (room|study|office|wall|background)|no (backdrop|background|blur)"]),
        .init(setting: .background, value: "blur", plain: true,
              all: ["fuzz|soften|hide (the |my )?(mess|clutter|room|bedroom|kitchen|what is behind|whats behind)|(mess|messy|untidy|clutter|a tip)"],
              unless: "show (my |the )?(real|actual)|no (backdrop|background|blur)", whole: true),
        // Before the take.
        .init(setting: .countdown, value: "number", plain: true,
              all: ["sec|secs|seconds?", "before|breather|give me|gimme|timer|count|begin|start"], unless: "no (timer|countdown)"),
        .init(setting: .countdown, value: "0", plain: true,
              all: ["(no|hate|without|skip the|dont (need|want)( a)?)( (a|the|any))? (timer|countdown|countdowns|count down)|(start|begin)(s)? (instantly|immediately|right away|straight away)"]),
        // Starting by itself.
        .init(setting: .recordOnOpen, value: "on", plain: true,
              all: ["(tape|recording) rolling|(start|starts|begin|begins) (to )?(record|recording|capturing|taping|filming)|(record|recording|capture|capturing|taping) (by itself|automatically|on its own)|(start|starts) (by itself|automatically|on its own)",
                    "open|opens|opening|walk in|the moment|as soon|by itself|automatically|on its own"], unless: denial, whole: true),
        .init(setting: .shareOnOpen, value: "on", plain: true,
              all: ["desktop|screen", "show|share|visible|see", "as soon as|the moment|when (we|i|the room) (begin|start|open)"],
              unless: "\(denial)|record", whole: true),
        // Running it.
        .init(setting: .webControl, value: "on", plain: true,
              all: ["(phone|mobile|tablet|ipad)", "steer|run|running|control|drive|manage|operate"], unless: denial, whole: true),
        .init(setting: .presenterLaptop, value: "on", plain: true,
              all: ["(their|his|her) own (laptop|notebook|computer|machine)"], whole: true),
    ]

    static func read(_ sentence: String) -> Found {
        var found = Found()
        let whole = " " + RoomWordRules.words(sentence).joined(separator: " ") + " "
        let clauses = RoomWordRules.clauses(sentence)
        func has(_ text: String, _ pattern: String) -> Bool {
            text.range(of: " (\(pattern)) ", options: .regularExpression) != nil
        }
        for rule in rules {
            for text in rule.whole ? [whole] : clauses {
                guard rule.all.allSatisfy({ has(text, $0) }), !(rule.unless.map { has(text, $0) } ?? false) else { continue }
                var value = rule.value
                if value == "number" {
                    guard let n = RoomWordRules.number(text) else { continue }
                    value = "\(n)"
                }
                if rule.plain { found.plain.add(rule.setting, value) }
                else if found.plain[rule.setting] == nil { found.guessed.add(rule.setting, value) }
                break
            }
        }
        return found
    }
}
