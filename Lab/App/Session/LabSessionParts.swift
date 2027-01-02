//
//  LabSessionParts.swift
//
//  The session window as drawn (drawings 12 to 17): the top bar, the controls under the screen, the side panel with the
//  tester's camera and the notes, and the covers while it connects or could not. Crew, chat, roles and "Next tester"
//  are not here: a Mac cannot host a crew yet (docs/specs/lab-crew.md CR39 step 2), so nothing pretends to.
//
import SwiftUI

struct LabSessionSwitch: Equatable, Identifiable {
    var id: String
    var name: String
    var live: Bool
}

struct LabSessionHeader<Extra: View>: View {
    var title: String
    var subtitle: String
    @ViewBuilder var mode: Extra
    var trailing: AnyView

    var body: some View {
        LabTopBar {
            VStack(alignment: .leading, spacing: 0) {
                Text(title).font(.lab(.heading, .semibold)).lineLimit(1).accessibilityAddTraits(.isHeader)
                Text(subtitle).font(.lab(.caption)).foregroundStyle(LabColor.muted).lineLimit(1).monospacedDigit()
            }
            .help("\(title)\n\(subtitle)")
        } center: {
            mode
        } trailing: {
            trailing
        }
    }
}

/// One of the 52 pt controls under the screen.
struct LabSessionControl: View {
    enum Look { case quiet, main, on, stop }
    var title: String?
    var symbol: String?
    var look: Look = .quiet
    var round = false

    var body: some View {
        HStack(spacing: 8) {
            if let symbol { Image(systemName: symbol).labIcon(16) }
            if let title { Text(title).font(.lab(.body, .semibold)).lineLimit(1).fixedSize() }
        }
        .foregroundStyle(look == .main || look == .stop ? LabColor.onAct : look == .on ? LabColor.liveText : LabColor.ink)
        .padding(.horizontal, round ? 0 : look == .main ? 28 : 20)
        .frame(width: round ? 52 : nil, height: 52)
        .background(look == .main ? LabColor.act : look == .stop ? LabColor.red : look == .on ? LabColor.liveSoft : LabColor.quiet, in: Capsule())
        .contentShape(Capsule())
    }
}

struct LabSessionControlValues {
    var talk = true
    var listen = true
    var draw = true
    var point = true
    var listening = false
    var drawing = false
    var pointing = false
    var listenWhy: String?
    var drawWhy: String?
    var pointWhy: String?
    /// The tester's name: typed before the first recording, shown after.
    var tester = ""
    var testerFixed = false
    var recorded = false
    var recordWhy: String?
    /// While connecting: everything faded.
    var faded = false
}

/// The row under the picture, the same as the website's (CR45): Hold to talk, Listen, Draw, Point, "\u{2026}"; at the right
/// the tester's name and Record, or Add section and Stop recording.
struct LabSessionControls: View {
    let values: LabSessionControlValues
    /// The talk button needs the pointer going down and up, so it is the real control's. `true`: only its picture.
    var talk: (Bool) -> AnyView
    var testerName: Binding<String> = .constant("")
    var listen: () -> Void = {}
    var draw: () -> Void = {}
    var point: () -> Void = {}
    var addSection: AnyView = AnyView(EmptyView())
    var more: () -> [LabMenuRow] = { [] }
    var record: () -> Void = {}
    var stop: () -> Void = {}
    var body: some View {
        // Measured from the room given, never from the row itself, which would push the window wider than it is.
        GeometryReader { geo in
            row(compact: geo.size.width < (values.recorded ? 1040 : 880))
                .frame(width: geo.size.width, height: geo.size.height)
        }
        .frame(height: 52)
    }

    private func row(compact: Bool) -> some View {
        HStack(spacing: compact ? 6 : 10) {
            if values.talk { talk(compact) }
            if values.listen {
                button(values.listening ? "Listening" : "Listen", "headphones", values.listening ? .on : .quiet, values.listenWhy,
                       help: values.listening ? "Stop listening. It is still recorded. (M)" : "Listen to the tester (M)", compact: compact, action: listen)
                    .accessibilityAddTraits(values.listening ? .isSelected : [])
            }
            if values.draw {
                button("Draw", "pencil", values.drawing ? .on : .quiet, values.drawWhy, help: "Draw on its screen", compact: compact, action: draw)
                    .accessibilityAddTraits(values.drawing ? .isSelected : [])
            }
            if values.point {
                button("Point", "cursorarrow", values.pointing ? .on : .quiet, values.pointWhy, help: "Show it where you point (L)", compact: compact, action: point)
                    .accessibilityAddTraits(values.pointing ? .isSelected : [])
            }
            LabMenuButton(name: "More", above: true, rows: more) { LabSessionControl(title: nil, symbol: "ellipsis", round: true) }
                .buttonStyle(.plain)
                .unavailable(because: values.faded ? "Not connected yet." : nil)
                .help("More").accessibilityLabel("More")
            Spacer(minLength: 4)
            tester(compact: compact)
            if values.recorded {
                addSection
                Button(action: stop) {
                    LabSessionControl(title: compact ? nil : "Stop recording", symbol: compact ? "stop.fill" : nil, look: .stop, round: compact)
                }
                .buttonStyle(.plain).help("Stop the recording (\u{2318}.)").accessibilityLabel("Stop recording")
            } else {
                Button(action: record) {
                    LabSessionControl(title: compact ? nil : "Record", symbol: compact ? "record.circle" : nil, look: .main, round: compact)
                }
                .buttonStyle(.plain)
                .unavailable(because: values.recordWhy).help(values.recordWhy ?? "Record this laptop (\u{2318}R)").accessibilityLabel("Record")
            }
        }
    }

    @ViewBuilder private func tester(compact: Bool) -> some View {
        if !values.tester.isEmpty || !values.testerFixed {
            Group {
                if values.testerFixed { Text(values.tester).lineLimit(1) }
                else {
                    TextField("Tester\u{2019}s name", text: testerName).textFieldStyle(.plain)
                        .accessibilityLabel("Tester\u{2019}s name")
                }
            }
            .font(.lab(.body))
            .padding(.horizontal, 16).frame(width: compact ? 132 : 150, height: 52, alignment: .leading)
            .background(LabColor.quiet, in: Capsule())
            .help(values.testerFixed ? values.tester : "Saved with the recording. Chosen before the first one.")
            .opacity(values.faded ? 0.45 : 1).disabled(values.faded)
        }
    }

    private func button(_ title: String, _ symbol: String, _ look: LabSessionControl.Look, _ why: String?, help: String,
                        compact: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) { LabSessionControl(title: compact ? nil : title, symbol: symbol, look: look, round: compact) }
            .buttonStyle(.plain)
            .unavailable(because: why).help(why ?? help)
            .accessibilityLabel(title)
    }
}

// MARK: The side panel

struct LabSessionNote: Equatable, Identifiable {
    var id: UUID
    var time: String
    var tag: LabTag?
    var tagName: String
    var text: String
}

/// The tester's camera, the notes of this take, the tags and the note field.
struct LabSessionSidePanel: View {
    var camera: AnyView?
    var tester: String
    var notes: [LabSessionNote]
    /// Notes are written only while a take runs.
    var writing: Bool
    var clock: String
    var tagNames: [(tag: LabTag, name: String)] = []
    var storage: String?
    var mark: (LabTag) -> Void = { _ in }
    var submit: (String) -> Bool = { _ in true }
    var began: () -> Void = {}
    var close: (() -> Void)? = nil

    @State private var draft = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            // The picture fills the box and is cut to it; the name sits on the box, not on the picture.
            Color.clear
                .frame(height: 190)
                .overlay { if let camera { camera } else { LabStill(symbol: "person", words: "Tester camera") } }
                .clipped()
                .overlay(alignment: .bottomLeading) {
                    if camera != nil {
                        Text(tester).font(.lab(.caption, .semibold)).lineLimit(1)
                            .padding(.horizontal, 9).padding(.vertical, 3)
                            .background(LabColor.surface, in: RoundedRectangle(cornerRadius: LabRadius.tag, style: .continuous))
                            .padding(8)
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            HStack {
                Text("Notes").font(.lab(.heading, .semibold)).accessibilityAddTraits(.isHeader)
                Spacer()
                if let close {
                    Button(action: close) { Image(systemName: "xmark").labIcon(11, .semibold) }
                        .buttonStyle(.labPill(.plain, .mini, round: true)).help("Close camera and notes").accessibilityLabel("Close camera and notes")
                }
            }
            .padding(.horizontal, 4)
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 8) {
                        if notes.isEmpty {
                            Text(writing ? "Nothing noted yet." : "Notes are written while you record.")
                                .font(.lab(.small)).foregroundStyle(LabColor.muted).padding(.horizontal, 4)
                        }
                        ForEach(notes) { note($0).id($0.id) }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .onChange(of: notes.last?.id) { _, id in if let id { proxy.scrollTo(id, anchor: .bottom) } }
            }
            .frame(maxHeight: .infinity)
            if writing {
                HStack(spacing: 6) {
                    ForEach(tagNames, id: \.tag) { item in
                        Button { mark(item.tag) } label: {
                            HStack(spacing: 4) { Text(item.name).lineLimit(1); Text(item.tag.keyLabel).foregroundStyle(LabColor.muted) }
                                .font(.lab(.caption, .semibold))
                                .padding(.horizontal, 8).frame(height: 28).background(LabColor.surface, in: Capsule())
                        }
                        .buttonStyle(.plain)
                        .help("Mark this moment: \(item.name) (\(item.tag.keyLabel))")
                        if item.tag != tagNames.last?.tag { Spacer(minLength: 0) }
                    }
                }
                HStack(spacing: 8) {
                    TextField("Add a note at \(clock)", text: $draft)
                        .textFieldStyle(.plain)
                        .onChange(of: draft) { old, new in if old.isEmpty, !new.isEmpty { began() } }
                        .onSubmit(send)
                        .accessibilityLabel("Note")
                    Button(action: send) { Image(systemName: "arrow.right").labIcon(13, .semibold) }
                        .buttonStyle(.plain).foregroundStyle(LabColor.muted).accessibilityLabel("Add note")
                }
                .padding(.horizontal, 16).frame(height: 40)
                .background(LabColor.surface, in: RoundedRectangle(cornerRadius: LabRadius.field, style: .continuous))
                if let storage { Text(storage).font(.lab(.caption)).foregroundStyle(LabColor.muted).lineLimit(1).help(storage) }
            }
        }
        .padding(12)
        .frame(maxHeight: .infinity, alignment: .top)
        .labCard()
    }

    private func send() {
        guard !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        if submit(draft) { draft = "" }
    }

    private func note(_ note: LabSessionNote) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 8) {
                Text(note.time).font(.lab(.caption, .semibold)).monospacedDigit()
                if let tag = note.tag {
                    Text(note.tagName).font(.lab(.caption, .semibold))
                        .padding(.horizontal, 8).padding(.vertical, 2)
                        .background(fill(tag), in: RoundedRectangle(cornerRadius: LabRadius.tag, style: .continuous))
                }
            }
            if !note.text.isEmpty { Text(note.text).font(.lab(.small)).fixedSize(horizontal: false, vertical: true) }
        }
        .padding(.horizontal, 12).padding(.vertical, 9)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(LabColor.surface, in: RoundedRectangle(cornerRadius: LabRadius.note, style: .continuous))
        .accessibilityElement(children: .combine)
    }

    private func fill(_ tag: LabTag) -> Color {
        switch tag {
        case .confused: return LabColor.wheat
        case .bug: return LabColor.redSoft
        case .quote: return LabColor.quietDeep
        case .delight: return LabColor.sage
        case .moment: return LabColor.quiet
        }
    }
}

// MARK: Covers on the stage

/// Drawing 12: asking the laptop to let this Mac in.
struct LabSessionConnecting: View {
    let laptop: String

    var body: some View {
        cover {
            ProgressView().controlSize(.large).environment(\.colorScheme, .dark)
            Text("Connecting to \(laptop)").font(.lab(size: 24, .semibold)).accessibilityAddTraits(.isHeader)
            Text("Asking the laptop to let this Mac in.").foregroundStyle(LabColor.onAct.opacity(0.8))
        }
    }

    private func cover<C: View>(@ViewBuilder _ inside: () -> C) -> some View {
        VStack(spacing: 14) { inside() }.foregroundStyle(LabColor.onAct).multilineTextAlignment(.center).padding(24)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// Drawing 13, and the other ways it can fail or end.
struct LabSessionFailed: View {
    let laptop: String
    let problem: LabLaptopProblem?
    var openSettings: () -> Void = {}
    var retry: (() -> Void)?

    static func title(_ laptop: String, _ problem: LabLaptopProblem?) -> String {
        switch problem {
        case .notOnThisNetwork: return "This Mac can\u{2019}t find \(laptop) on this network"
        case .looking: return "Looking for \(laptop) on this network\u{2026}"
        case .localNetworkOff: return "Greenroom Lab may not look for \(laptop)"
        case .offline: return "\(laptop) is switched off or asleep"
        case .busy: return "Somebody else is using \(laptop)"
        case .oldAgent: return "\(laptop) needs an update"
        case .bookingOver: return "Your booking of \(laptop) is over"
        case .accessTaken: return "Your access to \(laptop) was taken away"
        case .serverUnreachable: return "The server could not be reached"
        case .failed: return "\(laptop) could not be connected"
        case .permissions: return "\(laptop) is not ready"
        case nil: return "This session has ended"
        }
    }

    private var steps: [String] {
        switch problem {
        case .notOnThisNetwork: return ["Check that both are on the same Wi-Fi.", "Check that the laptop is open and awake."]
        case .localNetworkOff: return ["Allow Greenroom Lab under Local Network in System Settings."]
        case .offline: return ["Check that the laptop is open, awake and charged.", "Check that it is on the Wi-Fi."]
        case .oldAgent: return ["Ask a lab admin to update it, in Admin."]
        case .serverUnreachable: return ["Check this Mac\u{2019}s internet connection."]
        case .permissions(let missing):
            let words = LabPlatformCopy.needs(missing: missing)
            return [words.isEmpty ? "It is missing a permission." : words + ".", "Allow it there. The laptop opens its set-up window by itself when no session is on."]
        default: return []
        }
    }

    var body: some View {
        VStack(spacing: 14) {
            Image(systemName: problem == .notOnThisNetwork ? "wifi.slash" : problem == nil ? "checkmark" : "exclamationmark.triangle")
                .labIcon(36, .light)
                .frame(width: 88, height: 88).background(LabColor.onAct.opacity(0.1), in: Circle())
                .accessibilityHidden(true)
            Text(Self.title(laptop, problem)).font(.lab(size: 24, .semibold)).accessibilityAddTraits(.isHeader)
            if !steps.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(Array(steps.enumerated()), id: \.offset) { i, step in
                        HStack(spacing: 12) {
                            Text("\(i + 1)").font(.lab(.small, .semibold)).foregroundStyle(LabColor.ink)
                                .frame(width: 28, height: 28).background(LabColor.surface, in: Circle())
                            Text(step).font(.lab(.small)).multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                        }
                        .padding(.leading, 10).padding(.trailing, 18).padding(.vertical, 8)
                        .frame(maxWidth: 460, alignment: .leading)
                        .background(LabColor.onAct.opacity(0.08), in: RoundedRectangle(cornerRadius: LabRadius.note, style: .continuous))
                    }
                }
            }
            HStack(spacing: 10) {
                if problem == .localNetworkOff { Button("Open System Settings", action: openSettings).buttonStyle(.labPill(.white)) }
                if let retry { Button("Try again", action: retry).buttonStyle(.labPill(.white)) }
            }
            .padding(.top, 8)
        }
        .foregroundStyle(LabColor.onAct).multilineTextAlignment(.center).padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// Drawing 17: five minutes left.
struct LabEndingNotice: View {
    let minutes: Int
    let bookMore: (() -> Void)?

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "clock")
            Text("\(minutes) minute\(minutes == 1 ? "" : "s") left in your booking. Recording carries on until you stop.")
                .lineLimit(2).fixedSize(horizontal: false, vertical: true)
            if let bookMore { Button("Book more time", action: bookMore).buttonStyle(.labPill(.quiet, .small)) }
        }
        .font(.lab(.small, .semibold))
        .padding(.leading, 18).padding(.trailing, 6).padding(.vertical, 6)
        .labFloating()
    }
}
