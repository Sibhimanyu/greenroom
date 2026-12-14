// Off-screen render of the Meeting side panels on the shared surface (MeetingSidePanelSurface): Chat (empty,
// with messages) and Participants, in the Meeting window's column and popped out, over a wallpaper-like
// gradient with a dark frost stand-in; and the same panels over the solid sheet the class sees.
// Sample data only. The real frost is a behind-window blur, which cannot be drawn off screen, so the stand-in
// is the gradient under a 55% dark veil; what matters here is that the panels paint nothing of their own.
import SwiftUI
import AppKit

let app = NSApplication.shared
app.setActivationPolicy(.accessory)
let outDir = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "."

enum Backdrop { case frost, solid }

struct Wallpaper: View {
    var body: some View {
        LinearGradient(colors: [Color(red: 0.16, green: 0.36, blue: 0.62), Color(red: 0.45, green: 0.30, blue: 0.62),
                                Color(red: 0.86, green: 0.50, blue: 0.40)], startPoint: .topLeading, endPoint: .bottomTrailing)
    }
}

struct WindowBackdropView: View {
    let kind: Backdrop
    var body: some View {
        switch kind {
        case .frost: ZStack { Wallpaper(); Color.black.opacity(0.55) }
        case .solid: MeetingTheme.window
        }
    }
}

/// The window's other chrome, so the panel can be judged next to it: the top bar and the toolbar are clear
/// with white-10% cells and a hairline, as in the real window.
struct Chrome: View {
    var body: some View {
        HStack(spacing: 8) {
            Text("Bar").font(.system(size: 12)).padding(.horizontal, 10).frame(height: 24)
                .background(MeetingTheme.raised, in: RoundedRectangle(cornerRadius: 6))
            Text("View").font(.system(size: 12)).padding(.horizontal, 10).frame(height: 24)
                .background(MeetingTheme.raised, in: RoundedRectangle(cornerRadius: 6))
            Spacer()
        }.padding(.horizontal, 12).foregroundStyle(.white)
    }
}

struct Toolbar: View {
    var body: some View {
        VStack(spacing: 0) {
            Rectangle().fill(MeetingTheme.hairline).frame(height: 1)
            HStack(spacing: 18) {
                ForEach(["Mute", "Video", "Participants", "Chat", "Share", "More"], id: \.self) {
                    Text($0).font(.system(size: 11)).foregroundStyle(.white)
                }
                Spacer()
                Text("End").font(.system(size: 12, weight: .semibold)).foregroundStyle(.white)
                    .padding(.horizontal, 14).frame(height: 28).background(MeetingTheme.end, in: RoundedRectangle(cornerRadius: 6))
            }.padding(.horizontal, 16).frame(height: 56)
        }
    }
}

/// The column: a header ("Chat" and a close glyph), a hairline, then the panel.
struct Column<P: View>: View {
    let title: String
    let panel: P
    var body: some View {
        HStack(spacing: 0) {
            Rectangle().fill(MeetingTheme.hairline).frame(width: 1)
            VStack(spacing: 0) {
                HStack {
                    Text(title).font(.system(size: 14, weight: .semibold)).foregroundStyle(.white)
                    Spacer()
                    Image(systemName: "xmark").font(.system(size: 11)).foregroundStyle(MeetingTheme.secondaryText)
                }.padding(.horizontal, 12).frame(height: 36)
                Rectangle().fill(MeetingTheme.hairline).frame(height: 1)
                panel
            }.frame(width: MeetingTheme.sidePanelWidth)
        }
    }
}

struct MeetingWindowMock<P: View>: View {
    let title: String
    let backdrop: Backdrop
    let panel: P
    var body: some View {
        ZStack {
            WindowBackdropView(kind: backdrop)
            VStack(spacing: 0) {
                Chrome().frame(height: 36)
                HStack(spacing: 0) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 8).fill(MeetingTheme.tile)
                        Text("Sam Okoye").foregroundStyle(.white.opacity(0.6))
                    }.padding(8)
                    Column(title: title, panel: panel)
                }
                Toolbar()
            }
        }
        .environment(\.colorScheme, .dark)
    }
}

struct PoppedMock<P: View>: View {
    let title: String
    let backdrop: Backdrop
    let panel: P
    var body: some View {
        ZStack(alignment: .top) {
            WindowBackdropView(kind: backdrop)
            VStack(spacing: 0) {
                Text(title).font(.system(size: 13, weight: .semibold)).foregroundStyle(.white).frame(height: 28)
                panel
            }
        }
        .environment(\.colorScheme, .dark)
    }
}

func save(_ view: some View, _ size: NSSize, _ name: String) {
    let hosting = NSHostingView(rootView: view.frame(width: size.width, height: size.height))
    hosting.frame = NSRect(origin: .zero, size: size)
    let window = NSWindow(contentRect: hosting.frame, styleMask: [.borderless], backing: .buffered, defer: false)
    window.appearance = NSAppearance(named: .darkAqua)
    window.contentView = hosting
    hosting.layoutSubtreeIfNeeded()
    RunLoop.main.run(until: Date().addingTimeInterval(0.25))
    guard let rep = hosting.bitmapImageRepForCachingDisplay(in: hosting.bounds) else { return }
    hosting.cacheDisplay(in: hosting.bounds, to: rep)
    try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: "\(outDir)/panel-glass-\(name).png"))
}

// MARK: Sample data

let now = Date()
func msg(_ id: String, _ sender: String, _ text: String, mine: Bool = false, minutes: Double, to: String? = nil) -> ChatMessage {
    ChatMessage(id: id, senderName: sender, content: text, isOutgoing: mine,
                timestamp: now.addingTimeInterval(-minutes * 60), privateTo: to, senderUserID: UInt32(abs(sender.hashValue % 1000)))
}
@MainActor func chatBridge(_ messages: [ChatMessage]) -> ZoomChatBridge {
    let bridge = ZoomChatBridge(); bridge.messages = messages; return bridge
}
let filled = [
    msg("1", "Sam Okoye", "Good morning, can everyone see the slides?", minutes: 9),
    msg("2", "Priya Nair", "Yes, clear on my side.", minutes: 8),
    msg("3", "Priya Nair", "Could you go back one slide?", minutes: 8),
    msg("4", "Me", "Going back now. Thanks for flagging.", mine: true, minutes: 6),
    msg("5", "Sam Okoye", "Perfect. Reading the second example aloud.", minutes: 2),
]

let host = ViewerFacts(role: .host, waitingRoomAvailable: true, renameAllowed: true, canManageRecording: true)
func row(_ id: UInt32, _ name: String, tags: [String] = [], facts: PersonFacts) -> MeetingParticipantRow {
    MeetingParticipantRow(id: id, name: name, tags: tags, handUp: facts.handUp, muted: facts.muted,
                          hasAudio: facts.hasAudio, cameraOff: !facts.videoOn,
                          quick: ParticipantActionRules.quick(person: facts, viewer: host).map(ParticipantActionRules.shortTitle),
                          hasMore: !ParticipantActionRules.actions(person: facts, viewer: host).isEmpty)
}
let people = MeetingParticipantsContent(
    waiting: [MeetingWaitingRow(id: 9, name: "Dev Anand")], canDeny: true, isHost: true,
    hands: [row(3, "Priya Nair", facts: PersonFacts(muted: true, videoOn: false, handUp: true))],
    everyone: [row(1, "Ana Ruiz", tags: ["Host", "me"], facts: PersonFacts(isMe: true, isHost: true)),
               row(2, "Sam Okoye", facts: PersonFacts()), row(4, "Lena Fischer", facts: PersonFacts(hasAudio: false))],
    total: 4)

MainActor.assumeIsolated {
    let size = NSSize(width: 880, height: 560)
    let popped = NSSize(width: 340, height: 520)
    let chatEmpty = ChatWindowView(chat: chatBridge([]))
    let chatFull = ChatWindowView(chat: chatBridge(filled))
    let participants = MeetingParticipantsPanel(content: people, actions: MeetingParticipantsActions())
    for (backdrop, tag) in [(Backdrop.frost, ""), (.solid, "-solid")] {
        save(MeetingWindowMock(title: "Chat", backdrop: backdrop, panel: chatEmpty), size, "chat-empty-column\(tag)")
        save(MeetingWindowMock(title: "Chat", backdrop: backdrop, panel: chatFull), size, "chat-messages-column\(tag)")
        save(MeetingWindowMock(title: "Participants (4)", backdrop: backdrop, panel: participants), size, "people-column\(tag)")
        save(PoppedMock(title: "Chat", backdrop: backdrop, panel: chatEmpty), popped, "chat-empty-popped\(tag)")
        save(PoppedMock(title: "Chat", backdrop: backdrop, panel: chatFull), popped, "chat-messages-popped\(tag)")
        save(PoppedMock(title: "Participants", backdrop: backdrop, panel: participants), popped, "people-popped\(tag)")
    }
}
