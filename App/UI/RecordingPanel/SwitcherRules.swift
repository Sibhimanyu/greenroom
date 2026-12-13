//
//  SwitcherRules.swift
//  Greenroom
//
//  The pure model behind the Studio panel as a switcher (docs/specs/studio-recording.md, R35): a shot is lined
//  up in Next, then cut or faded onto the recording; a hot cut skips the line-up; Back returns to the shot before;
//  Auto follows the active speaker and a manual cut pauses it; when someone starts sharing their shot is lined
//  up (never cut); when the lined-up shot loses its source Next clears with a one-line reason. Foundation only
//  (with DirectorRules, ShotTileRules and RecordingPanelRules); the tests compile this file as it is.
//
//  All of it is value types: every call takes the state and returns the new state and, when the recording must
//  change, the one `Cut` to put on air. Nothing here touches a clock; `now` is system uptime from the caller.
//

import Foundation

/// How a change reaches the recording: instantly, or as the 0.5 s cross-fade (R35.4).
enum SwitcherTransition: Equatable {
    case cut
    case fade
}

/// The shot to put on air and how.
struct SwitcherCut: Equatable {
    var shot: Shot
    var transition: SwitcherTransition
}

/// R35.5: Auto follows the active speaker. Off by default (R12.2: a host who never opens the panel gets exactly
/// today's recording); a manual cut to anything but Active speaker pauses it.
enum AutoMode: Equatable {
    case off
    case on
    case paused
}

/// A line the panel shows for a while: the green "started sharing" banner, or a one-line information.
struct SwitcherNotice: Equatable {
    enum Kind: Equatable { case sharing, info }
    var kind: Kind
    var text: String
    /// System uptime when it fades away.
    var until: TimeInterval
}

struct SwitcherState: Equatable {
    /// The lined-up shot, as it was when it was clicked (the cut uses the tile's own shot, so a corner change
    /// that happened since still applies).
    var next: Shot?
    /// People in `next` whose camera was on when it was lined up (R35.9: a camera that goes off clears Next),
    /// and every name in it, kept for the reason line after the person has left the roster.
    var nextCameras: Set<UInt32> = []
    var nextNames: [UInt32: String] = [:]
    /// The shots the recording left by a cut, newest last.
    var back: [Shot] = []
    var auto: AutoMode = .off
    /// Who was sharing at the last look (nil: nobody else; the owner's own share is never recorded here), and
    /// their name, so "Ana stopped sharing" can still say who.
    var knownSharer: UInt32?
    var sharerName: String?
    var notice: SwitcherNotice?
}

enum SwitcherRules {

    /// R35.4: the Fade button's cross-fade.
    static let fadeSeconds: TimeInterval = 0.5
    /// R35.6: the "started sharing" banner and the one-line notices fade after this long.
    static let noticeSeconds: TimeInterval = 8
    /// R35.3: how many cuts Back can walk through.
    static let historyLimit = 8

    private static func same(_ a: Shot, _ b: Shot) -> Bool { ShotTileRules.sameShot(a, b) }

    // MARK: Lining up (R35.2)

    /// A click or a number key: the shot goes to Next; the shot already in Next comes out (un-queue); the shot on
    /// the recording is never lined up (there is nothing to change).
    static func lineUp(_ shot: Shot, in state: SwitcherState, live: Shot, names: [UInt32: String] = [:],
                       camerasOn: Set<UInt32> = []) -> SwitcherState {
        var out = state
        if let queued = state.next, same(queued, shot) {
            clearNext(&out)
            return out
        }
        guard !same(shot, live) else { return state }
        out.next = shot
        out.nextNames = names
        out.nextCameras = camerasOn.intersection(Set(shot.people))
        if out.notice?.kind == .sharing, !isShare(shot) { out.notice = nil }
        return out
    }

    private static func isShare(_ shot: Shot) -> Bool {
        if case .shareAndCamera = shot { return true }
        return false
    }

    private static func clearNext(_ s: inout SwitcherState) {
        s.next = nil
        s.nextCameras = []
        s.nextNames = [:]
    }

    // MARK: Cutting (R35.2, R35.4)

    /// Return (cut) or F (fade): Next goes on air. `queued` is the shot of the tile that stands for Next right now.
    /// Nothing lined up: nothing happens (the buttons are disabled then).
    static func take(_ transition: SwitcherTransition, queued: Shot?, in state: SwitcherState, live: Shot,
                     now: TimeInterval) -> (state: SwitcherState, cut: SwitcherCut?) {
        guard state.next != nil, let shot = queued else { return (state, nil) }
        var out = state
        clearNext(&out)
        guard !same(shot, live) else { return (out, nil) }
        return (commit(shot, transition, in: out, live: live, now: now), SwitcherCut(shot: shot, transition: transition))
    }

    /// Double-click, Shift + number: straight to the shot, Next untouched (unless it is the same shot).
    static func hotCut(to shot: Shot, in state: SwitcherState, live: Shot,
                       now: TimeInterval) -> (state: SwitcherState, cut: SwitcherCut?) {
        var out = state
        if let queued = state.next, same(queued, shot) { clearNext(&out) }
        guard !same(shot, live) else { return (out, nil) }
        return (commit(shot, .cut, in: out, live: live, now: now), SwitcherCut(shot: shot, transition: .cut))
    }

    /// B or Delete: back to the shot before the last cut, as a hot cut. Shots that are no longer offered
    /// (`available` says no) and the one on air are skipped. Nothing to go back to: nothing happens.
    static func goBack(in state: SwitcherState, live: Shot, available: (Shot) -> Shot?,
                       now: TimeInterval) -> (state: SwitcherState, cut: SwitcherCut?) {
        var out = state
        while let last = out.back.popLast() {
            guard !same(last, live), let shot = available(last) else { continue }
            // Going back is not itself a cut worth remembering: the shot we leave is not pushed (the next Back
            // walks further), so a wrong cut is fixed by one key and a second Back keeps going.
            var result = out
            result.notice = nil
            applyAuto(&result, to: shot, now: now)
            return (result, SwitcherCut(shot: shot, transition: .cut))
        }
        return (out, nil)
    }

    /// The state after `shot` goes on air from `live`: the old shot is remembered, any banner is spent, and a
    /// manual cut away from Active speaker pauses Auto (R35.5).
    private static func commit(_ shot: Shot, _ transition: SwitcherTransition, in state: SwitcherState, live: Shot,
                               now: TimeInterval) -> SwitcherState {
        var out = state
        if out.back.last.map({ !same($0, live) }) ?? true { out.back.append(live) }
        if out.back.count > historyLimit { out.back.removeFirst(out.back.count - historyLimit) }
        out.notice = nil
        applyAuto(&out, to: shot, now: now)
        return out
    }

    private static func applyAuto(_ s: inout SwitcherState, to shot: Shot, now: TimeInterval = 0) {
        switch s.auto {
        case .off: break
        case .on: if !shot.followsSpeaker { s.auto = .paused }
        case .paused: if shot.followsSpeaker { s.auto = .on }
        }
    }

    // MARK: Auto (R35.5)

    /// The Auto button: off to on cuts to Active speaker (a fade, it is a change of mind, not a hot moment);
    /// on or paused to off changes nothing on the recording.
    static func toggleAuto(in state: SwitcherState, live: Shot, now: TimeInterval) -> (state: SwitcherState, cut: SwitcherCut?) {
        var out = state
        switch state.auto {
        case .off:
            return resume(in: out, live: live, now: now)
        case .on, .paused:
            out.auto = .off
            return (out, nil)
        }
    }

    /// "Auto paused · Resume": Auto is on again and the recording goes back to Active speaker.
    static func resume(in state: SwitcherState, live: Shot, now: TimeInterval) -> (state: SwitcherState, cut: SwitcherCut?) {
        var out = state
        out.auto = .on
        guard live != .activeSpeaker else { return (out, nil) }
        out = commit(.activeSpeaker, .fade, in: out, live: live, now: now)
        return (out, SwitcherCut(shot: .activeSpeaker, transition: .fade))
    }

    /// Something other than the switcher changed the shot on air (the share ended and the recording cut back, a
    /// saved design, the starting shot): Auto that was paused is on again when the recording lands on Active speaker.
    static func programChanged(to shot: Shot, in state: SwitcherState) -> SwitcherState {
        var out = state
        applyAuto(&out, to: shot)
        return out
    }

    // MARK: Someone starts sharing (R35.6)

    /// The panel looks at who shares (`sharer`: another person's share, nil when none or only the owner's own).
    /// A new sharer lines their Share + camera shot up in Next with a green banner, never a cut; Next already
    /// holding something else is not taken over, the banner then points at S. The share ending clears the banner.
    /// `shot` is the sharer's shot (the tile's), nil when the grid has none.
    static func observeShare(sharer: UInt32?, name: String?, shot: Shot?, in state: SwitcherState, live: Shot,
                             now: TimeInterval) -> SwitcherState {
        var out = state
        guard sharer != state.knownSharer else {
            if let name, sharer != nil { out.sharerName = name }
            return out
        }
        out.knownSharer = sharer
        if let name { out.sharerName = name }
        guard sharer != nil else {
            if out.notice?.kind == .sharing { out.notice = nil }
            return out
        }
        guard let shot, let name, !isShare(live) else { return out }
        if out.next == nil {
            out.next = shot
            out.nextNames = sharer.map { [$0: name] } ?? [:]
            out.nextCameras = []
            out.notice = SwitcherNotice(kind: .sharing, text: "\(name) started sharing \u{00B7} \u{23CE} to cut",
                                        until: now + noticeSeconds)
        } else {
            out.notice = SwitcherNotice(kind: .sharing, text: "\(name) started sharing \u{00B7} S to line it up",
                                        until: now + noticeSeconds)
        }
        return out
    }

    /// S: the sharer's shot is lined up; pressed again while it is in Next it cuts. Nothing to do without a share.
    static func sharerKey(sharerShot: Shot?, in state: SwitcherState, live: Shot, now: TimeInterval,
                          names: [UInt32: String] = [:]) -> (state: SwitcherState, cut: SwitcherCut?) {
        guard let shot = sharerShot else { return (state, nil) }
        if let queued = state.next, same(queued, shot) { return hotCut(to: shot, in: state, live: live, now: now) }
        var out = lineUp(shot, in: state, live: live, names: names, camerasOn: [])
        if out.notice?.kind == .sharing { out.notice = nil }
        return (out, nil)
    }

    /// R30.8's cut-back said so in one line: "Ana stopped sharing · back to Active speaker".
    static func shareEnded(backTo shot: Shot, in state: SwitcherState, now: TimeInterval) -> SwitcherState {
        var out = state
        let who = state.sharerName ?? "The share"
        let text = state.sharerName == nil ? "The share ended \u{00B7} back to \(shot.label)"
                                           : "\(who) stopped sharing \u{00B7} back to \(shot.label)"
        out.notice = SwitcherNotice(kind: .info, text: text, until: now + noticeSeconds)
        return programChanged(to: shot, in: out)
    }

    // MARK: Time and the grid changing (R35.7, R35.9)

    /// Notices fade away after their time.
    static func expire(_ state: SwitcherState, now: TimeInterval) -> SwitcherState {
        guard let notice = state.notice, now >= notice.until else { return state }
        var out = state
        out.notice = nil
        return out
    }

    /// The grid changed under a lined-up shot. `queuedIsOffered`: some tile still stands for it (itself, or the
    /// twin that hid it, R32.2); `queuedIsLive`: that tile is the one on air (nothing left to line up).
    /// `others`: everyone else now, `shareExists`: a share is running. A shot that lost its source clears Next with
    /// the reason; one that is on air quietly.
    static func reconcile(_ state: SwitcherState, queuedIsOffered: Bool, queuedIsLive: Bool, others: [PanelPerson],
                          shareExists: Bool, now: TimeInterval) -> SwitcherState {
        guard let shot = state.next else { return state }
        var out = state
        if queuedIsLive { clearNext(&out); return out }
        if let reason = lostSource(shot, state: state, others: others, shareExists: shareExists) {
            clearNext(&out)
            out.notice = SwitcherNotice(kind: .info, text: reason, until: now + noticeSeconds)
            return out
        }
        if !queuedIsOffered {
            clearNext(&out)
            out.notice = SwitcherNotice(kind: .info, text: "That scene is no longer available \u{00B7} Next cleared",
                                        until: now + noticeSeconds)
        }
        return out
    }

    /// Why the lined-up shot cannot be used any more, or nil while its sources are all there.
    static func lostSource(_ shot: Shot, state: SwitcherState, others: [PanelPerson], shareExists: Bool) -> String? {
        func name(_ id: UInt32) -> String { state.nextNames[id] ?? "Someone" }
        if isShare(shot), !shareExists { return "The share ended \u{00B7} Next cleared" }
        for id in shot.people where id != SpeakerDwell.owner {
            guard let person = others.first(where: { $0.id == id }) else { return "\(name(id)) left \u{00B7} Next cleared" }
            if state.nextCameras.contains(id), !person.cameraOn { return "\(name(id))'s camera went off \u{00B7} Next cleared" }
        }
        return nil
    }

    // MARK: The meeting ends

    /// R35.10: nothing of one meeting is lined up in the next.
    static let fresh = SwitcherState()

    // MARK: The wording the panel and VoiceOver share (R35.12)

    /// "Cut ⏎": the button's label, and what the cut button tells VoiceOver.
    static func cutHint(nextLabel: String?) -> String {
        guard let nextLabel else { return "Line up a scene to cut" }
        return "Cut to \(nextLabel)"
    }

    /// The Recording monitor's label: red "Recording" while a take rolls, amber "Paused", neutral "Recording
    /// starts on" before one (R35.11).
    enum MonitorLabel: Equatable { case recording, paused, startsOn, saving }

    static func monitorLabel(recording: Bool, paused: Bool, saving: Bool) -> MonitorLabel {
        if saving { return .saving }
        if recording { return paused ? .paused : .recording }
        return .startsOn
    }

    /// The tag on the live tile: "REC" while a take rolls, "Paused", "Starts here" otherwise.
    static func liveTag(_ label: MonitorLabel) -> String {
        switch label {
        case .recording: return "REC"
        case .paused: return "Paused"
        case .saving: return "Saving"
        case .startsOn: return "Starts here"
        }
    }

    /// What VoiceOver says about a tile: "Shot 4, Ana's screen plus Ana, recording now", "..., next",
    /// or just the shot.
    static func tileSpoken(label: String, key: Int?, isLive: Bool, isQueued: Bool, monitor: MonitorLabel) -> String {
        var parts: [String] = []
        let name = label.replacingOccurrences(of: " + ", with: " plus ")
        parts.append(key.map { "Scene \($0), \(name)" } ?? "Scene, \(name)")
        if isLive {
            switch monitor {
            case .recording: parts.append("recording now")
            case .paused: parts.append("on air, recording paused")
            case .startsOn, .saving: parts.append("the recording starts here")
            }
        } else if isQueued {
            parts.append("lined up next")
        }
        return parts.joined(separator: ", ")
    }

    /// The timer: 12:04, or 1:02:09 past the hour.
    static func timer(seconds: TimeInterval) -> String {
        let total = max(0, Int(seconds))
        let h = total / 3600, m = (total % 3600) / 60, s = total % 60
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, s) : String(format: "%d:%02d", m, s)
    }

    // MARK: Layout (R35.13)

    /// Under this width the two monitors stack, Recording on top.
    static let stackBelow: CGFloat = 380
    /// The popped-out window's grid has three columns; the "On the recording" section moves to the right past this.
    static let sectionBesideAbove: CGFloat = 900

    static func monitorsStack(width: CGFloat) -> Bool { width < stackBelow }

    /// Tile columns: two by default (down to 360), three in the popped-out window (wider than the side panel can be).
    static func gridColumns(width: CGFloat) -> Int { width > 560 ? 3 : 2 }

    static func sectionBeside(width: CGFloat) -> Bool { width > sectionBesideAbove }
}
