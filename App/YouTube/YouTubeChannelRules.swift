//
//  YouTubeChannelRules.swift
//  Greenroom
//
//  Several YouTube channels, and which one a recording goes to. The plain-value
//  side: the connected-channel record, where each channel's refresh token is
//  kept, the list's arithmetic (add, replace, remove, default), the upload
//  sheet's picker items, the words, and the one-time move of the old single
//  sign-in into the list.
//
//  What YouTube allows (the reason this is a list of sign-ins and not one
//  sign-in with a channel menu): a Google OAuth token is tied to ONE channel
//  identity. When a Google account has several channels (brand accounts it
//  owns or manages), Google's consent screen asks which one, and the token it
//  issues uploads only to that channel. So "Add a channel" is Google sign-in
//  run again, picking another channel there. Channels where the person only
//  has YouTube Studio "Channel permissions" (an editor or manager added in
//  Studio) usually are not offered, and cannot take uploads through the Data
//  API; the owner can make the person a manager of the brand account instead.
//
//  Pure: Foundation only.
//
import Foundation

/// One channel Greenroom holds a sign-in for. The refresh token is in the
/// Keychain under `YouTubeChannelRules.tokenKey(channelID:)`, never here.
struct YouTubeConnectedChannel: Codable, Equatable, Identifiable {
    /// The channel's id (channels.list `items[].id`), or `YouTubeChannelRules.legacyID`
    /// for the sign-in from before channels were listed, until its channel can be read.
    var id: String
    var name: String
    var avatarURL: String?
    /// The Google app that issued the token (and must refresh it).
    var app: YouTubeGoogleApp

    var channel: YouTubeChannel { YouTubeChannel(id: id, name: name, avatarURL: avatarURL) }
}

enum YouTubeChannelRules {

    /// The id of the single sign-in that existed before several channels.
    static let legacyID = "legacy"
    private static let refreshTokenKey = "youtubeRefreshToken"

    /// Where a channel's refresh token is kept in SecretStore: `youtubeRefreshToken.<channelID>`.
    /// The legacy sign-in keeps the old plain key, so it works untouched until it moves.
    static func tokenKey(channelID: String) -> String {
        channelID == legacyID || channelID.isEmpty ? refreshTokenKey : "\(refreshTokenKey).\(channelID)"
    }

    // MARK: channels.list

    /// Every channel in a channels.list?part=snippet&mine=true answer that has an id and a title.
    static func channels(fromChannelsList data: Data) -> [YouTubeChannel] {
        guard let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let items = json["items"] as? [[String: Any]] else { return [] }
        return items.compactMap { item in
            guard let id = item["id"] as? String, !id.isEmpty,
                  let snippet = item["snippet"] as? [String: Any],
                  let name = snippet["title"] as? String else { return nil }
            let thumbnails = snippet["thumbnails"] as? [String: Any]
            let avatar = ["default", "medium", "high"].lazy
                .compactMap { (thumbnails?[$0] as? [String: Any])?["url"] as? String }.first
            return YouTubeChannel(id: id, name: name, avatarURL: avatar)
        }
    }

    // MARK: The list

    static func channels(_ list: [YouTubeConnectedChannel], for app: YouTubeGoogleApp) -> [YouTubeConnectedChannel] {
        list.filter { $0.app == app }
    }

    /// Adds a channel, or replaces the entry with the same id (same place in the list).
    /// `replaced` says an earlier sign-in for this channel was swapped, so its old token is to be revoked.
    static func adding(_ channel: YouTubeConnectedChannel, to list: [YouTubeConnectedChannel])
        -> (list: [YouTubeConnectedChannel], replaced: Bool) {
        var next = list
        if let at = next.firstIndex(where: { $0.id == channel.id }) {
            next[at] = channel
            return (next, true)
        }
        next.append(channel)
        return (next, false)
    }

    static func removing(id: String, from list: [YouTubeConnectedChannel]) -> [YouTubeConnectedChannel] {
        list.filter { $0.id != id }
    }

    /// The list without channels whose token is gone (Google ended it: invalid_grant).
    static func keeping(_ list: [YouTubeConnectedChannel], hasToken: (String) -> Bool) -> [YouTubeConnectedChannel] {
        list.filter { hasToken($0.id) }
    }

    /// The default channel among `list`: the one with `defaultID`, else the first; nil when empty.
    static func defaultChannel(in list: [YouTubeConnectedChannel], defaultID: String) -> YouTubeConnectedChannel? {
        list.first { $0.id == defaultID } ?? list.first
    }

    /// The id to store as the default after the list changed: unchanged while that channel is still there,
    /// else the first channel's, else none.
    static func defaultID(afterChangeTo list: [YouTubeConnectedChannel], current: String) -> String {
        list.contains { $0.id == current } ? current : (list.first?.id ?? "")
    }

    /// The channel an upload or a later rename/delete uses: the one asked for when it is still connected,
    /// else the default. An old record with no channel id (nil or "") therefore uses the default.
    static func resolved(requested: String?, in list: [YouTubeConnectedChannel], defaultID: String) -> YouTubeConnectedChannel? {
        if let requested, !requested.isEmpty, let hit = list.first(where: { $0.id == requested }) { return hit }
        return defaultChannel(in: list, defaultID: defaultID)
    }

    // MARK: Settings rows

    enum RowAction: Equatable { case makeDefault, remove }

    struct Row: Equatable, Identifiable {
        var id: String
        var name: String
        var avatarURL: String?
        /// The "Default" tag, shown only when there is more than one channel to choose between.
        var isDefault: Bool
        var actions: [RowAction]
    }

    static func rows(_ list: [YouTubeConnectedChannel], defaultID: String) -> [Row] {
        let chosen = defaultChannel(in: list, defaultID: defaultID)?.id
        return list.map { c in
            let isDefault = c.id == chosen
            return Row(id: c.id, name: displayName(c), avatarURL: c.avatarURL,
                       isDefault: isDefault && list.count > 1,
                       actions: (isDefault || list.count < 2 ? [] : [.makeDefault]) + [.remove])
        }
    }

    static func displayName(_ c: YouTubeConnectedChannel) -> String {
        let name = c.name.trimmingCharacters(in: .whitespacesAndNewlines)
        return name.isEmpty ? "YouTube channel" : name
    }

    static func title(_ action: RowAction) -> String {
        switch action {
        case .makeDefault: return "Make default"
        case .remove: return "Remove"
        }
    }

    static func help(_ action: RowAction, channel: String) -> String {
        switch action {
        case .makeDefault: return "Uploads start on \(channel), and automatic uploads go there."
        case .remove: return "Signs \(channel) out here and tells Google to remove Greenroom\u{2019}s access to it. Videos already on YouTube stay."
        }
    }

    static let defaultTag = "Default"
    static let addButtonTitle = "Add a channel"
    /// Under Add a channel. Plain words for why a channel may be missing from Google's list.
    static let addHint = "Brand-account channels you own or manage show up when Google asks which channel. Channels you were only added to in YouTube Studio can\u{2019}t take uploads from apps; the owner can make you a manager of the brand account."
    static let signOutAllTitle = "Sign out of all"

    /// "2 channels connected", the account line when several are.
    static func summary(count: Int) -> String {
        count == 1 ? "1 channel connected" : "\(count) channels connected"
    }

    // MARK: The upload sheet's picker

    struct PickerItem: Equatable, Identifiable {
        enum Kind: Equatable { case channel(id: String), addChannel }
        var kind: Kind
        var title: String
        var avatarURL: String?
        var id: String {
            switch kind {
            case .channel(let id): return id
            case .addChannel: return "add-a-channel"
            }
        }
    }

    static let addPickerTitle = "Add a channel\u{2026}"

    /// Each connected channel, then "Add a channel…".
    static func pickerItems(_ list: [YouTubeConnectedChannel]) -> [PickerItem] {
        list.map { PickerItem(kind: .channel(id: $0.id), title: displayName($0), avatarURL: $0.avatarURL) }
            + [PickerItem(kind: .addChannel, title: addPickerTitle, avatarURL: nil)]
    }

    /// The channel the sheet starts on: the default.
    static func initialSelection(_ list: [YouTubeConnectedChannel], defaultID: String) -> String? {
        defaultChannel(in: list, defaultID: defaultID)?.id
    }

    // MARK: The move from one sign-in to many

    enum Migration: Equatable {
        /// Nothing stored from before, or already moved.
        case nothing
        /// A sign-in exists but its channel is unknown (offline, or Google refused for now): keep it as a
        /// legacy entry, working as before, until the channel can be read.
        case keepAsLegacy
        /// The channel is known: store the token under its own key, drop the legacy key and entry.
        case moveTo(YouTubeChannel)
    }

    /// `legacyTokenPresent`: the plain `youtubeRefreshToken` holds a token. `readChannel`: what channels.list said
    /// for it, nil when it could not be read.
    static func migration(legacyTokenPresent: Bool, list: [YouTubeConnectedChannel], readChannel: YouTubeChannel?) -> Migration {
        guard legacyTokenPresent else { return .nothing }
        if let readChannel, !readChannel.id.isEmpty { return .moveTo(readChannel) }
        return list.contains { $0.id == legacyID } ? .nothing : .keepAsLegacy
    }
}
