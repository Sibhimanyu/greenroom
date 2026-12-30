//
//  RoomLiveStage.swift
//  Greenroom Rooms
//
//  The room as it is so far: each screen where `RoomLiveScene` has it now, with its parts and its name. All of it is
//  drawn on one canvas, so a frame of movement lays nothing out and nothing snaps to a whole point on its way. What
//  is pressed and read out stands over it at each screen\u{2019}s resting place. Nothing here animates by itself.
//

import SwiftUI

struct RoomLiveStage: View {
    @ObservedObject var motion: RoomLiveMotion
    let state: RoomSpokenDraft.State
    /// What your screens are called.
    var titles: [RoomLiveScreen: String] = [:]
    var press: (RoomLiveScreen) -> Void = { _ in }
    var point: (RoomLiveSpot?) -> Void = { _ in }

    private var chosen: String {
        state.now.said.contains(.background)
            ? state.now.room.setup?.background.map(RoomSetupRules.backgroundChosen) ?? "normal" : "normal"
    }

    var body: some View {
        ZStack(alignment: .topLeading) {
            Canvas { context, _ in
                for card in motion.scene.stacked { draw(card, &context) }
            } symbols: {
                if chosen != "normal" && chosen != "blur" {
                    RoomsBackgroundDrawing(id: chosen).frame(width: 320, height: 180).tag(Self.backdrop)
                }
            }
            .accessibilityHidden(true)
            ForEach(motion.scene.cards.filter { !$0.leaving }, id: \.screen) { card in touch(card) }
        }
    }

    private static let backdrop = "backdrop"

    // MARK: Presses

    private func touch(_ card: RoomLiveScene.Card) -> some View {
        let rect = card.box.target
        let picture = RoomLiveScene.Card.picture(CGRect(origin: .zero, size: rect.size))
        return Color.clear
            .frame(width: rect.width, height: rect.height)
            .contentShape(Rectangle())
            .onTapGesture { press(card.screen) }
            .onContinuousHover { phase in
                guard case .active(let at) = phase, picture.width > 0 else { return }
                let unit = CGPoint(x: (at.x - picture.minX) / picture.width, y: (at.y - picture.minY) / picture.height)
                if let part = card.parts.last(where: { !$0.leaving && $0.box.target.contains(unit) }) {
                    point(RoomLiveSpot(screen: card.screen, role: part.role))
                }
            }
            .accessibilityElement()
            .accessibilityLabel("\(title(card.screen)): \(line(card.screen))")
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { press(card.screen) }
            .position(x: rect.midX, y: rect.midY)
    }

    private func title(_ screen: RoomLiveScreen) -> String { titles[screen] ?? screen.title }

    private func line(_ screen: RoomLiveScreen) -> String {
        RoomLiveWords.line(screen, parts: motion.shown[screen] ?? [], all: motion.shown)
    }

    // MARK: Drawing

    private func rounded(_ rect: CGRect, _ radius: CGFloat) -> Path {
        Path(roundedRect: rect, cornerRadius: max(0, radius), style: .continuous)
    }

    private func draw(_ card: RoomLiveScene.Card, _ context: inout GraphicsContext) {
        guard card.wait <= 0, card.opacity > 0.001 else { return }
        let rect = card.rect
        let corner = min(22, rect.width * 0.036)
        var whole = context
        whole.opacity = card.opacity
        stand(card.screen, rect, &whole)
        // One sheet, so that a card fading in or out never shows one of its parts through another.
        whole.drawLayer { layer in
            var shadow = layer
            shadow.addFilter(.shadow(color: Brand.shadow.opacity(0.6), radius: 24, y: 14))
            shadow.fill(rounded(rect, corner), with: .color(Brand.surface))
            blank(card, RoomLiveScene.Card.picture(rect), &layer)
            for i in motion.scene.ghosts.indices where motion.scene.ghosts[i].screen == card.screen {
                let ghost = motion.scene.ghosts[i]
                var faded = layer
                faded.opacity = min(1, ghost.life / 0.25)
                faded.stroke(rounded(RoomLiveScene.Card.place(ghost.rect, in: rect), rect.width * 0.019),
                             with: .color(Brand.muted), style: StrokeStyle(lineWidth: 1.5, dash: [4, 3]))
            }
            for part in card.stacked { draw(part, on: rect, of: card.screen, &layer) }
        }
        let edge = min(max(card.edge.value, 0), 1)
        if edge > 0.01 {
            var lit = whole
            lit.opacity = card.opacity * edge
            lit.stroke(rounded(rect.insetBy(dx: -8, dy: -8), corner + 8), with: .color(Brand.live), lineWidth: 4)
        }
        caption(card, rect, &context)
    }

    /// What stands under the card: a stand for a screen, a foot for a laptop.
    private func stand(_ screen: RoomLiveScreen, _ rect: CGRect, _ context: inout GraphicsContext) {
        if screen == .audience || screen.isDisplay {
            context.fill(Path(CGRect(x: rect.midX - rect.width * 0.035, y: rect.maxY, width: rect.width * 0.07, height: 9)),
                         with: .color(Brand.quietDeep))
            let foot = CGRect(x: rect.midX - rect.width * 0.11, y: rect.maxY + 8.5, width: rect.width * 0.22, height: 5)
            context.fill(Path(roundedRect: foot, cornerRadius: 2.5), with: .color(Brand.quietDeep))
        } else if screen == .laptop {
            let foot = CGRect(x: rect.midX - rect.width * 0.55, y: rect.maxY, width: rect.width * 1.1, height: 10)
            context.fill(UnevenRoundedRectangle(bottomLeadingRadius: 8, bottomTrailingRadius: 8, style: .continuous).path(in: foot),
                         with: .color(Brand.quietDeep))
        }
    }

    /// A screen with nothing said on it yet, or a view that is your own. It goes as the first part comes.
    private func blank(_ card: RoomLiveScene.Card, _ inner: CGRect, _ context: inout GraphicsContext) {
        let covered = card.parts.map { min(max($0.appear.value, 0), 1) }.max() ?? 0
        guard covered < 0.99 else { return }
        var faded = context
        faded.opacity = 1 - covered
        let shape = rounded(inner, inner.width * 0.019)
        let name: String?
        if card.screen == .recording {
            faded.fill(shape, with: .color(Brand.stageDark))
            name = "Your view"
        } else {
            faded.fill(shape, with: .color(Brand.quiet))
            name = card.screen == .laptop ? "Slides" : nil
        }
        if let name {
            write(Text(name).font(.rooms(.small, .semibold)).foregroundColor(card.screen == .recording ? Brand.onAct : Brand.muted),
                  at: CGPoint(x: inner.midX, y: inner.midY), within: inner.width, &faded)
        }
    }

    static func fill(_ role: RoomLayoutRole) -> Color {
        switch role {
        case .screen: return Brand.act
        case .list, .chat: return Brand.honey
        case .me, .second: return Brand.sage
        case .everyone, .talking, .next: return Brand.terracotta
        case .question: return Brand.wheat
        case .code: return Brand.quietDeep
        case .picture: return Brand.oat
        }
    }

    private func draw(_ part: RoomLiveScene.Part, on card: CGRect, of screen: RoomLiveScreen, _ context: inout GraphicsContext) {
        let drawn = part.drawn
        guard part.wait <= 0, drawn.opacity > 0.001 else { return }
        let at = RoomLiveScene.Card.place(drawn.rect, in: card)
        guard at.width > 0.5, at.height > 0.5 else { return }
        let radius = card.width * 0.019
        let shape: Path
        switch part.shape {
        case .circle: shape = Capsule().path(in: at)
        case .rectangle: shape = Path(at)
        case .cutout:
            shape = UnevenRoundedRectangle(topLeadingRadius: at.width * 0.45, bottomLeadingRadius: radius,
                                           bottomTrailingRadius: radius, topTrailingRadius: at.width * 0.45).path(in: at)
        case .rounded: shape = rounded(at, radius)
        }
        var here = context
        here.opacity *= drawn.opacity
        here.fill(shape, with: .color(Self.fill(part.role)))
        let background = chosen
        let camera = part.role == .me && background != "normal"
        if camera && background != "blur", let picture = here.resolveSymbol(id: Self.backdrop), picture.size.height > 0 {
            var inside = here
            inside.clip(to: shape)
            let k = max(at.width / picture.size.width, at.height / picture.size.height)
            let size = CGSize(width: picture.size.width * k, height: picture.size.height * k)
            inside.draw(picture, in: CGRect(x: at.midX - size.width / 2, y: at.midY - size.height / 2,
                                            width: size.width, height: size.height))
        }
        if camera && background == "blur" {
            here.fill(shape, with: .linearGradient(Gradient(colors: [Brand.surface.opacity(0.55), .clear, Brand.surface.opacity(0.35)]),
                                                   startPoint: CGPoint(x: at.minX, y: at.minY), endPoint: CGPoint(x: at.maxX, y: at.maxY)))
        }
        write(Text(RoomSpokenDraft.partTitle(part.role, on: screen, among: motion.shown[screen] ?? [])).font(.rooms(.small, .semibold))
                .foregroundColor(part.role == .screen ? Brand.onAct : Brand.ink),
              at: CGPoint(x: at.midX, y: at.midY), within: at.width - 2 * RoomsSpace.x1,
              plate: camera && background != "blur", &here)
        let lift = min(max(part.lift.value, 0), 1)
        if lift > 0.01 {
            var outline = here
            outline.opacity *= lift
            outline.stroke(shape, with: .color(Brand.live), lineWidth: 3)
        }
    }

    /// One line about a middle, made smaller rather than cut where a part is narrow.
    private func write(_ text: Text, at middle: CGPoint, within width: CGFloat, plate: Bool = false,
                       _ context: inout GraphicsContext) {
        let line = context.resolve(text)
        let size = line.measure(in: CGSize(width: 2000, height: 100))
        let pad: CGFloat = plate ? 2 * RoomsSpace.x2 : 0
        let k = min(1, max(0.6, width / max(size.width + pad, 1)))
        var placed = context
        placed.translateBy(x: middle.x, y: middle.y)
        placed.scaleBy(x: k, y: k)
        if plate {
            let back = CGRect(x: -(size.width + pad) / 2, y: -size.height / 2, width: size.width + pad, height: size.height)
            placed.fill(Path(roundedRect: back, cornerRadius: size.height / 2), with: .color(Brand.surface))
        }
        placed.draw(line, at: .zero, anchor: .center)
    }

    /// The screen\u{2019}s name and what is on it, under it.
    private func caption(_ card: RoomLiveScene.Card, _ rect: CGRect, _ context: inout GraphicsContext) {
        let named = min(max(card.name.value, 0), 1) * card.opacity
        guard named > 0.001 else { return }
        var under = context
        under.opacity = named
        let title = under.resolve(Text(title(card.screen)).font(.rooms(.heading, .semibold)).foregroundColor(Brand.ink))
        let size = title.measure(in: CGSize(width: 2000, height: 100))
        let dot: CGFloat = card.screen == .recording ? 10 + RoomsSpace.x2 : 0
        let left = rect.midX - (size.width + dot) / 2, top = rect.maxY + 18
        if card.screen == .recording {
            under.fill(Path(ellipseIn: CGRect(x: left, y: top + size.height / 2 - 5, width: 10, height: 10)), with: .color(Brand.timeDot))
        }
        under.draw(title, at: CGPoint(x: left + dot, y: top), anchor: .topLeading)
        // Cut to the width the card will have, not the one it has on its way.
        let wide = card.box.target.width + RoomLiveLayout.gap - 8
        let words = under.resolve(Text(line(card.screen)).font(.rooms(.small)).foregroundColor(Brand.muted))
        let whole = words.measure(in: CGSize(width: 4000, height: 100))
        under.draw(words, in: CGRect(x: rect.midX - min(whole.width, wide) / 2, y: top + size.height + 2,
                                     width: min(whole.width, wide) + 1, height: whole.height))
    }
}

/// The screen\u{2019}s own clock, only while something moves: an idle page runs nothing.
struct RoomLiveTicker: NSViewRepresentable {
    let running: Bool
    let tick: (Double) -> Void

    final class Clock: NSView {
        var tick: (Double) -> Void = { _ in }
        private var link: CADisplayLink?
        private var last: CFTimeInterval = 0

        func run(_ on: Bool) {
            guard on != (link != nil) else { return }
            if on {
                last = 0
                let link = displayLink(target: self, selector: #selector(step))
                link.add(to: .main, forMode: .common)
                self.link = link
            } else {
                link?.invalidate()
                link = nil
            }
        }

        @objc private func step(_ link: CADisplayLink) {
            let dt = last == 0 ? link.duration : link.timestamp - last
            last = link.timestamp
            tick(min(dt, 1.0 / 20))
        }

        override func viewDidMoveToWindow() { if window == nil { run(false) } }
    }

    func makeNSView(context: Context) -> Clock { Clock() }
    func updateNSView(_ view: Clock, context: Context) { view.tick = tick; view.run(running) }
}
