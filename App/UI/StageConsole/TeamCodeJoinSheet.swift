//
//  TeamCodeJoinSheet.swift
//
//  The Stage console's "Show QR" for the TEAM code (docs/specs/stage-mode.md S9.14), in the one scan-to-join style
//  ("Invite a co-host"): big QR, the team code, status, Copy link, New code, Done. The link carries the TEAM code, never
//  the audience code (that one only asks questions): `QuestionsRules.teamLink`. The person who scans still knocks and the
//  host presses Allow.
//
import SwiftUI

extension ScanToJoinSheet {
    static func team(code: String, newCode: @escaping () -> Void, done: @escaping () -> Void) -> ScanToJoinSheet {
        let link = QuestionsRules.teamLink(code: code)
        return ScanToJoinSheet(title: QuestionsRules.teamQRTitle, qrPayload: link,
                               bigCode: StageSignalRules.displayCode(code),
                               status: .waiting(ScanToJoinRules.coHostWaiting),
                               help: [QuestionsRules.teamQRStatus],
                               link: link,
                               secondary: [ScanToJoinAction(title: ScanToJoinRules.newCode,
                                                            help: "Makes a new team code. People already let in stay.", run: newCode)],
                               done: done)
    }
}
