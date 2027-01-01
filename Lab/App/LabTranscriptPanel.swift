//
//  LabTranscriptPanel.swift
//
//  The watch page's Transcript tab: who said what, in time order, the line being said lit, a click plays from it.
//  The session page's search narrows it and marks the words. Before a take is written down it shows when each side
//  spoke and offers Transcribe. Looks like the Moments tab (LabMomentsPanel.swift).
//
import AppKit
import SwiftUI
import UniformTypeIdentifiers

extension LabPlayerModel {
    var transcriptTracks: [LabTranscriptTrack] { LabTranscriptRules.tracks(in: contents) }

    func speakerName(_ speaker: String) -> String { testerLabels[speaker] ?? speaker }

    /// The lines beside this tester's picture, narrowed by the search.
    func transcriptLines(_ transcript: LabTranscript?) -> [LabTranscriptSegment] {
        LabTranscriptRules.lines(transcript?.segments ?? [], tester: selected)
            .filter { search.isEmpty || LabTranscriptRules.matches($0, name: speakerName($0.speaker), query: search) }
    }
}

struct LabTranscriptPanel: View {
    @ObservedObject var player: LabPlayerModel
    @ObservedObject private var queue = LabTranscriptQueue.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var saveError: String?
    @State private var copied = false
    @AppStorage(LabTranscriptQueue.languageKey) private var language = ""
    @State private var languages: [Locale] = []

    /// A WorkDrive recording brings its own; nothing is written down from a stream.
    private var transcript: LabTranscript? { player.remote.map(\.transcript) ?? queue.transcript(for: player.takeURL) }
    private var state: LabTranscriptQueue.State { queue.state(for: player.takeURL) }

    var body: some View {
        VStack(spacing: 0) {
            header
            if let transcript { lines(transcript) }
            else if player.remote != nil {
                ScrollView { LabPanelEmpty(symbol: "waveform", title: "No transcript", words: "This recording was not written down.") }
                    .frame(maxHeight: .infinity)
            } else { notYet }
            if player.remote == nil {
                Rectangle().fill(LabColor.line).frame(height: 1).padding(.horizontal, 16)
                Label("Transcribed on this Mac. Nothing is uploaded.", systemImage: "lock")
                    .font(.lab(.caption)).foregroundStyle(LabColor.muted).padding(.top, 8).padding(.bottom, 14)
            }
        }
        .task { if #available(macOS 26.0, *) { languages = await ModelAssets.supportedLocales() } }
        .onChange(of: language) { _, _ in queue.clearProblem(take: player.takeURL) }
        .sheet(isPresented: Binding(get: { saveError != nil }, set: { if !$0 { saveError = nil } })) {
            LabMessageDialog(title: "Transcript", message: saveError ?? "") { saveError = nil }
        }
    }

    // MARK: Header

    @ViewBuilder private var header: some View {
        VStack(alignment: .leading, spacing: 8) {
            switch state {
            case .running(let fraction):
                progress("Writing down the words\u{2026} \(Int(fraction * 100))%", value: fraction)
            case .waiting:
                progress("Waiting for another take to finish.", value: nil)
            case .failed(let problem) where transcript != nil:
                problemWords(problem)
                if problem == .needsModel, #available(macOS 26.0, *) {
                    Button("Download and Transcribe") {
                        Task {
                            await ModelAssets.shared.download(preferredLocale: language)
                            if ModelAssets.shared.status.isInstalled { start() }
                        }
                    }
                    .buttonStyle(.labPill(.main, .small))
                }
            default: EmptyView()
            }
            if let transcript {
                HStack(spacing: 8) {
                    Text(countWords(transcript)).font(.lab(.caption)).foregroundStyle(LabColor.muted)
                    Spacer(minLength: 0)
                    Button { copy(transcript) } label: { Label(copied ? "Copied" : "Copy all", systemImage: copied ? "checkmark" : "doc.on.doc") }
                        .help("Copy every line, with times and names")
                        .disabled(transcript.segments.isEmpty)
                    LabMenuButton(name: "Export", rows: { exportRows(transcript) }) {
                        Label("Export", systemImage: "square.and.arrow.up")
                    }
                    .fixedSize()
                }
                .buttonStyle(.plain).font(.lab(.caption, .semibold)).foregroundStyle(LabColor.ink2)
                if !transcript.missed.isEmpty {
                    note("Not written down: \(transcript.missed.map(player.speakerName).joined(separator: ", ")).")
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 16).padding(.vertical, 8)
    }

    private func progress(_ words: String, value: Double?) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(words).font(.lab(.small, .semibold)).monospacedDigit()
                Spacer(minLength: 8)
                Button("Cancel") { queue.cancel(take: player.takeURL) }.buttonStyle(.labPill(.white, .mini))
            }
            if let value { ProgressView(value: value).controlSize(.small) }
        }
    }

    private func note(_ words: String) -> some View {
        Text(words).font(.lab(.caption)).foregroundStyle(LabColor.muted).fixedSize(horizontal: false, vertical: true)
    }

    private func problemWords(_ problem: LabTranscriptQueue.Problem) -> some View {
        Label(problem.words, systemImage: "exclamationmark.triangle")
            .font(.lab(.small)).foregroundStyle(LabColor.amber).fixedSize(horizontal: false, vertical: true)
    }

    private func countWords(_ transcript: LabTranscript) -> String {
        let all = LabTranscriptRules.lines(transcript.segments, tester: player.selected).count
        if !player.search.isEmpty { return "\(player.transcriptLines(transcript).count) of \(all) lines match" }
        return all == 1 ? "1 line" : "\(all) lines"
    }

    // MARK: Lines

    private func lines(_ transcript: LabTranscript) -> some View {
        let shown = player.transcriptLines(transcript)
        let current = LabTranscriptRules.currentIndex(in: shown, atMs: player.currentMs + LabTranscriptRow.leadMs)
        return ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 2) {
                    if shown.isEmpty {
                        if player.search.isEmpty {
                            LabPanelEmpty(symbol: "waveform", title: "No words", words: "Nothing that sounded like speech was found.")
                        } else {
                            LabPanelEmpty(symbol: "magnifyingglass", title: "Nothing to show", words: "No line matches \u{201C}\(player.search)\u{201D}.")
                        }
                    }
                    ForEach(Array(shown.enumerated()), id: \.offset) { index, line in
                        LabTranscriptRow(player: player, line: line, current: current == index).id(index)
                    }
                }
                .padding(.horizontal, 8).padding(.bottom, 8)
            }
            .onChange(of: current) { _, index in
                if let index { withAnimation(reduceMotion ? nil : .snappy(duration: 0.25)) { proxy.scrollTo(index, anchor: .center) } }
            }
        }
    }

    // MARK: Not written down yet

    private var notYet: some View {
        ScrollView {
            VStack(spacing: 8) {
                offer
                let bars = player.speechBars
                if !bars.isEmpty {
                    Text("When each side spoke").font(.lab(.caption, .semibold)).foregroundStyle(LabColor.muted)
                        .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 8).padding(.top, 16)
                    VStack(spacing: 2) { ForEach(bars) { bar in speakingRow(bar) } }
                }
            }
            .padding(.horizontal, 8).padding(.bottom, 8)
        }
    }

    @ViewBuilder private var offer: some View {
        let busy: Bool = { switch state { case .running, .waiting: return true; default: return false } }()
        if !busy {
            if player.transcriptTracks.isEmpty {
                LabPanelEmpty(symbol: "mic.slash", title: "No voices", words: LabTranscriptQueue.Problem.noAudio.words)
            } else if #available(macOS 26.0, *) {
                LabTranscriptOffer(problem: problem, languages: languages, language: $language, start: start)
            } else {
                LabPanelEmpty(symbol: "waveform", title: "Not available", words: LabTranscriptQueue.Problem.needsNewerMac.words)
            }
        }
    }

    private var problem: LabTranscriptQueue.Problem? { if case .failed(let p) = state { return p } else { return nil } }

    private func speakingRow(_ bar: LabLaneBar) -> some View {
        let tester = bar.source == .tester
        return Button { player.seek(toMs: max(0, bar.startMs - 500)) } label: {
            HStack(spacing: 8) {
                Text(ChatLogRules.clock(ms: bar.startMs)).font(.lab(.caption)).monospacedDigit().foregroundStyle(LabColor.muted).frame(width: 40, alignment: .leading)
                Circle().fill(tester ? LabColor.live : LabColor.muted).frame(width: 7, height: 7)
                Text(tester ? player.speakerName(player.selected) : LabTakeFiles.controlRoomVoiceName).font(.lab(.small, .semibold))
                Spacer(minLength: 0)
                Text("\(max(0, (bar.endMs - bar.startMs) / 1000)) s").font(.lab(.caption)).monospacedDigit().foregroundStyle(LabColor.muted)
            }
            .padding(.horizontal, 8).padding(.vertical, 6).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityHint("Plays from here")
    }

    // MARK: Actions

    private func exportRows(_ transcript: LabTranscript) -> [LabMenuRow] {
        let none = transcript.segments.isEmpty
        var files = [LabMenuRow("Text File (.txt)\u{2026}") { export(transcript, subtitles: false) },
                     LabMenuRow("Subtitles (.srt)\u{2026}") { export(transcript, subtitles: true) }]
        files[0].off = none
        files[1].off = none
        var again = LabMenuRow("Transcribe Again") { start() }
        again.off = player.transcriptTracks.isEmpty
        var more = [again]
        if #available(macOS 26.0, *), !languages.isEmpty {
            more.append(.page("Language") {
                labLanguageOptions(languages).map { option in
                    .choice(option.title, id: "language-" + option.value, chosen: language == option.value) { language = option.value }
                }
            })
        }
        return LabMenuRules.groups([files, more])
    }

    private func start() { queue.enqueue(take: player.takeURL, tracks: player.transcriptTracks) }

    private func copy(_ transcript: LabTranscript) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(LabTranscriptRules.text(transcript.segments, name: player.speakerName), forType: .string)
        copied = true
        Task { try? await Task.sleep(nanoseconds: 1_500_000_000); copied = false }
    }

    private func export(_ transcript: LabTranscript, subtitles: Bool) {
        let panel = NSSavePanel()
        let ext = subtitles ? "srt" : "txt"
        panel.allowedContentTypes = [subtitles ? (UTType(filenameExtension: "srt") ?? .plainText) : .plainText]
        panel.nameFieldStringValue = "\(player.session.title), \(player.takeName) transcript.\(ext)"
        panel.canCreateDirectories = true
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let words = subtitles ? LabTranscriptRules.srt(transcript.segments, name: player.speakerName)
            : LabTranscriptRules.text(transcript.segments, name: player.speakerName)
        do { try words.write(to: url, atomically: true, encoding: .utf8) } catch {
            saveError = "The file could not be saved. \(error.localizedDescription)"
        }
    }
}

/// The languages a take can be written down in, this Mac's own first.
@available(macOS 26.0, *)
@MainActor private func labLanguageOptions(_ languages: [Locale]) -> [(value: String, title: String)] {
    [("", "This Mac\u{2019}s language")] + languages.map { ($0.identifier, ModelAssets.displayName($0)) }
}

/// The empty tab's offer: transcribe, or first get Apple's speech model, and the language.
@available(macOS 26.0, *)
private struct LabTranscriptOffer: View {
    let problem: LabTranscriptQueue.Problem?
    let languages: [Locale]
    @Binding var language: String
    let start: () -> Void
    @ObservedObject private var models = ModelAssets.shared

    private var needsModel: Bool { problem == .needsModel && !models.status.isInstalled }
    private var downloading: Double? { if case .downloading(let f) = models.status { return f } else { return nil } }

    var body: some View {
        VStack(spacing: 8) {
            LabPanelEmpty(symbol: needsModel ? "arrow.down.circle" : "text.quote", title: needsModel ? "One download first" : "No words yet",
                          words: needsModel ? "\(LabTranscriptQueue.Problem.needsModel.words) It comes from Apple, once. Your recordings stay here."
                              : "Write down what the tester and the control room said.")
            if let problem, problem != .needsModel {
                Text(problem.words).font(.lab(.small)).foregroundStyle(LabColor.amber).multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true).padding(.horizontal, 16)
            }
            if let fraction = downloading {
                ProgressView(value: fraction) { Text("Downloading\u{2026} \(Int(fraction * 100))%").font(.lab(.caption)).monospacedDigit() }
                    .padding(.horizontal, 32)
            } else if needsModel {
                Button("Download and Transcribe") {
                    Task {
                        await models.download(preferredLocale: language)
                        if models.status.isInstalled { start() }
                    }
                }
                .buttonStyle(.labPill(.main))
                if case .failed(let why) = models.status {
                    Text("The download did not finish. Check the internet connection and try again. \(why)")
                        .font(.lab(.caption)).foregroundStyle(LabColor.amber).multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true).padding(.horizontal, 16)
                }
            } else {
                Button("Transcribe", action: start).buttonStyle(.labPill(.main))
            }
            if !languages.isEmpty, #available(macOS 26.0, *) {
                HStack(spacing: 6) {
                    Text("Language").font(.lab(.caption)).accessibilityHidden(true)
                    LabPickButton(title: "Language", selection: $language, options: labLanguageOptions(languages), size: .mini)
                }
            }
        }
    }
}

struct LabTranscriptRow: View {
    /// A line is heard from just before its first word.
    static let leadMs = 300

    @ObservedObject var player: LabPlayerModel
    let line: LabTranscriptSegment
    let current: Bool
    @State private var hovering = false

    private var name: String { player.speakerName(line.speaker) }

    var body: some View {
        Button { jump() } label: {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(ChatLogRules.clock(ms: line.startMs)).font(.lab(.caption)).monospacedDigit().foregroundStyle(LabColor.muted).frame(width: 40, alignment: .leading)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 4) {
                        Circle().fill(line.speaker == LabTakeFiles.controlRoomVoiceName ? LabColor.muted : LabColor.live).frame(width: 7, height: 7)
                        Text(name).font(.lab(.caption, .semibold)).foregroundStyle(LabColor.muted).lineLimit(1)
                    }
                    Text(marked).font(.lab(.small)).multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 10).padding(.vertical, 8)
            .background(RoundedRectangle(cornerRadius: LabRadius.note, style: .continuous).fill(LabColor.surface.opacity(current ? 1 : hovering ? 0.6 : 0)))
            .overlay(alignment: .leading) {
                if current { Capsule().fill(LabColor.live).frame(width: 3).padding(.vertical, 8) }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .labContextMenu(name: "Line") {
            [LabMenuRow("Jump Here") { jump() },
             LabMenuRow("Copy") {
                 NSPasteboard.general.clearContents()
                 NSPasteboard.general.setString("\(ChatLogRules.clock(ms: line.startMs))  \(name): \(line.text)", forType: .string)
             }]
        }
        .accessibilityHint("Plays from here")
        .accessibilityAddTraits(current ? .isSelected : [])
    }

    private func jump() { player.seek(toMs: max(0, line.startMs - Self.leadMs)) }

    private var marked: AttributedString {
        var out = AttributedString(line.text)
        for range in LabTranscriptRules.highlights(in: line.text, query: player.search) {
            if let marked = Range(range, in: out) { out[marked].backgroundColor = LabColor.live.opacity(0.35) }
        }
        return out
    }
}
