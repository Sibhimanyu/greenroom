//
//  LabCloud.swift
//
//  The account, its connectors and the uploads, wired together, and which of their sheets is up
//  (docs/specs/lab-web.md LW2, LW3, LW6). `LabCloud.live()` is the app's; tests build one on fakes.
//
import AppKit
import Combine
import Network

struct LabUploadRequest: Identifiable, Equatable {
    var folder: URL
    var title: String
    var id: String { folder.path }
}

struct LabShareRequest: Identifiable, Equatable {
    var folder: URL
    var title: String
    var sessionID: String
    var id: String { sessionID }
}

/// What asks before it is done.
enum LabCloudConfirm: Identifiable, Equatable {
    case signOut
    case disconnect
    case cancelUpload(folderPath: String, title: String)
    var id: String {
        switch self {
        case .signOut: return "signOut"
        case .disconnect: return "disconnect"
        case .cancelUpload(let path, _): return "cancel " + path
        }
    }
}

@MainActor
final class LabCloud: ObservableObject {
    let account: LabAccountStore
    let connections: LabConnectionsStore
    let uploads: LabUploadStore
    @Published var uploadRequest: LabUploadRequest?
    @Published var shareRequest: LabShareRequest?
    @Published var confirm: LabCloudConfirm?

    private let open: (URL) -> Void
    private let labOrigin: String
    /// Whether there is a Lab server to upload to and share from.
    var available: Bool { LabService.hasLabServer(labOrigin) }
    var origin: String { labOrigin }
    private var bag = Set<AnyCancellable>()
    /// Whose connectors are held.
    private var connectionsFor: String?
    private var network: NWPathMonitor?
    private var online = true

    init(account: LabAccountStore, connections: LabConnectionsStore, uploads: LabUploadStore, labOrigin: String, open: @escaping (URL) -> Void) {
        self.account = account; self.connections = connections; self.uploads = uploads
        self.labOrigin = labOrigin; self.open = open
        uploads.available = LabService.hasLabServer(labOrigin)
        account.changed = { [weak self] in self?.accountChanged() }
        connections.connected = { [weak uploads] in uploads?.workDriveConnected() }
        uploads.needsConnection = { [weak connections] in Task { await connections?.refresh() } }
        for changes in [account.objectWillChange, connections.objectWillChange, uploads.objectWillChange] {
            changes.sink { [weak self] _ in self?.objectWillChange.send() }.store(in: &bag)
        }
    }

    static func live(webCopies: LabWebCopying = LabWebCopies()) -> LabCloud {
        let open: (URL) -> Void = { NSWorkspace.shared.open($0) }
        let account = LabAccountStore(openURL: open, copy: { text in
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(text, forType: .string)
        }, deviceName: AccountRules.deviceName(Host.current().localizedName))
        let carrier = CarrierClient(service: account.client)
        let connections = LabConnectionsStore(account: account, carrier: carrier, openURL: open)
        let uploads = LabUploadStore(account: account, carrier: carrier, drive: LiveWorkDriveClient(tokens: carrier), webCopies: webCopies,
                                     directory: LabIdentity.supportDirectory().appendingPathComponent("Sharing", isDirectory: true))
        return LabCloud(account: account, connections: connections, uploads: uploads, labOrigin: LabService.labOrigin, open: open)
    }

    /// Once, when the app is up and crash recovery is done: resumes what the person had started.
    func start() {
        NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)
            .sink { [weak self] _ in Task { @MainActor in await self?.becameActive() } }
            .store(in: &bag)
        uploads.accountChanged()
        let monitor = NWPathMonitor()
        monitor.pathUpdateHandler = { [weak self] path in
            let reachable = path.status == .satisfied
            Task { @MainActor in await self?.networkChanged(reachable: reachable) }
        }
        monitor.start(queue: .global(qos: .utility))
        network = monitor
        Task {
            await account.refresh()
            await connections.refresh()
            await uploads.reconcile()
        }
    }

    /// The network came back: looks again.
    func networkChanged(reachable: Bool) async {
        let returned = reachable && !online
        online = reachable
        if returned { await becameActive() }
    }

    func becameActive() async {
        guard account.signedIn else { return }
        if account.userID == nil { await account.refresh() }
        await connections.refresh()
        await uploads.reconcile()
    }

    private func accountChanged() {
        uploads.accountChanged()
        // Only another account (or none) empties the connectors: learning who signed in must not stop a Connect.
        let id = account.userID
        let other = !account.signedIn || (id != nil && connectionsFor != nil && id != connectionsFor)
        connectionsFor = account.signedIn ? id ?? connectionsFor : nil
        if other { shareRequest = nil }
        Task {
            if other { await connections.forget() }
            await connections.refresh()
            await uploads.reconcile()
        }
    }

    // MARK: One place for every upload and share press

    var uploadStep: LabUploadStep {
        LabUploadGate.step(signedIn: account.signedIn, linking: account.starting || account.linking != nil,
                           accountKnown: account.userID != nil, workdrive: connections.workdrive, connecting: connections.connecting)
    }

    func perform(_ action: LabCloudAction, folder: URL, title: String) {
        guard available else { return }
        let path = folder.path
        switch action {
        case .upload, .uploadAgain:
            uploadRequest = LabUploadRequest(folder: folder, title: title)
        case .tryAgain:
            if uploadStep == .ready { uploads.press(folder: folder, title: title) }
            else { uploadRequest = LabUploadRequest(folder: folder, title: title) }
        case .connect:
            connections.connect()
        case .pause: uploads.pause(path)
        case .resume: uploads.resume(path)
        case .cancel: confirm = .cancelUpload(folderPath: path, title: title)
        case .share:
            if let id = uploads.record(path)?.sessionID { shareRequest = LabShareRequest(folder: folder, title: title, sessionID: id) }
        case .openWeb:
            if let url = uploads.record(path)?.sessionID.flatMap({ LabService.sessionLink($0, origin: labOrigin) }) { open(url) }
        }
    }

    func link(_ sessionID: String) -> URL? { LabService.sessionLink(sessionID, origin: labOrigin) }

    func shareModel(_ request: LabShareRequest) -> LabShareModel {
        let model = LabShareModel(sessionID: request.sessionID, carrier: connections.carrier)
        model.gone = { [weak self] in
            self?.uploads.forgetCopy(request.folder.path)
            self?.shareRequest = nil
        }
        return model
    }
}
