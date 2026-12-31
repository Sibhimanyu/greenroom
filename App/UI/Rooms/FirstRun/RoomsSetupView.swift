//
//  RoomsSetupView.swift
//  Greenroom Rooms
//
//  The setup for somebody new: a thin row of steps, the words and the buttons at the left, something real at the
//  right. It draws a `RoomsSetupFlow` and calls its actions; the drawings are RoomsSetupDrawings.swift.
//

import AppKit
import SwiftUI

struct RoomsSetupActions {
    var press: (RoomsSetupPress) -> Void = { _ in }
    var back: () -> Void = {}
    var finish: (String) -> Void = { _ in }
    var chooseCamera: (String) -> Void = { _ in }
    var chooseMic: (String) -> Void = { _ in }
}

/// The devices to pick from on the camera page.
struct RoomsSetupDevices: Equatable {
    var cameraName = "No camera"
    var cameras: [RoomsSettingsChoice] = []
    var micName = "Same as the Mac"
    var mics: [RoomsSettingsChoice] = []
}

struct RoomsSetupView: View {
    let flow: RoomsSetupFlow
    var devices = RoomsSetupDevices()
    let meter: RoomsSettingsMeter
    var actions = RoomsSetupActions()
    /// The person's own camera, or nil while there is none to show.
    let picture: AnyView?

    @State private var name: String
    /// Return reaches the field and the button: one room is opened.
    @State private var opened = false
    @FocusState private var typing: Bool

    init(flow: RoomsSetupFlow, name: String, devices: RoomsSetupDevices = RoomsSetupDevices(),
         meter: RoomsSettingsMeter = RoomsSettingsMeter(), actions: RoomsSetupActions = RoomsSetupActions(),
         picture: AnyView? = nil) {
        self.flow = flow
        self.devices = devices
        self.meter = meter
        self.actions = actions
        self.picture = picture
        _name = State(initialValue: name)
    }

    private var page: RoomsSetupPage { flow.page }

    var body: some View {
        VStack(spacing: 0) {
            RoomsTitleBar {
                HStack(spacing: 8) {
                    RoomsMark(height: 21)
                    Text("Greenroom").font(.rooms(.heading, weight: 640)).tracking(-0.3).accessibilityHidden(true)
                }
                .padding(.leading, 12)
            } center: {
                EmptyView()
            } trailing: {
                if flow.progress.again {
                    QuietButton("Close", size: .small, spoken: "Close setup") { actions.press(.close) }
                        .keyboardShortcut(.cancelAction)
                }
            }
            steps
                .padding(.horizontal, RoomsLayout.pageEdge + RoomsSpace.x8)
                .padding(.bottom, RoomsSpace.x3)
            GeometryReader { space in
                HStack(spacing: RoomsSpace.x8) {
                    left
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                        .padding(.leading, RoomsSpace.x8)
                    RoomsSetupSide(flow: flow, devices: devices, meter: meter, actions: actions, picture: picture)
                        .frame(width: space.size.width * 0.475)
                        .frame(maxHeight: .infinity)
                        .clipShape(RoundedRectangle(cornerRadius: RoomsCorner.panel, style: .continuous))
                }
                .padding(.horizontal, RoomsLayout.pageEdge)
                .padding(.bottom, RoomsLayout.pageEdge)
            }
        }
        .roomsMenuHost()
        .roomsGround()
        .roomsBase()
    }

    // MARK: The row of steps

    private var steps: some View {
        HStack(spacing: RoomsSpace.x2) {
            ForEach(flow.pages, id: \.self) { step in
                let mark = flow.mark(step)
                VStack(alignment: .leading, spacing: 6) {
                    Capsule().fill(mark == .done || mark == .now ? Brand.act : Brand.line).frame(height: 4)
                    HStack(spacing: 4) {
                        if mark == .done {
                            Image(systemName: "checkmark").font(.system(size: 10, weight: .bold)).foregroundStyle(Brand.liveText)
                        }
                        Text(RoomsSetupFlow.stepName(step))
                            .font(.rooms(.small, mark == .now ? .semibold : .regular))
                            .foregroundStyle(mark == .now ? Brand.ink : Brand.muted)
                            .lineLimit(1)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(flow.spokenSteps)
    }

    // MARK: Words and buttons

    private var left: some View {
        VStack(alignment: .leading, spacing: 0) {
            Spacer(minLength: 0)
            Text(flow.title).roomsHeading(page == .hello ? .displayShort : .title).lineLimit(1).minimumScaleFactor(0.7)
                .accessibilityAddTraits(.isHeader)
            Text(flow.line)
                .font(.rooms(.input)).foregroundStyle(Brand.ink2).fixedSize(horizontal: false, vertical: true)
                .padding(.top, RoomsSpace.x3)
            if page == .signIn { gives }
            if let note = flow.note {
                Text(note).font(.rooms(.body)).foregroundStyle(Brand.muted).fixedSize(horizontal: false, vertical: true)
                    .padding(.top, RoomsSpace.x3)
            }
            if page == .name, !flow.progress.again { field }
            buttons.padding(.top, RoomsSpace.x6)
            Spacer(minLength: 0)
            // Its place is kept on the first page, so the words do not move.
            ZStack(alignment: .leading) {
                Color.clear
                if flow.canGoBack { RoomsLinkButton("Back", action: actions.back) }
            }
            .frame(height: 30)
        }
        .frame(maxWidth: 450, alignment: .leading)
        .id(page)
        .onChange(of: page, initial: true) { _, now in
            if now == .name, !flow.progress.again { DispatchQueue.main.async { typing = true } }
        }
    }

    private var gives: some View {
        VStack(alignment: .leading, spacing: RoomsSpace.x2) {
            ForEach(RoomsSetupFlow.signInGives, id: \.self) { line in
                HStack(spacing: RoomsSpace.x3) {
                    Circle().fill(Brand.live).frame(width: 7, height: 7).accessibilityHidden(true)
                    Text(line).font(.rooms(.heading, .medium))
                }
            }
        }
        .padding(.top, RoomsSpace.x3)
    }

    private var field: some View {
        TextField("Room name", text: $name)
            .textFieldStyle(.plain)
            .font(.rooms(.input, .medium))
            .focused($typing)
            .onSubmit { press(flow.primary.press) }
            .padding(.horizontal, 20)
            .frame(height: 58)
            .background(Brand.quiet, in: RoundedRectangle(cornerRadius: RoomsCorner.control, style: .continuous))
            .padding(.top, RoomsSpace.x6)
            .accessibilityLabel("Room name")
    }

    /// The filled button, and the quiet ones after it: on a line of their own where one line will not hold them.
    private var buttons: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: RoomsSpace.x5) { main; others }
            VStack(alignment: .leading, spacing: RoomsSpace.x3) {
                main
                HStack(spacing: RoomsSpace.x5) { others }
            }
        }
    }

    private var main: some View {
        MainButton(flow.primary.title,
                   unavailable: flow.primary.press == .waiting ? "Answer macOS\u{2019}s question first." : nil) {
            press(flow.primary.press)
        }
        .keyboardShortcut(.defaultAction)
        .fixedSize()
    }

    private var others: some View {
        ForEach(flow.quiet, id: \.title) { button in
            RoomsLinkButton(button.title) { actions.press(button.press) }
        }
    }

    private func press(_ wanted: RoomsSetupPress) {
        // A Return still held from the page before is not an answer to this one.
        let event = NSApp.currentEvent
        guard !(event?.type == .keyDown && event?.isARepeat == true) else { return }
        guard wanted == .finish else { return actions.press(wanted) }
        guard !opened else { return }
        opened = true
        actions.finish(name.trimmingCharacters(in: .whitespacesAndNewlines))
    }
}
