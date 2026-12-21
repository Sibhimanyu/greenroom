//
//  ControlRoomView.swift
//
//  Placeholder for the live control room (M2): the grid of device tiles, Record / Pause / Stop,
//  notes, pen tools and the LabRecorder console all slot in here, given the session it was opened with.
//  M1 shows the session's setup as an empty state.
//
import SwiftUI

struct ControlRoomView: View {
    let session: LabSessionSummary
    let back: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            Button { back() } label: { Label("Sessions", systemImage: "chevron.left") }
                .buttonStyle(.plain).font(.system(size: 12, weight: .medium)).foregroundStyle(Brand.link)
            LabPageHeader(eyebrow: "Control room", title: session.title) { EmptyView() }
            VStack(alignment: .leading, spacing: 6) {
                Text("The control room is not built yet").font(.system(size: 15, weight: .bold))
                Text("\(LabSessionRules.detail(session)). Live screens, the recording console and notes arrive in the next milestone.")
                    .font(.callout).foregroundStyle(.secondary)
            }
            Spacer()
        }
        .padding(24)
        .frame(maxWidth: 760, maxHeight: .infinity, alignment: .topLeading)
        .frame(maxWidth: .infinity)
    }
}
