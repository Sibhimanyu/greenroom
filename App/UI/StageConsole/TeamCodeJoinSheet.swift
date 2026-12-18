//
//  TeamCodeJoinSheet.swift
//
//  The Stage console's "Show QR" for the TEAM code (docs/specs/stage-mode.md S9.14), in the one scan-to-join style
//  ("Invite a co-host"): big QR, the team code, status, Copy link, New code, Done. The console has one button per role
//  (Presenter QR, Co-host QR), so the sheet opens for that role with no switch in it; the QR, the link and Copy link follow
//  (`QuestionsRules.presentLink` / `cohostLink`), each going straight in. The link carries the TEAM code, never the audience code. The person who scans still knocks and the host
//  presses Allow, right in this sheet: the knock replaces "Waiting for someone to scan…" as soon as it arrives.
//
import SwiftUI

struct TeamCodeJoinSheet: View {
    let code: String
    let role: QuestionsRules.TeamLinkRole
    /// Someone who scanned and is knocking for this role (drawn with Allow / Decline in place of the waiting line).
    var knock: ScanToJoinKnock?
    let newCode: () -> Void
    let done: () -> Void

    var body: some View {
        let link = role.link(teamCode: code)
        ScanToJoinSheet(title: role.sheetTitle, qrPayload: link,
                        bigCode: StageSignalRules.displayCode(code),
                        status: .waiting(ScanToJoinRules.coHostWaiting),
                        help: [role.scanLine, QuestionsRules.teamQRStatus],
                        link: link,
                        secondary: [ScanToJoinAction(title: ScanToJoinRules.newCode,
                                                     help: "Makes a new team code. People already let in stay.", run: newCode)],
                        knock: knock,
                        done: done)
    }
}

/// The audience's QR (the Questions panel's "Audience QR"): opens the questions page with the code in it. Nobody knocks; there is nothing to allow.
struct AudienceJoinSheet: View {
    let code: String
    let done: () -> Void

    var body: some View {
        let link = QuestionsRules.joinLink(code: code)
        ScanToJoinSheet(title: QuestionsRules.audienceSheetTitle, qrPayload: link,
                        bigCode: StageSignalRules.displayCode(code),
                        status: .waiting(QuestionsRules.audienceScanLine),
                        help: [QuestionsRules.audienceSheetHelp],
                        link: link, done: done)
    }
}
