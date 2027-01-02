//
//  RoomAudienceFollow.swift
//  Greenroom Rooms
//
//  One for the other: the recording can follow the audience screen and the screen the recording, and a layout made
//  for one can be used on the other. The layout is shared, never the picture, so it holds with no screen plugged in.
//  The two never follow each other: the one just pressed follows, the other keeps what it showed. Pure.
//

import CoreGraphics
import Foundation

extension RoomAudienceLayouts {
    /// The made layout\u{2019}s id and name, which a room\u{2019}s list never holds.
    static let followID = "rooms.audience"

    /// A set of parts as an own layout with the same places (`AudienceScreenLayout.arrange`, as shares of the page).
    /// The code to ask is left out, as a recording has none. Ids are the roles, so the same parts give the same value.
    static func asLayout(_ parts: Set<RoomAudiencePart>, people: Int = 9, picture: String? = nil,
                         aspect: CGFloat = 16.0 / 9, page: CGSize = CGSize(width: 1920, height: 1080),
                         code: Bool = false) -> RoomOwnLayout {
        let made = AudienceScreenLayout.arrange(page: page, parts: code ? parts : parts.subtracting([.code]), people: people,
                                                aspect: aspect)
        var out: [RoomLayoutPart] = []
        func add(_ role: RoomLayoutRole, _ r: CGRect, whole: Bool? = nil, picture: String? = nil) {
            let unit = UnitRect(x: r.minX / page.width, y: r.minY / page.height,
                                w: r.width / page.width, h: r.height / page.height)
            out.append(RoomLayoutPart(id: role.rawValue, role: role, rect: unit, whole: whole, picture: picture))
        }
        let whole = CGRect(origin: .zero, size: page).insetBy(dx: AudienceScreenLayout.margin, dy: AudienceScreenLayout.margin)
        if let rect = made.screen {
            // Under the share, which takes its place while there is one.
            if parts.contains(.picture), let picture { add(.picture, rect, whole: true, picture: picture) }
            if parts.contains(.sharedScreen) { add(.screen, rect) }
            // The room\u{2019}s or the recording\u{2019}s picture beside words is no part of a layout: its people stand there.
            else if !parts.contains(.picture) { add(.everyone, rect) }
        }
        if let first = made.people.first {
            let area = made.people.dropFirst().reduce(first) { $0.union($1) }
            add(made.people.count == 1 ? .talking : .everyone, area)
        }
        if let rect = made.questions { add(.question, rect) }
        if let rect = made.chat { add(.chat, rect) }
        if made.page == .chat { add(.chat, whole) }
        if made.page == .questions { add(.question, whole) }
        if code, let rect = made.code { add(.code, rect) }
        if code, made.page == .code { add(.code, whole) }
        return RoomOwnLayout(id: followID, name: sameAsAudience, parts: out)
    }

    /// What the recording records while it follows the screen. Nil: your view.
    static func recorded(_ layout: RoomAudienceLayout, showing: Set<RoomAudiencePart>, own: [RoomOwnLayout],
                         picture: String? = nil, people: Int = 9) -> RoomOwnLayout? {
        let parts: Set<RoomAudiencePart>
        switch layout {
        // Never both at once; if a room was saved so, the recording is your view.
        case .room, .recording: return nil
        case .own(let id):
            guard var found = own.first(where: { $0.id == id }) else { return nil }
            found.parts.removeAll { $0.known == .code }
            found.id = followID
            return found.parts.isEmpty ? nil : found
        case .auto, .parts: parts = showing
        }
        if parts == [.room] || parts.subtracting([.code]).isEmpty { return nil }
        return asLayout(parts, people: people, picture: picture)
    }

    /// The other side can be chosen for: the room has an audience screen, on or ready.
    static func hasScreen(_ setup: RoomSetup?, isOn: Bool = false) -> Bool { isOn || setup?.uses?.audience == true }

    /// A layout with the code to ask is for the audience screen alone.
    static func forRecording(_ layouts: [RoomOwnLayout]) -> [RoomOwnLayout] {
        layouts.filter { !$0.audienceOnly }
    }

    /// What is there to be shown, for a set taken off a room that may not be open.
    private static func showing(_ setup: RoomSetup, _ given: Set<RoomAudiencePart>?) -> Set<RoomAudiencePart> {
        if let given { return given }
        switch setup.audience.layout {
        case .auto: return [.sharedScreen]
        default: return setup.audience.wanted
        }
    }

    /// "Same as recording" was just pressed, and the recording was following the screen: the recording keeps what
    /// it showed as a choice of its own. `before`: the setup as it was. True: the recording\u{2019}s choice changed.
    @discardableResult
    static func keepRecording(_ setup: inout RoomSetup, before: RoomSetup, showing given: Set<RoomAudiencePart>? = nil) -> Bool {
        guard setup.audience.layout == .recording, setup.separateRecording, setup.recordingLayout == .audience
        else { return false }
        let was = before.audience.layout
        switch was {
        case .auto: setup.recordingLayout = .auto
        case .own(let id) where forRecording(setup.ownLayouts).contains { $0.id == id }:
            setup.recordingLayout = .own(id)
        default:
            if let made = recorded(was, showing: showing(before, given), own: setup.ownLayouts,
                                   picture: before.screenPicture.map(RoomPictureRules.key)) {
                setup.recordingLayout = .own(keep(made, named: title(was, own: before.ownLayouts), in: &setup))
            } else {
                setup.separateRecording = false
                setup.recordingLayout = .auto
            }
        }
        return true
    }

    /// The recording was just set to follow the screen, and the screen was following the recording: the screen keeps
    /// what it showed. True: the screen\u{2019}s choice changed.
    @discardableResult
    static func keepAudience(_ setup: inout RoomSetup, before: RoomSetup, screen: Bool = true, others: Int = 1) -> Bool {
        guard setup.audience.layout == .recording, setup.separateRecording, setup.recordingLayout == .audience
        else { return false }
        let mode = before.recordingLayout
        guard before.separateRecording, mode != .audience else {
            setup.audience.layout = .room
            return true
        }
        switch mode {
        case .auto: setup.audience.layout = .auto
        case .screenOnly: setup.audience.layout = .parts([.sharedScreen])
        case .own(let id) where setup.ownLayouts.contains { $0.id == id }: setup.audience.layout = .own(id)
        default:
            var made = RoomOwnLayout(name: RoomRecordingViewRules.title(mode, people: [], own: setup.ownLayouts))
            made.parts = RoomStageLook.startingParts(of: mode, screen: screen, others: others)
            setup.audience.layout = .own(keep(made, named: made.name, in: &setup))
        }
        return true
    }

    /// Kept in the room\u{2019}s list under a name of its own; one with the same places already there is used again.
    private static func keep(_ layout: RoomOwnLayout, named name: String, in setup: inout RoomSetup) -> String {
        func places(_ l: RoomOwnLayout) -> [String] {
            l.parts.map { "\($0.role) \($0.rect) \($0.shape) \($0.most ?? 0)" } + [RoomGround(word: l.ground).rawValue]
        }
        if let same = setup.ownLayouts.first(where: { places($0) == places(layout) }) { return same.id }
        var made = layout
        made.id = UUID().uuidString
        made.name = RoomOwnRules.name(name, in: setup.ownLayouts)
        setup.ownLayouts.append(made)
        return made.id
    }

    /// What to say after the other side gave way.
    static func keptRecording(_ setup: RoomSetup) -> String {
        guard setup.separateRecording else { return "The recording is your view again." }
        return "The recording keeps \(RoomRecordingViewRules.title(setup.recordingLayout, people: [], own: setup.ownLayouts))."
    }

    static func keptAudience(_ setup: RoomSetup) -> String {
        "The audience screen keeps \(title(setup.audience.layout, own: setup.ownLayouts))."
    }

    // MARK: Right after making one

    struct Offer: Equatable {
        var words: String
        var button: String
    }

    /// "Saved: Screen + chat", with one button for the other side. Nil when there is no other side, it shows this
    /// already, or it cannot (the code to ask is not recorded).
    static func offer(_ layout: RoomOwnLayout, fromAudience: Bool, _ setup: RoomSetup, isOn: Bool = false) -> Offer? {
        if fromAudience {
            guard !forRecording([layout]).isEmpty else { return nil }
            if setup.separateRecording, setup.recordingLayout == .own(layout.id) { return nil }
            if setup.separateRecording, setup.recordingLayout == .audience, setup.audience.layout == .own(layout.id) { return nil }
            return Offer(words: saved(layout.name), button: alsoRecording)
        }
        guard hasScreen(setup, isOn: isOn) else { return nil }
        if setup.audience.layout == .own(layout.id) { return nil }
        if setup.audience.layout == .recording, setup.separateRecording, setup.recordingLayout == .own(layout.id) { return nil }
        return Offer(words: saved(layout.name), button: alsoAudience)
    }
}

extension RoomLayoutAsk {
    /// "Make your own" on the audience screen starts from what is on: an own layout copies itself; a set copies all its
    /// parts, also those with nothing to show yet (their places are kept on the screen); a layout that follows something
    /// copies what that shows now (`shown`).
    static func copyOfNow(_ layout: RoomAudienceLayout, shown: Set<RoomAudiencePart>) -> RoomLayoutAsk {
        if case .own(let id) = layout { return .make(.own(id)) }
        if case .parts(let parts) = layout, !parts.isEmpty { return .audience(parts) }
        return .audience(shown)
    }

    /// The same for the recording: following the screen copies what the screen shows.
    static func copyOfNow(_ mode: RoomRecordingMode, audience: RoomAudienceLayout, shown: Set<RoomAudiencePart>) -> RoomLayoutAsk {
        mode == .audience ? copyOfNow(audience, shown: shown) : .make(mode)
    }
}
