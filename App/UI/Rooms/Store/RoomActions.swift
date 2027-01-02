//
//  RoomActions.swift
//  Greenroom Rooms
//
//  One closure per press, all doing nothing until a store fills them, so a render needs no engine.
//

import Foundation

/// The presses on a room’s own pictures.
struct RoomPictureActions {
    /// Add a picture: the Mac's chooser. `noScreen`: there is no audience screen yet. `said`: what went wrong,
    /// nil when nothing did.
    var add: (RoomPicturePlace, _ noScreen: Bool, _ said: @escaping (String?) -> Void) -> Void = { _, _, _ in }
    /// A picture dropped on the tile or the thumbnails.
    var drop: (URL, RoomPicturePlace, _ noScreen: Bool, _ said: @escaping (String?) -> Void) -> Void = { _, _, _, _ in }
    var pick: (String, RoomPicturePlace, _ noScreen: Bool) -> Void = { _, _, _ in }
    var remove: (String) -> Void = { _ in }
    /// The layout editor\u{2019}s: into the room, on no screen. Nil file: the Mac's chooser; nothing is said on Cancel.
    var bring: (_ room: UUID, _ file: URL?, _ done: @escaping (RoomPictureBrought) -> Void) -> Void = { _, _, _ in }
}

/// The Faces window (day 26).
struct RoomFacesActions {
    /// Opens it, or brings it to the front.
    var show: () -> Void = {}
    /// Its X: closed, and the room remembers.
    var close: () -> Void = {}
    var onlyTalking: (Bool) -> Void = { _ in }
    var keep: (UUID, RoomFacesKept) -> Void = { _, _ in }
}

/// The Gallery window.
struct RoomGalleryActions {
    /// Opens it, or brings it to the front.
    var show: () -> Void = {}
    /// Its X: closed, and the room remembers.
    var close: () -> Void = {}
    var page: (Int) -> Void = { _ in }
    /// Fills its display, and back.
    var fill: () -> Void = {}
    var keep: (UUID, Bool) -> Void = { _, _ in }
}

/// Room settings\u{2019} presses. They act on the room whose settings are up, open or not.
struct RoomSetupActions {
    var openFor: (UUID) -> Void = { _ in }
    /// The same, at "Picture".
    var changePicture: (UUID) -> Void = { _ in }
    /// One of the ten by name, or one of its own (`RoomArtRules.key`).
    var picture: (String) -> Void = { _ in }
    var close: () -> Void = {}
    /// The window\u{2019}s question threw the layout editor\u{2019}s draft away. Answers yes once.
    var layoutDiscarded: () -> Bool = { false }
    /// A room half set up, or changes not saved, that the closed window has to bring back.
    var keepsDraft: () -> Bool = { false }
    /// The page asked for is up.
    var tookAsk: () -> Void = {}
    var use: (ScreenUse, Bool) -> Void = { _, _ in }
    var part: (RoomAudiencePart) -> Void = { _ in }
    var audienceLayout: (RoomAudienceLayout) -> Void = { _ in }
    var piece: (SecondPiece) -> Void = { _ in }
    /// A ready-made layout of My display: exactly these.
    var pieces: ([SecondPiece], String?) -> Void = { _, _ in }
    var swap: () -> Void = {}
    var guests: () -> Void = {}
    var questions: () -> Void = {}
    var recordOnOpen: () -> Void = {}
    var keepsLastFive: () -> Void = {}
    var autoAdmit: () -> Void = {}
    var saysRunsOn: () -> Void = {}
    var shareOnOpen: () -> Void = {}
    var webControl: () -> Void = {}
    var personalLink: () -> Void = {}
    var lookUpPersonalLink: () -> Void = {}
    var countdown: (Int) -> Void = { _ in }
    var background: (String) -> Void = { _ in }
    /// A screen told "Not now" may be used again.
    var askAbout: (String) -> Void = { _ in }
    var laptop: (Bool) -> Void = { _ in }
    var separate: (Bool) -> Void = { _ in }
    var layout: (RoomRecordingMode) -> Void = { _ in }
    var includeMe: () -> Void = {}
    var audienceReactions: (Bool) -> Void = { _ in }
    var recordingReactions: (Bool) -> Void = { _ in }
    var shownReactions: (RoomShownReactions) -> Void = { _ in }
    var own = RoomOwnActions()
    var camera: (String?) -> Void = { _ in }
    var secondCamera: (String?) -> Void = { _ in }
    var callCameras: (RoomCallCameras) -> Void = { _ in }
    var onePicture: (Bool) -> Void = { _ in }
    var pictureLayout: (String?) -> Void = { _ in }
    /// "Reset layouts": asks first.
    var resetLayouts: () -> Void = {}
    var mic: (String?) -> Void = { _ in }
    var speaker: (String?) -> Void = { _ in }
    var extraMic: (String, Bool) -> Void = { _, _ in }
    var duplicate: () -> Void = {}
    var delete: () -> Void = {}
    var startOver: () -> Void = {}
    /// "Describe it": a new room of this name with these choices, opened.
    var make: (_ name: String, _ changes: [RoomChange]) -> Void = { _, _ in }
    /// The same page on a room you have: one change, that `undoChanges` takes back.
    /// The mark is what `undoChanges` takes back; nil when nothing was saved.
    var saveChanges: (_ room: UUID, _ changes: [RoomChange]) -> Int? = { _, _ in nil }
    var undoChanges: (_ mark: Int) -> Void = { _ in }
    /// False once something else has been changed since: the page stops offering Undo.
    var canUndo: (_ mark: Int) -> Bool = { _ in true }
    /// Waiting questions that turning them off now would take away.
    var questionsLost: () -> Int = { 0 }
    /// What "Describe it" can offer on this Mac now: signed in or not, guests or not.
    var builderFacts: () -> RoomChangeFacts = { .forBuilder() }
}

/// A room\u{2019}s own layouts: `actions.own` is the open room\u{2019}s, `actions.setup.own` the room\u{2019}s whose settings are
/// up. Choosing one is `chooseRecordingMode(.own(id))` or `setup.layout(.own(id))`.
struct RoomOwnActions {
    /// The editor\u{2019}s Save: replaces the one with its id, else adds it.
    var save: (RoomOwnLayout) -> Void = { _ in }
    var rename: (_ id: String, _ name: String) -> Void = { _, _ in }
    var duplicate: (_ id: String) -> Void = { _ in }
    /// Asks first.
    var delete: (_ id: String) -> Void = { _ in }
    /// The editor\u{2019}s draft, for the open room\u{2019}s canvas; nil as the editor closes.
    var draft: (RoomOwnLayout?) -> Void = { _ in }
}

/// Where changes can be waiting for a Save.
/// `draft`: a room half set up, or changes to a room that is not the open one.
enum RoomUnsaved { case layout, builder, draft, builderLayout }

struct RoomActions {
    var own = RoomOwnActions()
    /// The open room\u{2019}s "Reset layouts"; asks first.
    var resetLayouts: () -> Void = {}
    /// Old reports, and what was made before signing in.
    var after = RoomAfterActions()
    /// The layout editor, from the Recording panel or Room settings.
    var editLayout: (RoomLayoutEditRequest) -> Void = { _ in }
    /// The editor or "Describe changes" has changes not saved: closing the room says so.
    var unsaved: (RoomUnsaved, Bool) -> Void = { _, _ in }
    /// The window asks before it goes from now on.
    var guardWindow: () -> Void = {}
    /// The layout the editor has up, read as a tile\u{2019}s menu opens.
    var editedLayout: () -> String? = { nil }
    var faces = RoomFacesActions()
    var gallery = RoomGalleryActions()
    var keepSeen: (UUID, Set<String>) -> Void = { _, _ in }
    /// The room\u{2019}s own pictures.
    var pictures = RoomPictureActions()
    var setup = RoomSetupActions()
    /// An answer to "Share your screen?".
    var shareAsk: (RoomShareChoice) -> Void = { _ in }
    // MARK: Moving around
    var showRooms: () -> Void = {}            // the title bar's Rooms, and the Rooms segment
    var showRecordings: () -> Void = {}
    var showSettings: () -> Void = {}         // the app's Settings (the gear)
    var showRoom: () -> Void = {}             // the Room segment
    var showPastSessions: () -> Void = {}   // the room's recordings, beside the picture
    var showRoomSettings: () -> Void = {}
    var showRoomSettingsAt: (RoomSetupPart) -> Void = { _ in }   // the same, at one of its pages

    // MARK: The rooms list
    var openRoom: (UUID) -> Void = { _ in }
    var inviteToRoom: (UUID) -> Void = { _ in }
    /// The honey card's Start: a room with this name (empty is "New room"), opened with nothing selected.
    var startRoom: (String) -> Void = { _ in }
    var renameRoom: (UUID, String) -> Void = { _, _ in }
    var duplicateRoom: (UUID) -> Void = { _ in }
    var deleteRoom: (UUID) -> Void = { _ in }
    /// Your own room, which is not deleted: its settings as at the start, asked first.
    var startOverRoom: (UUID) -> Void = { _ in }
    /// The link somebody else gets their own copy of the room by.
    var shareRoom: (UUID) -> Void = { _ in }
    // "Past questions" (day 30).
    var openPastQuestions: (UUID) -> Void = { _ in }
    var closePastQuestions: () -> Void = {}
    var askAgain: (String) -> Void = { _ in }
    var deletePastQuestion: (String) -> Void = { _ in }
    var deletePastDay: (String) -> Void = { _ in }
    var deleteAllPast: () -> Void = {}
    var copyPastQuestions: () -> Void = {}
    var scheduleRoom: (UUID) -> Void = { _ in }

    // MARK: Title bar
    var fold: () -> Void = {}
    var unfold: () -> Void = {}
    var toggleMenu: () -> Void = {}
    var closeMenu: () -> Void = {}
    var askToClose: () -> Void = {}           // Close room: asks first
    var confirmClose: () -> Void = {}
    var cancelSheet: () -> Void = {}          // Cancel, Stay, Esc: never ends anything

    // MARK: The picture and the strip
    var dismissProblem: () -> Void = {}
    /// The toolbar\u{2019}s mark: the closed warnings are asked again.
    var showClosedWarning: () -> Void = {}
    var fixProblem: () -> Void = {}
    var openCameraSettings: () -> Void = {}
    /// The camera card's second button.
    var carryOnWithoutCamera: () -> Void = {}
    var showMyCamera: () -> Void = {}
    var watchSaved: () -> Void = {}
    var dismissSaved: () -> Void = {}
    var toastButton: () -> Void = {}
    /// OK on a helper\u{2019}s message.
    var helperNoteOK: (String) -> Void = { _ in }
    var toastSecondButton: () -> Void = {}
    /// The message is closed, and its button not pressed.
    var dismissMessage: () -> Void = {}

    // MARK: The bar
    var setMic: (Bool) -> Void = { _ in }
    var setCamera: (Bool) -> Void = { _ in }
    var chooseMic: (String) -> Void = { _ in }
    /// The speaker the call plays through; "" is "Same as the Mac".
    var chooseSpeaker: (String) -> Void = { _ in }
    var chooseCamera: (String) -> Void = { _ in }
    /// The open room\u{2019}s second camera (nil is Off), and what the call sees of the two.
    var chooseSecondCamera: (String?) -> Void = { _ in }
    var chooseCallCameras: (RoomCallCameras) -> Void = { _ in }
    var chooseBackground: () -> Void = {}     // background, look, camera shape
    var toggleSelfBubble: () -> Void = {}     // Show me in a bubble
    var share: () -> Void = {}
    var stopShare: () -> Void = {}
    /// "Participants see": One picture or Screen and camera, and One picture\u{2019}s layout (nil: the recording\u{2019}s).
    var chooseOnePicture: (Bool) -> Void = { _ in }
    var choosePictureLayout: (String?) -> Void = { _ in }
    var audience = RoomAudienceActions()
    var toggleAudienceScreen: () -> Void = {} // off: asks where; on: turns it off
    var toggleQuestions: () -> Void = {}
    /// Copies the link the audience asks at.
    var copyQuestionsLink: () -> Void = {}
    var switchQuestions: () -> Void = {} // More's switch: the setting alone, no panel
    /// The last 1 to 5 minutes (`RoomClipRules.lengths`).
    var saveClip: (Int) -> Void = { _ in }
    var pause: () -> Void = {}
    var resume: () -> Void = {}
    var record: () -> Void = {}
    var stop: () -> Void = {}
    var confirmStop: () -> Void = {}
    var markSection: () -> Void = {}
    var toggleCountdown: () -> Void = {}      // Record's menu: count down or not
    var chooseCountdown: (Int) -> Void = { _ in }   // Record's menu: seconds, 0 for none
    /// The camera menu\u{2019}s Background: what there is to have behind you in the open room, read when it is opened.
    var looks: () -> [RoomDeviceChoice] = { [] }
    var chooseLook: (String) -> Void = { _ in }
    var cancelCountdown: () -> Void = {}      // while `countdown` runs
    /// Opens the Share menu on "Participants see".
    var openPeopleSee: () -> Void = {}
    var keyAskDone: () -> Void = {}           // what a key asked for has been taken up, or has gone

    // MARK: Sheets

    // MARK: People
    var chooseTab: (RoomTab) -> Void = { _ in }
    var openAdd: (RoomAddPanel) -> Void = { _ in }
    var closeAdd: () -> Void = {}
    var closeCard: () -> Void = {}
    var showDoor: () -> Void = {}             // the "is waiting" pill: the door comes forward
    var toggleRecordingCard: () -> Void = {}
    var closeRecordingCard: () -> Void = {}   // the sounds card's X: closes that card and no more
    var letIn: (String) -> Void = { _ in }
    var notNow: (String) -> Void = { _ in }
    /// Refuses someone who is waiting.
    var turnAway: (String) -> Void = { _ in }
    var openPerson: (String) -> Void = { _ in }
    var closePerson: () -> Void = {}
    /// Send, on the Saved card.
    var sendSaved: () -> Void = {}
    /// Edit, on the Saved card.
    var editSaved: () -> Void = {}
    var copyLink: () -> Void = {}
    var copyMeetingID: () -> Void = {}
    /// The warning before the call\u{2019}s time limit, and the note once the call is on again.
    var tellCallEnding: () -> Void = {}
    var closeCallEnding: () -> Void = {}
    var closeCallOnAgain: () -> Void = {}
    var copyLaptopCode: () -> Void = {}
    var guestInvite: (String) -> Void = { _ in }
    var guestTyped: (String) -> Void = { _ in }
    var presenterInvite: (String) -> Void = { _ in }
    var presenterTyped: (String) -> Void = { _ in }
    var connectZoom: () -> Void = {}
    var signIn: () -> Void = {}               // starts the sign-in at once, then comes back to where it was pressed
    var addPhone: () -> Void = {}
    var addLaptop: () -> Void = {}
    var retryServices: () -> Void = {}
    var personMenu: (String, RoomPersonMenu) -> Void = { _, _ in }
    /// A presenter's computer sound: muted or not, and how loud (0 to 1). The person's id.
    var muteTheirSound: (String, Bool) -> Void = { _, _ in }
    var theirSoundVolume: (String, Float) -> Void = { _, _ in }
    var muteEveryone: () -> Void = {}
    var setLocked: (Bool) -> Void = { _ in }
    var setOnlyYouShare: (Bool) -> Void = { _ in }
    var setAudienceReactions: (Bool) -> Void = { _ in }
    var setRecordingReactions: (Bool) -> Void = { _ in }
    /// The Reactions panel: which are shown, and what is coming in.
    var openReactions: () -> Void = {}
    var setShownReactions: (RoomShownReactions) -> Void = { _ in }
    /// The host\u{2019}s own.
    var sendReaction: (String) -> Void = { _ in }
    var toggleReactCard: () -> Void = {}
    var closeReactCard: () -> Void = {}

    // MARK: Questions, feedback, chat, notes
    var putOnScreen: (String) -> Void = { _ in }
    var takeDown: () -> Void = {}
    var hideQuestion: (String) -> Void = { _ in }
    var markAnswered: (String) -> Void = { _ in }
    var sendChat: (String) -> Void = { _ in }
    var leaveNote: (String) -> Void = { _ in }
    /// Sends what is in the "Add a question" box.
    var addQuestion: () -> Void = {}
    var editFeedback: (String, String) -> Void = { _, _ in }
    var deleteFeedback: (String) -> Void = { _ in }
    var sawFeedback: ([String]) -> Void = { _ in }

    // MARK: More

    // MARK: Recordings and the Watch page (W-watch)
    var watch: (String) -> Void = { _ in }
    var leaveWatch: () -> Void = {}
    var closeRecordings: () -> Void = {}      // the room's own list, beside the picture
    var renameRecording: (String, String) -> Void = { _, _ in }
    var deleteRecording: (String) -> Void = { _ in }
    var showInFinder: (String) -> Void = { _ in }
    var saveRecordingCopy: (String) -> Void = { _ in }
    var stopSavingCopy: (String) -> Void = { _ in }
    /// What the line then says: copied, or that the link is off.
    var copyRecordingLink: (String) -> String = { _ in "" }
    // A clip's menu: the recording, then the clip.
    var showClip: (String, String) -> Void = { _, _ in }
    var saveClipCopy: (String, String) -> Void = { _, _ in }
    var deleteClip: (String, String) -> Void = { _, _ in }

    var confirmDelete: () -> Void = {}         // the delete sheet; `cancelSheet` keeps it
    var confirmDeleteAndStop: () -> Void = {}

    // MARK: Menus
    var signOut: () -> Void = {}
    /// The same rooms in the browser.
    var openWebApp: () -> Void = {}

    // MARK: Step 9 (W-engine)
    var askFromChat: (String) -> Void = { _ in }  // a guest's chat line, made a question
    var retryOpen: () -> Void = {}                // Try again on a room that did not open
    var retryGuest: () -> Void = {}               // Try again on the guest's page

    // MARK: Guest links (W-storage)
    var copyGuestLink: (UUID) -> Void = { _ in }   // makes one first when the room has none
    var makeNewGuestLink: (UUID) -> Void = { _ in } // asks first; only for a room that is not open

    // MARK: A phone's microphone (W-storage, step 18)
    var setPhoneMic: (String, Bool) -> Void = { _, _ in }

    // MARK: Send (W-watch, step 20)
    var youtube = RoomYouTubeActions()         // upload a recording (day 31)
    var openSend: (String) -> Void = { _ in }
    var closeSend: () -> Void = {}
    var sendAdd: (String) -> Void = { _ in }      // one address or several
    var sendRemove: (String) -> Void = { _ in }
    var sendTurnOff: () -> Void = {}              // asks first
    var sendEdit: () -> Void = {}                 // the cloud does not hold the edit yet
    var sendRetry: () -> Void = {}                // a copy to the cloud failed
    var sendUploadAgain: () -> Void = {}          // on the card, after its video was deleted from the cloud
    var sendYouTubeAgain: () -> Void = {}         // the same, after it was deleted on YouTube
    var uploadAgain: (String) -> Void = { _ in }  // the same, from a recording's row
    var sendAnyone: (Bool) -> Void = { _ in }     // turning it off asks first
    var sendCopyLink: () -> Void = {}
    var sendSaveFile: () -> Void = {}
    var sendConnect: () -> Void = {}              // opens the service's page in the browser
    var sendSignIn: () -> Void = {}
    var downloadRecording: (String) -> Void = { _ in }  // one that is only in the cloud
    var stopAnyoneLink: (String) -> Void = { _ in }     // the same: its link for anyone
    /// One part of a video file becomes a recording of its own, then its Send card opens. For Edit: any file, times in seconds of that file.
    var sendPart: (URL, ClosedRange<Double>, String) -> Void = { _, _, _ in }

    // MARK: Editing (step 20, E)
    /// A part cut from an edited render: the recording it came from (for its room), the render, its seconds, a name.
    var sendEditedPart: (URL, URL, ClosedRange<Double>, String) -> Void = { _, _, _, _ in }

    // MARK: Chat (W-storage, step 20 C)
    var chatSeen: () -> Void = {}             // the newest message is on screen
    var chatReply: (String?) -> Void = { _ in }  // nil: not answering after all
    var chatWriteTo: (String?) -> Void = { _ in } // a person's id; nil is everyone
    var chatOpenNews: () -> Void = {}         // the pill was pressed: the conversation it spoke of
    var chatPopOut: () -> Void = {}
    var chatBringBack: () -> Void = {}
    /// The people in their own window, and back.
    var peoplePopOut: () -> Void = {}
    var peopleBringBack: () -> Void = {}
    var chatSaveFile: (String) -> Void = { _ in }
    var chatSkipFile: (String) -> Void = { _ in }
    var chatShowFile: (String) -> Void = { _ in }
    var chatSendFile: (URL) -> Void = { _ in }
    var chatPickFile: () -> Void = {}
    var chatPaste: () -> Bool = { false }     // true: the pasteboard held a picture or file, now over the box
    var chatDropPending: (String) -> Void = { _ in }
    var chatCancelFile: (String) -> Void = { _ in }  // a line's id
    var chatRetryFile: (String) -> Void = { _ in }
    var chatOpenFile: (String) -> Void = { _ in }    // large, or fetched when it is not here
    var chatPlayer: (String) -> AnyObject? = { _ in nil }  // an AVPlayer for a video's line

    // MARK: Controls (night 2)
    var markMoment: () -> Void = {}
    var chooseOneWindow: () -> Void = {}
    var chooseWindow: (String) -> Void = { _ in }
    var closeWindowChooser: () -> Void = {}
    /// These are the bar\u{2019}s (`openingTheRoom`): no panel is beside a picture to be closed.
    var overOtherApps = false
    var setExtraMic: (String, Bool) -> Void = { _, _ in }
    /// A microphone's level now, 0 to 1; nil while nothing is heard. `meterMics` listens while a menu shows it.
    var micLevel: (String) -> Double? = { _ in nil }
    var meterMics: (Bool) -> Void = { _ in }
    var showSlideShow: () -> Void = {}
    var keepWindow: () -> Void = {}

    // MARK: Deleted rooms (library)
    var restoreRoom: (UUID) -> Void = { _ in }
    /// A deleted room, or every one that is offered: gone with no way back, asked first.
    var deleteForGood: (UUID) -> Void = { _ in }
    var deleteAllForGood: () -> Void = {}
    var retryClosing: () -> Void = {}         // the room that would not close
    /// The note about a room just deleted is put away.
    var dismissDeleted: () -> Void = {}

    // MARK: At the door (controls)
    /// The ids that were on the list when "Let all in" was pressed.
    var letAllIn: ([String]) -> Void = { _ in }
    /// "Let people in automatically", on or off, from the room itself.
    var chooseAutoAdmit: (Bool) -> Void = { _ in }

    // MARK: Drawing (bar)
    var toggleDrawing: () -> Void = {}
    var shareWhiteboard: () -> Void = {}
    var pickDrawTool: (RoomDrawTool) -> Void = { _ in }
    var pickDrawColor: (Int) -> Void = { _ in }
    var undoDrawing: () -> Void = {}
    var clearDrawing: () -> Void = {}

    // MARK: A separate recording layout (day 5)
    var recordSeparately: (Bool) -> Void = { _ in }
    var chooseRecordingMode: (RoomRecordingMode) -> Void = { _ in }
    /// A press in the Recording panel: chooses, gets ready, switches or clears Next (`RoomRecordingNext`).
    var pressRecordingLayout: (RoomRecordingMode) -> Void = { _ in }
    var takeNextLayout: () -> Void = {}
    var goBackLayout: () -> Void = {}
    var clearNextLayout: () -> Void = {}
    /// The editor\u{2019}s Save while recording: ready in Next. `keep` before it: the layout on now stays as it was.
    var stageRecordingLayout: (RoomRecordingMode) -> Void = { _ in }
    var keepRecordingLayout: (RoomOwnLayout) -> Void = { _ in }
    var toggleAlwaysIncludeMe: () -> Void = {}
    var recordingPanelPopOut: () -> Void = {}
    var recordingPanelBringBack: () -> Void = {}

    // MARK: Panels (day 11)
    /// Questions, Feedback and the audience screen out into a window, and the window gone again. Views use
    /// `popOut`, `putBack` and `closeWindow` (RoomModelPanels.swift), which work for every panel.
    var panelPopOut: (RoomPanel) -> Void = { _ in }
    var panelBringBack: (RoomPanel) -> Void = { _ in }
    /// "Recording layout": turns the layout on if it is off, and shows its panel.
    var openRecordingLayout: () -> Void = {}
    /// The panel\u{2019}s X: the recording keeps its own layout.
    var closeRecordingPanel: () -> Void = {}
    /// The door card\u{2019}s X: whoever waits keeps waiting.

    // MARK: Someone to help, invited by email (day 9)
    var sendInvite: (String) -> Void = { _ in }
    // The helper code, and who came with it.
    var helperCodeWanted: () -> Void = {}
    var helperCodeRetry: () -> Void = {}
    var helperCodeCopy: (String) -> Void = { _ in }
    var helperNewCode: () -> Void = {}
    var helperLetBack: (String) -> Void = { _ in }
    /// The door’s card for someone asking to help: the role the host gives them.
    var helperAdmit: (String, RoomRole) -> Void = { _, _ in }
    var helperTyped: (String) -> Void = { _ in }
    /// True: they can run the room.
    var helperSendAgain: (String) -> Void = { _ in }
    var helperWithdraw: (String) -> Void = { _ in }
    var helperCopyLink: (String) -> Void = { _ in }
    /// Whether this invited person may run the room.
    var helperChange: (String, Bool) -> Void = { _, _ in }

    // MARK: A laptop that shares while something else is shown (day 12)
    var showLaptop: () -> Void = {}
    var laptopNotNow: () -> Void = {}

    // MARK: From the web (day 26): confirmed or answered there, so nothing is asked here (`RoomWebControls`)
    var removeConfirmed: (String) -> Void = { _ in }
    var setQuestionsConfirmed: (Bool) -> Void = { _ in }
    /// Whatever the box here is writing to. False when it did not go.
    var sayToEveryone: (String) -> Bool = { _ in false }
    /// The same for a helper on the web: the words, and who wrote them ("Maya (Moderator)").
    var sayToEveryoneAs: (String, String) -> Bool = { _, _ in false }
    /// What the room last shared, started the way \u{201C}Share your screen?\u{201D} starts it.
    var shareStep: (RoomShareStep) -> Void = { _ in }
    var shareFacts: (_ windows: Bool) -> RoomShareFacts = { _ in RoomShareFacts() }
}
