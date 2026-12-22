//
//  SessionFeedbackPanel.swift
//
//  The session page's Feedback tab: the written feedback on top (its state, summary and buttons), the crew's
//  timed feedback under it (the list and the box to add one, which is the Timeline's panel narrowed to
//  feedback). One section, so nobody has to know that "feedback" was once two features. Plain values and
//  closures; the rules are `SessionFeedbackRules`. Rendered off-screen by scripts/render/session-feedback.sh.
//
import SwiftUI

struct SessionFeedbackPanel<List: View>: View {
    let writing: FeedbackWriting
    /// The analysis's verdict, when there is one.
    var summary: String?
    /// Said under the summary when it describes a different take.
    var caveat: String?
    var crewCount = 0
    var onGet: () -> Void = {}
    var onProgress: () -> Void = {}
    var onOpenReport: () -> Void = {}
    var onSettings: () -> Void = {}
    /// The crew's list with its composer.
    @ViewBuilder var list: () -> List

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            written
            Divider().padding(.vertical, 10)
            HStack(alignment: .firstTextBaseline) {
                Text(SessionFeedbackRules.crewHeading)
                    .font(.system(size: 13, weight: .semibold))
                Spacer(minLength: 6)
                Text(SessionFeedbackRules.crewCount(crewCount))
                    .font(.caption).foregroundStyle(.secondary)
            }
            .padding(.bottom, 6)
            list()
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
    }

    // MARK: The written half

    private var written: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: "sparkles").font(.system(size: 12)).foregroundStyle(.secondary)
                Text(SessionFeedbackRules.writtenHeading)
                    .font(.system(size: 13, weight: .semibold))
                Spacer(minLength: 6)
                Button(SessionFeedbackRules.settingsButton, action: onSettings)
                    .buttonStyle(.link).font(.caption)
                    .help("Who writes the feedback, and how")
            }
            switch writing {
            case .analysed:
                if let summary, !summary.isEmpty {
                    Text(summary)
                        .font(.callout)
                        .lineLimit(7)
                        .fixedSize(horizontal: false, vertical: true)
                        .textSelection(.enabled)
                }
                if let caveat {
                    Text(caveat).font(.caption).foregroundStyle(.secondary)
                }
                Text(SessionFeedbackRules.statusLine(writing))
                    .font(.caption).foregroundStyle(.secondary)
                HStack(spacing: 8) {
                    Button(SessionFeedbackRules.reportButton, action: onOpenReport).controlSize(.small)
                    Button(SessionFeedbackRules.againButton, action: onGet).controlSize(.small)
                }
            case .ready:
                Text(SessionFeedbackRules.statusLine(writing))
                    .font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Button(SessionFeedbackRules.getButton, action: onGet)
                    .buttonStyle(.borderedProminent).controlSize(.small)
            case .running:
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text(SessionFeedbackRules.statusLine(writing))
                        .font(.caption).foregroundStyle(.secondary).lineLimit(2)
                }
                Button(SessionFeedbackRules.progressButton, action: onProgress).controlSize(.small)
            case .busy, .unavailable:
                Text(SessionFeedbackRules.statusLine(writing))
                    .font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}
