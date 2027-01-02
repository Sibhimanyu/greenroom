# Lab: the words both apps use

The website's words, and the Mac follows them. `{name}` is the laptop's name. The website keeps them in
`server/lab/web/lab-rules.js`, and `server/lab/test/lab-words.test.js` fails when a row here and the code differ.
Edit both together.

## Asleep, locked, on battery, waking (LA15)

| key | words |
|---|---|
| asleep | {name} is asleep. Open its lid or press a key. |
| locked | {name} is locked. Someone there has to unlock it. |
| screen_off | {name}’s screen is off. |
| on_battery | On battery. Plug it in to keep it online. |
| waking | Trying to wake {name}… |
| wake_failed | Nothing happened. The wake signal often does not get through on Wi-Fi. Open its lid or press a key. |
| windows_reach | A Windows laptop stays on when plugged in. Its screen cannot be turned on from here, and it sets no wake-up before a booking. |

Buttons and setting, the same in both apps: `Wake screen`, `Try to wake it`, `Stay online when plugged in`.

Who sees what: the switch and `Try to wake it` are for the owner and admins; `Wake screen` is for them and for the
host inside their session. `Try to wake it` is there only when another laptop of the lab, awake and plugged in, is on
the same network. Starting a session turns the screen on by itself.

## Updates (LA16)

| key | words |
|---|---|
| unsigned_update | This update is not signed by Greenroom Lab, so it was not installed. |

## Lost, not heard, permissions, battery, disk, ending soon

A laptop that **said it is going to sleep** is asleep (`asleep` above); one that **just stopped answering** has not been
heard: `lost`, with ` since 4:12 PM` after it when known, and `not_heard` the line under it. The short tags are `Asleep`
and `Not heard`; the server's refusal is "The laptop has not been heard. Check that it is awake and has internet."
Admin's list of laptops, outside a session, says `Offline` and `Last seen`.
`permissions` is shown with the two missing ones of the example.
`waiting_one` and `waiting_many` are `health.waiting` (CR33): on a laptop's page in Admin and, without the full stop, beside
the laptop where a session is started. Sizes are whole GB, rounded down; `under 1 GB` below that. `low_disk` shows from 10 GB free, in both places.

| key | words |
|---|---|
| lost | {name} has not been heard |
| not_heard | Check that it is awake and has internet. |
| permissions | Needs Screen Recording and Microphone on that laptop. |
| low_disk | {name} has 8 GB left. |
| waiting_one | 1 recording is waiting to upload (1 GB). |
| waiting_many | 3 recordings are waiting to upload (12 GB). |
| battery_low | The battery is low. |
| disk_full | The disk is almost full. |
| ends_in_10 | The booking of {name} ends in 10 minutes. |
| ends_in_2 | The booking of {name} ends in 2 minutes. |

## Permission names

macOS's own names, spelt this way everywhere a permission is named, in both apps: in Admin, in the session, on the Ask
button and in sentences ("Screen Recording is off.", "Input Monitoring is not allowed").

| key | words |
|---|---|
| permission_screen | Screen Recording |
| permission_camera | Camera |
| permission_mic | Microphone |
| permission_accessibility | Accessibility |
| permission_input | Input Monitoring |

## Starting a session (website and Mac)

The page's words, which the Mac app follows. Two or more laptops are named "Lab-01 and Lab-02".

- Title "Start a session"; fields "Name" and "Website to test"; button "Start session".
- Before sending: "Choose at least one laptop." · "At most 10 laptops." · "Give the session a name." · "The website must be a
  web address (http or https), with no user name or password in it."
- Under a laptop that cannot be chosen: "Asleep" · "Not heard" · "In another session" · "Needs a newer agent" · "Needs … on that
  laptop" (or "Missing a permission").
- Refused `asleep`: "Lab-01 is asleep. Open its lid or press a key." · "… are asleep. Open their lids or press a key on each."
- Refused `offline`: "Lab-01 has not been heard. Check that it is awake and has internet." · "… have not been heard. Check that they are
  awake and have internet."
- Refused `busy`: "Lab-01 is in another session." · "… are in another session."
- Refused `old_agent`: "Lab-01 needs a newer agent for live sessions. An admin can update it under Laptops." (… "need")
- Refused `permissions`: "Lab-01 is missing a permission. See what under Laptops." (… "are")
- Refused `no_access`: "You may not use Lab-01 now."
- Anything else: the server's sentence, else "Couldn’t start the session."

## Web addresses

Everywhere an address is typed (Start a session, Open a website or app), and on the server:

- One typed without `http://` or `https://` gets `https://` added ("shop.example.com", "localhost:3000").
- "://" names a scheme only before the first `/`, `?` or `#`: "example.com/?next=https://x.org" has none and gets `https://`.
- Refused: another scheme (`ftp:`, `javascript:`, `mailto:`, `file:`), a user name or password, a space, a backslash, no host.
- A session's website is at most 500 characters; an address to open at most 2000.
- Said when refused: at a start, the sentence above; in Open a website or app, "That is not a web address. Use http or https, with
  no user name or password."

The same rule is in `server/lab/web/live/live-rules.js` (`R.address`), `server/lab/appsail/live-fold.js` (`website`) and the Mac
app's `LabWebLink.check`.
