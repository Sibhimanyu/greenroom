//
//  LiveAudiencePicture+Put.swift
//  Greenroom Rooms
//
//  The page as it goes out: a layout of the room\u{2019}s own, or the chosen parts with their live places.
//

import AppKit
import CoreImage
import CoreVideo

extension LiveAudiencePicture {
    /// A layout of the room\u{2019}s own: the program draws it, over the whole page.
    func put(_ layout: RoomOwnLayout, page: AudienceScreenContent) {
        stopGlide(); chatArrives.clear()
        drawn = nil; under = nil; over = nil
        let whole = CGRect(origin: .zero, size: page.page)
        let edge = NSColor(page.edge).cgColor
        if !isNext { RoomScreen.setEdge(edge) }
        let people = layout.parts.contains { [.talking, .next, .everyone].contains($0.known) }
        ownPeople = people
        askForPeople(people)
        let made = RoomAudienceFeed.Content(
            key: "own:\(layout.id)", under: CIImage(color: CIColor(cgColor: edge)).cropped(to: whole),
            slots: [.init(rect: whole, source: .own, square: true)], size: page.page)
        var parts = RoomFloatParts()
        for part in layout.parts {
            let r = CGRect(x: part.rect.x * page.page.width, y: part.rect.y * page.page.height,
                           width: part.rect.w * page.page.width, height: part.rect.h * page.page.height)
            switch part.known {
            case .list, .chat, .question, .code: parts.words.append(r)
            case .screen, .picture: parts.content.append(r)
            case .me, .second, .talking, .next, .everyone: parts.cameras.append(r)
            case nil: continue
            }
        }
        if let next { return next(made) }
        ownContent = (made, parts)
        RoomAudienceFeed.shared.content = withFloats(made, parts)
        laptopOut.ownParts = parts
    }

    /// The page and its live places, as it is now.
    func put() {
        guard let page = drawn, var under else { return }
        let places = page.places
        var over = over
        var e: CGFloat = 1
        if let glide {
            let t = min(1, Date().timeIntervalSince(glide.started) / glide.time)
            e = t * t * (3 - 2 * t)   // eases in and out, no bounce
            under = glide.under.applyingFilter("CIDissolveTransition", parameters: [
                kCIInputTargetImageKey: under, kCIInputTimeKey: e]).cropped(to: under.extent)
            over = over?.applyingFilter("CIColorMatrix", parameters: ["inputAVector": CIVector(x: 0, y: 0, z: 0, w: e)])
            if t >= 1 { stopGlide() }
        }
        let from = glide?.from
        under = chatArrives.over(under, page: page, alpha: from.map { $0.places.chat == places.chat ? 1 : e } ?? 1)
        let before = from?.places
        var slots: [RoomAudienceFeed.Slot] = []
        // A place, on its way from where it was; a new one fades in. The page is laid out from the top; the
        // picture's pixels count from the bottom.
        func slot(_ to: CGRect, from old: CGRect?, _ source: RoomAudienceFeed.Slot.Source, square: Bool = false) {
            var r = to
            if let old, e < 1 {
                r = CGRect(x: old.minX + (to.minX - old.minX) * e, y: old.minY + (to.minY - old.minY) * e,
                           width: old.width + (to.width - old.width) * e, height: old.height + (to.height - old.height) * e)
            }
            slots.append(RoomAudienceFeed.Slot(rect: CGRect(x: r.minX, y: page.page.height - r.maxY, width: r.width, height: r.height),
                                               source: source, square: square, alpha: old == nil && from != nil ? e : 1))
        }
        if let rect = places.screen, !page.empty.contains(.sharedScreen) {
            // One source for a whole picture: the recording\u{2019}s, or the room\u{2019}s own.
            if !page.parts.isDisjoint(with: [.recording, .room]) {
                slot(rect, from: before?.screen, .recording, square: page.parts == [.recording] || page.parts == [.room])
            } else if page.parts.contains(.sharedScreen) {
                // Over its placeholder: it fades in.
                slot(rect, from: from?.empty.contains(.sharedScreen) == true ? nil : before?.screen, .screen)
            }
        }
        // Night 6, 5: call and direct guests alike.
        let number = { [coordinator] (id: String) in RoomPeopleScreenContent.pictureID(id, direct: coordinator.oneLinkID) }
        for (person, rect) in zip(page.people, places.people) where person.hasCamera {
            let old = from.flatMap { was in zip(was.people, was.places.people).first { $0.0.id == person.id }?.1 }
            if person.id == "you" { slot(rect, from: old, .me) }
            else if let id = number(person.id) { slot(rect, from: old, .person(id)) }
        }
        // A move is glided here; with Reduce Motion it is part of the key, so the feed cross-fades it.
        var key = "room"
        if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            key += "|\(page.parts.map(\.rawValue).sorted())|\(page.questionTakesPage)|\(places)"
        }
        let whole: () -> CVPixelBuffer? = page.parts.contains(.room)
            ? { [weak tap = roomTap] in tap?.newest } : { [weak tap = recordingTap] in tap?.newest }
        if !isNext { RoomScreen.setEdge(NSColor(page.edge).cgColor) }
        ownContent = nil
        var made = RoomAudienceFeed.Content(key: key, under: under, slots: slots, over: over,
                                                                  size: page.page, glides: glide != nil,
                                                                  ownCamera: { [weak stage = coordinator.stage] in
                                                                      stage?.latestCamera(slot: 0)
                                                                  },
                                                                  recording: whole)
        made.screenStandIn = standIn(page, places.screen)
        if let next { return next(made) }
        self.made = made
        RoomAudienceFeed.shared.content = withFloats(made, RoomAudienceRising.parts(page, program: coordinator.program))
        laptopOut.update(made, onlyScreen: page.parts == [.sharedScreen])
    }
}
