//
//  RoomLiveBox.swift
//  Greenroom Rooms
//
//  The box at the foot of the live page: the microphone, the words, and Return to send when typing.
//

import SwiftUI

struct RoomLiveBox: View {
    @ObservedObject var model: RoomLiveModel
    let width: CGFloat
    var allWords: () -> Void = {}
    var focus: FocusState<Bool>.Binding

    static let height: CGFloat = 96, inset: CGFloat = 20, mic: CGFloat = 56

    /// Where the words begin, from the box\u{2019}s left, and how wide they are.
    static func words(_ width: CGFloat, microphone: Bool) -> (x: CGFloat, width: CGFloat) {
        let x = inset + (microphone ? mic + inset : 0)
        return (x, max(100, width - x - 112))
    }

    var body: some View {
        let microphone = model.hearing != .none
        let words = Self.words(width, microphone: microphone)
        HStack(spacing: Self.inset) {
            if microphone { micButton }
            text.frame(width: words.width, alignment: .leading)
            Spacer(minLength: 0)
            HStack(spacing: 0) {
                if model.state.canUndo { small("arrow.uturn.backward", "Undo", model.undo) }
                if model.somethingSaid { small("text.alignleft", "All the words", allWords) }
            }
        }
        .padding(.leading, Self.inset)
        .padding(.trailing, RoomsSpace.x3)
        .frame(width: width, height: Self.height)
        .background(Brand.surface, in: RoundedRectangle(cornerRadius: RoomsCorner.panel, style: .continuous))
        .shadow(color: Brand.shadow.opacity(0.55), radius: 26, y: 14)
    }

    private var micButton: some View {
        let on = model.listening
        return Button(action: model.talk) {
            ZStack {
                if on {
                    Circle().fill(Brand.live.opacity(0.2))
                        .frame(width: Self.mic + 16 + 14 * model.level, height: Self.mic + 16 + 14 * model.level)
                }
                Circle().fill(on ? Brand.live : Brand.act)
                if case .downloading(let done) = model.hearing {
                    Circle().trim(from: 0, to: max(0.04, done)).stroke(Brand.live, lineWidth: 3)
                        .rotationEffect(.degrees(-90)).padding(5)
                }
                Image(systemName: model.hearing == .download ? "arrow.down" : "mic.fill")
                    .font(.system(size: 22, weight: .semibold)).foregroundStyle(Brand.onAct)
            }
            .frame(width: Self.mic, height: Self.mic)
        }
        .buttonStyle(.plain)
        .roomsTip(model.hearing == .download ? "Download speech for your language" : on ? "Stop listening" : "Talk")
        .accessibilityLabel(on ? "Listening" : model.hearing == .download ? "Download speech" : "Microphone")
        .accessibilityAddTraits(on ? [.isButton, .isSelected] : .isButton)
    }

    private func small(_ icon: String, _ name: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon).font(.system(size: 16, weight: .medium)).foregroundStyle(Brand.muted)
                .frame(width: 40, height: 40)
        }
        .buttonStyle(RoomsHoverStyle(corner: 20))
        .roomsTip(name)
        .accessibilityLabel(name)
    }

    private var context: RoomNudgeContext {
        RoomNudgeContext(screens: model.state.screens, lastScreens: model.state.lastScreens)
    }

    @ViewBuilder private var text: some View {
        let line = RoomsTextSize.input.rawValue * 1.3
        if model.listening {
            Group {
                if model.settled.isEmpty && model.pending.isEmpty {
                    Text("Listening\u{2026}").foregroundStyle(Brand.placeholder)
                } else {
                    Text(RoomLiveWords.styled(settled: model.settled, pending: model.pending, context: context,
                                              understood: model.understood))
                }
            }
            .font(.rooms(.input, .semibold))
            .fixedSize(horizontal: false, vertical: true)
            // Older words scroll away: the last two lines stay.
            .frame(maxWidth: .infinity, maxHeight: 2 * line + 4, alignment: .bottomLeading)
            .clipped()
        } else {
            VStack(alignment: .leading, spacing: 2) {
                if !model.settled.isEmpty {
                    Text(RoomLiveWords.styled(settled: model.settled, pending: "", context: context,
                                              understood: model.understood))
                        .font(.rooms(.input, .semibold)).lineLimit(1).truncationMode(.head)
                }
                TextField("", text: Binding(get: { model.typed }, set: model.type),
                          prompt: Text(model.settled.isEmpty ? "I teach on Thursdays, with a big screen at the front\u{2026}"
                                       : "Anything else?").foregroundColor(Brand.placeholder))
                    .textFieldStyle(.plain)
                    .font(.rooms(.input, .semibold))
                    .focused(focus)
                    .onSubmit { model.submit(); focus.wrappedValue = true }
                    .accessibilityLabel("Describe your room")
            }
        }
    }
}
