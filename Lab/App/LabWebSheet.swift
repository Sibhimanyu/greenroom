//
//  LabWebSheet.swift
//
//  The sheet of a website test (docs/specs/lab.md R52): asks for the link, or confirms the close. The menu rows that
//  open it are in LabMenuItems.swift.
//
import SwiftUI

struct LabWebSheet: View {
    @ObservedObject var web: LabWebSession
    @ObservedObject var fleet: LabControlRoomModel
    let ids: [String]
    let closing: Bool
    let done: () -> Void
    @State private var text = ""
    @State private var problems: [String] = []

    private func name(_ id: String) -> String { fleet.tile(id)?.label ?? "That machine" }

    var body: some View {
        if closing { close } else { open }
    }

    private var open: some View {
        let able = ids.filter { web.openBlockReason($0) == nil }
        let check = LabWebLink.check(text)
        let why = web.openBlockReason(ids) ?? check.reason
        let left = problems + ids.compactMap(web.openBlockReason) + (text.isEmpty ? [] : [check.reason].compactMap { $0 })
        return LabDialog(title: ids.count == 1 ? "Open a website on \(name(ids[0]))" : "Open a website on \(able.count) of \(ids.count) machines",
                         message: "It opens in a new, empty browser, and what is clicked there is logged. Typed text is never logged.") {
            // verbatim: a literal address would be drawn as a link.
            TextField("Web address", text: $text, prompt: Text(verbatim: "https://example.com")).textFieldStyle(.lab).accessibilityLabel("Web address")
            ForEach(left, id: \.self) { line in
                Text(line).font(.lab(.small)).foregroundStyle(LabColor.muted).fixedSize(horizontal: false, vertical: true)
            }
        } buttons: {
            Spacer()
            Button("Cancel", action: done).buttonStyle(.labPill()).keyboardShortcut(.cancelAction)
            Button("Open") {
                problems = web.open(text, on: able)
                if problems.isEmpty { done() }
            }
            .buttonStyle(.labPill(.main)).keyboardShortcut(.defaultAction).unavailable(because: why)
        }
    }

    private var close: some View {
        let open = ids.filter { web.tests[$0] != nil }
        let states = open.map { "\(name($0)): \(web.line($0) ?? "")" }
        let after = "The browser of the test closes and what was in it is deleted there. What was recorded here stays."
        return LabAskDialog(title: open.count == 1 ? "Close the website on \(name(open[0]))?" : "Close the website on \(open.count) machines?",
                            message: (states + [after]).joined(separator: "\n"), confirm: "Close Website", destructive: true,
                            cancel: done) { web.close(open); done() }
    }
}
