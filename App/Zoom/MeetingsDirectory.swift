//
//  MeetingsDirectory.swift
//  Greenroom
//
//  The account's meetings, as Home's My Meetings sees them: the personal room
//  pinned first, then the scheduled meetings, who the account is, and the
//  host key warmed for the one that was picked. One module owns the list and
//  every change to it (refresh, create, edit, delete), so the coordinator
//  only forwards. What it needs from outside is two small seams:
//  `ZoomMeetingsService` (the REST calls; `ZoomRESTAccess` is the real
//  adapter, tests use a fake) and plain closures for the log and the "no
//  Zoom yet" sentence. Foundation only, so it is test-compiled.
//
//  The picked meeting's number and passcode live on the coordinator (they are
//  the Start form); `MeetingChoice` says what a pick means as plain values.
//
import Combine
import Foundation

// Spec: studio-recording R-arch (account-meetings refactor, behaviour-preserving)

/// The REST calls the meetings list makes. One adapter in the app
/// (`ZoomRESTAccess`, either Zoom route), a fake in tests.
@MainActor
protocol ZoomMeetingsService {
    func personalRoom() async -> ZoomPersonalRoom.Lookup
    func listScheduledMeetings() async throws -> (meetings: [ZoomServerToServerClient.ScheduledMeeting], warning: String?)
    func createScheduledMeeting(_ spec: NewMeetingRequest) async throws -> ZoomServerToServerClient.CreatedScheduledMeeting
    func meetingDetails(id: Int64) async throws -> [String: Any]
    func patchMeeting(id: Int64, body: [String: Any]) async throws
    func deleteScheduledMeeting(id: Int64) async throws
    func fetchZAK() async throws -> String
}

/// What picking a meeting puts in the Start form.
struct MeetingChoice: Equatable {
    let number: String
    let password: String

    /// The list endpoint omits the raw passcode, but the join URL carries it in
    /// the encrypted pwd= form joins accept - the same parsing as Paste Link.
    static func scheduled(_ meeting: ZoomServerToServerClient.ScheduledMeeting) -> MeetingChoice {
        if let parsed = ZoomMeetingLinkParser.parse(meeting.joinURL) {
            return MeetingChoice(number: parsed.number, password: parsed.password)
        }
        return MeetingChoice(number: String(meeting.id), password: "")
    }

    /// The room's PMI and the passcode its link carries, if any (the host start needs none).
    static func personalRoom(_ room: ZoomPersonalRoom) -> MeetingChoice {
        MeetingChoice(number: room.meetingNumber,
                      password: ZoomMeetingLinkParser.parse(room.joinURL)?.password ?? "")
    }
}

/// What a saved edit reports back to its sheet.
struct MeetingEditResult {
    let now: MeetingEditLoad
    let kept: [MeetingSetting]
    let sentence: String?
    /// The edited meeting as the refreshed list now has it (scheduled edits only), to re-pick.
    let reselect: ZoomServerToServerClient.ScheduledMeeting?
}

@MainActor
final class MeetingsDirectory: ObservableObject {
    typealias Meeting = ZoomServerToServerClient.ScheduledMeeting

    @Published private(set) var scheduledMeetings: [Meeting] = []
    /// The account's personal room (PMI), pinned first. nil without the scope or a PMI: the list works without it.
    @Published private(set) var personalRoom: ZoomPersonalRoom?
    /// Who the own-Zoom-apps account is (GET /users/me, read with the room); nil until that answers
    /// and after sign-out. Feeds Heresay's sender when Sign in with Zoom is not used.
    @Published private(set) var account: ZoomPersonalRoom.Account? {
        didSet {
            if let account, let data = try? JSONEncoder().encode(account) {
                defaults.set(data, forKey: Self.accountKey)
            } else {
                defaults.removeObject(forKey: Self.accountKey)
            }
        }
    }
    @Published private(set) var isLoading = false

    static let accountKey = "zoomS2SAccountIdentity"

    private var prefetchedZAK: (meetingNumber: String, zak: String, fetchedAt: Date)?
    private let service: () -> (any ZoomMeetingsService)?
    private let unavailableText: () -> String
    private let prepare: () -> Void
    private let log: (String) -> Void
    private let defaults: UserDefaults
    private let now: () -> Date

    /// - service: the REST access for the route in use right now, nil when there is none.
    /// - unavailableText: why there is none, in the route's words.
    /// - prepare: runs before every call (loads the secrets the service is built from).
    init(service: @escaping () -> (any ZoomMeetingsService)?,
         unavailableText: @escaping () -> String,
         prepare: @escaping () -> Void = {},
         log: @escaping (String) -> Void,
         defaults: UserDefaults = .standard,
         now: @escaping () -> Date = Date.init) {
        self.service = service
        self.unavailableText = unavailableText
        self.prepare = prepare
        self.log = log
        self.defaults = defaults
        self.now = now
    }

    /// What the My Meetings picker lists: the personal room first, then the meetings.
    var entries: [ScheduledEntry] {
        ScheduledListRules.entries(room: personalRoom, meetings: scheduledMeetings)
    }

    // MARK: Whose list it is

    /// The identity stored at the last /users/me answer, kept only while `keep` (the own-apps
    /// credentials are still complete); reports are named from launch, not from Home.
    func restoreStoredAccount(keep: Bool) {
        if keep, let data = defaults.data(forKey: Self.accountKey),
           let stored = try? JSONDecoder().decode(ZoomPersonalRoom.Account.self, from: data), !stored.isEmpty {
            account = stored
        } else {
            defaults.removeObject(forKey: Self.accountKey)
        }
    }

    /// The route or its keys changed: the stored identity belongs to the other account.
    func forgetAccount() { account = nil }

    /// The route changed: the list, the room and a warmed host key belong to the other account.
    func forgetList() {
        scheduledMeetings = []
        personalRoom = nil
        prefetchedZAK = nil
    }

    /// Signed out: nothing of the account stays.
    func forgetEverything() {
        forgetList()
        account = nil
    }

    // MARK: Reading

    /// Reads GET /users/me so Heresay knows the sender without Home's list. A failure keeps
    /// whatever is stored; only a successful answer replaces it. The caller decides when it applies.
    @discardableResult
    func refreshAccount() -> Task<Void, Never>? {
        prepare()
        guard let service = service() else { return nil }
        return Task {
            switch await service.personalRoom() {
            case .room(_, let account), .noRoom(let account): self.account = account
            case .missingScope, .failed: break
            }
        }
    }

    /// Loads the room and the meetings. One at a time; says why in the log when it can't.
    @discardableResult
    func refresh() -> Task<Void, Never>? {
        prepare()
        guard !isLoading else { return nil }
        guard let service = service() else {
            log("Can't list your Zoom meetings \u{2014} \(unavailableText())")
            return nil
        }
        isLoading = true
        return Task {
            // Its own call, so a missing user scope never costs the list.
            switch await service.personalRoom() {
            case .room(let room, let account):
                personalRoom = room
                self.account = account
            case .noRoom(let account):
                personalRoom = nil
                self.account = account
            case .missingScope:
                personalRoom = nil
                log("Your personal room isn\u{2019}t listed: Zoom didn\u{2019}t allow reading it. Check Zoom setup shows the permission to add.")
            case .failed(let message):
                personalRoom = nil
                log("Couldn\u{2019}t read your personal room: \(message)")
            }
            do {
                let result = try await service.listScheduledMeetings()
                scheduledMeetings = result.meetings
                if let warning = result.warning { log(warning) }
                if scheduledMeetings.isEmpty && personalRoom == nil {
                    log("No scheduled meetings on this Zoom account. Recurring ones scheduled at zoom.us/meeting/schedule will show up here.")
                }
            } catch {
                log(error.localizedDescription)
            }
            isLoading = false
        }
    }

    // MARK: Changing

    /// Schedules a meeting on the account, then refreshes the list. Returns the new meeting (as the
    /// list has it) and its invite link; throws Zoom's error so the sheet can show it.
    func create(_ spec: NewMeetingRequest) async throws -> (meeting: Meeting, joinURL: String, topic: String) {
        let service = try requireService()
        let created = try await service.createScheduledMeeting(spec)
        if let result = try? await service.listScheduledMeetings() {
            scheduledMeetings = result.meetings
        }
        let meeting = scheduledMeetings.first { $0.id == created.id }
            ?? Meeting(id: created.id, topic: created.topic, startTime: nil,
                       isRecurring: spec.weekly, joinURL: created.joinURL)
        if !scheduledMeetings.contains(where: { $0.id == created.id }) { scheduledMeetings.append(meeting) }
        return (meeting, created.joinURL, created.topic)
    }

    /// What an edit sheet pre-fills from: the settings, and the invite (link, passcode).
    func loadForEdit(id: Int64) async throws -> MeetingEditLoad {
        prepare()
        return MeetingEditLoad(json: try await requireService().meetingDetails(id: id))
    }

    /// Saves an edit (either sheet): PATCH with only what changed, then read the meeting back,
    /// because Zoom answers 204 even when it keeps the old value (passcode rule, admin lock).
    /// `schedule` is true for a scheduled meeting (name and time are part of the edit).
    /// Never logs or reports the passcode.
    func saveEdit(id: Int64, original: NewMeetingRequest, request: NewMeetingRequest, schedule: Bool,
                  label: String) async throws -> MeetingEditResult {
        let service = try requireService()
        let body = schedule ? request.patchBody(from: original) : request.options.patch(from: original.options)
        if !body.isEmpty { try await service.patchMeeting(id: id, body: body) }
        let now: MeetingEditLoad
        do {
            now = MeetingEditLoad(json: try await service.meetingDetails(id: id))
        } catch {
            throw PersonalRoomSettingsError.couldNotConfirm
        }
        let kept = MeetingEditRules.kept(asked: request.options, original: original.options,
                                         now: now.request.options, invite: now.invite)
        let outcome = PersonalRoomSettingsRules.outcome(
            asked: !request.studentsJoinDirectly,
            after: .init(waitingRoom: !now.request.studentsJoinDirectly, hasPasscode: now.invite.hasPasscode,
                         authenticatedOnly: now.invite.authenticatedOnly))
        var reselect: Meeting?
        if schedule, let result = try? await service.listScheduledMeetings() {
            scheduledMeetings = result.meetings
            reselect = scheduledMeetings.first(where: { $0.id == id })
        }
        let sentence = MeetingEditRules.keptSentence(kept, waitingRoom: outcome)
        let names = request.options.changed(from: original.options).map(\.rawValue).joined(separator: ", ")
        log(kept.isEmpty ? "Saved \(label)." : "\(label): Zoom kept \(kept.map(\.rawValue).joined(separator: ", ")) as it was (asked: \(names)).")
        return MeetingEditResult(now: now, kept: kept, sentence: sentence, reselect: reselect)
    }

    /// Deletes the meeting and refreshes the list. The caller clears its own selection.
    func delete(id: Int64, name: String) async throws {
        let service = try requireService()
        try await service.deleteScheduledMeeting(id: id)
        scheduledMeetings.removeAll { $0.id == id }
        if let result = try? await service.listScheduledMeetings() {
            scheduledMeetings = result.meetings
        }
        log("Deleted \(name).")
    }

    private func requireService() throws -> any ZoomMeetingsService {
        prepare()
        guard let service = service() else {
            throw NSError(domain: "Greenroom", code: 27, userInfo: [
                NSLocalizedDescriptionKey: unavailableText()
            ])
        }
        return service
    }

    // MARK: The host key, warmed

    /// Warm the host key while the human reaches for Start: own meetings get host-started with a
    /// ZAK, and this fetch is pure network time otherwise sitting inside the start.
    @discardableResult
    func prefetchZAK(for number: String) -> Task<Void, Never>? {
        guard let service = service() else { return nil }
        return Task {
            if let zak = try? await service.fetchZAK() {
                prefetchedZAK = (number, zak, now())
            }
        }
    }

    /// The warmed host key for this meeting number, if it is still fresh (ten minutes).
    func freshZAK(for number: String) -> String? {
        guard let p = prefetchedZAK, p.meetingNumber == number,
              now().timeIntervalSince(p.fetchedAt) < 600 else { return nil }
        return p.zak
    }
}
