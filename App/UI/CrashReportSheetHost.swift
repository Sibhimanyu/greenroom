//
//  CrashReportSheetHost.swift
//  Greenroom
//
//  Feeds the crash prompt (CrashReportSheet.swift) from CrashReportCenter.
//  Kept apart so the sheet itself renders off screen.
//
import SwiftUI

struct CrashReportSheet: View {
    @ObservedObject var center: CrashReportCenter
    let offer: CrashOffer

    var body: some View {
        CrashReportSheetContent(
            summary: offer.summary, phase: center.phase,
            send: { center.send() }, notNow: { center.notNow() }, done: { center.done() })
    }
}
