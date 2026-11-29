//
//  SessionChatVoicesView.swift
//
//  The Chat and Voices tabs of a take's side panel (docs/specs/recording-voices-and-chat.md
//  R9). Plain values and closures, like SessionDetailContent.swift, so they can be
//  rendered off screen (scripts/render/voices-chat.sh).
//
import SwiftUI

/// What was typed in the meeting's chat during the take, in order. A click moves the
/// picture to the message (R9.2); the message being played is marked.
struct SessionChatPanel: View {
    let entries: [ChatLogEntry]
    /// The player's time in seconds.
    var playhead: Double = 0
    var isPlaying = false
    var onSeek: (Double) -> Void = { _ in }

    private var starts: [Double] { entries.map { Double($0.positionMs) / 1000 } }
    /// One width for every row, wide enough for "1:01:00" when the take runs past an hour.
    private var clockWidth: CGFloat { entries.contains { $0.positionMs >= 3_600_000 } ? 54 : 38 }
    private var current: Int? { SessionDetailRules.currentMessage(starts: starts, at: playhead) }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 2) {
                    ForEach(Array(entries.enumerated()), id: \.element.id) { index, entry in
                        row(entry, on: index == current)
                            .id(entry.id)
                    }
                }
            }
            .onChange(of: current) { _, new in
                // Follow the video while it plays; never fight a person who is reading.
                guard isPlaying, let new, entries.indices.contains(new) else { return }
                withAnimation(Collapse.animation) { proxy.scrollTo(entries[new].id, anchor: .center) }
            }
        }
    }

    private func row(_ entry: ChatLogEntry, on: Bool) -> some View {
        Button { onSeek(Double(entry.positionMs) / 1000) } label: {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(ChatLogRules.clock(ms: entry.positionMs))
                    .font(.system(size: 11).monospacedDigit())
                    .foregroundStyle(.secondary)
                    .frame(width: clockWidth, alignment: .leading)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 4) {
                        Text(entry.sender).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                        if let note = ChatLogRules.privateNote(entry) {
                            Text(note).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
                        }
                    }
                    if !entry.text.isEmpty {
                        Text(entry.text)
                            .font(.system(size: 13))
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    ForEach(entry.files, id: \.self) { file in
                        Label(file, systemImage: "paperclip")
                            .font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(1)
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(on ? Color.primary.opacity(0.08) : Color.clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("Go to \(ChatLogRules.clock(ms: entry.positionMs))")
        .accessibilityLabel("\(ChatLogRules.clock(ms: entry.positionMs)), \(ChatLogRules.who(entry)): \(entry.text)")
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

/// The take's separate voice files: who, how long they were heard, Show in Finder (R9.3).
/// Nothing here plays audio.
struct SessionVoicesPanel: View {
    let entries: [VoiceEntry]
    var onShow: (VoiceEntry) -> Void = { _ in }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ScrollView {
                VStack(spacing: 2) {
                    ForEach(entries) { entry in
                        HStack(spacing: 8) {
                            VStack(alignment: .leading, spacing: 1) {
                                Text(entry.name).font(.system(size: 13)).lineLimit(1)
                                Text("Heard for \(SessionDetailRules.clock(entry.secondsHeard))")
                                    .font(.system(size: 11)).foregroundStyle(.secondary)
                            }
                            Spacer(minLength: 8)
                            Button("Show in Finder") { onShow(entry) }
                            .buttonStyle(.borderless)
                            .font(.system(size: 12))
                            .help("Show \(entry.file) in Finder")
                            .accessibilityLabel("Show \(entry.name) in Finder")
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                    }
                }
            }
            Text("Each file starts with the recording, so it lines up under the video.")
                .font(.system(size: 11)).foregroundStyle(.secondary)
                .padding(.horizontal, 10)
        }
    }
}
