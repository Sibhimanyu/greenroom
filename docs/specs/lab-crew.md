# Greenroom Lab: labs, admins, hosts and crew

Plan. Agreed with the owner 2026-12-31 unless marked (proposed). Not built. Follows [lab-web.md](lab-web.md) (its own web app, tables and address; account and WorkDrive shared with Greenroom).

## Words
- **Lab**: a named place with laptops and people. **Laptop**: a machine with the agent, belonging to one lab. **Session**: one host's round of testing on one or more laptops.
  **Tester**: the person at a laptop now. **Crew**: who the host invited to that session.

## People
| | Owner | Admin | Host | Operator | Moderator |
|---|---|---|---|---|---|
| Rename or delete the lab, choose admins, hand over ownership | yes | | | | |
| Laptops, requests, calendar, people, history | yes | yes | | | |
| Start a session on laptops they have access to | yes | yes | yes | | |
| Invite crew, end the session | | | own session | | |
| Control a laptop, draw, record, Next tester | | | own session | yes | |
| Watch, chat, write feedback, hold to talk | | | own session | yes | yes |

- **CR1.** Nothing is hard-coded. Any signed-in person can create a lab and becomes its owner; it is a row in Lab's tables. There is one lab for now, so
  "Create a lab" is only a small link under the laptop list, never a main button. If no lab exists yet, the page says so and offers it.
- **CR2.** A lab always has exactly one owner. Ownership is handed to an admin, who must accept. An owner cannot leave first. (proposed)
- **CR3.** Owners and admins never see other people's recordings unless they are shared with them.
- **CR4.** Every admin action is in History: who, what, when.

## Access
- **CR5.** Signing in is enough to see the list of labs and their laptops; there is no lab link to paste or copy. Someone without access sees each laptop's name,
  kind and whether it is free, never who is using it or what is tested. They ask from that list: laptops, dates, what is being tested. Admins get an email and decide: approve, decline, change dates. Access ends by itself. Regular hosts can be
  approved with no end date.
- **CR29.** Labs are only for people whose email is in the company's domain: seeing the list, asking, hosting, operating, moderating, being an admin and creating a lab. Anyone else gets a page that says so.
  The domain is a server setting (`LAB_EMAIL_DOMAINS`), not in the code; the server checks the signed-in account's email on every call, exact match, and lets nobody in if the setting is missing.
  Testers need no account. Recordings are limited the same way: only people of the domain can upload, be shared with, or watch (owner, 2026-12-31).
- **CR6.** A booking holds a laptop for its time. Two bookings cannot overlap on one laptop. The server decides, never the page.
- **CR7.** Removing a person or ending access closes their live connection at once.

## Laptops
- **CR8.** A laptop joins with the agent installed by its administrator: the agent shows a code, an admin types it in the lab's Laptops page, both sides confirm the lab's name. The laptop keeps
  its own key; the code works once, for 10 minutes.
- **CR9.** A laptop belongs to one lab. Removing it on the web, or `grlab leave` on the laptop, ends it.
- **CR10.** Pairing one laptop directly with one Mac, with no lab and no internet, stays as it is today.

## Sessions
- **CR11.** The session lives on the server; the host is a person. If the host drops, it goes on and an operator may take over.
- **CR12.** One controller per laptop at a time, released after 2 minutes unused. One talker per laptop at a time: hold to talk, others see who is talking. Your voice goes only to the laptop you have
  open. Who spoke and when is saved.
- **CR13.** Next tester: closes the recording, clears Lab's test browser, new calibration, new tester label.
- **CR14.** Ends when the host ends it; after 30 minutes with nobody connected; or overnight. Never during a recording. When a booking runs out during a recording, it finishes first. (proposed)
- **CR15.** Crew access ends with the session. Recordings go to the host's WorkDrive.
- **CR16.** Testers never see the chat, notes or names of the crew.
- **CR17.** Every chat message and note carries laptop, tester, recording and time.

## Settled after the first drawings (approved 2026-12-31)
- **CR21.** One request may name several laptops; an admin may approve some of them. One session may hold several laptops: crew, chat, website and tasks are shared; tester, recording, control,
  talk and Next tester are per laptop. "Record both" starts them together. You hear only the laptop you have open; the others show when their tester talks.
- **CR22.** Adding someone by email gives access at once and emails them; they can leave. Becoming an admin, or the owner, must be accepted.
- **CR23.** A host with no end date books free time straight from the calendar, with no approval. Everyone else asks.
- **CR24.** A waiting request shows on the admins' calendar as an outline and holds nothing. The first approved gets the time.
- **CR25.** Free up (admins): ends that laptop's part of the session after any running recording is finished and saved. The host is told who did it.
- **CR26.** Taking control: ask, and the controller says yes or no; the host can always take it.
- **CR27.** Someone with the session link but no invitation asks to join; the host picks the role.
- **CR28.** Only the owner sees role changes for admins, Rename lab and Delete lab. Delete confirms by typing the lab's name; laptops become unlinked; recordings stay with their hosts.

## Live connection from the web
- **CR18.** WebRTC, straight to the laptop on the same network; the server only introduces the two. Other networks later, with a relay. A small measured trial comes first.
- **CR19.** On the web the agent records on the laptop and uploads after. The laptop never holds the host's WorkDrive token: it gets a short-lived permission for that one upload.
- **CR20.** Every command is checked by the agent too: a short-lived, signed permission naming the laptop, person, role and expiry. A stolen page address or the server's word alone is not enough
  to control a laptop.

## Order
1. Lab's web app, sign-in, upload and recordings (being built).
2. Labs, people, laptops joining, requests, calendar, admin panel: [lab-admin.md](lab-admin.md) (screens approved, being built).
3. Sessions with crew, chat and feedback, the Mac app as host.
4. The WebRTC trial, then watching and control on the web.
5. Recording on the laptop, hosting fully from the web.
Screens are shown to the owner before each of 2 to 5.
