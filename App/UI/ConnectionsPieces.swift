//
//  ConnectionsPieces.swift
//  Greenroom
//
//  Settings -> Connections, the parts that take plain values (docs/specs/connections-ux.md), so they render off screen
//  (scripts/render/connections.sh) and the setup guide's Connect step can reuse the same words and dots:
//  - `ConnectorDot`: the status dot and word.
//  - `ConnectorHeader`: the top of every connector page (neutral icon, name, status, the account or channels, one primary action).
//  - `ConnectionsShell`: the list of connectors on the left (each with its live status) and the page on the right.
//  The coordinator-fed tab that uses them is `ConnectionsTab.swift`.
//
import SwiftUI

/// A dot and the state's word. Green only when connected; a quiet grey otherwise (colour never carries the state alone: the word is there).
struct ConnectorDot: View {
    let state: ConnectionsRules.ConnectorState
    var showsWord = true

    var body: some View {
        HStack(spacing: 6) {
            Circle()
                .fill(state == .connected ? Brand.green : Color.clear)
                .overlay(Circle().strokeBorder(state == .connected ? Color.clear : Color.secondary.opacity(0.7),
                                               style: StrokeStyle(lineWidth: 1.2, dash: state == .comingSoon ? [2, 2] : [])))
                .frame(width: 8, height: 8)
                .accessibilityHidden(true)
            if showsWord {
                Text(state.word)
                    .font(.caption)
                    .foregroundStyle(state == .connected ? Brand.text : Color.secondary)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

/// The neutral icon: a glyph in a rounded square, never a company logo.
struct ConnectorIcon: View {
    let service: ConnectionsRules.Service
    var size: CGFloat = 40

    var body: some View {
        Image(systemName: ConnectionsRules.symbol(service))
            .font(.system(size: size * 0.45, weight: .regular))
            .foregroundStyle(Color.secondary)
            .frame(width: size, height: size)
            .background(RoundedRectangle(cornerRadius: size * 0.3).fill(Color(nsColor: .controlBackgroundColor)))
            .overlay(RoundedRectangle(cornerRadius: size * 0.3).strokeBorder(Color.secondary.opacity(0.25)))
            .accessibilityHidden(true)
    }
}

/// The top of a connector page. `line` is who or what it is connected as; `note` is one more quiet line (Zoom's Coming soon).
struct ConnectorHeader<Primary: View>: View {
    let service: ConnectionsRules.Service
    let state: ConnectionsRules.ConnectorState
    let line: String
    var note: String? = nil
    @ViewBuilder var primary: () -> Primary

    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            ConnectorIcon(service: service)
            VStack(alignment: .leading, spacing: 3) {
                Text(service.title).font(.title3.weight(.semibold))
                ConnectorDot(state: state)
                Text(line)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                if let note {
                    Text(note)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 8)
            primary()
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .contain)
    }
}

/// One connector in the list: its icon, name and live status.
struct ConnectorRowItem: Identifiable, Equatable {
    var service: ConnectionsRules.Service
    var state: ConnectionsRules.ConnectorState
    var id: String { service.rawValue }
}

/// The Connections tab: the list on the left, the chosen connector's page on the right.
struct ConnectionsShell<Detail: View>: View {
    let items: [ConnectorRowItem]
    @Binding var selected: ConnectionsRules.Service
    /// Shows the quiet "Sign in to Greenroom to keep these on every Mac." line with its button.
    var showsSignedOutLine = false
    var onSignIn: () -> Void = {}
    @ViewBuilder var detail: () -> Detail

    var body: some View {
        HStack(spacing: 0) {
            sidebar
                .frame(width: 196)
            Divider()
            detail()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 4) {
            ForEach(items) { item in
                let on = item.service == selected
                Button { selected = item.service } label: {
                    HStack(spacing: 10) {
                        ConnectorIcon(service: item.service, size: 28)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(item.service.title).font(.body.weight(on ? .semibold : .regular))
                            ConnectorDot(state: item.state)
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 8).padding(.vertical, 6)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(RoundedRectangle(cornerRadius: 8).fill(on ? Color.secondary.opacity(0.16) : Color.clear))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("\(item.service.title), \(item.state.word)")
                .accessibilityAddTraits(on ? .isSelected : [])
            }
            Spacer(minLength: 8)
            if showsSignedOutLine {
                VStack(alignment: .leading, spacing: 6) {
                    Text(ConnectionsRules.signedOutLine)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Button(ConnectionsRules.signedOutButton, action: onSignIn)
                        .controlSize(.small)
                }
                .padding(8)
            }
        }
        .padding(10)
        .frame(maxHeight: .infinity, alignment: .top)
    }
}

/// WorkDrive's page: the header, then what the cloud is for and the one setting (Save new sessions to the cloud automatically).
/// `problem` is the share controller's last message; `extra` is a Debug build's test row.
struct WorkDriveContent: View {
    let header: AnyView
    var problem: String? = nil
    var extra: AnyView? = nil
    var mailRow: AnyView? = nil

    var body: some View {
        Form {
            Section { header }
            if let mailRow { Section("Email") { mailRow } }
            Section("Cloud sessions") {
                Text("Sessions you save to the cloud or share are stored in your own Zoho WorkDrive, so recordings go straight there and never through Greenroom\u{2019}s servers. Connect it once. The people you share with only need a Greenroom sign-in.")
                    .font(.callout).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                if let problem {
                    Label(problem, systemImage: "exclamationmark.triangle.fill").foregroundStyle(Brand.netText)
                        .fixedSize(horizontal: false, vertical: true)
                }
                CloudAutoSaveToggle()
                if let extra { extra }
            }
        }
        .formStyle(.grouped)
        .scrollContentBackground(.hidden)
    }
}
