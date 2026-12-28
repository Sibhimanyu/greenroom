//
//  LabWebSheet.swift
//
//  The views of a website test (docs/specs/lab.md R52): the menu items "Open Website…" and "Close Website" for one machine
//  or a selection, with each test's state, and the sheet that asks for the link or confirms the close.
//
import SwiftUI

struct LabWebMenuItems: View {
    @ObservedObject var web: LabWebSession
    let ids: [String]
    /// true: the close sheet.
    let show: (Bool) -> Void

    var body: some View {
        let why = web.openBlockReason(ids)
        Button("Open Website\u{2026}") { show(false) }.disabled(why != nil).help(why ?? "Opens a link in a new browser there")
        if web.closeBlockReason(ids) == nil {
            Button("Close Website") { show(true) }
        }
        if ids.count == 1, let line = web.line(ids[0]) { Text(line) }
        if let why { Text(why) }
    }
}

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
        VStack(alignment: .leading, spacing: 12) {
            if closing { close } else { open }
        }
        .padding(22).frame(width: 440)
    }

    @ViewBuilder private var open: some View {
        let able = ids.filter { web.openBlockReason($0) == nil }
        let check = LabWebLink.check(text)
        let why = web.openBlockReason(ids) ?? check.reason
        Text(ids.count == 1 ? "Open a website on \(name(ids[0]))" : "Open a website on \(able.count) of \(ids.count) machines")
            .font(.system(size: 17, weight: .bold))
        Text("It opens in a new, empty browser, and what is clicked there is logged. Typed text is never logged.")
            .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        TextField("https://example.com", text: $text).textFieldStyle(.greenroom).accessibilityLabel("Web address")
        let left = problems + ids.compactMap(web.openBlockReason) + (text.isEmpty ? [] : [check.reason].compactMap { $0 })
        ForEach(left, id: \.self) { line in
            Text(line).font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
        HStack {
            Spacer()
            Button("Cancel", action: done).keyboardShortcut(.cancelAction)
            Button("Open") {
                problems = web.open(text, on: able)
                if problems.isEmpty { done() }
            }
            .buttonStyle(.borderedProminent).tint(Brand.buttonFill).keyboardShortcut(.defaultAction).unavailable(because: why)
        }
    }

    @ViewBuilder private var close: some View {
        let open = ids.filter { web.tests[$0] != nil }
        Text(open.count == 1 ? "Close the website on \(name(open[0]))?" : "Close the website on \(open.count) machines?")
            .font(.system(size: 17, weight: .bold))
        ForEach(open, id: \.self) { id in
            Text("\(name(id)): \(web.line(id) ?? "")").font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
        Text("The browser of the test closes and what was in it is deleted there. What was recorded here stays.")
            .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        HStack {
            Spacer()
            Button("Cancel", action: done).keyboardShortcut(.cancelAction)
            Button("Close Website", role: .destructive) { web.close(open); done() }.buttonStyle(.borderedProminent).tint(.red)
        }
    }
}
