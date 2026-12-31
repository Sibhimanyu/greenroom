//
//  StagePopouts.swift
//  Greenroom
//
//  Stage mode's two dock buttons (docs/specs/stage-mode.md S2.1): Presenter takes the Screen button's place (Stage has
//  no screen choices, the presenter's slides are the screen) and Questions sits next to it. Each opens its own pop-out
//  in the Home pop-out shell (HomeTilePanel): PresentationPanel and QuestionsPanel. They watch the feed and the
//  questions service themselves, so HomeView does not re-render on every slide or vote.
//
import SwiftUI

/// The Presenter button: the presenter code, the link state, the same-Wi-Fi fallback.
struct StagePresenterChip: View {
    @Binding var isOpen: Bool
    var renewCode: () -> Void = {}
    @ObservedObject private var feed = PresentationFeed.shared
    @ObservedObject private var rtc = PresenterRTC.shared

    var body: some View {
        #if DEBUG
        let _ = Self._printChanges()   // crash hunt 2026-12-15 (Greenroom-body-changes.log); remove when found
        #endif
        // S12.4: while somebody knocks the button says so, lit amber.
        let phase = feed.presenterPhase(link: rtc.link)
        let value = StageKnockRules.chipValue(base: PresentationRules.presenterChipValue(phase), knocks: StageKnockRules.presenters(rtc.knocks))
        Button { isOpen.toggle() } label: {
            DockFace(symbol: "play.rectangle.on.rectangle", value: value, lit: ![.waiting, .stopped, .disconnected, .reconnecting].contains(phase),
                     warn: !StageKnockRules.presenters(rtc.knocks).isEmpty)
        }
        .buttonStyle(DockButtonStyle())
        .greenroomPopover(isPresented: $isOpen) {
            HomeTilePanel(title: PresentationRules.presenterTitle,
                          summary: "The slides come from the presenter\u{2019}s laptop and fill the screen in the recording.",
                          value: value) {
                PresentationPanel(renewCode: renewCode)
            }
        }
        // The panel explains itself, so no hover card.
        .help("Presenter: how the presenter sends their slides.")
        .accessibilityLabel(PresentationRules.presenterTitle)
        .accessibilityValue(PresentationRules.statusText(feed.presenterPhase(link: rtc.link)))
    }
}

/// The Questions button: the session code, the join card switch and the list.
struct StageQuestionsChip: View {
    @Binding var isOpen: Bool
    @ObservedObject private var service = QuestionsService.shared

    var body: some View {
        #if DEBUG
        let _ = Self._printChanges()   // crash hunt 2026-12-15 (Greenroom-body-changes.log); remove when found
        #endif
        let value = QuestionsRules.chipValue(service.questions)
        let waiting = service.questions.contains { $0.status == .new }
        Button { isOpen.toggle() } label: {
            DockFace(symbol: "questionmark.bubble", value: value, lit: waiting, warn: service.problem != nil)
        }
        .buttonStyle(DockButtonStyle())
        .greenroomPopover(isPresented: $isOpen) {
            HomeTilePanel(title: "Questions", summary: "What the audience asks from their phones.", value: value) {
                QuestionsPanel()
            }
        }
        .help("Questions: what the audience asks, and which one goes on screen.")
        .accessibilityLabel("Questions")
        .accessibilityValue(value)
    }
}
