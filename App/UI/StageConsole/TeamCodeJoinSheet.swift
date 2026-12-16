//
//  TeamCodeJoinSheet.swift
//
//  The Stage console's "Show QR" for the TEAM code (docs/specs/stage-mode.md S9.14), in the one scan-to-join style
//  ("Invite a co-host"): big QR, the team code, status, Copy link, New code, Done. The host first picks who it is for,
//  Presenter or Co-host; the QR, the link and Copy link follow (`QuestionsRules.presentLink` / `cohostLink`), each going
//  straight in. The link carries the TEAM code, never the audience code. The person who scans still knocks and the host
//  presses Allow.
//
import SwiftUI

struct TeamCodeJoinSheet: View {
    let code: String
    var role: QuestionsRules.TeamLinkRole = .presenter
    let newCode: () -> Void
    let done: () -> Void
    @State private var chosen: QuestionsRules.TeamLinkRole?

    private var current: QuestionsRules.TeamLinkRole { chosen ?? role }

    var body: some View {
        let link = current.link(teamCode: code)
        ScanToJoinSheet(title: QuestionsRules.teamQRTitle, qrPayload: link,
                        bigCode: StageSignalRules.displayCode(code),
                        status: .waiting(ScanToJoinRules.coHostWaiting),
                        help: [current.scanLine, QuestionsRules.teamQRStatus],
                        link: link,
                        secondary: [ScanToJoinAction(title: ScanToJoinRules.newCode,
                                                     help: "Makes a new team code. People already let in stay.", run: newCode)],
                        topControl: AnyView(picker),
                        done: done)
    }

    private var picker: some View {
        Picker("Who is this for", selection: Binding(get: { current }, set: { chosen = $0 })) {
            ForEach(QuestionsRules.TeamLinkRole.allCases) { Text($0.rawValue).tag($0) }
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .accessibilityLabel("Who this link is for")
    }
}
