# Accounts and the session library (A1–A9)

Status: planned 2026-12-18. Sharing the full editable session (WorkDrive as the hidden carrier, roles Can view / Can edit, versions) is built on top: see `docs/specs/workdrive-sharing.md` W70 to W99. A1 and A2 (web sign-in, operator sign-in) built 2026-12-18 on Development, untested signed in. A3 (Mac sign-in) and the minimum of A4, A5, A7, A8 built 2026-12-18, see "As built" under A3; the rest not built. Owner decisions are marked (decided).

## A1 Who signs in
- Host: required, on the Mac (to save sessions to the account) and on the web.
- Operator: required (decided). The crew page asks an operator to sign in before the Operator role is given;
  the host's Allow as operator waits for it. Moderators: optional (decided). Audience: never.
- Methods: Zoho and Google only (decided). Catalyst Authentication, Hosted or Embedded type, with Google as a
  social login (Google Cloud OAuth client, Web application). No email-code login.

### A1 as built (2026-12-18, build step 1)
- Catalyst Authentication on Development: Embedded type, Public Signup on, Zoho social login on. The code does not know the providers: the console decides what the form lists, so Google is a console change only.
- `/app/signin/` shows Catalyst's embedded provider-only form (`catalyst.auth.signIn(..., {signin_providers_only: true, css_url: '/css/embeddediframe.css', service_url})`) in a Greenroom page. `/app/` is the landing: signed in shows "Signed in as <name> (<email>)" with Sign out; signed out goes to the sign-in page; with `?next=` a signed-in person is sent on. `next` is a same-origin path only (`safeNext`), carried in `service_url` and also kept in sessionStorage in case Catalyst drops the query on its way back.
- (2026-12-20, `crew-signin-only`) Crew now sign in BEFORE they join: operators and moderators join only through an invite on their signed-in account (crew-invites.md), never with a code and a knock. The "Sign in to run the show" screen below stays only for a seat admitted before that change. A presenter needs no account (the presenter code and the host's Allow), but may be invited by email and then signs in and walks into `/present/` (crew-invites I40). `/cohost/` signed out says "Sign in to join the crew".
- Operator on the crew page: the host's Allow as operator (or promote) still succeeds at once, and the person sees "Sign in to run the show" with the embedded form. Deviation from "the host's Allow waits for it": the server gives the person no operator power until their crew session is bound to a signed-in user (`POST /api/cohost/<code>/signin`, the user is read from the request's session, not from the page). Until then they count as a moderator everywhere (no picture, no levels, not counted as watching, operator actions refused with code `signin_required`), so the Mac needs no change to stay safe. The two operator seats are held meanwhile.
- Moderators are never asked; a "Sign in" link in the crew sidebar lets one bind their user id too. The Mac gets `signedIn`, `userId` and `email` per crew member (crew list, `joined`, `role` and a new `user` event); other crew browsers get only `signedIn`. No Mac UI shows it yet; the Mac ignores the new event type.
- The binding lasts for the crew session; signing out on the web does not unbind a session already bound (the next join needs a sign-in again).
- The crew page can only sign in when it is served by the AppSail app itself (the Catalyst session cookie is on that origin). A crew page still on Slate shows "Continue there" to the AppSail address.
- Found on Development: the form is Catalyst's own page at `/accounts/p/<ZAID>/signin`, same origin as ours, so the CSP needs no extra frame origin there. Giving `css_url` makes Catalyst drop Zoho's main stylesheet for the form, so `/css/embeddediframe.css` styles the whole provider-only form (it hides everything but the "Sign in using" row and the provider buttons). Selectors target Catalyst's markup (`.fed_div`, `#login`, `.fed_2show`) and may need a touch when Google is added or Catalyst changes its page.
- Demo (#demo) fakes a signed-in user.
- Not done: Production (own ZAID and console setup), the Google client, any real sign-in test (only the signed-out answers were checked on Development).

## A2 Where it runs
- One origin: the AppSail app (`greenroom.catalystappsail.in`, Development `greenroom-50047860247.development.catalystappsail.in`).
  Login, the crew page, the web app (`/app/`) and the API share it, so the Catalyst session cookie reaches the API.
  Not onslate: `greenroom.onslate.in` is retired and only redirects here (keeping path, query and hash).
- The API reads the signed-in user with `getCurrentUser` on the request; nothing trusts a user id sent by the page.
- ZAID and the Google client differ per environment: Development is set up first; Production is set up again before release. Nothing in the code names a ZAID: `/__catalyst/sdk/init.js`, served by each app's own gateway, carries it.
- Built: `GET /api/account/me` (`appsail/auth.js`) answers `{signedIn, userId, email, name}` from `zcatalyst-sdk-node` `initialize(req)` + `getCurrentUser()`; a project collaborator or any failure reads as signed out. The `/app/` pages carry a strict Content-Security-Policy (scripts from here and static.zohocdn.com; frames from here and the Zoho/Catalyst account origins).

## A3 Mac sign-in
- "Sign in" in the Mac app opens the browser at `/app/link?d=<device code>`; after login the page confirms the device;
  the Mac polls `/api/account/link/<device code>` and receives a long-lived device token (stored in the Keychain).
- The token is shown and revocable on the web account page (Devices). Signing out on the Mac deletes it.

### A3 to A8 as built (2026-12-18)
- Mac: Settings > Account (every build from 1.17.0, owner 2026-12-22; signing in stays optional) > "Sign in to Greenroom" makes a device code (`POST /api/account/link`), opens `/app/link?d=<code>` (signed out: the embedded sign-in, then back; signed in: "Link <device name>?" and a button), and polls `GET /api/account/link/<code>` until the service hands out the device token once. Codes last 10 minutes; polls are limited. The service stores only the token's SHA-256 (`DeviceLink`); the Mac keeps the token in the Keychain and sends `Authorization: Bearer`. `auth.js` `userFor` reads the bearer token or the cookie. Sign out revokes (`POST /api/account/devices/current/revoke`) and deletes. `/app/` lists the account's Macs with Remove. The Thriveni dummy, "Post to Thriveni" and the Zoho Schools channel row are removed; YouTube keeps its own Google sign-in; the WorkDrive share is untouched.
- A4: End session on a signed-in Mac posts the record (`POST /api/library/sessions`, proved by the room's host key). The crew's emails come from the service's own crew list (`cohost.crewOf`), not from the Mac. The nightly cleanup skips codes with a `LibSession` row. Not done: the YouTube id is not sent by the Mac (the owner pastes a link on the session page), no re-save after a quit mid-session.
- A5 (minimum): `LibAccess` rows for the owner and signed-in crew; invite by email (host and operators, owner decision 2026-12-18), remove (host only); no invitation mail yet (the person sees it after signing in with that email).
- A5b: the session page's timeline under the video (clips, questions, notes, reactions on the video's clock) is specified in `session-timeline.md`.
- A6: notes with authors and reactions, questions (no hidden ones, no private replies), reaction totals, and private messages only from chats the reader was in.
- A7 v0: `/app/` lists mine and shared sessions; `/app/session/?id=` shows the video embed (YouTube, no-cookie), notes and questions in order, chats, and sharing. Not done: seeking the video from a note, search, delete a session or account. Mac: Sessions sidebar "Shared in Greenroom" (signed in only), read-only detail.
- A8: tables `DeviceLink`, `LibSession`, `LibAccess`, columns in `server/questions/README.md`; until they exist rows live in memory (`stored: "memory"`).

## A4 Saving a session
- A session started by a signed-in host belongs to that account (owner = user id). During the session nothing
  changes: notes, questions, messages, reactions already go through Catalyst (crew-catalyst-sync.md K1–K10).
- At End session the Mac sends the final record (title, times, crew list with roles and user ids where signed in,
  the take's timeline marks) and the nightly cleanup keeps owned sessions instead of deleting them after a week.
- The Mac keeps its local copy as today; the cloud copy is for the library and sharing.

## A5 The people list and invites (decided: email list with invites)
- Each saved session has a people list of email addresses. The host and every signed-in crew member are on it.
- Invite: type an email; Catalyst sends a mail with a link. Opening it asks for sign-in; the session is shown when
  the signed-in email matches an entry. Anyone else gets "This session wasn't shared with <email>".
- Who can invite: host and operators (proposed, to confirm). The host can remove anyone.

## A6 What each person sees
- Video (YouTube embed; Unlisted, because Private videos do not play embedded), notes with authors and reactions,
  questions (asked, answered, shown), the audience reaction graph, the crew.
- Private messages: each person sees only chats they were in, the host included (decided).
- Before the video exists: "Video not uploaded yet"; a pasted YouTube link is accepted.

## A7 The web app (`/app/`)
- Library: sessions owned by or shared with me; name, date, length, crew, counts. Search over titles, notes, questions.
- Session page: video left, timeline right; clicking a note or question seeks the video to its take time.
- Account: profile, signed-in devices (revoke), delete a session, delete my account and data.

### A7 as built (2026-12-18, the portal redesign; Development, untested signed in)
Owner feedback: the first `/app/` (a centred column of cards, "Back to Greenroom") was not a web app. Rebuilt as a real app shell, the same family as the crew page; this IS Greenroom, so no page says "Back to Greenroom" and the logo goes to Home.
- Shell (`site/app/shell.js`, `app.css`): left sidebar (logo, Home, Sessions, Shared with me, the user's avatar and name at the bottom with a menu: Account, Signed-in Macs, Sign out); top bar with the page title and a search box (`/` focuses it; on Sessions and Shared it filters titles, owners and crew names as you type, elsewhere Enter goes to `/app/sessions/?q=`); under 1024px an icon rail; under 640px bottom tabs (Home, Sessions, Shared, Account) and the avatar menu in the top bar. Light and dark (DESIGN.md tokens; lime is a fill, green text is `--green-text`). Focus rings, skip link, menu and tab keyboard handling, native `<dialog>`, reduced motion.
- Pages: `/app/` Home (greeting, Join a session with six code boxes and the home page's checks: audience code to `/ask/`, presenter code to `/present/` (no choice screen); recent sessions as cards with thumbnail, length, crew avatars, note and question counts; Shared with me; a getting-started card with the Mac download link while empty), `/app/sessions/` and `/app/shared/` (table, sort by date, live filter, teaching empty states, rows become cards on a phone), `/app/session/?id=`, `/app/account/` (profile, Signed-in Macs with Remove, WorkDrive Connected or Connect and Disconnect, Sign out), `/app/signin/` (split screen: what Greenroom is on the left, the Catalyst provider-only form on the right; `safeNext` and `css_url` unchanged), `/app/link` (restyled).
- Session page: header with title, date, length, owner and crew avatars and Share (host and operators; a dialog with emails, Can view or Can edit, the list of people, Remove for the host only); left the YouTube player (IFrame API from `www.youtube.com`, frame from `youtube-nocookie.com`; owner can Add or Change the link; without one "Video not uploaded yet"), and for a package session the Versions list (who saved, when); right the tabs Timeline, Questions, Notes, Messages (only my chats) and Reactions (bars per 10 s, click to seek). A note with a take time is a button that seeks the video; the item at the playhead is highlighted. Questions show the time since the session began.
- Server additions: the list rows carry `crew` (up to 6 names) and, for the newest 12 sessions, `noteCount` and `questionCount`; the detail's `reactions.buckets` is `[{t, take, n}]` per 10 s bucket.
- CSP on `/app/*` (`static-rules.js`): scripts from self, `static.zohocdn.com` and `www.youtube.com`; frames from self, the account origins, `www.youtube-nocookie.com` and `www.youtube.com`; images also `i.ytimg.com`.
- Site home (`/`): the code box stays the main thing (no account needed); "Sign in" top right, or "Your sessions" and an avatar menu when signed in. (2026-12-20: the team code no longer offers a crew choice.)
- Demo: on localhost, open `/app/#demo` (`site/app/demo.js`, remembered for the tab): a pretend account with sample sessions on every page. Tests: `test/app-rules.test.js` (pure rules `site/app/rules.js`), `account-pages.test.js`, `signin.test.js`, `library.test.js`.
- Cloud video (2026-12-18): with no YouTube id, the session page plays the cloud copy in an HTML5 player through the server's preview stream; notes seek it. Spec: `docs/specs/workdrive-sharing.md` W127 to W131.
- Cloud sessions (2026-12-18): Sessions has an All / In the cloud filter, cloud badge, versions count and "Shared with N" / "Only you"; the session page has the "Stored in <owner>'s WorkDrive" panel, Versions, Open in the Mac app (`greenroom://session?id=`) and, for the owner, Delete from the cloud. Spec: `docs/specs/workdrive-sharing.md` W100 to W119.
- Not done: search over note and question text (titles, owners and crew only), delete a session, delete my account and data, renaming a person's access in place (Remove and add again), pasting a WorkDrive link.

## A8 Data (Data Store, new tables)
- `Account` is Catalyst's own user (no table). `LibSession` (code, owner_id, title, started, ended, youtube_id, crew Long Text),
  `LibAccess` (session, email, role: owner|crew|invited, invited_by), `DeviceLink` (user_id, token_hash, name, created, last_seen).
- Existing `QSession`, `Question`, `CrewNote`, `CrewMessage`, `QReaction` gain nothing; `LibSession.code` joins them.

## A9 Build order
1. Catalyst Authentication on Development; web sign-in; operator sign-in on the crew page.
2. Mac device link; sessions owned by the host's account; cleanup keeps owned sessions.
3. Library and session page with the timeline beside the video.
4. People list and email invites.
5. Account page: devices, delete my data.


## A10 The editable session and WorkDrive (2026-12-18, built, untested live)
- `LibAccess.role` gains `editor` (invited with Can edit); `invited` stays Can view. `/share` takes `role: view|edit`; the library list and detail carry `hasPackage` and `canEdit`. New tables `WorkDriveLink`, `LibPackage`, `LibVersion` (columns in `server/questions/README.md`).
- A package-only library session (made by a Mac sharing a Record-mode session) has an empty `code`: it has no notes, questions or reactions and the nightly cleanup does not touch it.
- (Superseded 2026-12-18: the Mac has no separate page; shared sessions are rows of the Sessions list, filter "Shared with me", W110.) "Shared in Greenroom" on the Mac was the one list: the old WorkDrive "Shared with me" page is retired. Settings > Account holds Connect WorkDrive (the sharer's one-time step).

## A11 Every session is in the account from its start (one-truth Phase A, 2026-12-20; built locally, not deployed)

- **Rows at start, in every mode.** Meeting, Stage and Record each make their `LibSession` row when the session starts and the Mac is signed in; Stage's is the room row (with the room's code), the others are roomless (`POST /api/library/sessions {key, title, started, mode}`, key `l:<folder key>`, idempotent). The row id goes into the folder's `session.json` as `library: {id, key, rev}`. The list answer says `mode` (`meeting | stage | record`); the web list and session page show it (Meeting, Stage, Recording).
- **Signed out, or the call failed.** The session goes into a persistent queue (`Application Support/Greenroom/library-queue.json`). On sign-in (and at launch while signed in) ONE sheet offers "Add N sessions from this Mac to your account", all ticked. Ticked ones get their rows. Unticked ones are marked `localOnly` in `session.json` and never asked about again. "Not now" asks again next time. Quitting with the sheet up works (`SheetAllowsQuit`) and counts as "Not now". (Older folders that were never in the queue keep the existing "Add to your account" menu item.)
- **Empty sessions.** A session that left nothing is still removed from the Mac, and its row is taken back (`POST .../discard`; a failed discard is retried at the next sign-in).
- **The grid joins by id.** The Sessions grid draws the account's rows (cached in `Application Support/Greenroom/library-cache.json`, so it works offline and signed out) and joins them to folders by the stored `library.id`; a folder without one is matched the old way (share record, folder key, time span). Cards say Meeting, Stage or Recording; a row with no video says "No recording".
- **Zoom chat and reactions.** Public Zoom chat and Zoom reactions go to the account as ledger events (session-ledger.md L12); private chats never. Not yet done in this phase: auto-upload, rename, trash (Phases C and D).

## A12 A failing store is not an answer (2026-12-22, AS3 and AS4; not deployed)

- AS3. A device or session lookup that FAILS is not "signed out": every signed-in route, `/api/account/me` included, answers 503 `{error, code:'unavailable'}`, never 401 or `signedIn:false`, and nothing is remembered. Only "no such row" (or a 401 from Catalyst) is signed out.
- AS4. No memory fallback in Production (`x-zc-environment: production`, the header the SDK picks the Data Store by). A missing table or column in the account and library tables answers 503 `{error, code:'not_ready'}` and nothing is reported saved. Reads of these tables still read as empty there: `CrewPlan`, `LibRender`, `LibSectionClip`, `ConnectionVault`, `ConnectionToken`, `YouTubeJob`, `OwnerNudge` (which also keeps its memory copy). Development keeps the fallback.
- A bad value ("invalid value for column", too long, wrong type) is never read as a missing column.
- `GET /api/internal/schema` (`Authorization: Bearer <OPS_TOKEN>`) lists the tables and columns the Data Store lacks, against `appsail/schema.js`. Run it before anyone uses Production.

## A13 Queued work belongs to an account (Mac, 2026-12-22)

- **The id** is the server's `userId` from `GET /api/account/me` (`AccountStore.owner`, kept between launches in `greenroomAccountOwner`). While it is not known nothing queued is sent and nothing is dropped. A new link forgets the earlier one. A 503 from `/me` changes nothing.
- **Cloud uploads** (share and Save to cloud records, saved versions, renders, shared-video saves, section clips, the auto-save wait) carry the account that queued them. They start, resume, retry and relaunch only for it. Signing out stops them and keeps them: the running upload is suspended, not canceled, so the service is not told to forget it. The WorkDrive token and folder ids of the old account are forgotten. A session page with another account's queued work says "Waiting for <email> to sign in" with **Remove**, and a new upload of that folder is refused until then.
- **From before ids.** An upload record whose session the signed-in account owns (the library says so) becomes theirs. Other items that name a server session are sent and the server checks them; a refusal does not drop them. A record with no session goes only when a person presses for it.
- **Library writes** (`library-outbox.jsonl`, each folder's event outbox) replay only for their account; items from before ids get the first account known. Sessions waiting to be added are offered to their account, or to anyone when made signed out.
- **Own-app keys.** The key-sharing choice and edit times are per account; a new account is asked and nothing is uploaded before the answer. The earlier per-Mac values go to the account signed in at the first launch of this build, else are forgotten.
- **Saving the sign-in.** When the Keychain refuses the token, the Mac is not signed in, the token is revoked and the line says it could not be saved. Zoom's sign-in fails the same way.
- **A session the server closed as lost.** When this Mac's last take ends later (within 12 hours of the start), that end is sent (`/close`).

Not kept across a relaunch: the auto-save wait itself (as before).
