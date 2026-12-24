#!/bin/bash
# The Meeting side panels off screen on one surface (DESIGN.md 2026-12-14): Chat (empty and with messages)
# and Participants, each in the Meeting window's column and popped out, drawn over a wallpaper-like gradient
# with a frost stand-in (a behind-window blur cannot render off screen), and once more over the solid sheet
# the class sees. Sample data only (Sam Okoye, Priya Nair). Usage: scripts/render/panel-glass.sh [outdir]
# (default $TMPDIR/greenroom-render/panel-glass); files are panel-glass-*.png.
NAME=panel-glass; source "$(dirname "$0")/lib.sh"
write_brand
# The chat bridge without the Zoom SDK: its plain value types, and a stub of the bridge the chat reads.
{ awk '/^import Foundation/{p=1} /^final class ZoomChatBridge/{exit} p' App/Zoom/ZoomChatBridge.swift | grep -v '^import ZoomSDK' | sed '$d'
  cat <<'SWIFT'
@MainActor
final class ZoomChatBridge: NSObject, ObservableObject {
    let composer = ChatComposerState()
    @Published var messages: [ChatMessage] = []
    @Published var lastError: String?
    var fileTransferEnabled = true
    func send(_ text: String, replyingTo: ChatMessage?, privatelyTo: UInt32) {}
    func sendFile(_ url: URL) {}
    func accept(_ message: ChatMessage) {}
    func declineFile(_ message: ChatMessage) {}
}
SWIFT
} > "$STAGE/ChatBridgeStub.swift"
# The chat window's view, without the window controller (it needs the app's panels).
awk '/^\/\/\/ Owns the single floating chat window/{skip=1} /^private extension ChatMessage/{skip=0} !skip' App/UI/ChatWindow.swift > "$STAGE/ChatWindow.swift"
printf 'import SwiftUI\nfinal class ParticipantAvatarStore: ObservableObject { static let shared = ParticipantAvatarStore(); var revision = 0; func image(for id: UInt32) -> NSImage? { nil } }\n' > "$STAGE/AvatarStub.swift"
printf 'import SwiftUI\nstruct MenuPopUpOverlay: View { let label: String; var below = false; let entries: () -> [MenuEntry]; var body: some View { Color.clear } }\n' > "$STAGE/PopStub.swift"
printf 'struct KeyCombo: Equatable {}\n' > "$STAGE/KeyStub.swift"
render panel-glass-render panel-glass-main.swift "$STAGE/Brand.swift" "$STAGE/ChatBridgeStub.swift" "$STAGE/ChatWindow.swift" \
  "$STAGE/AvatarStub.swift" "$STAGE/PopStub.swift" "$STAGE/KeyStub.swift" \
  App/UI/ChatMessageRow.swift App/UI/ChatMessageField.swift App/UI/ChatGrouping.swift App/UI/ParticipantAvatar.swift \
  App/UI/MeetingSidePanelSurface.swift App/UI/PanelTextSize.swift App/UI/PanelTextSizeRules.swift \
  App/UI/ParticipantConsole/MeetingPeopleView.swift App/UI/ParticipantConsole/ParticipantActionRules.swift \
  App/UI/MeetingMenuSpec.swift App/UI/MeetingTheme.swift App/UI/VisibilitySymbols.swift \
  App/UI/PresentMenuSpec.swift $HOME_RULES_FILES App/UI/ParticipantConsole/WaitingRoomSection.swift App/UI/ParticipantConsole/WaitingAdmitRules.swift App/Zoom/MeetingRoomLedgers.swift App/Zoom/MeetingShareRules.swift App/Stage/CameraState.swift
finish
