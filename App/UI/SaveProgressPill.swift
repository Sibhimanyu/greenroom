import SwiftUI

/// A small, calm card while the editor's save runs and the editor is not showing it (editor-redesign R93):
/// "Saving <take>… 37%", a thin bar, Cancel. Clicking the words goes back to the editor. Drawn over every page.
struct SaveProgressPill: View {
    let name: String
    let fraction: Double
    var open: () -> Void = {}
    var cancel: () -> Void = {}

    var body: some View {
        HStack(spacing: 10) {
            Button(action: open) {
                VStack(alignment: .leading, spacing: 5) {
                    Text(EditorSaveRules.indicatorText(name: name, fraction: fraction))
                        .font(.callout)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    ProgressView(value: min(max(fraction, 0), 1))
                        .progressViewStyle(.linear)
                        .tint(Brand.green)
                }
                .frame(maxWidth: 240, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Back to the editor")
            Button("Cancel", action: cancel)
                .controlSize(.small)
                .help("Stop saving. No file is made.")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .greenroomGlass(in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .accessibilityElement(children: .contain)
        .accessibilityLabel(EditorSaveRules.indicatorText(name: name, fraction: fraction))
    }
}
