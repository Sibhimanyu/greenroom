# Bringing Greenroom Lab to main (plan)

Asked for by the owner 2027-01-02. Not started. Two apps and two web apps in one repository, each built and released on its own.

## The order (owner, 2027-01-02: "finish all this work", the architecture checks and their fixes, then "everything should be on main without interfering each other")
This goes before the steps below where they differ.

1. **Finish what runs now** and merge it: website (LA11, LA13, LA14, CR44, CR45), Mac app (the same), laptop (LA12, CR47, CR48, LA15). Player LW12 is merged.
2. **Architecture first where the next work builds on it:** one owner for "who is using this laptop" in the agent; one owner for a session in the Mac app; the take apart from the control room model.
3. **Build for both at once:** the side panel with private messages and the live heatmap (CR47, CR49); the Mac app in the same session as the web crew, recording on the laptop (CR39 step 2, CR46); the new player in the Mac app (LW12); LA15 and LA16 on the server and in the pages; app updates (LW13).
4. **Architecture checks again** on the finished code (Matt Pocock's codebase-design and code-review), then everything on the "After it" list below and whatever is new is fixed. Nothing on it waits until after the merge any more, except what a check shows to be wrong or not worth it, which is said to the owner.
5. **The split from Greenroom**, checked by itself:
   - Greenroom builds, tests and releases with `Lab/`, `server/lab/` and `docs/lab/` taken away; Lab builds without `App/`, `Tests/` and the root project. Both are tried in a copy.
   - Lab's server borrows modules from `server/questions` through `server/lab/build.sh` only. A change there runs Lab's tests and Greenroom's. What Greenroom gained for Lab is optional parameters and the header check, and with them unset it behaves as before.
   - Each has its own version numbers, tags, update feed, keys, AppSail app, tables, workflows and release scripts; neither script touches the other's.
   - Greenroom's recording fixes since Lab's copy (`Lab/scripts/shared-drift.sh`: 82 files changed) are read, and the ones Lab needs are taken over.
   - Checked 2027-01-02: both build and pass alone. Greenroom's own files changed for the split, and no others: `docs/download-link.js` (the
     Download button skips Lab's releases and looks at 100, not 15) and `scripts/publish-release.sh` (finds its release among 100, not 20).
     Greenroom's `release.sh` goes on updating `docs/lab/*.html`: that page has Greenroom's own Download button.
6. **Compare web and Mac** page by page (lab-same.md) and show the owner.
7. **The owner's first go:** Development, a new agent, the Mac app rebuilt, then the real try. What it turns up is fixed.
8. **The merge** as below. **The owner's second go** before the push to main.

2027-01-02: a trial merge with main has no conflicts.

## Before
1. Architecture checks (codebase-design and code-review), read-only. What would hurt Greenroom, or cost much more to change after the merge, is fixed first; the rest goes on a list.
2. The real try on one Mac laptop: join, session, recording, upload, playback. What it turns up is fixed.
3. Everything green on the branch: server/lab, agent workspace, `care` and `live`, helper, Lab app, Windows workflow.
4. Greenroom unchanged: its server tests, `scripts/check.sh`, and a read of every file outside Lab that the branch changes (`git diff --name-only <merge base> HEAD`, without `Lab/`, `server/lab/`, `docs/lab/`, `docs/specs/lab*`).

## The merge
5. A temporary worktree of `origin/main`. Merge the branch as one commit (squash), as 2.0.0 was. `docs/lab/latest` and the installers on main are the published ones: keep the newest of the two.
6. Look for what must not be public: keys, `dev.env`, `.catalystrc`, company addresses, `plans/`, model weights, recordings, people's names.
7. Run 3 and 4 again on the merged tree. Show the owner what goes in. Push only after their yes.
8. After the push: the site is up, both install commands still fetch the same release, Greenroom's update feed is untouched.

## Not part of it
Greenroom's Production, Lab's Production, releasing either Mac app and a new agent: each needs its own yes.

## Way back
One commit, so one revert. Nothing deployed depends on it: the site's `docs/lab/` is already on main and stays.

## What the checks found (2027-01-02)
Greenroom does not change for its users, and there are no secrets in the diff. Server tests pass on a trial merge.

**Before the merge**
**M1 to M12 are fixed on the branch (2027-01-02), with tests; none of it has been tried on a real laptop.** The laptop's part needs a new agent release, the Mac app's a new build.

Open, for the owner: may somebody use a laptop only during their booked hours (today a booking gives access from its approval until its last day ends, whenever nobody else has the laptop)? Where does saved chat go? Does a laptop of a lab that is also paired by code always need a booking?

- M1. Freeing a laptop or cancelling a booking takes back the access that booking gave, as giving it away does (CR25, LA8).
- M2. Access an admin ends during a recording stops control, talk and every other action at once; only the recording is saved first (CR7).
- M3. Removing a laptop, or deleting a lab, says first how many recordings are still waiting on it to be uploaded: they stay on that laptop.
- M4. A failed start of a session leaves no open session behind, web and Mac.
- M5. A laptop obeys, and sends the tester's input to, only the Mac whose session it is. During a web session a paired Mac can do nothing to it. "In use" counts a permitted Mac everywhere.
- M6. What a permitted Mac, a moderator or an operator may send is a list of what is allowed; anything not named is refused.
- M7. The tester's menu bar says Recording when the Mac records, too (CR35).
- M8. In the Mac app, a session that ends by itself during a recording stops and saves it, with everything a normal Stop does.
- M9. Every Stop recording in the Mac app asks first (menu bar, its rows, Command-period).
- M10. No real people's names in code, tests or Lab's specs.
- M11. A change to what Lab borrows from Greenroom's server runs Lab's tests by itself. Lab's check runs the agent's and the server's tests. A script lists what changed in Greenroom's originals of Lab's copies.
- M12. Spec text that is out of date.

**After it, in this order**
- Greenroom's recording fixes since the copy (writer exceptions, closing a layer, the mixer): before Lab's next release.
- One owner for "who is using this laptop" in the agent; one owner for a session in the Mac app; the take apart from the control room model. All three before a Mac host with web crew (CR39, step 2).
- Messages between page and laptop checked by one shared set of examples; the web session's decisions in the agent tested without Chrome. Before CR43.
- Upload consent and replay protection that work with more than one server: before Lab's server may run more than one instance.
- One way for a laptop to leave, WorkDrive in one module, one answer to "where is this recording".
- Unused code: pairing by code in the app, old menus, about a fifth of Lab/Shared.

**For the owner:** where the chat file goes (CR42); whether a laptop that is in a lab and also paired by code must always go through the lab.

**Installer files.** `docs/lab/install.sh` and `install.ps1` on this branch say that the set-up window joins a lab. They go to main together with the first agent release that has that window (0.1.15), never before it: the address people use serves main's copy.

**Architecture check of the Mac app, 2027-01-02.** Nothing in `Lab/` reaches Greenroom's data. Eleven faults are fixed before the test setup is updated: control that lapses or hangs, End session without internet, quitting, joining with no laptop, a failed start and its Try again, Cancel while starting, a lost server, and leftovers of an earlier session. After main:
- 36 files of `Lab/Shared` (8,104 lines) are held only by two functions of `Recording/CrashRecovery.swift` (`processStart`, `readableSeconds`): move those out, then the editor, renderer and export chain can go. Six more files have no user: `SoundCheckRules`, `WebSocketFraming`, `WifiCamIdentity`, `InputEventTracker`, `FirstFrameRules`, `SessionFolderRules`.
- In `Lab/App`, thirteen views and seven rule files have no user but tests, and so has pairing by code (keep `LabDigitBoxRules`).
- One "session laptop" interface with two adapters, so that `LabMachineWindow` stops asking which kind it has; `LabControlRoomModel` loses its forwards to `LabTake`.

**Before the Lab app is released:** `LabService.swift` has a placeholder server address for Release builds, and `SUPublicEDKey` is empty.
