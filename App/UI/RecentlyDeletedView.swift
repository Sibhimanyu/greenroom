//
//  RecentlyDeletedView.swift
//  Greenroom
//
//  Recently deleted (docs/specs/library-sync.md): the account's own sessions that were deleted in the last 30 days, each with Restore and
//  Delete now. Data from `LibraryClient.trashed` (`?trashed=1`, cached); the words are `LibrarySyncRules`. Reached from the Sessions
//  sidebar, only when signed in and something is in it.
//
import SwiftUI

struct RecentlyDeletedView: View {
    @ObservedObject private var library = LibraryClient.shared
    @State private var confirming: AccountRules.Row?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(LibrarySyncRules.recentlyDeleted).font(.title2.weight(.semibold)).padding(.horizontal, 24).padding(.top, 20)
            Text("Restore a session within 30 days to bring it back on every Mac.")
                .font(.callout).foregroundStyle(.secondary).padding(.horizontal, 24).padding(.bottom, 12)
            if library.trashed.isEmpty {
                Text("Nothing here.").foregroundStyle(.secondary).padding(24)
            } else {
                List(library.trashed) { row in
                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(row.title).font(.system(size: 14, weight: .medium)).lineLimit(1)
                            Text(LibrarySyncRules.deletesLine(row.purgeAt)).font(.system(size: 12)).foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 8)
                        Button("Restore") { LibrarySync.shared.restore(id: row.id); library.hideTrashedLocally(id: row.id) }
                        Button("Delete now", role: .destructive) { confirming = row }
                    }
                    .padding(.vertical, 4)
                }
                .listStyle(.inset)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .task { await library.refreshTrashed() }
        .confirmationDialog(confirming.map { "Delete \u{201C}\($0.title)\u{201D} now?" } ?? "",
                            isPresented: Binding(get: { confirming != nil }, set: { if !$0 { confirming = nil } }), titleVisibility: .visible) {
            Button("Delete now", role: .destructive) { if let r = confirming { LibrarySync.shared.deleteNow(id: r.id) }; confirming = nil }
            Button("Cancel", role: .cancel) { confirming = nil }
        } message: { Text(LibrarySyncRules.deleteNowMessage) }
    }
}
