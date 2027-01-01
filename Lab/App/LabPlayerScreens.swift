//
//  LabPlayerScreens.swift
//
//  The player's side of the take's screens and trouble spots (docs/specs/lab.md R51): which screen is under the playhead,
//  the map of that screen only (cached per screen), the strip's cards, and the trouble spots beside the moments.
//
import Foundation

extension LabPlayerModel {
    /// The screens of the tester being watched, when known and the screen is shown.
    var screenFile: LabScreenFile? { screenHidden(selected) ? nil : screens.file }

    /// The screen under the playhead.
    var currentScreen: Int? { screenFile.flatMap { LabScreenShowRules.screen(atMs: currentMs, in: $0) } }

    /// The one screen the map is narrowed to, nil for everything.
    var heatScreen: Int? { heatScope == .thisScreen ? currentScreen : nil }

    var screenCards: [LabScreenCard] {
        if let cachedCards { return cachedCards }
        guard let file = screenFile else { return [] }
        let cards = LabScreenShowRules.cards(file, clicksMs: testerClicks)
        cachedCards = cards
        return cards
    }

    /// The map's events in one-second buckets, of one screen or (nil) of all. Built once for each.
    func heatTimeline(_ source: LabHeatmapMode, screen: Int?) -> LabHeatTimeline {
        let key = LabHeatKey(source: source, screen: screen)
        if let t = heatTimelines[key] { return t }
        guard let data = heatData else { return LabHeatTimeline() }
        let t: LabHeatTimeline
        if let screen, let file = screenFile {
            let all = heatTimeline(source, screen: nil).seconds.flatMap { $0 }
            t = LabHeatTimeline(LabScreenShowRules.events(all, on: screen, in: file))
        } else {
            t = data.timeline(source)
        }
        heatTimelines[key] = t
        return t
    }

    /// A card's map: everything that happened on that screen.
    func cardPoints(_ screen: Int) -> [LabHeatPoint] {
        let key = LabHeatKey(source: heatSource, screen: screen)
        if let p = cardPointCache[key] { return p }
        guard heatData != nil else { return [] }
        let p = heatTimeline(heatSource, screen: screen).points(fromMs: 0, nowMs: Int.max / 2)
        cardPointCache[key] = p
        return p
    }

    /// A card was chosen: go to the screen, and show a map if none is on.
    func showScreen(_ card: LabScreenCard) {
        seek(toMs: card.stillMs)
        if heatMode == .off { heatMode = .whole }
    }

    func forgetScreenCaches() {
        heatTimelines = [:]
        cardPointCache = [:]
        cachedCards = nil
    }

    /// Starts on the screens of the tester now watched (or leaves them when the screen is hidden).
    func openScreens(device: LabTakeContents.DeviceTracks) {
        // A streamed recording is never analysed here: it has the screens it came with, or none.
        guard !screenHidden(device.folderName), remote == nil || remote?.screens[device.folderName] != nil else { screens.close(); return }
        screens.open(take: takeURL, device: device.folderName, screen: device.screenFile, pointer: heatData?.pointer)
    }

    /// The trouble spots of the tester now watched, from what the take holds. Never written anywhere.
    func findTrouble() {
        guard let id = selectedDeviceID, heatData != nil else { troubleItems = []; return }
        let speech = events.filter { $0.kind == .testerSpeech && $0.device == id }.map { (start: $0.t, end: $0.payload.endMs ?? $0.t) }
        let found = LabTroubleRules.find(screens: screenFile, pointer: heatData?.pointer, keysMs: keysMs, speech: speech, events: events,
                                         device: id, totalMs: totalMs, inputWasOff: LabInputRules.wasOff(events, device: id))
        troubleItems = LabScreenShowRules.items(found, device: id, words: LabTroubleRules.words)
    }

    /// When the tester typed, from the machine's `events.json`.
    static func keyTimes(take: URL, device folderName: String) -> [Int] {
        guard let data = try? Data(contentsOf: LabTakeFiles.eventsURL(device: folderName, for: take)),
              let events = try? JSONDecoder().decode(RecordingEvents.self, from: data) else { return [] }
        return events.keys.map { Int(($0.t * 1000).rounded()) }
    }
}

struct LabHeatKey: Hashable {
    var source: LabHeatmapMode
    /// nil: every screen.
    var screen: Int?
}
