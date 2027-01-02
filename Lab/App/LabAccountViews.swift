//
//  LabAccountViews.swift
//
//  The account button in the main window's top bar and its panel (docs/specs/lab-web.md LW2): signed out "Sign in",
//  signed in the person's initials and name; the sign-in that waits for the browser; the connectors; Sign out.
//  `LabAccountPanel` takes plain values so it can be drawn off-screen.
//
import SwiftUI

struct LabAccountPanelValues: Equatable {
    enum WorkDriveButton: Equatable { case none, connect, disconnect, connecting }
    var signedIn = false
    var name = ""
    var email = ""
    var initials = ""
    var linking: LabLinking?
    var starting = false
    var problem: String?
    var workdriveLine = ""
    var workdrive: WorkDriveButton = .none
    /// What `ConnectionsRules.shown` has besides WorkDrive, with its state.
    var others: [Other] = []

    struct Other: Identifiable, Equatable {
        var title: String
        var line: String
        var id: String { title }
    }

    @MainActor static func of(_ cloud: LabCloud) -> LabAccountPanelValues {
        var v = LabAccountPanelValues()
        let account = cloud.account, connections = cloud.connections
        v.signedIn = account.signedIn
        v.name = account.profile?.name ?? AccountRules.unknownName
        v.email = account.profile?.email ?? ""
        v.initials = account.profile?.initials ?? ""
        v.linking = account.linking
        v.starting = account.starting
        v.problem = account.problem ?? connections.problem
        let status = connections.workdrive
        v.workdrive = connections.connecting ? .connecting : status == nil || status?.configured == false ? .none
            : status?.connected == true ? .disconnect : .connect
        let listed = connections.listing?.row(.workdrive)
        switch (status?.configured, status?.connected) {
        case (false?, _): v.workdriveLine = ShareProblem.notSetUp.message
        case (_, true?):
            // The WorkDrive account is named only when it is not the one signed in.
            let label = listed?.label ?? ""
            v.workdriveLine = label.isEmpty || label == v.email ? "Connected" : label
        case (_, false?): v.workdriveLine = "Not connected"
        default: v.workdriveLine = connections.unreachable ? ConnectionsRules.cannotCheck : "Checking\u{2026}"
        }
        v.others = ConnectionsRules.shown.filter { $0 != .workdrive }.map {
            Other(title: $0.title, line: ConnectionsRules.stateLine($0, row: connections.listing?.row($0), unreachable: connections.unreachable))
        }
        return v
    }
}

/// A row of the account menu that the app adds: "Test on this Mac", "Paired laptops".
struct LabAccountExtra: Identifiable {
    var title: String
    var symbol: String
    var run: () -> Void
    var id: String { title }
}

private struct LabAccountExtrasKey: EnvironmentKey {
    static let defaultValue: [LabAccountExtra] = []
}

extension EnvironmentValues {
    var labAccountExtras: [LabAccountExtra] {
        get { self[LabAccountExtrasKey.self] }
        set { self[LabAccountExtrasKey.self] = newValue }
    }
}

struct LabAccountActions {
    var signIn: () -> Void = {}
    var openAgain: () -> Void = {}
    var copyLink: () -> Void = {}
    var cancelSignIn: () -> Void = {}
    var connect: () -> Void = {}
    var cancelConnect: () -> Void = {}
    var disconnect: () -> Void = {}
    var signOut: () -> Void = {}
}

/// The code to compare with the one in the browser, and what can be done while it waits.
struct LabSignInWaiting: View {
    let linking: LabLinking
    var openAgain: () -> Void = {}
    var copyLink: () -> Void = {}
    /// Given where there is no Cancel nearby already.
    var cancel: (() -> Void)? = nil
    @State var copied = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if !linking.userCode.isEmpty {
                Text("Check that your browser shows this code.").font(.lab(.small)).foregroundStyle(LabColor.muted)
                    .fixedSize(horizontal: false, vertical: true)
                Text(linking.userCode)
                    .font(.system(size: 26, weight: .semibold, design: .monospaced))
                    .frame(maxWidth: .infinity).padding(.vertical, 10)
                    .background(LabColor.quiet, in: RoundedRectangle(cornerRadius: LabRadius.note, style: .continuous))
                    .textSelection(.enabled)
                    .accessibilityLabel("Code \(linking.userCode.map(String.init).joined(separator: " "))")
            }
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text("Waiting for your browser").font(.lab(.small, .semibold))
            }
            ViewThatFits(in: .horizontal) {
                // Tight enough for all three in the account panel.
                HStack(spacing: 4) {
                    ways
                    if let cancel { cancelButton(cancel) }
                }
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 6) { ways }
                    if let cancel { HStack { Spacer(); cancelButton(cancel) } }
                }
            }
        }
    }
}

extension LabSignInWaiting {
    @ViewBuilder private var ways: some View {
        Button("Open again", action: openAgain).buttonStyle(.labPill(.quiet, .small)).fixedSize()
        Button(copied ? "Copied" : "Copy link") { copyLink(); copied = true }.buttonStyle(.labPill(.quiet, .small)).fixedSize()
    }

    private func cancelButton(_ cancel: @escaping () -> Void) -> some View {
        Button("Cancel", action: cancel).buttonStyle(.labPill(.quiet, .small)).fixedSize()
    }
}

struct LabAccountPanel: View {
    let values: LabAccountPanelValues
    var actions = LabAccountActions()
    var extras: [LabAccountExtra] = []

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if values.signedIn { account } else { signIn }
            if !extras.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(extras) { extra in
                        Button(action: extra.run) {
                            LabIconLabel(title: extra.title, symbol: extra.symbol).frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .buttonStyle(.labPill(.quiet, .medium))
                    }
                }
            }
            if let problem = values.problem {
                Text(problem).font(.lab(.small)).foregroundStyle(LabColor.red).fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(18)
        .frame(width: 320, alignment: .leading)
        .labPopover()
    }

    @ViewBuilder private var signIn: some View {
        Text("Greenroom Lab").font(.lab(.heading, .semibold)).accessibilityAddTraits(.isHeader)
        if let linking = values.linking {
            LabSignInWaiting(linking: linking, openAgain: actions.openAgain, copyLink: actions.copyLink, cancel: actions.cancelSignIn)
        } else if values.starting {
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text("Opening your browser\u{2026}").font(.lab(.small))
                Spacer()
                Button("Cancel", action: actions.cancelSignIn).buttonStyle(.labPill(.quiet, .small))
            }
        } else {
            Text("Sign in to upload recordings to your WorkDrive and share them.")
                .font(.lab(.small)).foregroundStyle(LabColor.muted).fixedSize(horizontal: false, vertical: true)
            Button("Sign in", action: actions.signIn).buttonStyle(.labPill(.main, .medium, fullWidth: true))
        }
    }

    @ViewBuilder private var account: some View {
        HStack(spacing: 12) {
            LabAvatar(initials: values.initials, size: 40)
            VStack(alignment: .leading, spacing: 0) {
                Text(values.name).font(.lab(.heading, .semibold)).lineLimit(1)
                if !values.email.isEmpty, values.email != values.name {
                    Text(values.email).font(.lab(.small)).foregroundStyle(LabColor.muted).lineLimit(1).truncationMode(.middle)
                }
            }
        }
        VStack(alignment: .leading, spacing: 8) {
            Text("Connectors").font(.lab(.small, .semibold)).foregroundStyle(LabColor.muted).accessibilityAddTraits(.isHeader)
            row("WorkDrive", values.workdriveLine) {
                switch values.workdrive {
                case .connect: Button("Connect", action: actions.connect).buttonStyle(.labPill(.main, .small))
                case .disconnect: Button("Disconnect", action: actions.disconnect).buttonStyle(.labPill(.white, .small))
                case .connecting: Button("Cancel", action: actions.cancelConnect).buttonStyle(.labPill(.white, .small))
                case .none: EmptyView()
                }
            }
            if values.workdrive == .connecting {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("Waiting for your browser").font(.lab(.small))
                }
            }
            ForEach(values.others) { other in row(other.title, other.line) { EmptyView() } }
        }
        Button("Sign out\u{2026}", action: actions.signOut).buttonStyle(.labPill(.quiet, .medium, fullWidth: true))
    }

    private func row<Trailing: View>(_ title: String, _ line: String, @ViewBuilder trailing: () -> Trailing) -> some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 0) {
                Text(title).font(.lab(.body, .semibold))
                Text(line).font(.lab(.caption)).foregroundStyle(LabColor.muted).lineLimit(2).truncationMode(.middle)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            trailing()
        }
        .padding(.horizontal, 12).padding(.vertical, 9)
        .labCard(corner: LabRadius.note)
    }
}

/// A person's initials in a round.
struct LabAvatar: View {
    let initials: String
    var size: CGFloat = 28

    var body: some View {
        Group {
            if initials.isEmpty { Image(systemName: "person.fill").labIcon(size * 0.45, .semibold) }
            else { Text(initials).font(.lab(size: size * 0.4, .bold)) }
        }
        .foregroundStyle(LabColor.onAct)
        .frame(width: size, height: size)
        .background(LabColor.act, in: Circle())
        .accessibilityHidden(true)
    }
}

/// What the top bar's button says: signed in, the round avatar, as on the website.
struct LabAccountButtonLabel: View {
    let signedIn: Bool
    var waiting = false
    var name = ""
    var email = ""

    var body: some View {
        if signedIn {
            LabAdminAvatar(name: name, email: email, size: 38).contentShape(Circle())
        } else {
            Text(waiting ? "Signing in\u{2026}" : "Sign in").fixedSize()
        }
    }
}

/// The avatar is its own button; "Sign in" is a pill.
private struct LabAccountButtonStyle: ViewModifier {
    let signedIn: Bool
    func body(content: Content) -> some View {
        if signedIn { content.buttonStyle(.plain) } else { content.buttonStyle(.labPill()) }
    }
}

struct LabAccountButton: View {
    @ObservedObject var cloud: LabCloud
    @Environment(\.labAccountExtras) private var extras
    @State private var open = false

    var body: some View {
        let account = cloud.account
        let waiting = account.starting || account.linking != nil
        Button {
            // With This Mac or paired laptops in the menu, opening it must not start a sign-in.
            if !account.signedIn, !waiting, extras.isEmpty { account.signIn() }
            open = true
        } label: {
            LabAccountButtonLabel(signedIn: account.signedIn, waiting: waiting,
                                  name: account.profile?.name ?? "", email: account.profile?.email ?? "")
        }
        .modifier(LabAccountButtonStyle(signedIn: account.signedIn))
        .help(account.signedIn ? "Your Greenroom Lab account" : "Sign in to Greenroom Lab")
        .accessibilityLabel(account.signedIn ? "Account: \(account.profile?.name ?? AccountRules.unknownName)" : "Sign in")
        .labCardPopover(isPresented: $open, name: "Account") { LabAccountCard(cloud: cloud, extras: extras, close: { open = false }) }
    }
}

/// The panel, kept current while it is up.
private struct LabAccountCard: View {
    @ObservedObject var cloud: LabCloud
    let extras: [LabAccountExtra]
    let close: () -> Void

    var body: some View {
        LabAccountPanel(values: .of(cloud), actions: LabAccountActions(
            signIn: { cloud.account.signIn() },
            openAgain: { cloud.account.openAgain() },
            copyLink: { cloud.account.copyLink() },
            cancelSignIn: { cloud.account.cancelSignIn(); close() },
            connect: { cloud.connections.connect() },
            cancelConnect: { cloud.connections.cancelConnect() },
            disconnect: { close(); cloud.confirm = .disconnect },
            signOut: { close(); cloud.confirm = .signOut }),
            extras: extras.map { extra in LabAccountExtra(title: extra.title, symbol: extra.symbol) { close(); extra.run() } })
        .task { await cloud.connections.refresh() }
    }
}
