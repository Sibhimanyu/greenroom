//
//  JoinMeetingSheet.swift
//  Greenroom
//
//  "Join a meeting" on Home (docs/specs/studio-recording.md R17): a quiet
//  secondary action beside Start, and the small panel it opens (the same panel
//  window as the personal room and the scheduled meeting sheets). One field for
//  the link or number; the passcode field only when the pasted text carries
//  none. The rules (what the text means, the sentence under the field, whether
//  Join is on) are `JoinRules`; this file only draws them.
//
import SwiftUI

/// The action beside Start. Secondary: a quiet tile at the Start button's height,
/// never the brand fill, so Start stays the one thing to press.
struct HomeJoinAction: View {
    var height: CGFloat = 32
    /// Why Join cannot be used right now (ButtonReasons), or nil.
    var unavailable: String?
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text("Join a meeting")
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(.primary)
                .padding(.horizontal, 14)
                .frame(height: height)
                .background { Capsule().fill(.quinary) }
                .overlay { Capsule().strokeBorder(Color(nsColor: .separatorColor).opacity(0.6), lineWidth: 0.5) }
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .unavailable(because: unavailable)
        .help("Join a meeting someone else is hosting, with your picture, from a link or a meeting number.")
        .accessibilityLabel("Join a meeting")
    }
}

/// The panel's content, free of the coordinator so it can be drawn off screen.
struct JoinMeetingContent: View {
    @Binding var link: String
    @Binding var passcode: String
    var busy = false
    let onCancel: () -> Void
    let onJoin: () -> Void

    @FocusState private var linkFocused: Bool

    var body: some View {
        VStack(spacing: 0) {
            Text("Join a meeting")
                .font(.title3.weight(.semibold))
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 20)
                .padding(.vertical, 14)
                .accessibilityAddTraits(.isHeader)
            Divider()
            VStack(alignment: .leading, spacing: 12) {
                VStack(alignment: .leading, spacing: 6) {
                    TextField("Paste the meeting link or number", text: $link, axis: .vertical)
                        .lineLimit(1...4)
                        .textFieldStyle(.greenroom)
                        .controlSize(.large)
                        .focused($linkFocused)
                        .onSubmit(joinIfAble)
                        .accessibilityLabel("Meeting link or number")
                    if let sentence = JoinRules.message(link: link) {
                        Text(sentence)
                            .font(.caption)
                            .foregroundStyle(Brand.netText)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                if JoinRules.showsPasscodeField(link: link) {
                    TextField("Passcode (if it has one)", text: $passcode)
                        .textFieldStyle(.greenroom)
                        .controlSize(.large)
                        .onSubmit(joinIfAble)
                        .accessibilityLabel("Passcode")
                }
            }
            .padding(20)
            Divider()
            HStack {
                Spacer()
                SheetFooterButtons(primaryTitle: "Join", saving: busy,
                                   canSave: JoinRules.canJoin(link: link, busy: busy),
                                   onCancel: onCancel, onSave: onJoin)
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 14)
        }
        .frame(width: 440)
        .onAppear { linkFocused = true }
    }

    private func joinIfAble() {
        if JoinRules.canJoin(link: link, busy: busy) { onJoin() }
    }
}

/// The panel in its window: Join closes it and the Start sequence takes over (the island carries
/// the steps and any refusal, with Try again).
struct JoinMeetingSheet: View {
    @EnvironmentObject private var coordinator: CoordinatorController
    @Environment(\.closeMeetingWindow) private var close
    @State private var link = ""
    @State private var passcode = ""

    var body: some View {
        JoinMeetingContent(link: $link, passcode: $passcode, onCancel: { close() }, onJoin: join)
    }

    private func join() {
        guard let request = JoinRules.request(link: link, typedPasscode: passcode) else { return }
        close()
        coordinator.joinMeeting(request)
    }
}
