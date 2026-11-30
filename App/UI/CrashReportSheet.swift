//
//  CrashReportSheet.swift
//  Greenroom
//
//  "Greenroom closed unexpectedly last time. Send a report so it can be fixed?"
//  A sheet over the main window, offered once per crash at the next launch.
//  It lists what is in the report and what is taken out, "Show what's included"
//  opens the whole text (scrollable, selectable), and Send is amber because it
//  leaves this Mac. Spec: docs/specs/crash-reports.md R5.
//
//  `CrashReportSheetContent` takes plain values so it renders off screen
//  (scripts/render/crash-report.sh); `CrashReportSheet` (CrashReportSheetHost.swift)
//  feeds it from `CrashReportCenter`.
//
import SwiftUI

struct CrashReportSheetContent: View {
    let summary: String
    let phase: CrashSendPhase
    let send: () -> Void
    let notNow: () -> Void
    let done: () -> Void
    @State private var showing: Bool

    init(summary: String, phase: CrashSendPhase, showIncluded: Bool = false,
         send: @escaping () -> Void, notNow: @escaping () -> Void, done: @escaping () -> Void) {
        self.summary = summary
        self.phase = phase
        self.send = send
        self.notNow = notNow
        self.done = done
        _showing = State(initialValue: showIncluded)
    }

    private var sending: Bool { phase == .sending }
    private var sent: Bool { phase == .sent }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: "exclamationmark.triangle")
                    .font(.system(size: 26, weight: .regular))
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    Text(CrashPromptRules.title).font(.headline)
                    Text(sent ? "Sent. Thank you, it will be looked at." : CrashPromptRules.question)
                        .foregroundStyle(.secondary)
                }
            }

            if !sent {
                VStack(alignment: .leading, spacing: 6) {
                    Text("The report has").font(.subheadline.weight(.semibold))
                    ForEach(CrashPromptRules.included, id: \.self) { line in
                        HStack(alignment: .firstTextBaseline, spacing: 6) {
                            Text("\u{2022}").foregroundStyle(.secondary)
                            Text(line).fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    Text(CrashPromptRules.removed)
                        .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                        .padding(.top, 2)
                    Text(CrashPromptRules.heresayAdds)
                        .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                .font(.callout)

                Button {
                    showing.toggle()
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "chevron.right").font(.caption2.weight(.semibold))
                            .rotationEffect(.degrees(showing ? 90 : 0))
                        Text(showing ? "Hide what\u{2019}s included" : "Show what\u{2019}s included")
                    }
                }
                .buttonStyle(.link)

                if showing {
                    ScrollView {
                        Text(summary)
                            .font(.system(size: 11, design: .monospaced))
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(10)
                    }
                    .frame(height: 260)
                    .background(.quinary, in: RoundedRectangle(cornerRadius: 10))
                }
            }

            if case .failed(let message) = phase {
                Text("Couldn\u{2019}t send: \(message) You can try again, or press Not now.")
                    .font(.callout).foregroundStyle(Brand.netText)
                    .fixedSize(horizontal: false, vertical: true)
            }

            HStack(spacing: 10) {
                if !sent {
                    Text("Leaves this Mac when you press Send.")
                        .font(.caption).foregroundStyle(Brand.netText)
                }
                Spacer()
                if sent {
                    Button("Done", action: done).keyboardShortcut(.defaultAction)
                } else {
                    Button("Not now", action: notNow).keyboardShortcut(.cancelAction).disabled(sending)
                    Button(sending ? "Sending\u{2026}" : "Send") { send() }
                        .keyboardShortcut(.defaultAction)
                        .buttonStyle(.borderedProminent)
                        .tint(Brand.net)
                        .disabled(sending)
                }
            }
        }
        .padding(20)
        .frame(width: 520)
    }
}
