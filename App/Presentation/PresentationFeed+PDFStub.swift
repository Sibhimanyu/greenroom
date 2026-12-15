import Foundation

// TEMPORARY no-op stubs so the presenter-page branch (sibhimanyu/stage-web) builds alone. Signatures match the
// Mac-side branch's real ones. DELETE THIS FILE when the branches are joined.
extension PresentationFeed {
    func loadPDF(at url: URL) -> Bool { true }
    func goTo(slide index: Int) {}
    func slidePNG(index: Int, maxPixelWidth: Int) -> Data? { nil }
}
