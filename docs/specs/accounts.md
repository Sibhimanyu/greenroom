# Accounts and the session library (A1–A9)

Status: planned 2026-12-18, not built. Owner decisions are marked (decided).

## A1 Who signs in
- Host: required, on the Mac (to save sessions to the account) and on the web.
- Operator: required (decided). The crew page asks an operator to sign in before the Operator role is given;
  the host's Allow as operator waits for it. Moderators: optional (decided). Audience: never.
- Methods: Zoho and Google only (decided). Catalyst Authentication, Hosted or Embedded type, with Google as a
  social login (Google Cloud OAuth client, Web application). No email-code login.

## A2 Where it runs
- One origin: the AppSail app (`greenroom.catalystappsail.in`, Development `greenroom-50047860247.development.catalystappsail.in`).
  Login, the crew page, the web app (`/app/`) and the API share it, so the Catalyst session cookie reaches the API.
  Not onslate.
- The API reads the signed-in user with `getCurrentUser` on the request; nothing trusts a user id sent by the page.
- ZAID and the Google client differ per environment: Development is set up first; Production is set up again before release.

## A3 Mac sign-in
- "Sign in" in the Mac app opens the browser at `/app/link?d=<device code>`; after login the page confirms the device;
  the Mac polls `/api/account/link/<device code>` and receives a long-lived device token (stored in the Keychain).
- The token is shown and revocable on the web account page (Devices). Signing out on the Mac deletes it.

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
