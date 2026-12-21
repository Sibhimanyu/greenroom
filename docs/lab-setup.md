# Setting up a Greenroom Lab

How to put a lab together: one control-room Mac running Greenroom Lab and up to four tester devices, each running `labagent` and the session helper, on a wired network of their own. Spec: `docs/specs/lab.md`. The wire contract: `Lab/Agent/PROTOCOL.md`.

**Status, in one line:** the host and the device software are built and the pieces are tested together on one Mac over loopback. Nothing here has been run on a real lab (real Ethernet, real service install, real shaping, real permissions). Read "Verified and not" before you trust a result.

## 1. The wired lab network

The lab network carries only the control room and the tester devices. Testers use Wi-Fi for the thing under test; the lab wire is how the control room reaches them, so shaping the Wi-Fi never disturbs the recording.

- One switch, no router, no gateway, no DHCP server. Use a fixed subnet, **10.77.0.0/24**, assigned by hand:
  - control room: 10.77.0.1
  - tester devices: 10.77.0.11, 10.77.0.12, 10.77.0.13, 10.77.0.14
  - subnet mask 255.255.255.0, router/gateway **empty**, no DNS.
- On each Mac: System Settings > Network > the Ethernet adapter > Details > TCP/IP > Configure IPv4: Manually. Leave "Router" blank, so the wire never becomes the default route for Wi-Fi traffic.
- Bonjour (mDNS) works on the link-local wire with no gateway. The agent advertises `_greenroomlab._tcp` on the wired interface only; the host browses only the interface it is told to (Devices > "Lab network").
- Use USB-C or Thunderbolt Ethernet adapters. Find each adapter's name with `networksetup -listallhardwareports` (for example `en5`).

## 2. The control room (the host)

1. Build: `Lab/scripts/check.sh` builds everything Lab needs (it also builds the pairing library, the debug `labagent` and the helper if they are missing) and runs the tests. The app is `GreenroomLab` in `.build/LabDerivedData/Build/Products/Debug/`.
2. Open Greenroom Lab > Devices. The line "Lab network: ..." shows which interface is used. Automatic picks the first wired Ethernet. If it says the wire is missing, plug it in or choose the interface with Change...
3. macOS asks once to allow Greenroom Lab to find devices on the local network. Allow it, or discovery is silent.
4. The host's own identity (a self-signed certificate) is made on first use and kept in the Lab folder; its password is in the login Keychain (`com.sibhimanyu.greenroom.lab.*`). Trusted agents are kept in the Keychain (`com.sibhimanyu.greenroom.lab.trust`).

## 3. A tester device (the agent and the helper)

Two parts: the **service** (`labagent`, runs as root from boot, shapes the Wi-Fi, talks to the host) and the **session helper** (`GreenroomLabHelper.app`, runs in the logged-in user's session, captures the screen, camera and mic, draws marks, injects input, plays the control room's voice).

Build them on the control-room Mac (or any Mac with Rust and Xcode):

```sh
source ~/.cargo/env
(cd Lab/Agent && cargo build --release -p labagent)       # Lab/Agent/target/release/labagent
Lab/Agent/helper/build.sh                                 # builds and tests the helper; the .app is in .build/LabHelperDerivedData
```

Install on the tester Mac (needs an administrator):

```sh
sudo mkdir -p /usr/local/libexec/greenroomlab
sudo cp -R GreenroomLabHelper.app /usr/local/libexec/greenroomlab/
sudo ./labagent install --wired en5 --wifi en0 --name "Lab Mac 1" --dry-run     # read what it will do first
sudo ./labagent install --wired en5 --wifi en0 --name "Lab Mac 1"
```

`--wired` is the lab Ethernet adapter, `--wifi` the Wi-Fi adapter that will be shaped. `--name` is what shows in Bonjour and on the host, so use something you are happy to broadcast. `labagent uninstall` removes every network rule, both launch jobs and the files (`--purge` also removes the identity and the trust store).

### Permissions on the tester Mac

The helper needs these. The first three prompt on first use; Screen Recording and Accessibility must be switched on by hand in System Settings > Privacy & Security, for **Greenroom Lab Helper**:

| Permission | Needed for | Without it |
|---|---|---|
| Screen & System Audio Recording | the tester's screen | no screen picture; the tile says why |
| Camera | the tester's face | no camera picture |
| Microphone | the tester's voice | no tester audio |
| Input Monitoring | the tester's clicks and keys in the event log | no `input.event`s |
| Accessibility | take control (injecting the observer's mouse and keys) | take control is refused with a sentence |

**Managed Macs (MDM).** Screen Recording, Camera and Microphone cannot be switched on silently for a standard user; a PPPC (Privacy Preferences Policy Control) profile can pre-approve some of them. Notes for whoever manages the fleet:

- The helper's code requirement is its bundle id `com.sibhimanyu.greenroom.lab.agent.helper` and its signing identity (read it with `codesign -dr - GreenroomLabHelper.app`). Debug builds are ad-hoc or development signed and will not match a profile written for a release signature: sign the helper you deploy and write the PPPC entry from that.
- As Apple documents PPPC (check your MDM and macOS version; none of this has been tried with this helper): Accessibility can be pre-approved for a signed app; Camera, Microphone and Screen Recording cannot be silently allowed, only denied, or (Screen Recording) left for a standard user to approve themselves. Plan on one hands-on visit per tester Mac for those prompts.
- No notarisation has been done. A Gatekeeper-blocked helper will not start.

## 4. Pairing

1. On the tester Mac: `labagent pair` (add `--user` or `--state-dir DIR` only for a development agent). It prints a 6-digit code and opens a 5-minute window. **Three wrong codes close the window.**
2. On the control room: Devices > Pair a device. The sheet lists the devices it found on the lab network. Pick the right one, type the code, Pair.
3. Success: the device appears in Devices with its name. The two Macs now remember each other's certificate fingerprint; nothing else can connect to the agent, and the host will connect to nothing else.
4. Errors the sheet shows in words: the device is not reachable (cable, subnet, "Lab network" setting), the window is closed (run `labagent pair` again), wrong code (with the tries left), not trusted (the device showed a different key: someone is in the middle, or the agent was reinstalled; remove it and pair again), timed out.
5. To end a pairing: on the tester, `labagent unpair "<host name>"`; on the control room, remove the device from Devices. Either side forgetting it is enough to stop the link.

## 5. A session

New session > pick the paired devices > start. The control room checks each agent's wired link first: **if the wire is missing the session will not start on that device** and the tile says so (R25), because shaping Wi-Fi while the control link rides on it would give a false result. Then per tile: network profile (Good Wi-Fi, Slow 3G, Patchy, Offline, or Custom...), marks, talk, take control (Esc releases).

## Verified and not

**Verified (automated, on one Mac):**
- Host rules: clock offset, fingerprints and trust store, framing and message encode/decode (including the shared helper fixture), mark and control coordinate mapping, custom profile limits (`Lab/scripts/check.sh`).
- End to end over loopback (`LabRealAgentLoopbackTests`): the Swift host pairs with a real `labagent` (a wrong code is refused with 2 tries left, then the right code pairs), connects over mutual TLS 1.3, syncs the clock, starts a session with Slow 3G (dry run: the agent prints the shaping commands instead of running them), receives H.264 and Opus from the real Swift helper's encoders in `--selftest` mode and decodes them with Greenroom's decoders, sends a mark, takes control and clicks, sends talk-back, stops, and is dropped when the agent unpairs it.
- The agent's own Rust tests and the helper's tests.

**Not verified (needs a real lab):**
- `labagent install` for real, `launchctl`, starting at boot.
- Real traffic shaping (`pfctl`/`dnctl`): only the generated rules are tested. Dummynet has no jitter, so jitter is approximated. Measure the real bandwidth, delay and loss before trusting a profile.
- Bonjour on a real wired interface and the host's `NWBrowser` against it; `IP_BOUND_IF` on real Ethernet; the host's interface pinning on a real adapter.
- The helper's real devices: ScreenCaptureKit, the camera, the microphone, the overlay window, the event tap, CGEvent injection, speaker playback; and all the permission prompts. Also the helper as a LaunchAgent, Gatekeeper, notarisation, multi-display.
- Reconnect timing across a real cable pull; a host Mac sleeping mid-session.
- The control-room UI by eye (the app was never launched for this work): the take-control capture view, the tile banner, the custom profile sheet, the Pair sheet with a real device.
- Windows and Linux agents (not written).
- MDM/PPPC deployment of the helper.
