//
//  LabAdminView.swift
//
//  Admin, for a lab's owner and admins: the side list (Requests, Calendar, Laptops, People, History, Lab settings) and
//  the chosen screen, with its dialogs and the word at the foot. The same as the web panel, over the same routes.
//
import AppKit
import SwiftUI

struct LabAdminView: View {
    let lab: LabOrg
    let client: LabLabsClient
    /// What the shell wants to hear: the number waiting, a new name, and that this lab is no longer mine to manage.
    var events = LabAdminEvents()
    /// "Lab settings" in the lab menu: opens that dialog, then turns itself off.
    var settings: Binding<Bool> = .constant(false)
    /// The page to open next: "Open laptops" on Today.
    var goTo: Binding<LabAdminTab?> = .constant(nil)

    var body: some View {
        // Another lab is another Admin: nothing of the last one stays.
        LabAdminHost(lab: LabAdminLab(place: lab.place, name: lab.name, role: lab.role, myEmail: ""), client: client, events: events, settings: settings, goTo: goTo)
            .id(lab.place + " " + lab.role.rawValue)
    }
}

private struct LabAdminHost: View {
    @StateObject private var model: LabAdminModel

    @Binding private var settings: Bool
    @Binding private var goTo: LabAdminTab?

    init(lab: LabAdminLab, client: LabLabsClient, events: LabAdminEvents, settings: Binding<Bool>, goTo: Binding<LabAdminTab?>) {
        _settings = settings
        _goTo = goTo
        _model = StateObject(wrappedValue: LabAdminModel(lab: lab, client: client, events: events))
    }

    var body: some View {
        LabAdminFrame(model: model)
            .sheet(item: $model.sheet) { LabAdminSheetView(model: model, sheet: $0) }
            .task {
                await model.identify()
                if model.tab != .requests { await model.loadRequests() }
            }
            .task(id: goTo) {
                guard let tab = goTo else { return }
                goTo = nil
                model.tab = tab
                if tab == .laptops { await model.open(laptop: nil) }
            }
            .task(id: settings) {
                guard settings else { return }
                settings = false
                model.sheet = .settings
            }
            // Read again when the tab is chosen and when the person comes back to the app.
            .task(id: model.tab) { await model.load(model.tab) }
            .task(id: LabAdminPoll(tab: model.tab, laptop: model.openLaptop, pace: model.pace)) {
                guard model.tab == .laptops, model.pace > 0 else { return }
                while !Task.isCancelled {
                    try? await Task.sleep(for: .seconds(model.pace))
                    if Task.isCancelled { return }
                    // Never under a dialog or an open menu.
                    if model.sheet == nil, LabMenus.shared.open == nil { await model.load(.laptops) }
                }
            }
            .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
                guard model.sheet == nil else { return }
                Task { await model.load(model.tab) }
            }
    }
}

private struct LabAdminPoll: Equatable {
    var tab: LabAdminTab
    var laptop: String?
    var pace: Double
}

/// The side list and the screen beside it. Drawn from the model alone.
struct LabAdminFrame: View {
    @ObservedObject var model: LabAdminModel

    var body: some View {
        HStack(alignment: .top, spacing: 24) {
            side
            screen.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .padding(.horizontal, 24)
        .padding(.bottom, 20)
        .background(LabColor.surface)
        .overlay(alignment: .bottom) { LabAdminToastView(model: model) }
        .labBase()
    }

    private var side: some View {
        VStack(alignment: .leading, spacing: 4) {
            ForEach(LabAdminTab.allCases) { tab in
                LabAdminSideRow(title: tab.title, symbol: tab.symbol, chosen: model.tab == tab,
                                count: tab == .requests ? model.requests.count : 0) {
                    if model.tab == tab, tab == .laptops, model.openLaptop != nil {
                        Task { await model.open(laptop: nil) }
                    }
                    model.tab = tab
                }
            }
            Spacer(minLength: 12)
            Button { model.sheet = .settings } label: {
                HStack(spacing: 10) {
                    Image(systemName: "pencil").labIcon(14).frame(width: 18)
                    Text("Lab settings").font(.lab(.small, .semibold))
                }
                .foregroundStyle(LabColor.muted)
                .padding(.horizontal, 14)
                .frame(maxWidth: .infinity, minHeight: 40, alignment: .leading)
                .contentShape(Capsule())
            }
            .buttonStyle(.plain)
        }
        .padding(10)
        .frame(width: 208)
        .labCard()
    }

    @ViewBuilder private var screen: some View {
        switch model.tab {
        case .requests: LabAdminReadView(model: model, tab: .requests) { LabAdminRequestsView(model: model) }
        case .calendar: LabAdminReadView(model: model, tab: .calendar) { LabAdminCalendarView(model: model) }
        case .laptops:
            if model.openLaptop != nil { LabAdminLaptopPageView(model: model) }
            else { LabAdminReadView(model: model, tab: .laptops) { LabAdminLaptopsView(model: model) } }
        case .people: LabAdminReadView(model: model, tab: .people) { LabAdminPeopleView(model: model) }
        case .history: LabAdminReadView(model: model, tab: .history) { LabAdminHistoryView(model: model) }
        }
    }
}

private struct LabAdminSideRow: View {
    let title: String
    let symbol: String
    let chosen: Bool
    let count: Int
    let press: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: press) {
            HStack(spacing: 10) {
                Image(systemName: symbol).labIcon(14, .semibold).frame(width: 18)
                Text(title).font(.lab(.body, .semibold))
                Spacer(minLength: 0)
                if count > 0 { LabAdminCount(count: count) }
            }
            .foregroundStyle(chosen ? LabColor.onAct : LabColor.ink)
            .padding(.horizontal, 14)
            .frame(height: 40)
            .background(chosen ? LabColor.act : hovering ? LabColor.surface : .clear, in: Capsule())
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .accessibilityLabel(count > 0 ? "\(title), \(count) waiting" : title)
        .accessibilityAddTraits(chosen ? .isSelected : [])
    }
}
