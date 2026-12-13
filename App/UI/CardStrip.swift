//
//  CardStrip.swift
//  Greenroom
//
//  The horizontal strip of cards that Settings > Workspaces and Settings > Studio share (R42 of the layout spec;
//  studio-recording R41.1): it scrolls, a soft fade at an edge says there is more that way (`LayoutStripRules.fades`),
//  and the chosen card is kept in view. The cards themselves are the caller's (`LayoutCard`), each with `.id(...)`.
//
import SwiftUI

/// The card strip's scroll position (R42).
struct StripMetrics: Equatable {
    var offset: CGFloat = 0
    var content: CGFloat = 0
    var viewport: CGFloat = 0
}

struct CardStrip<ID: Hashable, Content: View>: View {
    /// The chosen card's id: scrolled to the middle when it changes, and on appear.
    let activeID: ID?
    @ViewBuilder let content: () -> Content

    @State private var stripMetrics = StripMetrics()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private static var space: String { "CardStrip" }
    private static var fadeWidth: CGFloat { 28 }

    private var anim: Animation? { reduceMotion ? nil : .snappy(duration: 0.25) }

    private var fades: LayoutStripRules.Fades {
        LayoutStripRules.fades(offset: stripMetrics.offset, content: stripMetrics.content, viewport: stripMetrics.viewport)
    }

    var body: some View {
        ScrollViewReader { proxy in
            scroller
                .onChange(of: activeID) { _, id in scrollTo(proxy, id, animated: true) }
                .onAppear { DispatchQueue.main.async { scrollTo(proxy, activeID, animated: false) } }
        }
    }

    private func scrollTo(_ proxy: ScrollViewProxy, _ id: ID?, animated: Bool) {
        guard let id else { return }
        if animated, let anim { withAnimation(anim) { proxy.scrollTo(id, anchor: .center) } }
        else { proxy.scrollTo(id, anchor: .center) }
    }

    private var scroller: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) { content() }
                .padding(3)
                .background(GeometryReader { g in
                    let frame = g.frame(in: .named(Self.space))
                    Color.clear
                        .onAppear { stripMetrics.offset = -frame.minX; stripMetrics.content = frame.width }
                        .onChange(of: frame) { _, f in stripMetrics.offset = -f.minX; stripMetrics.content = f.width }
                })
        }
        .coordinateSpace(name: Self.space)
        .scrollClipDisabled()
        .background(GeometryReader { g in
            Color.clear.onAppear { stripMetrics.viewport = g.size.width }
                .onChange(of: g.size.width) { _, w in stripMetrics.viewport = w }
        })
        // Fade only the scrolling edge, only while more lies that way. The mask reaches past the strip
        // above and below so the cards' outlines are not clipped.
        .mask(fadeMask)
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.15), value: fades)
    }

    private var fadeMask: some View {
        HStack(spacing: 0) {
            LinearGradient(colors: [fades.leading ? .clear : .black, .black], startPoint: .leading, endPoint: .trailing)
                .frame(width: fades.leading ? Self.fadeWidth : 0)
            Rectangle().fill(.black)
            LinearGradient(colors: [.black, fades.trailing ? .clear : .black], startPoint: .leading, endPoint: .trailing)
                .frame(width: fades.trailing ? Self.fadeWidth : 0)
        }
        .padding(.vertical, -10)
    }
}
