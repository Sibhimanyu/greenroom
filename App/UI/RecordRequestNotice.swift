//
//  RecordRequestNotice.swift
//  Greenroom
//
//  Someone asks to record the meeting on their own computer: the island shows
//  "<Name> asks to record the meeting on their computer." with Allow and Deny.
//  Spec: docs/specs/participant-recording.md (R2, R3, R4).
//
//  The island is Greenroom's place for in-meeting prompts (the waiting room
//  toast, End Meeting for All). It is a non-activating glass panel, so the
//  notice never activates the app or takes keyboard focus, and it is the same
//  whether the Meeting window or the shrunk Bar carries the controls.
//
//  ParticipantRecordingEvents owns the queue, the 60 second clock and the Zoom handlers.
//  This only draws the head of the queue as one island prompt and swaps it in
//  place when "and N more" changes or the next request comes up.
//
import Foundation

@MainActor
final class RecordRequestNotice {

    private let events: ParticipantRecordingEvents
    private var shownPrompt: UUID?
    private var shownRequest: String?
    private var shownMore = -1

    init(events: ParticipantRecordingEvents) { self.events = events }

    /// Brings the island in line with the queue. Safe to call as often as you like.
    func sync() {
        let queue = events.requests
        guard let head = queue.head else {
            if let id = shownPrompt { NotchStatusController.shared.removePrompt(id) }
            shownPrompt = nil; shownRequest = nil; shownMore = -1
            return
        }
        guard head.id != shownRequest || queue.moreCount != shownMore else { return }
        // A room is never called a meeting.
        func said(_ words: String) -> String {
            RoomQuiet.roomIsOpen ? words.replacingOccurrences(of: " the meeting", with: " this room")
                .replacingOccurrences(of: "this meeting", with: "this room") : words
        }
        let prompt = IslandPrompt(
            title: said(RecordRequestWords.title(name: head.name)),
            detail: RecordRequestWords.detail(moreCount: queue.moreCount),
            help: said("Allow lets them save a recording of this meeting on their own computer. Deny, or no answer for a minute, says no."),
            uploadTitle: "Allow",
            // Never longer than the minute that runs from the request's arrival.
            timeout: max(1, queue.secondsLeft(head, now: Date())),
            style: .request,
            dismissTitle: "Deny")
        let id = head.id
        NotchStatusController.shared.replacePrompt(
            shownPrompt, with: prompt,
            onUpload: { [weak self] in self?.answered(id, allow: true) },
            onDismiss: { [weak self] in self?.answered(id, allow: false) })
        shownPrompt = prompt.id
        shownRequest = id
        shownMore = queue.moreCount
    }

    /// The island has already taken the prompt away; let the queue move on.
    private func answered(_ id: String, allow: Bool) {
        if shownRequest == id { shownPrompt = nil; shownRequest = nil; shownMore = -1 }
        events.answer(id, allow: allow)
    }
}
