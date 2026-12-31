//
//  RoomAssistantClaude.swift
//  Greenroom Rooms
//
//  How Claude Code is run shut in for "Describe it" (`Store/RoomAssistantRules` has the rest). Kept out of the rooms
//  folder: its flags are its own words, and one of them is a word no rooms screen may say. Pure.
//

extension RoomAssistantRules {
    /// No tools, no servers, no settings, no commands, nothing kept.
    static func claudeArguments(_ model: RoomAssistantModel) -> [String] {
        ["-p", "--model", model.model, "--effort", model.effort, "--tools", "", "--strict-mcp-config",
         "--setting-sources", "", "--disable-slash-commands", "--no-session-persistence", "--system-prompt", prompt,
         "--input-format", "stream-json", "--output-format", "stream-json", "--verbose", "--include-partial-messages"]
    }

    /// Words that speak of the screen the people in the room watch, of the saved video, and of a screen that is not
    /// the shared one (`RoomBuildStep.grounded`). Words people say, not words a screen shows.
    static let hallWords = "audience|projector|projected|tv|television|wall|hall|room|big screen|front"
    static let videoWords = "record|recorded|recording|recordings|video|file|saved|save|afterwards|copy"
    /// Words that say the people in the room see it, beside `hallWords`.
    static let theyWatch = "(everyone|everybody|students|the class|they) (\\w+ ){0,2}(see|sees|watch|watches)|for everyone|in here"
    /// Words that mean every screen.
    static let everywhere = "both|everywhere|every screen|all the screens|all screens"

    /// Words that can mean faces or people: with one of them a gallery is not the model\u{2019}s own idea.
    static let faces = "faces|people|peoples|everyone|everyones|everybody|students|class|attendees|videos|gallery|grid|them"
        + "|(participants|audience) (faces|video|videos)"
    /// Words with those in them that ask for no gallery: who sees or asks, and who is here.
    static let notFaces = "(everyone|everybody|people|they|students|the class) (in the room |in here |here )?"
        + "((should|can|will|must|may|gets to|needs to) )?(only )?(see|sees|watch|watches|ask|asks|send|sends|join|joins"
        + "|get|gets|read|reads|know|knows|scan|scans)"
        + "|for (everyone|everybody|people|the people|the class|students)"
        + "|(show|tell|let) (everyone|everybody|people|the class) (the|what|my|a)"
        + "|list of (who is here|people|everyone|names)|who is here|whos here|names of (people|everyone)"

    static let partAliases: [String: RoomLayoutRole] = [
        "screen": .screen, "slide": .screen, "deck": .screen, "presentation": .screen, "camera": .me, "myself": .me,
        "participants": .list, "everyone": .everyone, "faces": .everyone, "talking": .talking, "question": .question,
        "qr": .code, "logo": .picture, "names": .list,
    ]
}
