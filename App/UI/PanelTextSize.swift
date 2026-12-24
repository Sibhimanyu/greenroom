//
//  PanelTextSize.swift
//  Greenroom
//
//  Bigger and smaller text in the reading panels (side-panels R12). A panel's root view takes `.panelTextSize(.chat)`; inside
//  it, `.panelFont` and `.panelFrame` follow the size. The root also puts a marker view in its window, which is how a key
//  finds its panel: the same code works in the Meeting window's side column, a popped-out window and a window of its own.
//
import AppKit
import SwiftUI

private struct PanelTextScaleKey: EnvironmentKey { static let defaultValue: CGFloat = 1 }
extension EnvironmentValues {
    var panelTextScale: CGFloat {
        get { self[PanelTextScaleKey.self] }
        set { self[PanelTextScaleKey.self] = newValue }
    }
}

@MainActor
final class PanelTextSizeStore: ObservableObject {
    static let shared = PanelTextSizeStore()
    @Published private var scales: [PanelTextKind: Double] = [:]
    private let markers = NSHashTable<PanelTextMarker.Marker>.weakObjects()
    private var monitor: Any?

    private init() {
        for kind in PanelTextKind.allCases {
            scales[kind] = PanelTextSizeRules.restored(UserDefaults.standard.double(forKey: kind.defaultsKey))
        }
    }

    func scale(_ kind: PanelTextKind) -> Double { scales[kind] ?? PanelTextSizeRules.normal }

    func change(_ kind: PanelTextKind, _ change: PanelTextSizeRules.Change) {
        let next = PanelTextSizeRules.apply(change, to: scale(kind))
        guard next != scale(kind) else { return }
        scales[kind] = next
        UserDefaults.standard.set(next, forKey: kind.defaultsKey)
    }

    fileprivate func add(_ marker: PanelTextMarker.Marker) {
        markers.add(marker)
        guard monitor == nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            let flags = event.modifierFlags
            guard let change = PanelTextSizeRules.change(characters: event.charactersIgnoringModifiers, command: flags.contains(.command),
                                                         control: flags.contains(.control), option: flags.contains(.option)) else { return event }
            let taken = MainActor.assumeIsolated { () -> Bool in
                guard let window = event.window, let kind = PanelTextSizeStore.shared.panel(in: window) else { return false }
                PanelTextSizeStore.shared.change(kind, change)
                return true
            }
            return taken ? nil : event
        }
    }

    /// The panel showing in `window`; with more than one, the one under the pointer.
    private func panel(in window: NSWindow) -> PanelTextKind? {
        let showing = markers.allObjects.filter { $0.window === window && !$0.isHiddenOrHasHiddenAncestor && !$0.bounds.isEmpty }
        let pointer = window.mouseLocationOutsideOfEventStream
        return (showing.first { $0.convert($0.bounds, to: nil).contains(pointer) } ?? showing.first)?.kind
    }
}

private struct PanelTextMarker: NSViewRepresentable {
    let kind: PanelTextKind

    final class Marker: NSView {
        var kind = PanelTextKind.chat
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }

    func makeNSView(context: Context) -> Marker {
        let marker = Marker()
        marker.kind = kind
        PanelTextSizeStore.shared.add(marker)
        return marker
    }

    func updateNSView(_ marker: Marker, context: Context) { marker.kind = kind }
}

private struct PanelTextSize: ViewModifier {
    let kind: PanelTextKind
    @ObservedObject private var store = PanelTextSizeStore.shared
    func body(content: Content) -> some View {
        content
            .environment(\.panelTextScale, store.scale(kind))
            .background(PanelTextMarker(kind: kind))
    }
}

private struct PanelFont: ViewModifier {
    let size: CGFloat
    let weight: Font.Weight
    let design: Font.Design
    @Environment(\.panelTextScale) private var scale
    func body(content: Content) -> some View { content.font(.system(size: size * scale, weight: weight, design: design)) }
}

private struct PanelFrame: ViewModifier {
    let width: CGFloat?
    let height: CGFloat?
    @Environment(\.panelTextScale) private var scale
    func body(content: Content) -> some View { content.frame(width: width.map { $0 * scale }, height: height.map { $0 * scale }) }
}

extension View {
    /// This view is a reading panel: Command-plus, Command-minus and Command-0 size its text.
    func panelTextSize(_ kind: PanelTextKind) -> some View { modifier(PanelTextSize(kind: kind)) }
    /// The system font at `size`, times the panel's text size (1 outside a panel).
    func panelFont(_ size: CGFloat, weight: Font.Weight = .regular, design: Font.Design = .default) -> some View {
        modifier(PanelFont(size: size, weight: weight, design: design))
    }
    /// A fixed size that holds text, times the panel's text size.
    func panelFrame(width: CGFloat? = nil, height: CGFloat? = nil) -> some View { modifier(PanelFrame(width: width, height: height)) }
}
