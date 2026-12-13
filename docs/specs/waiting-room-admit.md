# Waiting room: Admit all, and Admit shows it was clicked

Owner report, 2026-12-12: "When admitting people into the meeting from the waiting room I should have an Admit all button, and when I click Admit I get no feedback that I clicked it."

## Terms

**Admit**: let one person from the waiting room into the meeting. **Admit all**: let everyone waiting in. **Admitting**: Greenroom has asked Zoom and Zoom has not yet taken the person off the waiting list.

## Problem

Zoom answers an admit by taking the person off the waiting list, a second or two later. Until then nothing on screen changed, so a click looked like it did nothing and people pressed it again. Admit all was a plain text link, only in some lists, and not on the island notice.

## Requirements

### R1. Admit all

- R1.1. In every list that shows the waiting room (the People panel in the Meeting window, its pop-out, the People panel in a meeting view window, the Hands up window), with 2 or more people waiting, the section header has a button "Admit all (N)", N being how many are waiting.
- R1.2. With 1 person waiting there is no Admit all, anywhere.
- R1.3. Admit all uses the one existing Zoom call (`admitEveryoneWaiting`).
- R1.4. The island notice for someone waiting offers "Admit all" beside "Admit" when 2 or more are waiting, and only then.

### R2. Admit shows it was clicked

- R2.1. The moment Admit is clicked, that row's button reads "Admitting" with a small spinner and is disabled. A second click while it is admitting does nothing, so Zoom is asked once.
- R2.2. Admit all, when clicked, reads "Admitting N" (N is how many are still being admitted) with a spinner, is disabled, and every row it covers shows Admitting too.
- R2.3. Zoom confirms by taking the person off the waiting list (`onUserLeftWaitingRoom`, and the waiting list itself). The row then animates out and its Admitting state is forgotten. Admit all clears when the last of its people is confirmed.
- R2.4. If Zoom answers with an error, or nothing changes within 5 seconds, the button comes back at once and one plain line shows under the section header: "Couldn't admit Priya. Try again." (Admit all: "Couldn't admit everyone. Try again.") The line goes away after 6 seconds, or when the person tries again.
- R2.5. Zoom's own error and a timeout say the same words.
- R2.6. One shared model (`WaitingAdmitModel`) and one shared section (`WaitingRoomSection`) serve every list. No list keeps its own admit state.

### R3. Plain words and look

- R3.1. UI words say "meeting" and "everyone", never "class".
- R3.2. Colours come from `MeetingTheme` and `Brand` tokens; the island notice is the existing glass island. Motion is 200 ms ease-out and is instant under Reduce Motion.

## Rules (pure, tested in Tests/WaitingAdmitRulesTests.swift)

`WaitingAdmitState` holds who is being admitted and since when. It starts a click (refusing a second one for the same person), takes a confirm, takes a refusal, and on each look at the waiting list drops who has left (confirmed) and times out who has stayed 5 seconds. `WaitingAdmitWords` writes the button and the failure line.

## Status

| Requirement | Status |
| --- | --- |
| R1.1 to R1.4 | built |
| R2.1 to R2.6 | built |
| R3.1, R3.2 | built |

Not yet checked in a real meeting: Zoom's real timing between the admit call and `onUserLeftWaitingRoom` is assumed to be a second or two.
