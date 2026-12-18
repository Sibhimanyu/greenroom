//
//  CoordinatorController+OwnSlides.swift
//  Greenroom
//
//  Stage S15: the screen source (the presenter's screen or one of the host's own slides). ONE entry point
//  (`applyOwnSlide`): the source goes into the screen slot through `PresentationFeed.setOwnSlide` (the same slot the
//  presenter's slides fill, so every layout's screen box in the recording, the console's program and the Projector all
//  draw it). It never touches the layout: layouts are their own row and their own choice (S15.8).
//
import Foundation

extension CoordinatorController {

    /// Puts the slide on air (or takes it off): the picture, the share, the director's look.
    func applyOwnSlide() {
        let slides = OwnSlides.shared
        PresentationFeed.shared.setOwnSlide(slides.onAirImage)
        // S15.10: the presenter's page shows the same slide (full screen), told over the local data channel.
        HostSlideMirror.shared.set(id: slides.onAir?.id, image: slides.onAirImage)
        if slides.onAir != nil, shareTarget.kind != .presentation,
           let next = SharePopoutRules.applying(.presentation, to: shareTarget) {
            shareTarget = next
        }
    }

    /// A presenter card (`presenter`, `presenter2` ...) puts that presenter on air first (the hot switch, stage-webrtc S28), then the
    /// presenter's screen is the source; a slide card puts the slide on air.
    func pickOwnSlide(_ id: String) {
        if let slot = HotSwitchRules.slot(role: id) { PresenterRTC.shared.putOnAir(slot) }
        OwnSlides.shared.pick(id); applyOwnSlide()
    }
    func removeOwnSlide(_ id: String) { OwnSlides.shared.remove(id); applyOwnSlide() }

    /// The presenter's screen was chosen as the source: the own slide comes off air.
    func clearOwnSlide() {
        guard OwnSlides.shared.onAir != nil else { return }
        OwnSlides.shared.clearOnAir()
        applyOwnSlide()
    }
}
