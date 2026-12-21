# Connect when needed (web and server)

Status: built 2026-12-21 on the web and the server (branch `sibhimanyu/crew-v2-jit-web`); not deployed. The Mac follows in a separate pass. Untested against real Zoho and Google: the consent round trips (the `^` context in the OAuth state, the new tab closing itself) are covered by fakes and by reading the code, not by a live sign-in.

Rule (owner): a connection is asked for at the moment an action needs it, by the person whose connection it is, and after connecting they land back on the action and it carries on. Nobody hits a dead end.

**CW1. The click opens the tab.** A page never calls `window.open` after an `await`. `Shell.connect.open(kind, opts)` (`site/app/shell.js`) opens a blank tab inside the click, calls the server, then sets the tab's address (and closes it on an error). Where the browser refuses a tab, the same tab goes and the result page brings the person back. `next` is the path to come back to; it defaults to this page.
- CW1.1 `next` is a same-origin path: it starts with a single `/`; it is refused if it starts with `//` or `/\`, contains `//`, a backslash or a control character, is over 300 characters, or starts with `/api/` (those answer JSON). A refused `next` is dropped, not repaired. Server `connect-rules.js` `cleanNext` is the rule; `site/app/rules.js` `cleanNext` is its copy, and the server checks again on every hop.

**CW2. The state carries it.** `POST /api/workdrive/connect` and `POST /api/connections/youtube/connect` take `{next, tab}` (WorkDrive also takes `?next=&tab=1` on the web `GET`). The signed connect ticket and then the signed OAuth state carry `<id>^<context>` (`connect-rules.js` `withCtx`, `splitState`); a state with no context reads as before. The context is checked again when it comes back.

**CW3. The result page goes back.**
- CW3.1 Opened in a new tab (`tab`): the page says so on `BroadcastChannel "greenroom-connect"` (`site/shared/connect-done.js`, the page's own script; the page policy now allows `script-src 'self'`), then closes itself. The button is the fallback. The opener re-checks and carries on.
- CW3.2 Same tab with a `next`: the page returns there after one second (a meta refresh, no script) and has the button "Back to <where>".
- CW3.3 No `next`: the old page ("Go to your sessions").
- CW3.4 A failed connect shows "Back to <where>" instead of "Try again from your account" when a `next` is known.

**CW4. Resume, per action.** What a person was doing is kept in `sessionStorage` under `gr.resume.<session id>` (`rules.js` `resumeSave`/`resumeTake`): used once, dropped after 30 minutes.
- CW4.1 Share dialog: "Allow Zoho Mail" saves the people whose invite left from the Greenroom address (or did not leave); when Mail is on, the dialog resends those from the sender's own address and updates the delivery lines (`R.fallbackResend`). Same-tab return reopens the dialog and does it.
- CW4.2 YouTube dialog: Connect (or Reconnect) YouTube keeps the typed title, description, visibility, made-for-kids answer and video; the form comes back filled in with Upload focused. It never uploads by itself.
- CW4.3 People picker: the "connect" row opens the consent from the click; when the connect tab reports, the organisation is asked again and results appear.
- CW4.4 "Connect WorkDrive to edit" (a Can edit person) is a link with `next` = this session; the page re-checks on focus, when the tab shows, and on the connect message, and swaps the button for "Edit in Greenroom".
- CW4.5 Under each editor in the owner's share dialog: `needs_connect` says "<name> needs to connect WorkDrive. We'll set it up when they do." (words only); `owner_offline` says "Reconnect your WorkDrive to finish giving <name> access." with a Reconnect button (the owner's own connect, `next` = this session). Other states say nothing here (`R.editorLine`).

**CW5. Whose connection.** WorkDrive errors from `packages.js` carry `{error, code, who, message}` (`error` = `message`). `who` is `"you"` (the caller's own connection is the missing one: connect it) or `"owner"` (the owner must reconnect). An editor whose owner is offline and whose own WorkDrive is not connected gets `who:"you"`, `code:"not_connected"`; a viewer gets `who:"owner"`; the owner's own trouble reads `who:"you"`. The web shows a "Connect your WorkDrive" button for `you` and "<owner> needs to reconnect WorkDrive. Greenroom has told them." for `owner` (`R.connectPrompt`).
- CW5.1 When the owner's connection is the problem and the caller is not the owner, the owner is emailed once per session in 24 hours: subject "Reconnect WorkDrive for Greenroom", plain text, a link to `/app/account/#connections`, sent from the fixed sender through the invite mailer (`plans.js` `sendPlain`). It is recorded in `OwnerNudge (session, at)` and in memory (the memory copy holds when the table is missing). "Greenroom has told them" is only said when the email went or one went within the day.

**CW6. Viewers are never asked to connect anything.** A viewer's connection problems are always `who:"owner"`, words only. The Connect-to-edit button and the reconnect lines are for the owner and Can edit people.

**CW7. Expiry in the middle.** A WorkDrive refresh failure is a `who` error as in CW5. A YouTube upload that fails because the YouTube sign-in ran out has job code `reconnect`; a start refused for it answers 409 `reconnect`. The dialog shows "Reconnect YouTube" for both (`next` = this session, form kept).

**CW8. Blocked by an admin is not a dead end.** The page says what still works ("Sharing works; invites come from Greenroom's address"; for WorkDrive, sharing to view still works, saving and editing need the admin), offers "Back to <where you were>", and "Copy a note for your IT admin": a short request naming the app (Greenroom), its client ID and the scopes (`connect-rules.js` `adminNote`). The Mail-blocked line under the share and invite forms has the same button (`status.adminNote`).

Files: server `connect-rules.js`, `workdrive.js`, `workdrive-rules.js`, `youtube.js`, `packages.js`, `plans.js` (`sendPlain`), `app.js` (policy, wiring); web `site/app/shell.js` (`Shell.connect`, `connectButton`, `mailNote`), `site/shared/connect-done.js`, `site/shared/people-field.js`, `site/app/rules.js`, `session/session.js`, `session/youtube-publish.js`, `account/connections.js`, `upcoming.js`. Tests: `test/connect-when-needed.test.js`, `test/renders.test.js` (CW5), `test/app-rules.test.js` (CW1, CW4 to CW7). Needs one Data Store table, `OwnerNudge (session, at)`; without it the once-a-day rule holds only until the server restarts.
