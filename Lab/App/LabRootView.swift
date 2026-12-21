//
//  LabRootView.swift
//
//  Sidebar (Devices, Sessions) and the screen beside it. Structure follows Greenroom's
//  main window (App/UI/MainWindow.swift, SessionsSidebar.swift): a quiet sidebar, one page at a time.
//
import SwiftUI

struct LabRootView: View {
    @ObservedObject var model: LabModel

    var body: some View {
        NavigationSplitView {
            List(LabScreen.allCases, selection: Binding(get: { model.screen }, set: { model.screen = $0 ?? .sessions })) { screen in
                Label(screen.title, systemImage: screen.symbol).tag(screen)
            }
            .navigationSplitViewColumnWidth(min: 160, ideal: 180, max: 220)
        } detail: {
            switch model.screen {
            case .devices: LabDevicesView(model: model, hub: model.hub)
            case .sessions:
                if let room = model.controlRoom {
                    ControlRoomView(model: room) { model.closeControlRoom() }
                } else if let session = model.openSession {
                    LabSessionPage(model: model, session: session)
                } else {
                    LabSessionsView(model: model)
                }
            }
        }
        .frame(minWidth: 820, minHeight: 540)
    }
}

/// The page header every Lab screen shares: an eyebrow (DESIGN.md: mono, uppercase, .08em, brand green
/// text), the title and an optional trailing action.
struct LabPageHeader<Trailing: View>: View {
    let eyebrow: String
    let title: String
    @ViewBuilder var trailing: () -> Trailing

    var body: some View {
        HStack(alignment: .bottom) {
            VStack(alignment: .leading, spacing: 4) {
                Text(eyebrow.uppercased())
                    .font(.system(size: 11, weight: .semibold, design: .monospaced)).tracking(0.88)
                    .foregroundStyle(Brand.text)
                Text(title).font(.system(size: 26, weight: .heavy)).tracking(-0.5)
            }
            Spacer()
            trailing()
        }
    }
}

/// Greenroom's list container (DevicesCameraContent): `secondary 6%` fill, hairline, 10pt radius.
struct LabListBox<Content: View>: View {
    @ViewBuilder var content: () -> Content
    var body: some View {
        VStack(spacing: 0, content: content)
            .background(Color.secondary.opacity(0.06), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(Color(nsColor: .separatorColor), lineWidth: 1))
    }
}

/// One of the three words with its dot (copied from DevicesCameraContent.linkChip, App/UI/DevicesCameraSection.swift):
/// green while connected, quiet otherwise.
struct LabLinkChip: View {
    let link: WifiLink
    var body: some View {
        HStack(spacing: 4) {
            Circle().fill(link == .connected ? AnyShapeStyle(Brand.green)
                          : AnyShapeStyle(.secondary.opacity(link == .ready ? 0.8 : 0.35)))
                .frame(width: 6, height: 6)
            Text(link.title).font(.system(size: 11)).foregroundStyle(.secondary)
        }
        .accessibilityLabel(link.title)
    }
}
