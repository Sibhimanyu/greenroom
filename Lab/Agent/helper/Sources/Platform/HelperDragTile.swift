//
//  HelperDragTile.swift
//
//  The small card beside System Settings (the Rectangle / BetterTouchTool pattern): the helper's own app, to drag into
//  the Accessibility, Screen Recording or Input Monitoring list, which adds it. Dark like the other tester cards, in a
//  panel that never takes focus. The drag is AppKit's: a file URL of the .app, which is what those lists accept.
//
import AppKit
import SwiftUI

struct DragTileView: View {
    static let width: CGFloat = 264

    var app: URL

    private typealias P = CardRules.Palette

    var body: some View {
        VStack(spacing: 16) {
            DraggableAppIcon(app: app)
                .frame(width: 72, height: 72)
                .padding(12)
                .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(Color.white.opacity(P.ringTrackAlpha), style: StrokeStyle(lineWidth: 1, dash: [4, 4])))
                .accessibilityLabel("Greenroom Lab Helper. Drag into the list in System Settings.")
            Text(DragTileRules.line)
                .font(.system(size: 13, weight: .medium)).foregroundStyle(.primary).multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            VStack(spacing: 8) {
                Text(DragTileRules.location(of: app))
                    .font(.system(size: 11)).foregroundStyle(.secondary).multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                Button(DragTileRules.showInFinder) { NSWorkspace.shared.activateFileViewerSelecting([app]) }
                    .buttonStyle(SetupButton(large: true))
            }
        }
        .padding(24)
        .frame(width: Self.width)
        .background(Color(nsColor: .windowBackgroundColor))
        .environment(\.colorScheme, .dark)
    }
}

private struct DraggableAppIcon: NSViewRepresentable {
    var app: URL

    func makeNSView(context: Context) -> AppIconDragView { AppIconDragView(app: app) }
    func updateNSView(_ view: AppIconDragView, context: Context) {}
}

final class AppIconDragView: NSImageView, NSDraggingSource {
    private let app: URL

    init(app: URL) {
        self.app = app
        super.init(frame: .zero)
        image = NSWorkspace.shared.icon(forFile: app.path)
        image?.size = CGSize(width: 72, height: 72)
        imageScaling = .scaleProportionallyUpOrDown
        isEditable = false
        setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        setContentCompressionResistancePriority(.defaultLow, for: .vertical)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    // The panel is never the key window, so the first click has to count; and it must not move the panel.
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }
    override func mouseDown(with event: NSEvent) {}
    override func resetCursorRects() { addCursorRect(bounds, cursor: .openHand) }

    override func mouseDragged(with event: NSEvent) {
        let item = NSDraggingItem(pasteboardWriter: app as NSURL)
        item.setDraggingFrame(bounds, contents: image)
        beginDraggingSession(with: [item], event: event, source: self)
    }

    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation { [.copy, .link, .generic] }
}
