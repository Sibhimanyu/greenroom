# Setting up a Greenroom Lab

The admin reference. The friendly path, with pictures, is https://sibhimanyu.github.io/greenroom/lab/ (`docs/lab/index.html`).

How to put a lab together: one control-room Mac running Greenroom Lab and up to four tester devices, each running `grlab` and the session helper, on the same Wi-Fi. Spec: `docs/specs/lab.md`. The wire contract: `Lab/Agent/PROTOCOL.md`.

**Status, in one line:** the host and the device software are built and the pieces are tested together on one Mac over loopback. Nothing here has been run on a real lab (real service install over sudo, real permissions, several Macs on one Wi-Fi). Read "Verified and not" before you trust a result.

## 1. The network

There is no separate lab network. The control room and the tester devices are on the same Wi-Fi as everything else, and they find each other with Bonjour (`_greenroomlab._tcp`, announced by each agent, browsed by Greenroom Lab). Nothing to configure, no fixed addresses.

- **Video goes over the same Wi-Fi as the app under test.** The screen, camera and microphone streams of each tester device share the network the tester is testing on, so bandwidth, delay and loss results reflect a shared network, not a clean one. Keep that in mind when you read a session where the tester's page loads slowly.
- The Macs must be able to reach each other (same network, no client isolation on the access point; "guest" networks often block this).
- Everything between host and agent is mutual TLS 1.3 with pinned certificates: after pairing, each side only talks to the other's exact key, so other people on the same Wi-Fi can neither connect nor read the stream. (Anyone on the network can ask a device to show a pairing code, but the code appears only on the tester's screen, and asking is rate limited.)
- Agents listen on TCP **8770**. macOS may ask once to allow incoming connections for `grlab`; allow it.

## 2. The control room (the host)

1. Build: `Lab/scripts/check.sh` builds everything Lab needs (it also builds the pairing library, the debug `grlab` and the helper if they are missing) and runs the tests. The app is `GreenroomLab` in `.build/LabDerivedData/Build/Products/Debug/`.
2. Open Greenroom Lab and press **+ Add machine** (⌘N). The sheet has the install command, and the machines found on the network that are not paired yet, each with a **Pair** button. A banner on the Machines grid also says when one is ready to pair.
3. macOS asks once to allow Greenroom Lab to find devices on the local network. Allow it, or discovery is silent.
4. The host's own identity (a self-signed certificate) is made on first use and kept in the Lab folder; its password is beside it in `lab-host.pass`. Trusted agents are kept there too, in `lab-trust.json`.

## 3. A tester device (the agent and the helper)

Two parts: the **service** (`grlab`, runs as root from boot, announces itself with Bonjour, talks to the host) and the **session helper** (`GreenroomLabHelper.app`, runs in the logged-in user's session, captures the screen, camera and mic, draws marks, injects input, plays the control room's voice).

### The one-line install (the normal way)

On the tester Mac, in Terminal (needs an administrator):

```sh
curl -fsSL https://sibhimanyu.github.io/greenroom/lab/install.sh | sudo sh
```

It downloads the newest `lab-agent-v*` release of `Sibhimanyu/greenroom`, checks its SHA-256, puts `grlab` in `/usr/local/bin` and `GreenroomLabHelper.app` in `/usr/local/libexec/greenroomlab/`, then runs `grlab install`, which writes and loads the two launch jobs (`com.sibhimanyu.greenroom.lab.agent`, a LaunchDaemon; `com.sibhimanyu.greenroom.lab.helper`, a LaunchAgent). Run the same line again to upgrade: it stops the jobs, replaces the files and starts them. It is unsigned and not notarised; a file fetched with `curl` carries no quarantine flag, so Gatekeeper does not block it. (A tarball saved from a browser does; the script clears the flag.)

Options, as environment variables placed after `sudo` (for example `curl ... | sudo GRLAB_NAME="Lab Mac 1" sh`):

| Variable | Meaning |
|---|---|
| `GRLAB_NAME` | the name shown in Bonjour and on the host (default: the Mac's name) |
| `GRLAB_VERSION=0.1.1` | install that version instead of the newest |
| `GRLAB_TARBALL=/path/grlab-macos-0.1.1.tar.gz` | install from a local file (offline labs). A `.sha256` beside it is checked if present |
| `GRLAB_DRY_RUN=1` | print every action and change nothing (no root needed) |

It prints four numbered steps. Then a set-up window opens on the tester Mac: **Allow all** (the permissions, below), then pair it from Greenroom Lab (section 4). Remove everything with `sudo grlab uninstall` (`--purge` also forgets the identity and the trust store).

### The manual way

Build on the control-room Mac (or any Mac with Rust and Xcode):

```sh
source ~/.cargo/env
Lab/scripts/package-agent.sh                              # .build/lab-agent/grlab-macos-<version>.tar.gz (+ .sha256): grlab (arm64 + x86_64) and GreenroomLabHelper.app
```

Copy the tarball to the tester Mac and either run the installer on it (`sudo GRLAB_TARBALL=/path/grlab-macos-0.1.1.tar.gz sh docs/lab/install.sh`) or by hand:

```sh
mkdir grlab-pkg && tar -xzf grlab-macos-0.1.1.tar.gz -C grlab-pkg && cd grlab-pkg
sudo ./grlab install --name "Lab Mac 1" --dry-run     # read what it will do first
sudo ./grlab install --name "Lab Mac 1"                # copies grlab and the helper app (found beside it) into place, loads the jobs
```

`--name` is what shows in Bonjour and on the host, so use something you are happy to broadcast. `grlab uninstall` stops both launch jobs and removes the files (`--purge` also removes the identity and the trust store). The installed service's commands (`pair`, `status`, `unpair`, `logs`) talk to a root-only socket, so run them with `sudo`.

Publishing (maintainer): `Lab/scripts/release-agent.sh` builds the package and prints the `gh release create lab-agent-v<version>` command (a prerelease); it does not run it. `docs/lab/install.sh` is served by GitHub Pages from `docs/`.

### Updating the agents

Agents never update by themselves. To publish an update: raise `version` in `Lab/Agent/Cargo.toml`, run `Lab/scripts/release-agent.sh`, then run the `gh release create lab-agent-v<version>` command it prints. Both assets matter (the tarball and its `.sha256`), and the release must not be a draft.

Greenroom Lab asks GitHub for the newest `lab-agent-v*` release when its main window or the Add machine sheet opens, at most once an hour. A laptop on an older version shows **Update available** on its card. Press **Update to 0.2.0** in the card's ⋯ menu (under Agent), or **Update** in its window's inspector: it goes through Downloading, Checking, Installing and Restarting, then says **Updated to 0.2.0**. Update is faded while the laptop is being recorded (stop first) or is not on the network. The laptop needs internet access to github.com.

If the new version does not start within 30 seconds, the laptop puts the old one back by itself and the card says so. The same update can be run on the laptop: `sudo grlab update` (`--version X.Y.Z` for a particular one, `--dry-run` to read the steps first). Going back to an older version is done with the install command and `GRLAB_VERSION`.

A laptop whose agent is from before this feature needs the install command once. The log of an update is in `sudo grlab logs`.

### Permissions on the tester Mac

The helper needs these, and its set-up window asks for each. Camera and Microphone have a macOS prompt; Screen Recording, Accessibility and Input Monitoring are a switch for **Greenroom Lab Helper** in System Settings > Privacy & Security, which the window opens. The first three rows are required. Reopen the window with `grlab setup` on the tester Mac, or **Show setup** on its card; `sudo grlab status` lists the state of each. If the helper is not in a list, log out and in once.

| Permission | Needed for | Without it |
|---|---|---|
| Screen & System Audio Recording | the tester's screen | no screen picture; the card says why |
| Camera | the tester's face (and, with the experimental gaze heatmap, where they look) | no camera picture, no gaze heatmap |
| Microphone | the tester's voice | no tester audio |
| Input Monitoring | the tester's clicks and keys in the event log | no `input.event`s |
| Accessibility | take control (injecting the observer's mouse and keys) | take control is refused with a sentence |

**Managed Macs (MDM).** Screen Recording, Camera and Microphone cannot be switched on silently for a standard user; a PPPC (Privacy Preferences Policy Control) profile can pre-approve some of them. Notes for whoever manages the fleet:

- The helper's code requirement is its bundle id `com.sibhimanyu.greenroom.lab.agent.helper` and its signing identity (read it with `codesign -dr - GreenroomLabHelper.app`). Debug builds are ad-hoc or development signed and will not match a profile written for a release signature: sign the helper you deploy and write the PPPC entry from that.
- As Apple documents PPPC (check your MDM and macOS version; none of this has been tried with this helper): Accessibility can be pre-approved for a signed app; Camera, Microphone and Screen Recording cannot be silently allowed, only denied, or (Screen Recording) left for a standard user to approve themselves. Plan on one hands-on visit per tester Mac for those prompts.
- No notarisation has been done. A Gatekeeper-blocked helper will not start.

### Windows PCs

A Windows 10 or 11 PC joins the lab the same way: same app, same pairing, same cards. The Windows agent is new and has not been tried on a real PC yet.

**Install.** Open PowerShell **as administrator** on the PC and run:

```powershell
irm https://sibhimanyu.github.io/greenroom/lab/install.ps1 | iex
```

The same command is on the **Windows** tab of **+ Add machine**. It puts `grlab.exe` in `C:\Program Files\Greenroom Lab\` (added to the PATH) and sets it up as a Windows service that starts with the PC. The service starts the session helper (`grlab-helper.exe`) for whoever is signed in. Its identity and pairings are kept in `C:\ProgramData\Greenroom Lab`. Then pair it (section 4).

**Camera and microphone.** Windows has no Screen Recording, Accessibility or Input Monitoring switches. Only the privacy switches for camera and microphone can be off: Settings > Privacy & security > Camera (and Microphone), with access on for desktop apps too. The card says "Camera is blocked in Windows privacy settings" when it is.

**What is different in Greenroom Lab.** While you control a PC, ⌘ is sent as Ctrl. The keys menu has Windows chords (Alt+Tab, Ctrl+Esc, Ctrl+Shift+Esc, Alt+F4). Controls the PC does not have (Do Not Disturb, hiding desktop icons, and so on) are not shown.

**Update.** The same as a Mac: **Update available** on the card, then **Update**.

**Uninstall.** In PowerShell as administrator: `grlab uninstall` (`grlab uninstall --purge` also forgets the identity and pairings).

## 4. Pairing

1. On the tester Mac the agent is already running and announcing itself, and the set-up window is on "Now pair this Mac". On the control room: **+ Add machine**. The tester Mac appears under Nearby machines with a **Pair** button ("Setting up permissions…" until the required ones are allowed; pairing works either way). The window on the tester Mac may still say "Devices"; use **+ Add machine**.
2. Click **Pair**. The code appears in the set-up window; if that window is closed, a white card appears in the middle of the **tester's screen**: "Pairing with <control-room name>" and a 6-digit code, with a countdown (5 minutes). The code is shown only there; it is never sent to the control room.
3. The Pair sheet on the control room says "Type the code shown on <device>'s screen". Type it, Pair. **Three wrong codes close the window** (the card goes away; click Pair again for a new code). Cancel closes the window and hides the card.
4. Success: the machine appears as a card in the Machines grid and the code card disappears. The two Macs now remember each other's certificate fingerprint; nothing else can connect to the agent, and the host will connect to nothing else.
5. If the device cannot show a code (nobody is signed in on it, or the helper is not running or not allowed yet) the sheet says so and tells you to run `sudo grlab pair` on the device; type the code it prints instead (add `--user` or `--state-dir DIR` only for a development agent).
6. Words the sheet uses: the device is not reachable (same network? access point isolating clients?), busy (another control room is pairing), asked too often (wait ten seconds), wrong code (with the tries left), window closed or expired (click Pair again), not trusted (the device showed a different key: someone is in the middle, or the agent was reinstalled; remove it and pair again), timed out.
7. To end a pairing: on the tester, `sudo grlab unpair "<host name>"`; on the control room, choose **Remove…** in the card's ⋯ menu (under Agent). Either side forgetting it is enough to stop the link.

## 5. Using the machines

Greenroom Lab has two tabs: **Machines** (one card for each paired Mac, with a small live picture) and **Sessions** (past recordings).

- **Open a machine.** Double-click its card. It opens in its own window. **View** only watches. **Control** uses its keyboard and mouse: click the screen to type there, then press and release ⌃⌥ (or click outside the screen) to get your keyboard back.
- **Full screen.** Settings (⌘,) chooses what Control opens: full screen (the default) or the machine window. Hold ⌥ while pressing Control to do the other one. Full screen works while only viewing too (the toolbar button or ⌃⌘F): the bar at the top edge has Pointer, Draw and **Take control**. ⌃⌘F leaves full screen.
- **Talk.** Hold the Talk button, or hold the **right ⌥** key on its own for a moment (with any other key it just types). It does not talk while you type in a field or while a tester has your keyboard. A click on the button keeps talk on.
- **Listen, draw, volume, brightness.** These are in the machine window's toolbar. Volume and brightness need agent 0.1.3 (brightness works on a built-in display only).
- **Record.** Nothing is recorded or written to disk until you press Record. Use Record in a machine window or in a card's ⋯ menu (also right-click), or **Record all** at the top. A recording takes up to four machines and is saved as a session. It does not wait for a camera that is missing, off or not allowed.

### When a machine drops

- A machine that is silent for 5 seconds says **Not responding**, and after 15 **Reconnecting**. It comes back by itself.
- While it is silent, your clicks, keys and pointer moves for it are dropped (not saved up), and Lab says "input paused" once.
- Record still works: it starts with the machines that are answering, and the silent one joins the recording when it is back.
- Talk turns off 3 seconds after the machine is found silent. Press Talk again when it is back.

### Permissions, sharing and Wi-Fi on the tester Mac

- **Ask on <machine>.** When something was refused for a missing permission, or from the machine's inspector, **Ask on Lab-01** makes that Mac ask for it (the macOS prompt, or a card that opens the right Settings pane). Needs agent 0.1.5.
- **Stop Sharing.** If the tester presses **Stop Sharing** in the menu bar, the agent (0.1.6+) starts the screen and sound again by itself, and Lab says so. To leave them stopped, put `resume_after_user_stop = false` in `/Library/Application Support/Greenroom Lab Agent/config` on that Mac (needs sudo; read at the next session).
- **Wi-Fi is kept on.** The service (0.1.6+) turns Wi-Fi back on if it is switched off or disabled, and rejoins the last network. Tell whoever uses the Mac. `keep_network_on = false` in the same file turns it off; `sudo grlab config` shows the settings.
- **The network is locked.** (0.1.10+) Once Lab has been connected to a tester device over Wi-Fi, that device stays on that network. On Windows other networks disappear from the list. On a Mac switching asks for an administrator, and a switch that happens anyway is undone after a few seconds. Lab says "Tried to join another network". Tell whoever uses the device.
  - **From Lab** (the machine's inspector, or its card's ⋯ menu › Wi-Fi): **Let the tester change Wi-Fi (10 min)**, **Lock now**, or **Switch to** one of the device's saved networks. A switched device comes back by itself if Lab cannot reach it on the new one within about 30 seconds.
  - **Unlock a Mac:** `sudo sh -c 'echo "lock_network = false" >> "/Library/Application Support/Greenroom Lab Agent/config"'`
  - **Unlock a PC** (administrator PowerShell): `Add-Content "C:\ProgramData\Greenroom Lab\config" "lock_network = false"`
  - **Move to a new lab network:** unlock, switch the device, connect to it from Lab, then set it back to `true`. `grlab uninstall` also unlocks.

Controls marked "Needs agent 0.1.4" are faded because no agent has them yet. Network shaping ("Wi-Fi choking") is not part of Lab for now; see "Later" in `docs/specs/lab.md`.

## Verified and not

**Verified (automated, on one Mac):**
- Host rules: clock offset, fingerprints and trust store, framing and message encode/decode (including the shared helper fixture), mark and control coordinate mapping, pairing words and rules (`Lab/scripts/check.sh`).
- End to end over loopback (`LabRealAgentLoopbackTests`): the Swift host asks a real `grlab` for a code (`pair.request`), reads it off the real Swift helper's card in `--selftest` mode (a wrong code is refused with 2 tries left, then the right code pairs), connects over mutual TLS 1.3, syncs the clock, starts a session, receives H.264 and Opus from the real Swift helper's encoders in `--selftest` mode and decodes them with Greenroom's decoders, sends a mark, takes control and clicks, sends talk-back, stops, and is dropped when the agent unpairs it.
- The agent's own Rust tests and the helper's tests.

**Not verified (needs a real lab):**
- The set-up window on a real Mac: the permission prompts, the System Settings panes, noticing a grant and restarting, `grlab setup`, and the installer's finish text under sudo.
- `grlab install` for real, `launchctl`, starting at boot.
- A real update on a real Mac (root swap, restart, rollback under launchd, privacy permissions afterwards). The update path is tested with a temp install root and a stubbed `launchctl`.
- Bonjour between two real Macs on one Wi-Fi and the host's `NWBrowser` against it.
- The pairing card drawn by the real overlay window (the synthetic helper only reports it); its look on a real display.
- The helper's real devices: ScreenCaptureKit, the camera, the microphone, the overlay window, the event tap, CGEvent injection, speaker playback; and all the permission prompts. Also the helper as a LaunchAgent, Gatekeeper, notarisation, multi-display.
- Reconnect timing across a real cable pull; a host Mac sleeping mid-session.
- The control-room UI by eye (the app was never launched for this work): the Machines grid, the machine windows, the take-control capture view, the Pair sheet with a real device.
- The Windows agent on a real PC (the Windows section above). A Linux agent is not written.
- MDM/PPPC deployment of the helper.

## Experimental: gaze heatmap

The gaze heatmap (docs/specs/lab.md R44) is made from the tester's laptop camera and is only as good as that picture. Tell testers before a calibrated take: keep the laptop camera unobstructed (no sticker or cover, lid at a normal angle), sit with the face lit from the front (a window or lamp behind the screen leaves a silhouette), keep the head fairly still, and look at each dot until it moves. The calibration shows nine dots for about 14 seconds when the observer presses the eye button in the machine's window (or Calibrate Gaze in its card's menu). One calibration covers every recording until gaze is turned off or Lab quits; redo it if the tester changes seat or the card says Recalibrate. Glasses with glare and a second monitor off to the side both make it worse. Expect a few centimetres of error at best.
