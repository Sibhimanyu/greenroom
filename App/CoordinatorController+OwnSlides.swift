//
//  CoordinatorController+OwnSlides.swift
//  Greenroom
//
//  Stage S15: the host's own slides on air. ONE entry point (`applyOwnSlide`): the slide on air goes into the screen slot
//  through `PresentationFeed.setOwnSlide` (the same slot the presenter's slides fill, so the recording, the console's
//  program and the Projector all draw it through the existing share-box path), and the director is told whether the take
//  is the slide alone or the usual screen-and-camera layout.
//
import Foundation

extension CoordinatorController {

    /// Puts the slide on air (or takes it off): the picture, the share, the director's look.
    func applyOwnSlide() {
        let slides = OwnSlides.shared
        PresentationFeed.shared.setOwnSlide(slides.onAirImage)
        if slides.onAir != nil, shareTarget.kind != .presentation,
           let next = SharePopoutRules.applying(.presentation, to: shareTarget) {
            shareTarget = next
        }
        direct(.ownSlideAloneChanged(OwnSlideRules.drawsAlone(slides.onAir)))
        objectWillChange.send()
    }

    func pickOwnSlide(_ id: String) { OwnSlides.shared.pick(id); applyOwnSlide() }
    func toggleOwnSlideCamera() { OwnSlides.shared.toggleCamera(); applyOwnSlide() }
    func removeOwnSlide(_ id: String) { OwnSlides.shared.remove(id); applyOwnSlide() }

    /// Any other card (a layout, the presenter's slides) was chosen: the own slide comes off air.
    func clearOwnSlide() {
        guard OwnSlides.shared.onAir != nil else { return }
        OwnSlides.shared.clearOnAir()
        applyOwnSlide()
    }
}
