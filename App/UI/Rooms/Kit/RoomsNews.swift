//
//  RoomsNews.swift
//  Greenroom Rooms
//
//  VoiceOver hears the room's news: `.roomsNews(model, sendProblem:)`, once, on the page. Messages and
//  questions are gathered for a moment and said as a count.
//

import SwiftUI

extension View {
    func roomsNews(_ model: RoomModel?, sendProblem: String? = nil) -> some View {
        modifier(RoomsNews(model: model, sendProblem: sendProblem))
    }
}

private struct RoomsNews: ViewModifier {
    let model: RoomModel?
    let sendProblem: String?
    @State private var gathered = Gathered()

    private final class Gathered {
        var messages = 0, questions = 0
        var waiting = false
    }

    func body(content: Content) -> some View {
        content
            .onChange(of: model) { old, new in
                guard let old, let new else { return }
                RoomNewsRules.news(from: old, to: new).forEach(say)
                let came = RoomNewsRules.arrivals(from: old, to: new)
                gather(messages: came.messages, questions: came.questions)
            }
            .onChange(of: sendProblem) { _, problem in if let problem { say(problem) } }
    }

    private func gather(messages: Int, questions: Int) {
        guard messages + questions > 0 else { return }
        gathered.messages += messages
        gathered.questions += questions
        guard !gathered.waiting else { return }
        gathered.waiting = true
        let gathered = gathered
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
            if let words = RoomNewsRules.counted(messages: gathered.messages, questions: gathered.questions) { say(words) }
            gathered.messages = 0
            gathered.questions = 0
            gathered.waiting = false
        }
    }

    private func say(_ words: String) { AccessibilityNotification.Announcement(words).post() }
}
