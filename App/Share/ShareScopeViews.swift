//
//  ShareScopeViews.swift
//  Greenroom
//
//  The per-person "what they see" picker of the Share modal (docs/specs/sections.md SC12, SC13): a pop-up "Whole session / Sections…" and,
//  when Sections is chosen, a checkbox per section and the two video choices. Plain values in, closures out, so the off-screen render
//  (scripts/render/sections.sh) draws the real thing. Solid surfaces, full-contrast text, tokens only (same rules as ShareModalViews).
//
import SwiftUI

/// One section as the picker lists it.
struct ShareSectionChoice: Identifiable, Equatable {
    var id: String
    var name: String
    var detail: String
}

enum ShareScopeWords {
    /// "Asha's talk · 2:10 to 9:40"
    static func choices(_ sections: [SectionRules.Section]) -> [ShareSectionChoice] {
        sections.map { ShareSectionChoice(id: $0.id, name: $0.name, detail: "\(LaneWords.clock(Double($0.startMs) / 1000)) to \(LaneWords.clock(Double($0.endMs) / 1000))") }
    }
}

/// The pop-up under a Can view person: Whole session, or Sections….
struct ShareScopeMenu: View {
    let scope: SharePersonScope?
    var wantsSections: Bool
    var chooseWhole: () -> Void = {}
    var chooseSections: () -> Void = {}

    var body: some View {
        Menu {
            Button { chooseWhole() } label: {
                if !wantsSections { Label(ShareScopeRules.wholeTitle, systemImage: "checkmark") } else { Text(ShareScopeRules.wholeTitle) }
            }
            Button { chooseSections() } label: {
                if wantsSections { Label(ShareScopeRules.sectionsTitle, systemImage: "checkmark") } else { Text(ShareScopeRules.sectionsTitle) }
            }
        } label: {
            HStack(spacing: 4) {
                Image(systemName: wantsSections ? "rectangle.split.1x2.fill" : "film").font(.system(size: 10))
                Text(wantsSections ? ShareScopeRules.menuTitle(scope == nil ? SharePersonScope(sections: [], video: .part) : scope) : ShareScopeRules.wholeTitle)
                    .font(.system(size: 12))
            }
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
        .accessibilityLabel("What they see")
        .accessibilityValue(wantsSections ? ShareScopeRules.menuTitle(scope) : ShareScopeRules.wholeTitle)
    }
}

/// The checkboxes and the two radio choices.
struct ShareSectionPicker: View {
    let sections: [ShareSectionChoice]
    var scope: SharePersonScope
    var change: (SharePersonScope) -> Void = { _ in }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if sections.isEmpty {
                Text(ShareScopeRules.noSectionsLine).font(.system(size: 12)).foregroundStyle(ShareInk.body).fixedSize(horizontal: false, vertical: true)
            } else {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(sections) { s in
                        Toggle(isOn: Binding(get: { scope.sections.contains(s.id) }, set: { on in
                            var ids = Set(scope.sections)
                            if on { ids.insert(s.id) } else { ids.remove(s.id) }
                            change(SharePersonScope(sections: Array(ids), video: scope.video))
                        })) {
                            HStack(spacing: 6) {
                                Text(s.name).font(.system(size: 12, weight: .medium)).lineLimit(1)
                                Text(s.detail).font(.system(size: 11, design: .monospaced)).foregroundStyle(ShareInk.body)
                            }
                        }
                        .toggleStyle(.checkbox)
                    }
                }
                Divider()
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(ShareVideoMode.allCases, id: \.self) { mode in
                        Button { change(SharePersonScope(sections: scope.sections, video: mode)) } label: {
                            HStack(alignment: .top, spacing: 6) {
                                Image(systemName: scope.video == mode ? "largecircle.fill.circle" : "circle")
                                    .font(.system(size: 12)).foregroundStyle(scope.video == mode ? Brand.text : ShareInk.body)
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(mode.title).font(.system(size: 12, weight: .medium))
                                    Text(mode.help).font(.system(size: 11)).foregroundStyle(ShareInk.body).fixedSize(horizontal: false, vertical: true)
                                }
                                Spacer(minLength: 0)
                            }
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(scope.video == mode ? .isSelected : [])
                    }
                }
            }
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.primary.opacity(0.04)))
        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(ShareInk.line, lineWidth: 1))
    }
}
