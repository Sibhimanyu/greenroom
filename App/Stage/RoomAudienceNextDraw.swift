//
//  RoomAudienceNextDraw.swift
//  Greenroom Rooms
//
//  The audience screen's Next, for a layout of the room's own: drawn as that screen would draw it (`RoomAudienceView`,
//  placeholders and all), small and at most 10 a second, only while somebody looks. Never the screen's, never recorded.
//  `ProgramCompositor` owns one: its render queue draws, any thread says what is wanted.
//

import CoreImage
import CoreMedia
import CoreVideo

final class RoomAudienceNextDraw {
    /// What the screen would be given for it. `chat`: the lines that may be on that screen.
    struct Wanted {
        var layout: RoomOwnLayout
        var chat: [RoomChatLine]?
        var join: StageCards.Join?
        var roomName: String
        var page: CGSize
    }

    let sinks = StageSinkList()
    static let framesPerSecond = ProgramCompositor.nextFramesPerSecond

    private let lock = NSLock()
    private var held: Wanted?
    private var shown: RoomShowing?
    private var made = 0
    // The render queue's own.
    private var view = RoomAudienceView(keepsPlaces: true)
    private var drawingID: String?
    private var last: TimeInterval = 0
    private let drawing = ShotDrawing()
    private var pool: (size: CGSize, pool: StageBufferPool?) = (.zero, nil)
    private let panels = RoomPanelFeed(faces: true)

    var wanted: Wanted? { lock.withLock { held } }
    /// Who is in the picture, for the people's video.
    var picture: RoomShowing? { lock.withLock { held == nil ? nil : shown } }
    var drawn: Int { lock.withLock { made } }

    func set(_ wanted: Wanted?) {
        lock.withLock {
            held = wanted
            if wanted == nil { shown = nil }
        }
        if wanted == nil { panels.clear() }
    }

    /// `page`: its shape, drawn at Next's size and no larger.
    static func size(of page: CGSize) -> CGSize {
        let k = min(ProgramCompositor.nextSize.width / page.width, ProgramCompositor.nextSize.height / page.height)
        return CGSize(width: (page.width * k / 2).rounded() * 2, height: (page.height * k / 2).rounded() * 2)
    }

    /// `words`: the room's chat, question, colours and people, as the screen's own cards have them.
    func draw(_ live: RoomAuto.Inputs, sources: DirectorSources, inputs: ShotDrawing.Inputs, now: TimeInterval, time: CMTime,
              words: (chat: [RoomChatLine], question: RoomPanelQuestion?, colours: RoomPersonColours, people: [RoomPanelPerson]),
              context: CIContext, colorSpace: CGColorSpace) {
        guard let want = wanted, !sinks.isEmpty else { return }
        // A little under the interval: a tick that is a hair early is not skipped.
        guard now - last >= 0.95 / Self.framesPerSecond else { return }
        last = now
        if drawingID != want.layout.id {
            drawingID = want.layout.id
            view = RoomAudienceView(keepsPlaces: true)
            panels.clear()
        }
        let chat = want.chat ?? words.chat
        panels.set(chat: chat, question: words.question, colours: words.colours, join: want.join)
        panels.set(people: words.people)
        panels.set(onSand: RoomGround(word: want.layout.ground) == .sand)
        var filled: Set<RoomLayoutRole> = []
        var colours = RoomPersonColours()
        if !RoomPanelFeed.open(chat, host: "", colours: &colours).isEmpty { filled.insert(.chat) }
        if words.question?.text.isEmpty == false { filled.insert(.question) }
        if want.join != nil { filled.insert(.code) }
        if !words.people.isEmpty { filled.insert(.list) }
        guard let step = view.step(want.layout, live, sources, on: want.page, background: ShotStandard.background, now: now,
                                   filled: filled) else { return }
        lock.withLock { shown = step.picture }
        var drawn = inputs
        drawn.canvas = want.page
        drawn.roomName = want.roomName
        drawn.panels = { [panels] in panels.image($0, size: $1, host: $2) }
        let size = Self.size(of: want.page)
        if pool.size != size { pool = (size, StageBufferPool(size: size)) }
        guard let own = pool.pool?.make() else { return }
        let scale = size.width / want.page.width
        let image = drawing.picture(of: step.shot, drawn).transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        context.render(image, to: own, bounds: CGRect(origin: .zero, size: size), colorSpace: colorSpace)
        PictureKit.saysItsColours(own, true)
        lock.withLock { made += 1 }
        sinks.deliver(own, at: time)
    }
}
