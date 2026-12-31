//
//  RoomConfirmBar.swift
//  Greenroom Rooms
//
//  The question drawn in the row that was pressed (`Store/RoomConfirmRules.swift`): the words and the quiet press on
//  one side, the red press under the pointer with its red draining from right to left. `RoomConfirmRow` is the one
//  view of it; `roomConfirm` puts it over a toolbar or a header row, and takes everything else there away.
//

import AppKit
import SwiftUI

private struct RoomConfirmNowKey: EnvironmentKey { static let defaultValue: Date? = nil }

extension EnvironmentValues {
    /// A still picture\u{2019}s time, so the drain can be drawn part way.
    var roomConfirmNow: Date? {
        get { self[RoomConfirmNowKey.self] }
        set { self[RoomConfirmNowKey.self] = newValue }
    }
}

// MARK: The row

struct RoomConfirmRow: View {
    let asked: RoomConfirm
    let words: RoomConfirmWords
    /// What was pressed, along this row: the red one goes over it. Nil puts it last.
    var pressed: ClosedRange<CGFloat>? = nil
    /// The red one\u{2019}s height, no taller than the row.
    var tall: CGFloat = 40
    var onConfirm: () -> Void
    var onKeep: () -> Void

    @AccessibilityFocusState private var onKeepSpoken: Bool

    var body: some View {
        GeometryReader { space in
            let at = RoomConfirmRules.layout(width: Double(space.size.width), pressed: pressed.map {
                Double($0.lowerBound)...Double($0.upperBound)
            })
            let from = CGFloat(at.confirmFrom), to = CGFloat(at.confirmTo)
            let gap = RoomsSpace.x2
            // Clear of the pill\u{2019}s round end.
            let edge = RoomsSpace.x5
            let side = max(0, (at.wordsBefore ? from : space.size.width - to) - gap - edge)
            // Where the question has no room beside the quiet press, it stands across the red one.
            let other = max(0, (at.wordsBefore ? space.size.width - to : from) - gap - edge)
            let asks = RoomsMenuMeasure.text(words.title, .body, weight: 600)
            let apart = side - RoomsMenuMeasure.text(words.keep, .small, weight: 600) - 36 - RoomsSpace.x3 < asks
                && other >= asks
            ZStack(alignment: .leading) {
                HStack(spacing: RoomsSpace.x3) {
                    if apart {
                        keep.frame(maxWidth: .infinity, alignment: at.wordsBefore ? .trailing : .leading)
                    } else if at.wordsBefore {
                        said.frame(maxWidth: .infinity, alignment: .leading)
                        keep
                    } else {
                        keep
                        said.frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                .frame(width: side)
                .offset(x: at.wordsBefore ? edge : to + gap)
                if apart {
                    said.frame(width: other, alignment: at.wordsBefore ? .leading : .trailing)
                        .offset(x: at.wordsBefore ? to + gap : edge)
                }
                confirm(width: to - from, height: min(tall, space.size.height))
                    .offset(x: from)
            }
            .frame(width: space.size.width, height: space.size.height, alignment: .leading)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(words.title)
        .onAppear {
            // A menu open over the row would be something else to press.
            RoomsMenus.shared.close()
            onKeepSpoken = true
            NSAccessibility.post(element: NSApp as Any, notification: .announcementRequested, userInfo: [
                .announcement: words.spoken,
                .priority: NSAccessibilityPriorityLevel.high.rawValue,
            ])
        }
    }

    /// The most that fits: the question and what happens, the question alone, or nothing (it is still said).
    private var said: some View {
        ViewThatFits(in: .horizontal) {
            ForEach(words.details, id: \.self) { detail in
                VStack(alignment: .leading, spacing: 0) {
                    title
                    Text(detail).font(.rooms(.small)).foregroundStyle(Brand.muted).lineLimit(1).fixedSize()
                }
            }
            title
            Color.clear.frame(width: 0, height: 0)
        }
        .accessibilityElement(children: .combine)
    }

    private var title: some View {
        Text(words.title).font(.rooms(.body, .semibold)).foregroundStyle(Brand.ink).lineLimit(1).fixedSize()
    }

    private var keep: some View {
        QuietButton(words.keep, size: .small, action: onKeep)
            .fixedSize()
            .accessibilityFocused($onKeepSpoken)
    }

    private func confirm(width: CGFloat, height: CGFloat) -> some View {
        Button { if asked.takes(now: Date()) { onConfirm() } } label: {
            Text(words.confirm)
                .font(.rooms(.body, .semibold))
                .lineLimit(1)
                .foregroundStyle(Brand.onAct)
                .frame(width: width, height: height)
                .background { RoomConfirmDrain(asked: asked) }
                .clipShape(Capsule())
                .contentShape(Capsule())
        }
        // Not `.plain`: that would fade it under a sheet, and no style here makes Return press it.
        .buttonStyle(RoomsAsDrawnStyle())
        .accessibilityLabel("Confirm: \(words.confirm)")
    }
}

/// The deeper red over the paler one, leaving from the right.
private struct RoomConfirmDrain: View {
    let asked: RoomConfirm
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.roomConfirmNow) private var still

    var body: some View {
        if let still {
            fill(still)
        } else if reduceMotion {
            TimelineView(.periodic(from: asked.since, by: 1)) { fill($0.date) }
        } else {
            TimelineView(.animation) { fill($0.date) }
        }
    }

    private func fill(_ now: Date) -> some View {
        let left = RoomConfirmRules.drained(since: asked.since, wait: asked.wait, now: now, reduceMotion: reduceMotion)
        return GeometryReader { space in
            ZStack(alignment: .leading) {
                Brand.redDrained
                Brand.redFull.frame(width: space.size.width * CGFloat(left))
            }
        }
        .accessibilityHidden(true)
    }
}

// MARK: Over a row

/// Where the pressed buttons are along their row.
struct RoomConfirmSpots: PreferenceKey {
    static let space = "roomConfirm"
    static var defaultValue: [RoomConfirmKind: CGRect] = [:]
    static func reduce(value: inout [RoomConfirmKind: CGRect], nextValue: () -> [RoomConfirmKind: CGRect]) {
        value.merge(nextValue()) { first, _ in first }
    }
}

extension View {
    /// This button is the one that asks `kind`.
    func roomConfirmSpot(_ kind: RoomConfirmKind) -> some View {
        background(GeometryReader { place in
            Color.clear.preference(key: RoomConfirmSpots.self,
                                   value: [kind: place.frame(in: .named(RoomConfirmSpots.space))])
        })
    }

    /// While this row\u{2019}s question is up it is the whole row: same place, same size, and nothing else to press.
    /// `back`: the header\u{2019}s row, for Back. `frosted`: the bar over other apps.
    func roomConfirm(_ model: RoomModel, _ actions: RoomActions, back: Bool = false, frosted: Bool = false,
                     tall: CGFloat = 40) -> some View {
        modifier(RoomConfirmSurface(model: model, actions: actions, back: back, frosted: frosted, tall: tall))
    }
}

private struct RoomConfirmSurface: ViewModifier {
    let model: RoomModel
    let actions: RoomActions
    let back: Bool
    let frosted: Bool
    let tall: CGFloat
    @State private var spots: [RoomConfirmKind: CGRect] = [:]

    func body(content: Content) -> some View {
        let asked = model.confirmUp(back: back)
        content
            .coordinateSpace(name: RoomConfirmSpots.space)
            .onPreferenceChange(RoomConfirmSpots.self) { spots = $0 }
            .opacity(asked == nil ? 1 : 0)
            .allowsHitTesting(asked == nil)
            .disabled(asked != nil)
            .accessibilityHidden(asked != nil)
            .overlay {
                if let asked {
                    row(asked)
                }
            }
    }

    /// The header\u{2019}s row starts after the window\u{2019}s own three buttons.
    private var lead: CGFloat { back ? 82 : 0 }

    private func row(_ asked: RoomConfirm) -> some View {
        let spot = spots[asked.kind]
        return RoomConfirmRow(asked: asked, words: model.confirmWords(asked.kind),
                              pressed: spot.map { max(0, $0.minX - lead)...max(0, $0.maxX - lead) }, tall: tall,
                              onConfirm: asked.kind == .endRoom ? actions.confirmClose : actions.confirmStop,
                              onKeep: actions.cancelSheet)
            // The header\u{2019}s row has no pill of its own.
            .background {
                if back {
                    Capsule().fill(Brand.surface).shadow(color: Brand.shadow, radius: 16, y: 10)
                } else {
                    RoomsPillBacking(frosted: false)
                }
            }
            .background { RoomConfirmWatch(takesKeys: frosted && model.keyAsks.stop, keep: actions.cancelSheet,
                                           done: actions.keyAskDone) }
            .padding(.vertical, back ? RoomsSpace.x2 : 0)
            .padding(.leading, lead)
            .padding(.trailing, back ? RoomsSpace.x6 : 0)
    }
}

// MARK: Ways back

/// Escape, and a press anywhere outside every row that asks, keep going. Return is never an answer here.
struct RoomConfirmWatch: NSViewRepresentable {
    /// Asked by a key over another app: the bar takes the keyboard, so that Escape reaches it.
    var takesKeys = false
    let keep: () -> Void
    var done: () -> Void = {}

    final class Spot: NSView {
        /// Every row on screen: a press on any of them is not a press outside.
        static let all = NSHashTable<Spot>.weakObjects()
        var keep: () -> Void = {}
        var done: () -> Void = {}
        var takesKeys = false
        private var monitors: [Any] = []

        /// Leaving its window, the row has gone: the keyboard goes back.
        override func viewWillMove(toWindow newWindow: NSWindow?) {
            super.viewWillMove(toWindow: newWindow)
            guard newWindow == nil, window != nil else { return }
            stop()
            done()
            (window as? RoomsPressPanel)?.needsKeys("stop", false)
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            stop()
            guard window != nil else { return }
            Self.all.add(self)
            let presses: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown]
            add(NSEvent.addLocalMonitorForEvents(matching: presses) { [weak self] event in
                MainActor.assumeIsolated {
                    let inside = Self.all.allObjects.contains { spot in
                        spot.window === event.window && spot.window != nil
                            && spot.bounds.contains(spot.convert(event.locationInWindow, from: nil))
                    }
                    if !inside { self?.keep() }
                }
                return event
            })
            add(NSEvent.addGlobalMonitorForEvents(matching: presses) { [weak self] _ in
                MainActor.assumeIsolated { self?.keep() }
            })
            add(NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                guard event.keyCode == 53 else { return event }
                return MainActor.assumeIsolated {
                    // Escape with a dialog up is the dialog\u{2019}s.
                    guard let self, NSApp.modalWindow == nil, event.window === self.window else { return event }
                    self.keep()
                    return nil
                }
            })
            // With another app in front (heard only where Accessibility is granted).
            add(NSEvent.addGlobalMonitorForEvents(matching: .keyDown) { [weak self] event in
                guard event.keyCode == 53 else { return }
                MainActor.assumeIsolated { self?.keep() }
            })
            if takesKeys {
                DispatchQueue.main.async { [weak self] in (self?.window as? RoomsPressPanel)?.needsKeys("stop", true) }
            }
        }

        private func add(_ monitor: Any?) { if let monitor { monitors.append(monitor) } }

        func stop() {
            monitors.forEach(NSEvent.removeMonitor)
            monitors = []
            Self.all.remove(self)
        }
    }

    func makeNSView(context: Context) -> Spot {
        let view = Spot()
        update(view)
        return view
    }

    func updateNSView(_ view: Spot, context: Context) { update(view) }

    private func update(_ view: Spot) {
        view.keep = keep
        view.done = done
        view.takesKeys = takesKeys
    }
}
