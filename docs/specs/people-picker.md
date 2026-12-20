# Live email suggestions, the people picker (P1 to P20)

Status: decided 2026-12-20, contracts in `.context/plans/people-picker.md` and `photos-everywhere.md`. Server and web are built on branch `sibhimanyu/crew-v2-people-server`. The Mac side (`PeopleField.swift`, `PeopleFieldRules.swift`) is a separate branch. Not deployed, not tried against the real Cliq API since the test route, not tried on a real Data Store.

## Words
- **Recent**: a person the signed-in account has worked with. Shown first, tagged "Recent".
- **Org**: a person in the account's Zoho organisation, found through Zoho Cliq's Users API.
- **Org state** (`org`): `ok`, `needs_connect`, `needs_reconnect`, `refused`, `unavailable`.

## Server (`server/questions/appsail/directory.js`, rules in `directory-rules.js`)
- **P1** `GET /api/directory/search?q=<text>` answers `{people:[{email,name,source,zuid?}], org}`. `source` is `recent` or `org`. It takes the web cookie or the Mac's account bearer, the same as the library routes. Signed out is 401.
- **P2** Recent people come from five places: the people with access to my sessions (`LibAccess`), the owners of sessions shared with me, the emails on invites to my plans (`CrewInvite`, revoked ones left out), the hosts of my plans, and the crew emails saved on my sessions (`LibSession.crew`).
- **P3** A recent person matches `q` when the name starts with it, any word of the name starts with it, or the email contains it. Matching ignores case.
- **P4** Recent people rank by how well they match (name start, then word start, then email start, then email contains), then the newest contact first, then the most contacts, then the email.
- **P5** The answer has up to 5 recent people, then org people, with each email once (a recent person is never repeated as org) and 8 in all. The signed-in account's own email is never in the list.
- **P6** A `q` shorter than 2 characters (after trimming) asks no one in the organisation. It answers recent only, up to 8, and `org` says whether the organisation could be searched (so the box can show the connect row on focus).
- **P7** The organisation is searched with `GET https://cliq.zoho.<dc>/api/v2/users?search=<q>&limit=10&status=active&ignore_guests=true&user_type=org_user`, with the account's WorkDrive token (scope `ZohoCliq.Users.READ`). It works for a non-admin account.
- **P8** An org problem never fails the call. It answers the recent people and sets `org`: `needs_connect` (WorkDrive not connected or not set up), `needs_reconnect` (a connection from before the scope, or a refused refresh), `refused` (Cliq answered 401, 403 or another 4xx), `unavailable` (no answer, 5xx, or a reply that is not JSON).
- **P9** Answers are kept in memory per account and `q` for 60 seconds. A second identical search in that time asks neither the Data Store nor Zoho.
- **P10** One account may search 30 times a minute. The 31st is 429 `{error}`. Cached answers count. A different account is not affected.
- **P11** `q` is never logged, never put in an error and never kept beyond the cache key. It is cut to 60 characters.
- **P12** `GET /api/directory/recent` answers `{people:[...]}`: the recent people, up to 8, no org call.

## Web (`site/shared/people-field.js` and `people-field.css`)
- **P13** One component, `GreenroomPeopleField`, is used in every email box on the web: the share dialog (also the onward share by an editor, and the section share, which opens the same dialog), the invite dialog and the host field on the Scheduled page, and the section assignee box.
- **P14** After 200 ms without typing, it asks `/api/directory/search`. The list sits under the box: initials, name, email, and a "Recent" tag on recent people. A box that is focused and empty shows the recent people.
- **P15** Keys: Down and Up move, Enter or Tab picks the highlighted row, Escape closes, the mouse picks. With no row highlighted, Enter and Tab do what they did before (submit, move on).
- **P16** A several-email box shows each pick as a chip. Backspace in an empty box removes the last chip. Comma, space or Enter after a full email makes a chip. A one-email box (the host, the assignee) holds the picked email as its text.
- **P17** A full email that is not suggested is still allowed: the first row reads "Add <email>".
- **P18** When `org` is `needs_connect` or `needs_reconnect`, the last row reads "Connect WorkDrive to search your organisation" and links to Account.
- **P19** Accessible: the box is `role=combobox` with `aria-expanded`, `aria-controls` and `aria-activedescendant`; the list is `role=listbox` and rows are `role=option`.
- **P20** The look uses the tokens in DESIGN.md and `app.css`. No green is typed in; the Recent tag uses `--green-text`.

## Photos (plan `.context/plans/photos-everywhere.md`)
The web page used to load the picture from `https://contacts.<dc-domain>/file?...` with the reader's own Zoho cookies. Safari (ITP) and Chrome drop those third-party cookies, so the load was unauthenticated and failed. **P28** now `GET /api/directory/photo/<zuid>` (signed in; digits-only id) returns the image: our server fetches `GET https://cliq.zoho.<dc>/api/v2/users/<zuid>/photo` with the asker's WorkDrive-connection token (scope `ZohoCliq.Users.READ`, already required for search; no new scope; Cliq answers only inside the asker's organisation), keeps it 24 h in memory (a miss 1 h, 500 pictures, at most 300 KB each, image/jpeg|png|gif|webp only) and sends `Cache-Control: private, max-age=86400`. 404 when there is none (the initials stay). 240 pictures a minute per account. Not yet tried against the real Cliq photo endpoint. The Mac (`ZohoPhotoSession`) keeps its own way. `photos.js` uses the same-origin URL.
- **P21** A person has `zuid` (the Zoho user id, digits only) when it is known: always for org people that Cliq answered with one, and for a recent person the organisation also returned. A search answer's people are fed to `GreenroomPhotos.remember`.
- **P23** `GET /api/directory/people?emails=a@x.org,b@y.org` (signed in; same rate-limit bucket as search) answers `{photoHost?, people:{"<email>":{zuid,name}}}`. At most 50 addresses (lower-cased, each once, invalid dropped). Unknown people are absent. A lookup failure never makes it a 5xx. `photoHost` is `contacts.<dc-domain>` of the asker's data centre, or of the cache entry when the asker has no WorkDrive or no Cliq scope (then only the cache answers).
- **P24** The lookup asks Cliq `GET /api/v2/users?search=<email>&limit=5&status=active&ignore_guests=true&user_type=org_user` with the asker's WorkDrive token and keeps the row whose email equals the address. At most 4 lookups at once and 20 new ones a request (the rest next time). A failed lookup is not cached.
- **P25** The cache is shared by all accounts, keyed data centre + email: a hit lives 24 hours, a miss 1 hour, at most 5000 entries. Every search answer that carries people with a zuid fills it.
- **P26** (web) `shared/photos.js`, `window.GreenroomPhotos`: `decorate(avatarEl, email, zuid?)` keeps the initials and lays an `<img class="photo">` over them (`referrerpolicy="no-referrer"`, removed on error or when narrower than 8 pixels). Unknown emails go in one call every 30 ms; answers, misses too, are kept for the page and in `sessionStorage` for an hour. Demo mode (`#demo` on localhost) asks nothing. Used by `Shell.avatar` (so every `Sh.avatar` and `Sh.avatars` that has an email), the home page's account button and the people box. One CSS rule in `app.css` (`.av .photo, .pf-av .photo`).
- **P27** The organisation search asks Cliq for 50 people (`ORG_FETCH`) and ranks them (`rankOrg`): an exact name or address before the @ first, then the P3 order, ties in Cliq's order; the box shows the first 8 with the recent people.

## The box on focus
- **P22** A focused, empty box shows the recent people. With none (and nothing to connect), it shows one hint row "Type a name to find someone in your organisation". It is text only: arrows skip it and Enter or Tab never pick it (`kind: "hint"`, `pickableCount`). The box is `type="search"` with `name="pf<n>-q"`, `autocomplete="off"`, `data-1p-ignore`, `data-lpignore`, `autocorrect="off"` and no `inputmode`, so Safari's email AutoFill stays away; the native clear button is hidden. Every box says "Add people by name" (`plainText` strips "email" from any placeholder or label a caller passes, because Safari and the password managers read those words; the hint row says emails work too), has `data-bwignore` and `aria-haspopup`, and is never inside a form.

## Rules in code
The component's pure rules (the key handling, chip changes, the "Add" row, the row list) live in `people-field-rules.js` so node can test them. The demo server answers (`app/demo.js`) so the pages work with no server.
