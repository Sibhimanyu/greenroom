//
//  RoomSpokenMerge.swift
//  Greenroom Rooms
//
//  Who owns a screen\u{2019}s parts once an assistant has answered: its lines. The words draw a first guess, and where
//  the answer writes a screen, that guess goes, the starting pair of a screen of yours with it. Pure.
//

import Foundation

enum RoomSpokenMerge {
    typealias Screens = [RoomLiveScreen: [RoomLayoutRole]]

    /// Only the screens the lines write parts on, with what each then holds; the others stand as the words drew them.
    /// `before`: as it was before the words. `guess`: as the words drew it. `certain`: said too plainly to be read two ways.
    /// Besides its lines a screen keeps those, and what it had before that the words do not speak of.
    static func screens(before: Screens, guess: Screens, lines: [RoomBuildStep], sentence: String,
                        certain: [RoomLiveScreen: Set<RoomLayoutRole>] = [:]) -> Screens {
        var wrote: Screens = [:]
        for line in lines {
            switch line {
            case .put(let screen, let item):
                if wrote[screen]?.contains(item.role) != true { wrote[screen, default: []].append(item.role) }
            case .remove(let screen, let role): wrote[screen]?.removeAll { $0 == role }
            case .copy(let screen, let from):
                let taken = wrote[from] ?? guess[from] ?? []
                wrote[screen] = taken.filter { role in
                    screen.isDisplay ? RoomMineLayouts.roles.contains(role) : screen == .audience || role != .code
                }
            case .screen(let screen, false): wrote[screen] = nil
            case .view: wrote[.recording] = nil
            default: break
            }
        }
        let words = " " + RoomNudgeWords.words(RoomSpokenPicture.repaired(sentence)).joined(separator: " ") + " "
        // "Only the chat": nothing it had stays. "Top right instead" is only about where.
        let only = [" only ", " nothing else "].contains(where: words.contains)
            || words.contains(" instead ") && !RoomNudgeWords.parts(words).isEmpty
        var out: Screens = [:]
        for (screen, roles) in wrote where !roles.isEmpty {
            let had = before[screen] ?? []
            // "My screen" names a screen of yours there, not the slides.
            let said = screen.isDisplay ? words.replacingOccurrences(of: " my (\\w+ )?(screen|monitor|display)(?= )", with: " ",
                                                                     options: .regularExpression) : words
            let spoken = Set(RoomSpokenDisplays.parts(said).map(\.role))
            let stays = (guess[screen] ?? []).filter { role in
                roles.contains(role) || certain[screen]?.contains(role) == true
                    || !only && had.contains(role) && !spoken.contains(role)
            }
            out[screen] = stays + roles.filter { !stays.contains($0) }
        }
        return out
    }
}
