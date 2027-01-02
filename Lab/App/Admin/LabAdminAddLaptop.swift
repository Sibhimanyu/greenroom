//
//  LabAdminAddLaptop.swift
//
//  Adding a laptop (CR8, LA5): the install command, the six digits the laptop shows, the wait for its own yes, then
//  "Laptop added". Closing leaves the code to run out.
//
import AppKit
import SwiftUI

/// The install commands, the same as the web's (`server/lab/web/lab-join.js`).
enum LabAdminInstall {
    struct Command: Identifiable, Equatable {
        var os: String
        var lines: [String]
        var id: String { os }
    }
    private static let base = "https://sibhimanyu.github.io/greenroom/lab/"
    static let mac = Command(os: "Mac", lines: ["curl -fsSL \(base)install.sh | sudo sh"])
    static let windows = Command(os: "Windows", lines: ["irm \(base)install.ps1 | iex", "grlab join"])
    /// `os`: what a laptop says it runs; both when it says neither.
    static func commands(for os: String?) -> [Command] {
        let os = (os ?? "").lowercased()
        if os.hasPrefix("windows") { return [windows] }
        if os.hasPrefix("mac") { return [mac] }
        return [mac, windows]
    }
}

struct LabAdminCommandRow: View {
    let command: LabAdminInstall.Command
    var fill: Color = LabColor.surface
    @State private var copied = false

    var body: some View {
        HStack(spacing: 12) {
            Text(command.os).font(.lab(.small, .semibold)).frame(width: 64, alignment: .leading)
            VStack(alignment: .leading, spacing: 3) {
                ForEach(command.lines, id: \.self) {
                    Text($0).font(.system(size: 12, design: .monospaced)).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 8)
            Button {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(command.lines.joined(separator: "\n"), forType: .string)
                copied = true
                LabAnnounce.post("Copied")
            } label: { LabIconLabel(title: copied ? "Copied" : "Copy", symbol: "doc.on.doc", iconSize: 12) }
                .buttonStyle(.labPill(fill == LabColor.surface ? .quiet : .white, .small))
                .accessibilityLabel("Copy the \(command.os) command")
        }
        .padding(.leading, 16).padding(.trailing, 10).padding(.vertical, 10)
        .background(fill, in: RoundedRectangle(cornerRadius: LabRadius.note))
    }
}

/// The steps of adding one laptop.
@MainActor
final class LabAdminAddFlow: ObservableObject {
    enum Stage: Equatable {
        case install, code
        case waiting(name: String, join: String)
        case added(laptop: String, name: String)
    }
    @Published var stage: Stage = .install
    @Published var digits = ""
    @Published var said = ""
    @Published private(set) var busy = false
    private let model: LabAdminModel
    private var misses = 0

    init(model: LabAdminModel) { self.model = model }

    func claim() async {
        guard LabDigitBoxRules.slots(digits).allSatisfy({ !$0.isEmpty }) else { said = "Type all six digits."; return }
        guard !busy else { return }
        busy = true
        defer { busy = false }
        do {
            let join = try await model.client.claim(model.lab.place, code: digits)
            said = ""
            misses = 0
            stage = .waiting(name: join.name, join: join.join)
        } catch let f as LabLabsError {
            said = f.status == 404 ? "That code is not waiting. Check the code on the laptop, or start again on the laptop for a new one." : f.words("Couldn’t add the laptop.")
        } catch {
            said = "Couldn’t add the laptop."
        }
    }

    /// Once: added, refused, or ran out.
    func check() async {
        guard case .waiting(_, let join) = stage, let all = try? await model.client.joining(model.lab.place), case .waiting(_, join) = stage else { return }
        if let added = all.laptops.first(where: { $0.join == join }) {
            stage = .added(laptop: added.laptop, name: added.name)
            await model.loadLaptops()
            return
        }
        let waiting = all.joining.first { $0.join == join }
        if waiting?.state == "refused" { startAgain("The laptop said no. Start again on the laptop to get a new code."); return }
        misses = waiting == nil ? misses + 1 : 0
        if misses > 1 { startAgain("The code ran out. Start again on the laptop to get a new one.") }
    }

    func startAgain(_ words: String = "") {
        digits = ""
        said = words
        stage = words.isEmpty ? .install : .code
    }
}

struct LabAdminAddLaptopSheet: View {
    @ObservedObject var model: LabAdminModel
    @StateObject private var flow: LabAdminAddFlow
    @FocusState private var typing: Bool

    init(model: LabAdminModel, flow: LabAdminAddFlow? = nil) {
        self.model = model
        _flow = StateObject(wrappedValue: flow ?? LabAdminAddFlow(model: model))
    }

    var body: some View {
        switch flow.stage {
        case .install: install
        case .code: code
        case .waiting(let name, _): waiting(name)
        case .added(let laptop, let name): added(laptop, name)
        }
    }

    private func close() { model.sheet = nil }

    private var install: some View {
        LabDialog(title: "Add laptop", message: "Do this with the laptop next to you. Its administrator password is needed.", width: 660) {
            Text("On the laptop, run").font(.lab(.body, .semibold))
            LabAdminCommandRow(command: LabAdminInstall.mac, fill: LabColor.quiet)
            Text("A set-up window then opens on the laptop. Allow what it asks for, then press Get a code.")
                .font(.lab(.small)).foregroundStyle(LabColor.muted).padding(.leading, 92).padding(.top, -8)
            LabAdminCommandRow(command: LabAdminInstall.windows, fill: LabColor.quiet)
            Text("Mac: in Terminal. Windows: in PowerShell, as administrator.").font(.lab(.small)).foregroundStyle(LabColor.muted)
        } buttons: {
            Spacer()
            Button("Cancel", action: close).buttonStyle(.labPill()).keyboardShortcut(.cancelAction)
            Button("The laptop shows a code") { flow.stage = .code }.buttonStyle(.labPill(.main)).keyboardShortcut(.defaultAction)
        }
    }

    private var code: some View {
        LabDialog(title: "Type the code the laptop shows",
                  message: "It works once, and is good for 10 minutes. Then say yes on the laptop. A Mac also asks for an administrator’s password.",
                  width: 660) {
            boxes.frame(maxWidth: .infinity)
            if !flow.said.isEmpty { Text(flow.said).font(.lab(.small, .semibold)).foregroundStyle(LabColor.amber).fixedSize(horizontal: false, vertical: true) }
        } buttons: {
            Button("Back") { flow.startAgain() }.buttonStyle(.labPill())
            Spacer()
            Button("Cancel", action: close).buttonStyle(.labPill()).keyboardShortcut(.cancelAction)
            Button("Add laptop") { Task { await flow.claim() } }.buttonStyle(.labPill(.main)).keyboardShortcut(.defaultAction).disabled(flow.busy)
        }
    }

    private var boxes: some View {
        let slots = LabDigitBoxRules.slots(flow.digits)
        let active = LabDigitBoxRules.apply(typed: flow.digits).active
        return ZStack {
            HStack(spacing: 8) {
                ForEach(0..<LabDigitBoxRules.count, id: \.self) { i in
                    if LabDigitBoxRules.hasGap(before: i) { Spacer().frame(width: 14) }
                    Text(slots[i]).font(.lab(size: 30, .semibold)).monospacedDigit()
                        .frame(width: 56, height: 68)
                        .background(LabColor.quiet, in: RoundedRectangle(cornerRadius: LabRadius.field))
                        .overlay { if typing && i == active { RoundedRectangle(cornerRadius: LabRadius.field).strokeBorder(LabColor.act, lineWidth: 2) } }
                        .accessibilityHidden(true)
                }
            }
            // One hidden field takes everything typed or pasted; the boxes only draw it.
            TextField("", text: Binding(get: { flow.digits }, set: { flow.digits = LabDigitBoxRules.apply(typed: $0, previous: flow.digits).digits }))
                .textFieldStyle(.plain).foregroundStyle(.clear).tint(.clear).focused($typing)
                .opacity(0.02)
                .accessibilityLabel("Six digit code")
                .accessibilityValue(LabDigitBoxRules.spoken(flow.digits))
        }
        .padding(.vertical, 8)
        .contentShape(Rectangle())
        .onTapGesture { typing = true }
        .onAppear { typing = true }
    }

    private func waiting(_ name: String) -> some View {
        LabDialog(title: "Now answer on the laptop",
                  message: "\(name) asks whether to join \(model.lab.name). Say yes there.", width: 520) {
            ProgressView().controlSize(.small).accessibilityLabel("Waiting for the laptop")
        } buttons: {
            Button("Start again") { flow.startAgain() }.buttonStyle(.labPill())
            Spacer()
            Button("Cancel", action: close).buttonStyle(.labPill()).keyboardShortcut(.cancelAction)
        }
        .task {
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(3))
                if !Task.isCancelled { await flow.check() }
            }
        }
    }

    private func added(_ laptop: String, _ name: String) -> some View {
        LabDialog(title: "Laptop added", message: "The laptop confirmed that it joins \(model.lab.name).", width: 520) {
            HStack(spacing: 12) {
                Image(systemName: "laptopcomputer").labIcon(17)
                Text(model.laptops.first { $0.laptop == laptop }?.name ?? name).font(.lab(.body, .semibold))
                Spacer()
                Button("Rename") { model.sheet = .renameLaptop(id: laptop, name: name) }.buttonStyle(.labPill(.white, .small))
            }
            .padding(14).labCard(corner: LabRadius.field)
        } buttons: {
            Button("Add another laptop") { flow.startAgain() }.buttonStyle(.labPill())
            Spacer()
            Button("Done", action: close).buttonStyle(.labPill(.main)).keyboardShortcut(.defaultAction)
        }
    }
}
