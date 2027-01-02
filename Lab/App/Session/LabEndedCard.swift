//
//  LabEndedCard.swift
//
//  A lab's session that has ended: its recordings, which the laptops made, and how far each is on its way to WorkDrive.
//
import AppKit
import SwiftUI

struct LabEndedCard: View {
    let ended: LabLiveEnded
    let me: String
    var openWebsite: () -> Void = {}
    var openRecordings: () -> Void = {}
    var close: () -> Void = {}

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                Text(["Session ended", ended.name].compactMap { $0 }.joined(separator: " \u{00B7} "))
                    .font(.lab(.heading, .semibold)).lineLimit(1).accessibilityAddTraits(.isHeader)
                Spacer(minLength: 8)
                Button("Open Recordings", action: openRecordings).buttonStyle(.labPill(.quiet, .small))
                Button(action: close) { Image(systemName: "xmark").labIcon(11, .semibold) }
                    .buttonStyle(.labPill(.plain, .mini, round: true)).accessibilityLabel("Dismiss")
            }
            ForEach(ended.takes ?? [], id: \.take) { row($0) }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(LabColor.quiet, in: RoundedRectangle(cornerRadius: LabRadius.card, style: .continuous))
        .accessibilityElement(children: .contain)
    }

    private func row(_ take: LabLiveTake) -> some View { LabTakeUploadRow(take: take, me: me, openWebsite: openWebsite) }
}

/// "Tester 3 on Lab-01 · Uploading 40%", with the button that puts it right.
struct LabTakeUploadRow: View {
    let take: LabLiveTake
    let me: String
    var openWebsite: () -> Void = {}

    var body: some View {
        let line = LabLiveRecordRules.upload(take, me: me)
        return HStack(spacing: 10) {
            Text(take.tester.map { "\($0) on \(take.laptopName)" } ?? take.laptopName).font(.lab(.small, .semibold)).lineLimit(1)
            Text(line.words).font(.lab(.small)).foregroundStyle(line.warn ? LabColor.amber : LabColor.muted)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 8)
            if !line.need.isEmpty {
                Button(line.need == "permission" ? "Allow uploads" : "Connect WorkDrive", action: openWebsite)
                    .buttonStyle(.labPill(.white, .small)).help("Opens Greenroom Lab in your browser.")
            }
        }
    }
}

/// End the session: what is stopped (the website's words) and every recording made so far with its upload (lab-same.md).
struct LabEndDialog: View {
    let words: String
    let takes: [LabLiveTake]
    let me: String
    let cancel: () -> Void
    let end: () -> Void

    var body: some View {
        LabDialog(title: "End the session?", message: words, width: 480, close: cancel) {
            if !takes.isEmpty {
                ScrollView {
                    VStack(alignment: .leading, spacing: 8) {
                        ForEach(takes, id: \.take) { take in
                            LabTakeUploadRow(take: take, me: me) { if let url = LabLaptopSessions.websiteLive { NSWorkspace.shared.open(url) } }
                        }
                    }
                }
                .frame(height: min(220, CGFloat(takes.count) * 36))
            }
        } buttons: {
            Spacer()
            Button("Cancel", action: cancel).buttonStyle(.labPill()).keyboardShortcut(.cancelAction)
            Button("End session", action: end).buttonStyle(.labPill(.stop))
        }
    }
}
