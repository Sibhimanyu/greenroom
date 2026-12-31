//
//  RoomLaptopOut.swift
//  Greenroom Rooms
//
//  What `LiveAudiencePicture` tells the sender of the audience screen\u{2019}s picture to a presenter\u{2019}s laptop
//  (`RoomLaptopFeed`), the reactions its page draws, and the card\u{2019}s live view while no display of this Mac has the
//  screen.
//

import AppKit
import CoreImage
import CoreVideo

@MainActor final class RoomLaptopOut {
    private let coordinator: CoordinatorController
    /// nil: no laptop\u{2019}s page is sent the picture.
    var take: RoomLaptopTake?
    var ownParts = RoomFloatParts()
    private var parts = RoomFloatParts()
    private var page = DirectorRules.programSize
    private var said: Set<String> = []
    private weak var program: ProgramCompositor?
    private var timer: Timer?
    private var pool: StageBufferPool?
    private let context = CIContext(options: [.cacheIntermediates: false])

    init(coordinator: CoordinatorController) { self.coordinator = coordinator }

    private func sources(_ program: ProgramCompositor?) -> RoomLaptopSources {
        RoomLaptopSources(screen: { [weak program] in program?.projectorScreen() },
                          people: { [weak program] in program?.newestPeopleFrames() ?? [:] },
                          second: { [weak program] in program?.newestSecondCamera() })
    }

    /// A page of parts changed, glided or not.
    func update(_ content: RoomAudienceFeed.Content, onlyScreen: Bool) {
        guard let take else { return }
        RoomLaptopFeed.shared.show(content, onlyScreen: onlyScreen, yours: take.yours, sources: sources(coordinator.program))
    }

    /// Each time the room is drawn. `content` nil: a layout of the room\u{2019}s own, which the program draws.
    func show(_ content: RoomAudienceFeed.Content?, parts: RoomFloatParts, page: CGSize, onlyScreen: Bool, preview: Bool) {
        guard let take else { return end() }
        self.parts = content == nil ? ownParts : parts
        self.page = page
        if let content {
            program?.setRoomLaptopTake(nil); program = nil
            update(content, onlyScreen: onlyScreen)
        } else {
            program = coordinator.program
            RoomLaptopFeed.shared.showOwn(yours: take.yours, sources: sources(program))
            program?.setRoomLaptopTake { RoomLaptopFeed.shared.offer($0, on: $1, full: $2, draw: $3) }
        }
        look(preview)
    }

    func end() {
        take = nil; said = []
        timer?.invalidate(); timer = nil
        program?.setRoomLaptopTake(nil); program = nil
        RoomLaptopFeed.shared.clear()
    }

    /// The reactions not yet told to that page.
    func rise(_ floats: RoomFloats) {
        guard let take else { return }
        let new = floats.risen.filter { !said.contains($0.id) }
        said = Set(floats.risen.map(\.id))
        let still = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        guard let words = RoomLaptopFloats.words(new, at: ProcessInfo.processInfo.systemUptime, page: page,
                                                 parts: parts, still: still) else { return }
        PresenterRTC.shared.sendLaptop(slot: take.slot, words)
    }

    /// The card\u{2019}s live view: with no display of this Mac drawing the screen, a few pictures a second are made for it.
    private func look(_ wanted: Bool) {
        guard wanted else { timer?.invalidate(); timer = nil; return }
        guard timer == nil else { return }
        timer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.preview() }
        }
    }

    private func preview() {
        guard let content = RoomAudienceFeed.shared.content else { return }
        let size = content.size
        if pool?.size != size { pool = StageBufferPool(size: size) }
        guard let buffer = pool?.make() else { return }
        let program = coordinator.program
        var held: [UInt32: (time: Int64, picture: CIImage)] = [:]
        let filled = ProjectorRenderer.withGuests(content, frames: program?.newestPeopleFrames() ?? [:], held: &held) {
            program?.newestSecondCamera()
        }
        let image = RoomAudienceFeed.compose(filled, screen: content.wantsScreen ? program?.projectorScreen() : nil,
                                             me: content.ownCamera?())
        context.render(image, to: buffer, bounds: CGRect(origin: .zero, size: size),
                       colorSpace: CGColorSpace(name: CGColorSpace.sRGB))
        RoomAudienceFeed.shared.drew(buffer)
    }
}
