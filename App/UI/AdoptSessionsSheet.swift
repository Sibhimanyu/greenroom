//
//  AdoptSessionsSheet.swift
//  Greenroom
//
//  "Add N sessions from this Mac to your account" (one-truth Phase A): shown once after sign-in when sessions were made while signed out (or could
//  not be added). All are ticked. Unticked ones stay only on this Mac and are never asked about again. The words are `SessionLibraryRules`.
//
import SwiftUI

struct AdoptSessionsSheet: View {
    @ObservedObject var library: SessionLibrary
    @State private var ticked: Set<String> = []
    @State private var seeded = false

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(SessionLibraryRules.sheetTitle(count: library.offered.count))
                .font(.title3.weight(.semibold))
            Text(SessionLibraryRules.sheetBody)
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            List(library.offered) { p in
                Toggle(isOn: Binding(get: { ticked.contains(p.id) }, set: { on in if on { ticked.insert(p.id) } else { ticked.remove(p.id) } })) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(p.title).lineLimit(1)
                        Text("\(SessionLibraryRules.Mode(rawValue: p.mode)?.label ?? "Session") \u{00B7} \(p.started.formatted(date: .abbreviated, time: .shortened))")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            .frame(minHeight: 160, maxHeight: 280)
            HStack {
                Button("Not now") { library.sheetUp = false }
                Spacer()
                Button(ticked.isEmpty ? "Keep all on this Mac" : "Add \(ticked.count) to my account") { library.resolveSheet(ticked: ticked) }
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 460)
        .background(SheetAllowsQuit())
        .onAppear { if !seeded { ticked = Set(library.offered.map(\.id)); seeded = true } }
    }
}

/// AppKit refuses Quit while a sheet is up. This one only makes an offer that comes back at the next launch, so Quit goes through.
private struct SheetAllowsQuit: NSViewRepresentable {
    final class Probe: NSView {
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            window?.preventsApplicationTerminationWhenModal = false
        }
    }

    func makeNSView(context: Context) -> Probe { Probe() }
    func updateNSView(_ probe: Probe, context: Context) {}
}
