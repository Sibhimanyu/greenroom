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
