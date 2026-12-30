//
//  SampleData.swift
//  Greenroom Rooms
//
//  The mockups' rooms, people, questions and recordings. Every word here is a sample: nothing is read from disk.
//

import Foundation

/// What only the sample pictures read of a sample state; the app never sets one.
struct SampleLook: Equatable {
    enum Output { case recording, remote, audienceScreen }
    /// Which place is drawn, and the layout each is drawn with.
    var output = Output.recording
    var recordingLayout = ""
    var remoteLayout = ""
    var audienceLayout = ""
    /// A bar menu open from the start.
    var openBarMenu: String? = nil
}

enum SampleData {
    /// Someone to help: one invited, one in.
    static let helpers = [
        RoomHelperInvite(id: "h1", email: "meera@example.com", name: "Meera", canRun: true, state: "joined"),
        RoomHelperInvite(id: "h2", email: "ravi.subramanian@example.com"),
    ]

    struct Room {
        var key: String
        var room: SavedRoom
        /// The line under its card.
        var line: String
        var tags: [RoomsTag] = []
    }

    /// How many days ago each was used, as their lines say: the hall talk is the newest.
    private static let used: [String: Double] = ["hall": 0, "off": 0.05, "cls": 0.1, "tut": 3, "a": 7, "b": 15,
                                                 "c": 22, "d": 26, "mine": 30]

    private static func room(_ key: String, _ n: Int, _ name: String, _ tint: RoomTint, line: String,
                             tags: [RoomsTag] = [], _ change: (inout SavedRoom) -> Void = { _ in }) -> Room {
        var saved = SavedRoom(id: UUID(uuidString: "00000000-0000-0000-0000-\(String(format: "%012d", n))")!, name: name, tint: tint)
        change(&saved)
        saved.lastUsed = used[key].map { Date().addingTimeInterval(-$0 * 86_400) }
        return Room(key: key, room: saved, line: line, tags: tags)
    }

    private static let screenTag = RoomsTag(kind: .audienceScreen, title: "Audience screen")
    private static let questionsTag = RoomsTag(kind: .questions, title: "Questions")
    private static let phoneTag = RoomsTag(kind: .camera, title: "Hall phone")
    static let remoteTag = RoomsTag(kind: .remotePeople, title: "Participants")

    static let rooms: [Room] = [
        room("mine", 1, "My room", .sage, line: "Just you"),
        room("hall", 2, "Hall talk", .honey, line: "Today, 4:00 PM", tags: [screenTag, questionsTag, phoneTag]) {
            $0.audienceScreen = .thisMac; $0.questionsOn = true; $0.lastAudience = 42; $0.lastPeople = 3
            $0.keptPeople = [KeptPerson(id: UUID(uuidString: "00000000-0000-0000-0000-000000000101")!, name: "Hall phone", kind: .phone)]
            $0.appsToOpen = ["com.apple.iWork.Keynote"]
            $0.schedule = RoomSchedule(weekdays: [], hour: 16, minute: 0)
        },
        room("cls", 3, "Morning standup", .terracotta, line: "Weekdays, 9:00 AM", tags: [screenTag]) {
            $0.audienceScreen = .thisMac; $0.remotePeople = .walkIn; $0.lastRemote = 4; $0.lastPeople = 5
            $0.schedule = RoomSchedule(weekdays: [2, 3, 4, 5, 6], hour: 9, minute: 0)
        },
        room("off", 4, "Office catch-up", .oat, line: "Last used today") {
            $0.remotePeople = .askToComeIn; $0.lastPeople = 3; $0.lastRemote = 2
        },
        room("tut", 5, "Tutorials", .wheat, line: "Last used Friday") { $0.lastShared = true },
        room("a", 6, "Design review", .oat, line: "Last used Monday") {
            $0.remotePeople = .askToComeIn; $0.lastPeople = 4; $0.lastRemote = 3
        },
        room("b", 7, "Podcast", .honey, line: "Last used 9 Dec") { $0.remotePeople = .askToComeIn; $0.lastRemote = 1 },
        room("c", 8, "Open house", .terracotta, line: "Last used 2 Dec") {
            $0.audienceScreen = .thisMac; $0.lastAudience = 60
            $0.keptPeople = [KeptPerson(id: UUID(uuidString: "00000000-0000-0000-0000-000000000102")!, name: "Door phone", kind: .phone)]
        },
        room("d", 9, "Interviews", .sage, line: "Last used 28 Nov") {
            $0.remotePeople = .askToComeIn; $0.lastRemote = 1; $0.lastShared = true
        },
    ]

    static func newRoom() -> SavedRoom {
        SavedRoom(id: UUID(uuidString: "00000000-0000-0000-0000-000000000099")!, name: "New room", tint: .sage)
    }

    static let people: [String: RoomPerson] = [
        "you": RoomPerson(id: "you", name: "You", tint: .sage, place: "This Mac", isYou: true),
        "nila": RoomPerson(id: "nila", name: "Nila", tint: .honey, place: "Participant", isRemote: true),
        "omar": RoomPerson(id: "omar", name: "Omar", tint: .terracotta, place: "Participant", isRemote: true),
        "maya": RoomPerson(id: "maya", name: "Maya", tint: .terracotta, place: "Showing their screen", micOn: false, cameraOn: false, isSharing: true),
        "phone": RoomPerson(id: "phone", name: "Hall phone", tint: .oat, place: "Phone", isYourDevice: true, micOn: false),
        "jon": RoomPerson(id: "jon", name: "Jon", tint: .oat, place: "Showing their screen", micOn: false, cameraOn: false, isSharing: true),
        "lee": RoomPerson(id: "lee", name: "Lee", tint: .sage, pass: .crew, place: "Moderator"),
        "ana": RoomPerson(id: "ana", name: "Ana", tint: .honey, pass: .crew, place: "Operator", isRemote: true),
    ]

    static let questions: [RoomQuestionLine] = [
        RoomQuestionLine(id: "q1", text: "Can I join from a phone?", asker: "Ravi", votes: 14),
        RoomQuestionLine(id: "q2", text: "Is each mic kept separate?", asker: "Sana", votes: 9),
        RoomQuestionLine(id: "q3", text: "Where do the clips go?", asker: "Kiran", votes: 4),
    ]
    static let feedback: [RoomFeedbackLine] = [
        RoomFeedbackLine(id: "f1", text: "Move the camera left a little.", byline: "Lee, just now"),
        RoomFeedbackLine(id: "f2", text: "Slide 4 has a typo.", byline: "Ana, at 12:40"),
    ]
    static let chat: [RoomChatLine] = [
        RoomChatLine(id: "c1", name: "Nila", text: "Sound is clear here.", toEveryone: true),
        RoomChatLine(id: "c2", name: "Omar", text: "Can you make the text bigger?", toEveryone: true),
    ]
    /// Id, the menu's name, the bar's short one.
    static let mics: [(id: String, name: String, short: String)] = [
        ("macbook", "MacBook Pro Microphone", "MacBook"), ("shure", "Shure MV7", "Shure MV7"), ("airpods", "AirPods Pro", "AirPods"),
    ]
    static let cameras: [(id: String, name: String, short: String)] = [
        ("macbook", "MacBook Pro Camera", "MacBook"), ("iphone", "iPhone Camera", "iPhone"), ("usb", "USB Camera", "USB"),
    ]
    static let code = "482 913"
    static let link = "https://greenroom.example/j/482913"
    static let address = "greenroom.example"

    // MARK: The slide shown as a shared screen
    static let slideTitle = "One room for the whole day"
    static let slideLine = "What changed this year"

    // MARK: After

    static let recordings: [RoomRecording] = [
        RoomRecording(id: "r1", name: "Monday morning", when: "Today, 10:16", length: "48:20", still: .you,
                      roomName: "Monday morning"),
        RoomRecording(id: "r2", name: "Monday morning", when: "Today, 9:30", length: "6:12", place: "Uploading, 60%",
                      still: .hall, roomName: "Monday morning"),
        RoomRecording(id: "r3", name: "Maya\u{2019}s room", when: "Yesterday, 18:20", length: "2:31", still: .you,
                      roomName: "Maya\u{2019}s room"),
        RoomRecording(id: "r4", name: "Town hall", when: "12 December, 11:00", length: "1:02:40", place: "In your cloud",
                      still: .hall, roomName: "Town hall"),
        RoomRecording(id: "r5", name: "Podcast with Maya", when: "2 December, 16:00", length: "41:05",
                      place: "3 people can watch", still: .person, roomName: "Podcast with Maya"),
    ]

    /// One room's own; a room that was never recorded in has none.
    static func recordings(of key: String) -> [RoomRecording] {
        key == "mine" ? [] : Array(recordings.prefix(3))
    }
}
