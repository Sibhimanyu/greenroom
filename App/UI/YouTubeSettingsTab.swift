//
//  YouTubeSettingsTab.swift
//  Greenroom
//
//  Settings -> Connections -> YouTube (docs/specs/connections-ux.md): the connector header (`ConnectionsTab`), the YouTube
//  account and its channels, then what happens to recordings.
//
//  The account's YouTube connection is held by the Greenroom server (docs/specs/youtube-server.md), so this page only shows it:
//  `YouTubeConnectionView` (shared with the setup guide). Signed out of Greenroom it says "Sign in to Greenroom to connect
//  YouTube". Opening the page lists the channels from the server and keeps listing every 30 seconds while it is on screen.
//
//  The one feature that sends meeting content off the Mac, so the page opens on
//  a picture of exactly that: this Mac, an arrow, YouTube. The arrow is amber
//  (DESIGN.md `--net`) whenever a recording could cross it, and grey with
//  "Stays here" when it can't. The choices are pictures; where the file goes
//  and how the sign-in works are in hover help.
//
//  `YouTubePageContent` takes plain bindings, so it can be rendered off screen
//  with sample values. `YouTubeSettingsTab` feeds it from the coordinator.
//
import AppKit
import SwiftUI

// MARK: - The tab

struct YouTubeSettingsTab: View {
    @EnvironmentObject private var coordinator: CoordinatorController
    @ObservedObject private var store = YouTubeConnectionStore.shared
    /// The connector header (icon, status, the channels), put on top by `ConnectionsTab`.
    var header: AnyView? = nil

    var body: some View {
        YouTubePageContent(
            header: header,
            uploadMode: $coordinator.youtubeUploadMode,
            privacy: $coordinator.youtubePrivacy,
            madeForKids: $coordinator.youtubeMadeForKids,
            page: coordinator.youtubePage,
            message: store.message,
            uploading: coordinator.isUploadingToYouTube,
            signIn: { coordinator.openSettings(tab: "account") },
            connect: { Task { await store.connect() } },
            makeDefault: { coordinator.makeYouTubeChannelDefault($0) },
            disconnect: { id in Task { await coordinator.disconnectYouTubeChannel(id) } },
            removeOwnApp: { Task { await coordinator.removeYouTubeOwnApp() } },
            openSetup: { coordinator.openYouTubeSetupGuide(at: $0) })
            // Lists on opening and every 30 s while visible; ends with the page.
            .task { await store.watch() }
    }
}

// MARK: - The page

struct YouTubePageContent: View {
    /// The connector header, when the page sits in Settings -> Connections: the account comes first, then the recordings.
    var header: AnyView? = nil
    @Binding var uploadMode: YouTubeUploadMode
    @Binding var privacy: String
    @Binding var madeForKids: Bool?
    let page: YouTubeServerRules.Page
    var message: String? = nil
    let uploading: Bool
    var signIn: () -> Void = {}
    var connect: () -> Void = {}
    var makeDefault: (String) -> Void = { _ in }
    var disconnect: (String) -> Void = { _ in }
    var removeOwnApp: () -> Void = {}
    /// Opens the setup guide's YouTube step at a spot (your own app's part).
    var openSetup: (YouTubeGuideSpot) -> Void = { _ in }

    var body: some View {
        Form {
            if let header { Section { header } }
            if header == nil { recordingsSection }
            Section {
                YouTubeConnectionView(page: page, message: message, signIn: signIn, connect: connect,
                                      makeDefault: makeDefault, reconnect: connect, disconnect: disconnect,
                                      removeOwnApp: removeOwnApp, setUpOwnApp: { openSetup(.ownApp) })
                    .padding(.vertical, 4)
            } header: {
                Text(header == nil ? "YouTube" : "Channels")
            } footer: {
                Text("Upload in YouTube Studio needs no sign-in: it is on every upload sheet.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if header != nil { recordingsSection }
        }
        .formStyle(.grouped)
        .scrollContentBackground(.hidden)
    }

    private var recordingsSection: some View {
        Section("Recordings") {
            UploadFlowPicture(mode: uploadMode, connected: page.readyToUpload, uploading: uploading)
            uploadChoices
            // Do nothing: no upload, so no visibility or audience to choose.
            Collapsible(hidden: uploadMode == .off) { uploadDefaults }
        }
    }

    private var uploadChoices: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("After recording").font(.callout)
            ModePicker(selection: $uploadMode.animatedCollapse())
        }
        .accessibilityElement(children: .contain)
    }

    /// Visibility beside the Made for Kids answer (DESIGN.md: upload behaviour
    /// beside visibility), then, for automatic uploads, the Terms line: the
    /// person never sees an Upload button, so choosing Upload here is the click.
    private var uploadDefaults: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 24) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Visibility").font(.callout)
                    VisibilityPicker(selection: $privacy)
                }
                VStack(alignment: .leading, spacing: 8) {
                    Text("Made for kids").font(.callout)
                    MadeForKidsChoice(selection: $madeForKids)
                    if uploadMode == .automatic && madeForKids == nil {
                        Label("Automatic uploads need this answer.", systemImage: "exclamationmark.circle")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    } else {
                        Link("What counts as made for kids?", destination: YouTubeUploadRules.madeForKidsHelpURL)
                            .font(.caption)
                    }
                }
            }
            Collapsible(hidden: uploadMode != .automatic) {
                Text(YouTubeSettingsWords.certifyAttributed)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .accessibilityElement(children: .contain)
    }

}

// MARK: - Pieces


/// This Mac -> YouTube, with the arrow saying whether anything crosses it.
private struct UploadFlowPicture: View {
    let mode: YouTubeUploadMode
    let connected: Bool
    let uploading: Bool

    private var crosses: Bool { mode != .off }

    var body: some View {
        HStack(spacing: 16) {
            FlowNode(symbol: "laptopcomputer", title: "This Mac", tint: Brand.green)
            connector
            FlowNode(symbol: "play.rectangle.fill", title: "YouTube",
                     tint: crosses && connected ? Brand.net : Color.secondary)
        }
        .padding(.vertical, 8)
        .padding(.horizontal, 24)
        .frame(maxWidth: .infinity)
        .overlay(alignment: .topTrailing) {
            if uploading { PictureChip(text: "UPLOADING", dot: Brand.net) }
        }
        .help("The one place meeting content leaves the Mac: the recording, over HTTPS, to the connected channel. Progress is in the menu bar; the link is copied when it finishes. The file stays in Documents/Greenroom either way.")
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(crosses ? "Recordings can be uploaded to YouTube" : "Recordings stay on this Mac")
    }

    private var connector: some View {
        VStack(spacing: 8) {
            Text(label)
                .font(.caption.weight(.semibold))
                .foregroundStyle(crosses ? Brand.netText : Brand.text)
            HStack(spacing: 0) {
                Line()
                    .stroke(crosses ? Brand.net : Color.secondary.opacity(0.4),
                            style: StrokeStyle(lineWidth: 2, lineCap: .round, dash: crosses ? [] : [4, 5]))
                    .frame(height: 2)
                Image(systemName: crosses ? "arrowtriangle.right.fill" : "xmark")
                    .font(.system(size: crosses ? 10 : 9, weight: .bold))
                    .foregroundStyle(crosses ? Brand.net : Color.secondary.opacity(0.6))
            }
            // Same height as the label, so the line sits level with the icons.
            Text(" ").font(.caption)
        }
        .frame(maxWidth: 220)
    }

    private var label: String {
        switch mode {
        case .off: return "Stays here"
        case .ask: return "Asks, then uploads"
        case .automatic: return "Uploads"
        }
    }

    private struct Line: Shape {
        func path(in rect: CGRect) -> Path {
            Path { p in
                p.move(to: CGPoint(x: rect.minX, y: rect.midY))
                p.addLine(to: CGPoint(x: rect.maxX, y: rect.midY))
            }
        }
    }
}

/// A place in the picture: a glyph in a rounded square, its name below.
private struct FlowNode: View {
    let symbol: String
    let title: String
    let tint: Color

    var body: some View {
        VStack(spacing: 8) {
            Image(systemName: symbol)
                .font(.system(size: 20, weight: .regular))
                .foregroundStyle(tint)
                .frame(width: 48, height: 36)
                .background(RoundedRectangle(cornerRadius: 14)
                    .fill(Color(nsColor: .controlBackgroundColor)))
                .overlay(RoundedRectangle(cornerRadius: 14)
                    .strokeBorder(Color.secondary.opacity(0.25)))
            Text(title)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }
}

/// Do nothing, Ask, Upload, as pictures. Anything that would send the file
/// draws its glyph amber.
private struct ModePicker: View {
    @Binding var selection: YouTubeUploadMode

    var body: some View {
        HStack(spacing: 8) {
            ForEach(YouTubeUploadMode.allCases) { mode in
                let selected = mode == selection
                ChoiceTile(title: title(mode), selected: selected, badge: nil) {
                    Image(systemName: symbol(mode))
                        .font(.system(size: 22, weight: .regular))
                        .foregroundStyle(selected ? tint(mode) : Color.secondary)
                        .frame(height: 32)
                } action: { selection = mode }
                .frame(minWidth: mode == .off ? 120 : 80)
                .help(help(mode))
            }
        }
        .padding(.vertical, 4)
    }

    private func title(_ mode: YouTubeUploadMode) -> String {
        switch mode {
        case .off: return "Do nothing"
        case .ask: return "Ask"
        case .automatic: return "Upload"
        }
    }

    private func symbol(_ mode: YouTubeUploadMode) -> String {
        switch mode {
        case .off: return "hand.raised"
        case .ask: return "questionmark.bubble"
        case .automatic: return "arrow.up.circle"
        }
    }

    private func tint(_ mode: YouTubeUploadMode) -> Color {
        mode == .off ? Brand.green : Brand.net
    }

    private func help(_ mode: YouTubeUploadMode) -> String {
        switch mode {
        case .off: return "Recordings stay in Documents/Greenroom. Nothing is uploaded."
        case .ask: return "After each recording, one Upload / Not now card. The file stays in Documents/Greenroom either way."
        case .automatic: return "Every recording goes to the connected channel as soon as it ends. The file stays in Documents/Greenroom too."
        }
    }
}

/// Unlisted or Private, as pictures.
private struct VisibilityPicker: View {
    @Binding var selection: String

    private static let options: [(tag: String, title: String, symbol: String, help: String)] = [
        ("unlisted", "Unlisted", "link", "Anyone with the link can watch."),
        ("private", "Private", "lock.fill", "Only the channel\u{2019}s account can watch."),
    ]

    var body: some View {
        HStack(spacing: 8) {
            ForEach(Self.options, id: \.tag) { option in
                let selected = option.tag == selection
                ChoiceTile(title: option.title, selected: selected, badge: nil) {
                    Image(systemName: option.symbol)
                        .font(.system(size: 22, weight: .regular))
                        .foregroundStyle(selected ? Brand.text : Color.secondary)
                        .frame(height: 32)
                } action: { selection = option.tag }
                .help(option.help)
            }
        }
        .padding(.vertical, 4)
    }
}
