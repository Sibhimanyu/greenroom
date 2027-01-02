//
//  LabStartSheet.swift
//
//  Start a session (drawing 11): its name, the website to test and which of my booked laptops. The crew of the drawing
//  is not here: a Mac cannot host a crew yet (docs/specs/lab-crew.md CR39 step 2).
//
import AppKit
import SwiftUI

struct LabStartLaptop: Identifiable, Equatable {
    /// The hub's id.
    var id: String
    var name: String
    var line: String
    /// Why it cannot be used now.
    var why: String?
    /// Who has it later today (LA13).
    var note: String? = nil
    /// The one Start was pressed for.
    var asked = false
}

struct LabStartSheet: View {
    let laptops: [LabStartLaptop]
    let start: (_ name: String, _ website: String, _ ids: [String]) -> Void
    let cancel: () -> Void
    /// Given when a laptop was not found.
    var lookAgain: (() -> Void)? = nil
    /// WorkDrive is not connected or uploads not allowed: said before the session starts, put right on the website.
    var needs: String? = nil
    /// "Laptops you can use now" for the owner and admins, "Laptops booked now" for a host.
    var heading = "Laptops booked now"

    @State private var name: String
    @State private var website: String
    @State private var chosen: Set<String>

    static let nameLimit = 80

    init(laptops: [LabStartLaptop], name: String = "", website: String = "", needs: String? = nil, heading: String = "Laptops booked now",
         start: @escaping (String, String, [String]) -> Void, cancel: @escaping () -> Void, lookAgain: (() -> Void)? = nil) {
        self.lookAgain = lookAgain
        self.needs = needs
        self.heading = heading
        self.laptops = laptops; self.start = start; self.cancel = cancel
        _name = State(initialValue: name)
        _website = State(initialValue: website)
        _chosen = State(initialValue: Set(LabLaptopsRules.initialChosen(usable: laptops.filter { $0.why == nil }.map(\.id),
                                                                         asked: laptops.first(where: \.asked)?.id)))
    }

    private var site: String { website.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var siteProblem: String? { LabLaptopsRules.websiteOK(site) ? nil : LabLaptopsRules.badWebsite }
    private var why: String? {
        LabLaptopsRules.startProblem(chosen: laptops.filter { chosen.contains($0.id) && $0.why == nil }.count, name: name, website: website)
    }

    var body: some View {
        LabDialog(title: "Start a session", width: 520) {
            VStack(alignment: .leading, spacing: 14) {
                if let needs {
                    HStack(alignment: .top, spacing: 10) {
                        Text(needs).font(.lab(.small)).foregroundStyle(LabColor.amber).fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 8)
                        Button("Open website") { if let url = LabLaptopSessions.websiteLive { NSWorkspace.shared.open(url) } }
                            .buttonStyle(.labPill(.quiet, .small))
                    }
                }
                labelled("Name") {
                    TextField("", text: $name).textFieldStyle(.lab).accessibilityLabel("Name")
                        .onChange(of: name) { _, new in if new.count > Self.nameLimit { name = String(new.prefix(Self.nameLimit)) } }
                }
                labelled("Website to test") {
                    TextField(text: $website, prompt: Text("shop.example.com").foregroundStyle(LabColor.muted)) { Text("Website to test") }
                        .labelsHidden().textFieldStyle(.lab)
                    if let siteProblem { Text(siteProblem).font(.lab(.caption)).foregroundStyle(LabColor.red) }
                }
                labelled(heading) {
                    ForEach(laptops) { pick($0) }
                    if let lookAgain { Button("Try again", action: lookAgain).buttonStyle(.labPill(.quiet, .small)) }
                }
            }
        } buttons: {
            Spacer()
            Button("Cancel", action: cancel).buttonStyle(.labPill()).keyboardShortcut(.cancelAction)
            Button { start(name.trimmingCharacters(in: .whitespacesAndNewlines), site, laptops.map(\.id).filter(chosen.contains)) } label: {
                LabIconLabel(title: "Start session", symbol: "play")
            }
            .buttonStyle(.labPill(.main)).keyboardShortcut(.defaultAction)
            .unavailable(because: why).help(why ?? "")
        }
    }

    private func labelled<C: View>(_ title: String, @ViewBuilder _ inside: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.lab(.small, .semibold))
            inside()
        }
    }

    private func pick(_ laptop: LabStartLaptop) -> some View {
        let on = chosen.contains(laptop.id)
        return Button { if on { chosen.remove(laptop.id) } else { chosen.insert(laptop.id) } } label: {
            HStack(spacing: 12) {
                LabCheck(on: on)
                VStack(alignment: .leading, spacing: 0) {
                    Text(laptop.name).font(.lab(.small, .semibold)).lineLimit(1)
                    Text(laptop.why ?? laptop.note ?? laptop.line).font(.lab(.caption)).foregroundStyle(laptop.why == nil && laptop.note == nil ? LabColor.muted : LabColor.amber).lineLimit(2).help(laptop.why ?? "")
                }
                Spacer(minLength: 8)
            }
            .padding(.horizontal, 12).frame(height: 54)
            .background(on ? LabColor.surface : LabColor.quiet, in: RoundedRectangle(cornerRadius: LabRadius.field, style: .continuous))
            .overlay { if on { RoundedRectangle(cornerRadius: LabRadius.field, style: .continuous).strokeBorder(LabColor.act, lineWidth: 2) } }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .unavailable(because: laptop.why)
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}
