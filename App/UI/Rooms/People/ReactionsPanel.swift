//
//  ReactionsPanel.swift
//  Greenroom Rooms
//
//  Day 28: the Reactions panel, beside the picture or in its own window: which emoji the audience screen and the
//  recording draw, their two switches, and what is coming in. It hides nothing here.
//

import SwiftUI

struct RoomReactionsTab: View {
    let model: RoomModel
    let actions: RoomActions
    @State private var picking = false

    init(model: RoomModel, actions: RoomActions, picking: Bool = false) {
        self.model = model
        self.actions = actions
        _picking = State(initialValue: picking)
    }

    private var shown: RoomShownReactions { model.shownReactions }
    private let columns = [GridItem(.adaptive(minimum: 44, maximum: 56), spacing: RoomsSpace.x2)]

    var body: some View {
        PanelPage {
            PanelGroup("Shown on the screens")
            if !shown.everything {
                chooser
            }
            SwitchRow(title: "Everything", isOn: shown.everything) {
                var next = shown
                next.everything.toggle()
                actions.setShownReactions(next)
            }
            .padding(.top, RoomsSpace.x1)
            switches
            PanelGroup("Coming in")
            Color.clear.frame(height: RoomsSpace.x1).accessibilityHidden(true)
            if model.reactionsIn.isEmpty {
                quiet("Nobody has reacted yet.")
            } else {
                LazyVStack(alignment: .leading, spacing: RoomsSpace.x2) {
                    ForEach(model.reactionsIn) { line($0) }
                }
            }
        } footer: { EmptyView() }
    }

    // MARK: The filter

    /// The list, then what else came in this room, off.
    private var chooser: some View {
        let others = model.reactionsCame.filter { !shown.has($0.emoji) }
        return VStack(alignment: .leading, spacing: RoomsSpace.x2) {
            LazyVGrid(columns: columns, alignment: .leading, spacing: RoomsSpace.x2) {
                ForEach(shown.list, id: \.self) { round($0, on: true) }
                ForEach(others, id: \.emoji) { round($0.emoji, on: false, count: $0.count) }
                add
            }
            if picking {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 34), spacing: 2)], spacing: 2) {
                    ForEach(RoomShownReactions.picker.filter { !shown.has($0) }, id: \.self) { emoji in
                        Button {
                            actions.setShownReactions(shown.with(emoji, true))
                            picking = false
                        } label: {
                            Text(emoji).font(.system(size: 20)).frame(width: 34, height: 34).contentShape(Rectangle())
                        }
                        .buttonStyle(RoomsHoverStyle(corner: RoomsCorner.tag))
                        .accessibilityLabel("Show \(emoji)")
                    }
                }
                .padding(RoomsSpace.x2)
                .background(Brand.quiet, in: RoundedRectangle(cornerRadius: RoomsCorner.tile, style: .continuous))
            }
        }
        .padding(.top, RoomsSpace.x1)
    }

    private func round(_ emoji: String, on: Bool, count: Int? = nil) -> some View {
        Button { actions.setShownReactions(shown.with(emoji, !on)) } label: {
            VStack(spacing: 2) {
                Text(emoji).font(.system(size: 22))
                    .frame(width: 44, height: 44)
                    .background(on ? Brand.surface : Brand.quiet, in: Circle())
                    .overlay(Circle().strokeBorder(on ? Brand.act : Brand.line, lineWidth: on ? 2 : 1))
                    .overlay(alignment: .bottomTrailing) {
                        if on {
                            Image(systemName: RoomsSymbol.check).font(.system(size: 9, weight: .bold))
                                .foregroundStyle(Brand.onAct)
                                .frame(width: 16, height: 16)
                                .background(Brand.act, in: Circle())
                        }
                    }
                    .opacity(on ? 1 : 0.75)
                if let count { Text("\(count)").font(.rooms(.small)).foregroundStyle(Brand.muted) }
            }
            .frame(maxHeight: .infinity, alignment: .top)
            .contentShape(Rectangle())
        }
        .buttonStyle(RoomsAsDrawnStyle())
        .accessibilityLabel(on ? "\(emoji), shown" : "\(emoji), not shown" + (count.map { ", came \($0) times" } ?? ""))
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    @ViewBuilder private var add: some View {
        if shown.list.count < RoomShownReactions.most {
            Button { picking.toggle() } label: {
                RoomsIcon(picking ? RoomsSymbol.close : RoomsSymbol.plus)
                    .frame(width: 44, height: 44)
                    .overlay(Circle().strokeBorder(Brand.line, style: StrokeStyle(lineWidth: 1, dash: [3, 3])))
                    .contentShape(Circle())
            }
            .buttonStyle(RoomsHoverStyle(corner: 22))
            .frame(maxHeight: .infinity, alignment: .top)
            .accessibilityLabel(picking ? "Close the emoji" : "Add an emoji")
        }
    }

    // MARK: The switches

    @ViewBuilder private var switches: some View {
        if model.audienceReactions != nil || model.recordingReactions != nil { PanelGroup("Where they show") }
        if let on = model.audienceReactions {
            SwitchRow(title: "Audience screen", isOn: on) { actions.setAudienceReactions(!on) }
        }
        if let on = model.recordingReactions {
            SwitchRow(title: "Recording", isOn: on) { actions.setRecordingReactions(!on) }
                .padding(.top, RoomsSpace.x2)
        }
        if model.audienceReactions != true && model.recordingReactions != true {
            quiet("Not on any screen now. You still see them here.").padding(.top, RoomsSpace.x1)
        }
    }

    // MARK: Coming in

    private func line(_ row: RoomReactionRow) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: RoomsSpace.x2) {
            Text(row.emoji).font(.system(size: 18))
            VStack(alignment: .leading, spacing: 0) {
                Text(row.name ?? "\(row.count) from the questions page")
                    .font(.rooms(.body)).lineLimit(1).truncationMode(.tail)
                if !row.shown { Text("Not shown").font(.rooms(.small)).foregroundStyle(Brand.muted) }
            }
            if row.name != nil && row.count > 1 {
                Text("\u{00D7}\(row.count)").font(.rooms(.small, .semibold)).foregroundStyle(Brand.muted).fixedSize()
            }
            Spacer(minLength: 0)
            Text(row.at, style: .time).font(.rooms(.small)).foregroundStyle(Brand.muted).fixedSize()
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(row.spoken)\(row.shown ? "" : ", not shown"), \(row.at.formatted(date: .omitted, time: .shortened))")
    }

    private func quiet(_ text: String) -> some View {
        Text(text).font(.rooms(.small)).foregroundStyle(Brand.muted).fixedSize(horizontal: false, vertical: true)
    }
}

extension RoomModel {
    /// Beside the panel\u{2019}s title while recording.
    var reactionsNote: String? {
        recordingReactionCount.map { "\($0) in this recording" }
    }
}
