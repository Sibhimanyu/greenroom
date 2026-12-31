//
//  RoomYouTubeLine.swift
//  Greenroom Rooms
//
//  A recording's YouTube state on its row and Watch page, and its rows in More.
//

import SwiftUI

/// "Uploading to YouTube, 40%   Stop", and the reason under it when it failed. Nothing for one that is not there.
struct RoomYouTubeLine: View {
    let recording: RoomRecording
    let actions: RoomActions
    var alignment = HorizontalAlignment.trailing

    var body: some View {
        if let youtube = recording.youtube, youtube.words != nil || youtube.press != nil {
            VStack(alignment: alignment, spacing: 2) {
                // A narrow window: the press goes under the words, which stay whole.
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: RoomsSpace.x2) { head(youtube) }
                    VStack(alignment: alignment, spacing: 2) { head(youtube) }
                }
                if let failure {
                    Text(failure).font(.rooms(.small)).foregroundStyle(Brand.muted)
                        .multilineTextAlignment(alignment == .leading ? .leading : .trailing)
                        .lineLimit(6).frame(maxWidth: 280, alignment: alignment == .leading ? .leading : .trailing)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    @ViewBuilder private func head(_ youtube: RoomYouTube) -> some View {
        if let words = youtube.words {
            Text(words).font(.rooms(.small)).foregroundStyle(failure == nil ? Brand.muted : Brand.amber)
                .lineLimit(2).multilineTextAlignment(alignment == .leading ? .leading : .trailing)
        }
        if let press = youtube.press {
            RoomsLinkButton(press.rawValue) { perform(press) }
                .accessibilityLabel("\(press.rawValue), \(recording.name), \(recording.when)")
        }
    }

    private var failure: String? {
        if case .failed(let why) = recording.youtube?.state { return why }
        return nil
    }

    private func perform(_ press: RoomYouTube.Press) {
        switch press {
        case .stop: actions.youtube.stop(recording.id)
        case .copyLink: actions.youtube.copyLink(recording.id)
        case .tryAgain, .uploadAgain: actions.youtube.open(recording.id)
        }
    }
}

extension RoomYouTube {
    /// More\u{2019}s rows with these among them, before Rename.
    @MainActor static func rows(_ rows: [RoomsMenuRow], _ recording: RoomRecording, actions: RoomActions) -> [RoomsMenuRow] {
        guard let youtube = recording.youtube else { return rows }
        let added = youtube.offers.map { offer in
            switch offer {
            case .upload, .connect, .again:
                return RoomsMenuRow(title: offer.rawValue, icon: "play.rectangle") { actions.youtube.open(recording.id) }
            case .stop:
                return RoomsMenuRow(title: offer.rawValue, icon: RoomsSymbol.close) { actions.youtube.stop(recording.id) }
            case .open:
                return RoomsMenuRow(title: offer.rawValue, icon: "arrow.up.right.square") {
                    actions.youtube.openVideo(recording.id)
                }
            }
        }
        var rows = rows
        rows.insert(contentsOf: added, at: rows.firstIndex { $0.title == "Rename" } ?? rows.endIndex)
        return rows
    }
}
