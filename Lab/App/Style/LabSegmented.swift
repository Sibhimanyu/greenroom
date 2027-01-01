//
//  LabSegmented.swift
//
//  The one switcher: a sand track with one deep green capsule that slides to the chosen segment (a crossfade with
//  Reduce Motion). VoiceOver hears a segmented Picker; with Full Keyboard Access the arrows move the choice. The
//  selection is written unanimated, so a choice that reaches the whole app does not animate everything after it.
//

import SwiftUI

struct LabSegmented<Value: Hashable, Label: View>: View {
    let title: String
    @Binding var selection: Value
    let options: [Value]
    var size: LabPillStyle.Size = .medium
    /// The track under the segments: deeper where the switcher sits on a sand panel.
    var track: Color = LabColor.quiet
    var fill = false
    var segmentTips: (Value) -> String? = { _ in nil }
    var segmentEnabled: (Value) -> Bool = { _ in true }
    @ViewBuilder let label: (Value) -> Label

    @Namespace private var ns
    @State private var hovered: Value?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(_ title: String, selection: Binding<Value>, options: [Value], size: LabPillStyle.Size = .medium,
         track: Color = LabColor.quiet, @ViewBuilder label: @escaping (Value) -> Label) {
        self.title = title
        self._selection = selection
        self.options = options
        self.size = size
        self.track = track
        self.label = label
    }

    /// Segments share the whole offered width.
    func fullWidth() -> Self { var copy = self; copy.fill = true; return copy }
    func segmentsEnabled(_ enabled: @escaping (Value) -> Bool) -> Self { var copy = self; copy.segmentEnabled = enabled; return copy }
    func segmentHelp(_ help: @escaping (Value) -> String?) -> Self { var copy = self; copy.segmentTips = help; return copy }

    private var inset: CGFloat { size == .mini || size == .small ? 3 : 4 }

    var body: some View {
        HStack(spacing: 0) {
            ForEach(options, id: \.self) { segment($0) }
        }
        .animation(reduceMotion ? .easeInOut(duration: 0.15) : .spring(response: 0.3, dampingFraction: 0.85), value: selection)
        .padding(inset)
        .background(track, in: Capsule())
        .fixedSize(horizontal: false, vertical: true)
        .focusable(NSApplication.shared.isFullKeyboardAccessEnabled)
        .onKeyPress(.leftArrow) { move(-1) }
        .onKeyPress(.rightArrow) { move(1) }
        .accessibilityRepresentation {
            Picker(title, selection: $selection) {
                ForEach(options, id: \.self) { option in
                    label(option).tag(option).disabled(!segmentEnabled(option))
                }
            }
            .pickerStyle(.segmented)
        }
    }

    /// One step along, passing over segments that cannot be picked.
    private func move(_ delta: Int) -> KeyPress.Result {
        guard var i = options.firstIndex(of: selection) else { return .ignored }
        while options.indices.contains(i + delta) {
            i += delta
            if segmentEnabled(options[i]) { selection = options[i]; break }
        }
        return .handled
    }

    private func segment(_ option: Value) -> some View {
        let on = option == selection
        let enabled = segmentEnabled(option)
        return Button {
            // Not `.disabled`: a disabled button loses its tooltip, and the tooltip says why.
            guard enabled else { return }
            selection = option
        } label: {
            label(option)
                .font(.lab(size.text, .semibold))
                .foregroundStyle(on ? LabColor.onAct : !enabled ? LabColor.placeholder.opacity(0.6) : LabColor.ink)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                // Segments that share a width have their room already; padding would only cut the words.
                .padding(.horizontal, fill ? 4 : size.padding - 1)
                .frame(maxWidth: fill ? .infinity : nil)
                .frame(height: size.height - (size == .mini ? 2 : 0))
                .contentShape(Capsule())
                .background { if !on, hovered == option { Capsule().fill(LabColor.surface) } }
        }
        .buttonStyle(.plain)
        .help(segmentTips(option) ?? "")
        .onHover { inside in
            if inside, enabled { hovered = option } else if hovered == option { hovered = nil }
        }
        .background {
            let pill = Capsule().fill(LabColor.act)
            if reduceMotion { pill.opacity(on ? 1 : 0) }
            else if on { pill.matchedGeometryEffect(id: "selection", in: ns) }
        }
    }
}
