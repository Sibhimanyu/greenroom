//
//  YouTubeAccountViews.swift
//  Greenroom
//
//  The YouTube connection pieces Settings -> Connections -> YouTube and the setup guide's YouTube step share, so both say the
//  same thing the same way: one view of the account's connection (`YouTubeConnectionView`), fed by `YouTubeServerRules.Page`.
//  The server holds the connection; this only shows it: the status, the channels (Make default, Reconnect, Disconnect), the
//  Connect button, the own Google app line with Remove, and a problem in plain words. Plain values and closures only, so both
//  render off screen (scripts/render/youtube.sh, youtube-guide.sh).
//
import SwiftUI

struct YouTubeConnectionView: View {
    let page: YouTubeServerRules.Page
    /// A connect that did not start, in the server's words (or ours).
    var message: String? = nil
    var signIn: () -> Void = {}
    var connect: () -> Void = {}
    var makeDefault: (String) -> Void = { _ in }
    var reconnect: () -> Void = {}
    var disconnect: (String) -> Void = { _ in }
    var removeOwnApp: () -> Void = {}
    var setUpOwnApp: () -> Void = {}

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let notice = page.notice {
                Label(notice, systemImage: "info.circle")
                    .font(.callout)
                    .foregroundStyle(Brand.netText)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack(spacing: 12) {
                StatusBadge(text: page.status, tone: StatusBadge.Tone(page.tone))
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 8)
                if page.connecting { ProgressView().controlSize(.small) }
                if page.offersSignIn {
                    Button(YouTubeServerRules.Words.signInTitle, action: signIn)
                        .buttonStyle(.borderedProminent).tint(Brand.buttonFill)
                        .help("Opens the Account page, where you sign in to Greenroom. YouTube is kept in your account.")
                }
            }
            if !page.rows.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(page.rows) { row in channelRow(row) }
                }
            }
            if let button = page.connect {
                HStack(spacing: 10) {
                    Button(action: connect) {
                        Label(button.title, systemImage: page.rows.isEmpty ? "person.crop.circle" : "plus.circle")
                    }
                    .unavailable(because: button.reason)
                    .help("Opens Google in your browser. Pick the channel when Google asks which one. The connection is kept in your Greenroom account, on the web too.")
                    Spacer(minLength: 8)
                }
                Text(YouTubeServerRules.addHint)
                    .font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let own = page.ownAppLine {
                HStack(spacing: 8) {
                    Text(own).font(.callout)
                    Spacer(minLength: 8)
                    Button(YouTubeServerRules.Words.removeOwnTitle, action: removeOwnApp)
                        .help("Removes your own Google app from your Greenroom account. Greenroom\u{2019}s app is used instead, and channels connected through yours need connecting again.")
                }
            } else if page.usesGreenroomApp {
                Text(YouTubeServerRules.Words.greenroomApp).font(.callout).foregroundStyle(.secondary)
                if page.offersOwnAppSetup {
                    Button(YouTubeServerRules.Words.useOwnTitle, action: setUpOwnApp)
                        .help("Opens the setup guide\u{2019}s YouTube step: for when Greenroom\u{2019}s Google app has reached Google\u{2019}s 100-person limit, or to have your own daily upload limit.")
                }
            } else if page.offersOwnAppSetup {
                Button(YouTubeServerRules.Words.useOwnTitle, action: setUpOwnApp)
                    .help("Opens the setup guide\u{2019}s YouTube step: for when Greenroom\u{2019}s Google app has reached Google\u{2019}s 100-person limit, or to have your own daily upload limit.")
            }
            if let problem = page.problem {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Label(problem.message, systemImage: "exclamationmark.triangle.fill")
                        .font(.callout)
                        .foregroundStyle(Brand.netText)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 8)
                    if problem.canRemoveOwnApp {
                        Button(YouTubeServerRules.Words.removeOwnTitle, action: removeOwnApp)
                            .buttonStyle(.borderedProminent).tint(Brand.buttonFill)
                    }
                }
            }
            if let message {
                Text(message).font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .contain)
    }

    private func channelRow(_ row: YouTubeServerRules.Row) -> some View {
        HStack(spacing: 10) {
            YouTubeChannelAvatar(url: row.avatarURL, size: 28)
            VStack(alignment: .leading, spacing: 1) {
                Text(row.name).font(.body.weight(.medium)).lineLimit(1)
                if row.needsReconnect {
                    Text(YouTubeServerRules.Words.reconnectNote).font(.caption).foregroundStyle(Brand.netText)
                }
            }
            if row.isDefault {
                Text(YouTubeServerRules.defaultTag)
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 6).padding(.vertical, 2)
                    .background(Capsule().fill(Color.secondary.opacity(0.15)))
            }
            Spacer(minLength: 8)
            ForEach(row.actions, id: \.self) { action in
                Button(YouTubeServerRules.title(action)) {
                    switch action {
                    case .makeDefault: makeDefault(row.id)
                    case .reconnect: reconnect()
                    case .disconnect: disconnect(row.id)
                    }
                }
                .help(YouTubeServerRules.help(action, channel: row.name))
            }
        }
        .accessibilityElement(children: .contain)
    }
}

/// A `YouTubeStatusTone` as the shared badge's tone.
extension StatusBadge.Tone {
    init(_ tone: YouTubeStatusTone) {
        switch tone {
        case .good: self = .good
        case .waiting: self = .waiting
        case .problem: self = .problem
        }
    }
}
