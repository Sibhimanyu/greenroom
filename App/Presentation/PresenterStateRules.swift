import Foundation

/// The presenter's state, decided in one place (docs/specs/stage-webrtc.md, W-state). Two truths exist: the link
/// (`StageHostLink.State`: is the page connected?) and the feed (`PresentationFeed.Status`: what was shown?). Every
/// surface (console card, Presenter chip, panel line, room card) reads the answer from here.
enum PresenterStateRules {
    /// - Parameters:
    ///   - link: the connection.
    ///   - feed: the feed's phase.
    ///   - everShown: slides, video or a stop were shown since the session began.
    static func state(link: StageHostLink.State, feed: PresentationRules.Phase, everShown: Bool) -> PresentationRules.Phase {
        let linkUp = link == .connected, linkComing = link == .connecting
        switch feed {
        case .slides, .streaming:
            if linkUp { return feed }
            return linkComing ? .reconnecting : .disconnected
        case .stopped:
            return linkUp || linkComing ? .stopped : .disconnected
        case .waiting, .disconnected, .connected, .reconnecting:
            if linkUp { return .connected }
            if linkComing { return everShown || feed == .disconnected ? .reconnecting : .waiting }
            return everShown || feed == .disconnected ? .disconnected : .waiting
        }
    }
}
