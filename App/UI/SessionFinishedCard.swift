//
//  SessionFinishedCard.swift
//  Greenroom
//
//  The card over the main window once a class or a take has ended and its
//  recording is saved: what you can do with it next. Watch, Edit, Upload to
//  YouTube, Finder, Done. Styled as the editor's "Saved" card (owner,
//  2026-11-16), it replaces the island's upload question (the island shows
//  status only, with no buttons) and Home's "Last session" line.
//
import SwiftUI
import AppKit

struct SessionFinishedCard: View {
    @ObservedObject var coordinator: CoordinatorController
    let session: CoordinatorController.FinishedSession

    @ObservedObject private var share = ShareController.shared
    @ObservedObject private var library = LibraryClient.shared

    private func close() { coordinator.finishedSession = nil }

    private func request(_ intent: ShareRequest.Intent) -> ShareRequest {
        ShareRequest(folder: session.folder, title: session.title, lengthSeconds: nil, intent: intent)
    }

    /// The Share modal lives on the session's page: go there and let it open.
    private func open(_ r: ShareRequest) {
        close()
        share.pendingRequest = r
        coordinator.mainPage = .detail(session.folder.path)
    }

    private var choices: [ShareOption] {
        let status = share.cloudStatus(forFolder: session.folder.path, rows: library.rows)
        let yt: ShareOptionRules.YouTube = coordinator.youtubeUploadProgress != nil ? .uploading : (offersUpload ? .available : .uploading)
        return ShareOptionRules.choices(youtube: yt, cloud: status, busy: share.job != nil && status.uploading == nil, sharedWith: status.sharedWith)
    }

    /// Automatic mode is already uploading (signed in, Made for Kids
    /// answered), so it says so instead.
    private var uploadsOnItsOwn: Bool {
        coordinator.youtubeUploadMode == .automatic && coordinator.youtubeAccountChoice.readyToUpload && coordinator.youtubeMadeForKids != nil
    }

    /// Upload is always offered otherwise: the sheet has Upload in YouTube
    /// Studio, which needs no sign-in.
    private var offersUpload: Bool { !uploadsOnItsOwn }

    private var line: String {
        if uploadsOnItsOwn {
            return coordinator.youtubeUploadProgress != nil
                ? "It's in Sessions, and uploading to YouTube."
                : "It's in Sessions, and goes to YouTube on its own."
        }
        return "It's in Sessions, ready to watch, edit or share."
    }

    var body: some View {
        ZStack {
            Color.black.opacity(0.5)
                .ignoresSafeArea()
                .onTapGesture { close() }
            VStack(spacing: 16) {
                ZStack {
                    Circle().fill(Brand.green.opacity(0.15)).frame(width: 72, height: 72)
                    Image(systemName: "checkmark.seal.fill")
                        .font(.system(size: 34))
                        .foregroundStyle(Brand.green)
                }
                Text("Saved \u{201C}\(session.title)\u{201D}")
                    .font(.title3.weight(.semibold))
                    .multilineTextAlignment(.center)
                    .lineLimit(2)
                Text(line)
                    .font(.callout)
                    .foregroundStyle(ShareInk.body)
                HStack(spacing: 10) {
                    Button { coordinator.mainPage = .detail(session.folder.path); close() } label: { Label("Watch", systemImage: "play.fill") }
                    Button { coordinator.mainPage = .editor(session.folder.path); close() } label: { Label("Edit", systemImage: "slider.horizontal.3") }
                    Button { NSWorkspace.shared.activateFileViewerSelecting([session.file]); close() } label: { Label("Finder", systemImage: "folder") }
                    Button("Done") { close() }
                        .buttonStyle(.borderedProminent)
                        .tint(Brand.green)
                        .keyboardShortcut(.defaultAction)
                }
                Divider()
                VStack(spacing: 8) {
                    ShareChooserView(choices: choices, run: { kind in
                        switch kind {
                        case .youtube:
                            close()
                            coordinator.presentYouTubeUpload(session.file, title: session.title)
                        case .cloud:
                            if ShareModalRules.cloudStart(share.readiness) == .upload || ShareModalRules.cloudStart(share.readiness) == .wait {
                                share.saveToCloud(request(.saveToCloud))
                            } else { open(request(.saveToCloud)) }
                        case .share:
                            open(request(.share))
                        }
                    }, cancelCloud: { share.cancelJob() })
                }
                // Esc closes it, like Done.
                Button("") { close() }
                    .keyboardShortcut(.cancelAction)
                    .frame(width: 0, height: 0)
                    .opacity(0)
                    .accessibilityHidden(true)
            }
            .padding(30)
            .frame(maxWidth: 560)
            .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(ShareInk.surface))
            .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(ShareInk.line, lineWidth: 1))
            .accessibilityElement(children: .contain)
            .accessibilityLabel("Saved \(session.title)")
        }
        .transition(.opacity)
    }
}
