# YouTube: several channels

Status: built (rules and wiring tested; real Google sign-in not tested).

Greenroom used to hold one Google sign-in and upload to the first channel of
`channels.list?mine=true`. Now someone connects several YouTube channels and
picks, per upload, which one the recording goes to.

## What YouTube allows

- A Google OAuth token is tied to one channel identity. When a Google account
  has several channels (brand accounts it owns or manages), Google's consent
  screen asks which one, and that token uploads only to that channel. So
  "Add a channel" is the Google sign-in run again, picking another channel there.
- Channels where the person only has YouTube Studio "Channel permissions"
  (an editor or manager added in Studio) usually are not offered, and cannot
  take uploads through the Data API. The owner can make the person a manager of
  the brand account instead. Settings says so under Add a channel.

## Requirements

**R1. The model.** built
- R1.1 `YouTubeChannel` has an `id` (channels.list `items[].id`). Saved JSON from before ids decodes, with an empty id.
- R1.2 A connected channel (`YouTubeConnectedChannel`) is: channel id, name, avatar, and the Google app (shared or own) that issued its token.
- R1.3 Each channel's refresh token is in SecretStore under `youtubeRefreshToken.<channelID>`. Access tokens are cached per channel.
- R1.4 The list is saved in UserDefaults (`youtubeChannels`) with `youtubeDefaultChannelID`, the last channel an upload went to. Both are excluded from settings files, like the old single channel.

**R2. Sign in.** built
- R2.1 Add a channel runs the Google sign-in, then reads the channel with the new token. The sign-in is not kept when no channel can be read (it is revoked).
- R2.2 A channel already connected has its token replaced and the old one revoked. Any other is appended. Other channels' tokens are never revoked.
- R2.3 Remove signs one channel out: revoke at Google, forget here.
- R2.4 invalid_grant for one channel forgets only that channel.

**R3. Moving the old sign-in.** built
- R3.1 A token stored under the plain key `youtubeRefreshToken` keeps working at once, as the `legacy` entry (name and picture from the old saved channel).
- R3.2 When its channel can be read (at launch for Greenroom's Google app; when Settings opens or an Add a channel finishes for the other), the token moves under its channel's key and the legacy entry is replaced. If that channel was connected meanwhile, the newer token stays and the legacy one is revoked.
- R3.3 Until it can be read, it stays as it is.

**R4. Uploading.** built
- R4.1 `YouTubeUploadDetails.channelID` says which channel; empty means the default. The job settles the id when it is queued, so a retry goes to the same channel.
- R4.2 The upload record in `session.json` keeps the channel id. Rename and Delete from YouTube use that channel's token. A record with no channel id uses the default.
- R4.3 Automatic upload after a recording uses the default channel. Cues' YouTube search uses the default.
- R4.4 Uploading from the sheet makes that channel the default.

**R5. Settings → YouTube.** built
- R5.1 In the chosen Google app's section: one row per channel (picture 28 pt, name, a Default tag on the default one when there are several, Make default, Remove), then Add a channel and the hint about Studio permissions. Sign out of all shows when there are two or more.

**R6. The upload sheet.** built
- R6.1 Several channels: a Channel menu (each channel with a tick on the chosen one, then "Add a channel…"). Starts on the default.
- R6.2 One channel: its name as plain text and a small Add a channel link.
- R6.3 A channel added from the sheet becomes the chosen one.

**R7. Errors.** built
- R7.1 A refusal of a known channel (forbidden, insufficientPermissions, youtubeSignupRequired, channelClosed, channelSuspended, channelNotFound) names the channel and says to check you own or manage it.

## Where

`App/YouTube/YouTubeChannelRules.swift` (pure, `Tests/YouTubeChannelRulesTests.swift`),
`YouTubeAuth.swift`, `CoordinatorController+YouTube.swift`,
`UI/YouTubeSettingsTab.swift`, `UI/YouTubeAccountViews.swift` (`YouTubeChannelList`),
`UI/YouTubeUploadSheet.swift`.
