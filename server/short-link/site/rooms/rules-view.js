// The control page as data. An Operator and the owner: the live picture, and a dock with its buttons and the panels. A
// Moderator: the panels alone. Every panel is opened and closed from the dock, any number at once, in the dock’s order; a
// phone shows one at a time, the dock as its tab row. No DOM, no network, no clock of its own, so it runs under node too.
// It is part of rules.js (RoomsRules.view); load it after rules.js.
"use strict";
(function (root) {
  // How much of the recording "clip" may save: the Mac and the service accept these lengths and no others.
  const CLIPS = [[1, "Save the last minute"], [2, "Save the last 2 minutes"], [3, "Save the last 3 minutes"], [4, "Save the last 4 minutes"], [5, "Save the last 5 minutes"]];

  // What a screen reader calls a questions-page emoji; the others are read by their own name.
  const CLAPS = { "\u{1F44F}": ["clap", "claps"], "\u{1F44D}": ["thumbs up", "thumbs up"], "\u2764\uFE0F": ["heart", "hearts"], "\u{1F602}": ["laugh", "laughs"], "\u{1F62E}": ["surprise", "surprises"], "\u{1F389}": ["cheer", "cheers"] };

  function add(R) {
    // The questions page\u2019s taps as the Mac groups them: at most three kinds, never a name.
    R.crowd = (list) => (Array.isArray(list) ? list : []).filter((g) => g && typeof g.emoji === "string" && g.emoji && g.count > 0).slice(0, 3).map((g) => ({
      emoji: g.emoji, count: g.count, text: g.count > 1 ? g.emoji + " " + g.count : g.emoji,
      spoken: g.count + " " + (CLAPS[g.emoji] ? CLAPS[g.emoji][g.count === 1 ? 0 : 1] : g.emoji) + " from the audience",
    }));
    // Which reactions the audience screen and the recording draw. One emoji whatever its skin tone or variation mark.
    const same = (e) => e.replace(/[\uFE0F\u{1F3FB}-\u{1F3FF}]/gu, "");
    // The questions page\u2019s own picker.
    const PICKER = "\u{1F600} \u{1F602} \u{1F923} \u{1F60D} \u{1F929} \u{1F60E} \u{1F973} \u{1F92F} \u{1F62E} \u{1F62C} \u{1F605} \u{1F622} \u{1F62D} \u{1F621} \u{1F634} \u{1F914} \u{1F979} \u{1F91E} \u{1F44D} \u{1F44E} \u{1F44F} \u{1F64C} \u{1F64F} \u{1F4AA} \u{1F44C} \u{1F91D} \u{1F440} \u{1F525} \u2764\uFE0F \u{1F494} \u{1F4AF} \u2728 \u{1F389} \u{1F4A1} \u2705 \u274C \u2753 \u2757 \u{1F680} \u2B50".split(" ");
    // shown: the Mac\u2019s {list, everything, came: [{emoji, count}]}. ctx: {open, adding, place, off, press(label, list, everything, key)}.
    // The chosen ones in order, then what else really came, off, with how often.
    R.shownRow = (shown, ctx) => {
      const list = shown.list.filter((e) => typeof e === "string" && e), all = !!shown.everything;
      const have = new Set(list.map(same)), came = new Map();
      for (const g of Array.isArray(shown.came) ? shown.came : []) {
        if (!g || typeof g.emoji !== "string" || !g.emoji || !(g.count > 0) || have.has(same(g.emoji))) continue;
        const k = same(g.emoji), was = came.get(k);
        came.set(k, { emoji: was ? was.emoji : g.emoji, count: (was ? was.count : 0) + g.count });
      }
      const key = (e) => "shown:" + ctx.place + ":" + e;
      const full = list.length >= 24;   // the most the Mac keeps
      const dot = (emoji, on, count, say) => ({ emoji, on, count, say, press: ctx.press(emoji, on ? list.filter((x) => x !== emoji) : list.concat(emoji), all, key(emoji), !on && full) });
      const dots = all ? [] : list.map((e) => dot(e, true, 0, e + " shows"))
        .concat([...came.values()].sort((a, b) => b.count - a.count).map((g) => dot(g.emoji, false, g.count, g.emoji + " does not show, " + g.count + " came")));
      const flip = ctx.press("Everything", list, !all, key("all"));
      return { which: true, place: ctx.place, open: ctx.open, adding: ctx.adding && !all, dots,
        now: all ? "Everything" : list.length ? list.slice(0, 6).join(" ") + (list.length > 6 ? " +" + (list.length - 6) : "") : "None",
        more: all || full ? [] : PICKER.filter((e) => !have.has(same(e)) && !came.has(same(e))).map((e) => dot(e, false, 0, "Add " + e)),
        none: !all && !list.length ? "None will show." : "", all: Object.assign(flip, { chosen: all }) };
    };
    R.TABS = { controls: "Controls", chat: "Chat", questions: "Questions", feedback: "Feedback", people: "Participants", recording: "Recording", displays: "Displays" };
    // A phone\u2019s tabs, in this order.
    R.tabs = (op) => (op ? ["controls", "chat", "questions", "feedback", "people"] : ["chat", "questions", "feedback", "people"]);
    // A laptop\u2019s panels, in the dock\u2019s order. What a phone keeps in Controls is Recording and Displays there; the rest is in the
    // arrows beside the room\u2019s own buttons.
    R.dock = (op) => (op ? ["chat", "questions", "feedback", "people", "recording", "displays"] : ["chat", "questions", "feedback", "people"]);
    // Which panels are open: what was kept for this role (the dock\u2019s order, nothing unknown), else what a first visit shows.
    R.opened = (op, kept) => {
      const list = Array.isArray(kept) ? kept : op ? ["chat"] : ["chat", "people"];
      return R.dock(op).filter((id) => list.indexOf(id) >= 0);
    };
    // Where `n` open panels go in a stage `w` by `h`: {cols, rows, width (of them all; 0: whatever there is), max, below, span
    // (rows the first one takes, so no hole is left)}. An Operator\u2019s picture keeps at least 40% of the width.
    const GAP = 12;
    R.stage = (op, n, w, h) => {
      const out = { cols: n || 1, rows: 1, width: 0, max: 0, below: false, span: 1 };
      if (!n) return out;
      if (!op) {
        if (n === 1) out.max = 760;
        if (n === 4 && (w - 3 * GAP) / 4 < 280) { out.cols = 2; out.rows = 2; }
        return out;
      }
      const grid = (cols) => { out.cols = cols; out.rows = Math.ceil(n / cols); out.span = Math.min(out.rows, 1 + out.rows * cols - n); };
      // Upright (a tablet): the picture above, the panels under it.
      if (h > w) { out.below = true; grid(n > 1 && w >= 616 ? 2 : 1); return out; }
      const room = Math.floor(w * 0.6) - GAP, fit = (each) => Math.floor((room + GAP) / (each + GAP));
      // The picture stays the biggest thing: panels are no wider than they need.
      if (n === 1) { grid(1); out.width = Math.max(320, Math.min(420, Math.round(w * 0.29), room)); }
      else { grid(fit(300) >= 2 ? 2 : 1); out.width = out.cols === 2 ? Math.min(room, 2 * 330 + GAP) : Math.min(room, 420); }
      return out;
    };

    // m: {state (the Mac's snapshot), room, roomAt, role, own, owner, narrow, chatSeen, mac (true|false|null), live (our connection), cohosts, myId, pending, heard, notes, noteSeen,
    //     panel (a phone\u2019s tab the person chose), open (a laptop\u2019s open panels; unset on a first visit), pick ("camera"|"microphone": the list open in Controls), lastCamera, now, rolled,
    //     messages (private records with you in them), seen, talk (the open conversation, "" is Everyone), names (of people seen here), sendingTo, door (the owner's: who asks to help)}
    R.view = (m) => {
      const st = R.ahead(m.state, m.pending);   // with what is on its way already said
      const op = R.can(m.role, "record"), who = m.own ? "" : op ? "You\u2019re an Operator" : "You\u2019re a Moderator";
      const quiet = m.mac === false || !!(m.room && m.room.host === "lost");
      const off = quiet || !m.live;
      // Nothing is said while all is well. Our own line down is said only after a real wait, so it never flickers.
      const lost = !m.live && (!m.downAt || m.now - m.downAt >= R.DOWN_MS);
      const link = lost ? { text: (m.offline ? "You\u2019re offline." : "Can\u2019t reach the room.") + " Reconnecting\u2026", tone: "wait" }
        : m.live && quiet ? { text: m.own ? "Your Mac is offline. Waiting for it\u2026" : "Waiting for the host. Their connection was lost.", tone: "bad" } : { text: "", tone: "ok" };
      const wide = !m.narrow;

      const ids = R.tabs(op), tab = wide ? "" : ids.indexOf(m.panel) >= 0 ? m.panel : ids[0];
      // The dock\u2019s switches, only for panels there is something for: `pressed` while open; a count only while it is not.
      const has = (what) => !!st && Array.isArray(st.can) && st.can.indexOf(what) >= 0;
      // A "Reactions" switch: only while the Mac says it can be turned, and only an Operator\u2019s.
      const reactions = (word, type) => (op && has(word) && typeof st[word] === "boolean" ? { word, type } : null);
      const toAudience = st && reactions("audienceReactions", "setAudienceReactions"), toRecording = st && reactions("recordingReactions", "setRecordingReactions");
      const there = (id) => (id === "recording" ? !st || (has("layout") && (st.layouts || []).length > 0) || !!toRecording
        : id === "displays" ? !st || !!toAudience || (has("display") ? (st.displays || []).length > 0 : !!st.audience && (has("audience") || has("audiencePart"))) : true);
      const panelIds = wide ? R.dock(op).filter((id) => there(id)) : ids;
      const open = wide ? R.opened(op, m.open).filter((id) => panelIds.indexOf(id) >= 0) : [];
      const dock = (count) => panelIds.map((id) => { const pressed = wide ? open.indexOf(id) >= 0 : id === tab; return { id, label: R.TABS[id], pressed, count: wide && pressed ? 0 : count[id] || 0 }; });
      const tag = m.own ? "" : op ? "Operator" : "Moderator";
      if (!st) return { title: "", role: who, tag, link, off: true, ready: false, op, wide, bar: [], tabs: dock({}), tab, panel: null, cards: wide ? [] : null, strip: null, asks: {}, picture: false, take: "", notice: "", alert: "", saved: "", ask: null };
      const busy = {}; for (const p of Object.values(m.pending || {})) if (!p.done) busy[p.key] = true;
      const press = (label, type, args, extra) => { const key = (extra && extra.key) || R.key(type, args); return Object.assign({ label, type, args: args || {}, key, busy: !!busy[key], disabled: off || !!busy[key] }, extra || {}); };
      const take = R.take(m.room, m.roomAt);
      const rolling = !!st.recording;
      // The room's own controls: each only while the Mac says it can be done now (`has`). No list (an older Mac) offers none.
      // What names a press of the newer commands, so each waits for its own answer.
      const own = (label, type, args, extra) => { const key = [type].concat(Object.values(args)).join(":"); return press(label, type, args, Object.assign({ key, busy: !!busy[key], disabled: off || !!busy[key] }, extra || {})); };
      // The screen being chosen for, while the press is on its way.
      const waitingFor = (type) => Object.values(m.pending || {}).filter((p) => p.type === type).pop();
      // Never two of one id or one name: the second is dropped.
      const once = (list, name) => { const seen = {}; return (list || []).filter((x) => { if (!x || seen["i" + x.id] || seen["n" + x[name]]) return false; return (seen["i" + x.id] = seen["n" + x[name]] = true); }); };
      const theMac = m.own ? "Your Mac" : "The host";
      const ask = (kind, confirm) => ({ ask: kind, confirm });
      // A press that answers a question drawn where it stands takes that question\u2019s words and kind.
      const answerTo = (prompt, i, type, args, extra) => press(prompt.presses[i].words, type, args, Object.assign({ kind: prompt.presses[i].kind }, extra || {}));
      // A choice that is already made cannot be made again.
      const choice = (label, type, args, chosen) => press(label, type, args, { chosen, disabled: off || chosen || !!busy[R.key(type, args)] });

      // Laptops: only the Mac's own list; a laptop without a card of its own is the presenter line.
      const presenter = st.presenter || {};
      const cards = (st.slideCards || []).filter((c) => c.isPresenter);
      let laptops = [];
      const LAPTOP_GONE = ask("remove", R.PROMPTS.removeLaptop());
      if (op) {
        if (cards.length) {
          laptops = cards.map((c) => ({
            name: c.name || c.title || "A laptop", line: c.onAir ? "Showing their screen" : c.standby ? "Standing by" : "Connected",
            presses: [c.onAir ? press("Stop sharing", "stopPresenting") : c.standby ? null : press("Show their screen", "pickSlide", { slideId: c.id }),
              press("Remove", "removePresenter", Number.isInteger(c.slot) ? { slot: c.slot } : {}, LAPTOP_GONE)].filter(Boolean),
          }));
        } else if (presenter.connected) {
          const sharing = !!st.roomShown, can = presenter.phase === "slides" || presenter.phase === "streaming";
          laptops = [{ name: String(presenter.text || "A laptop").split(" \u00B7 ")[0], line: sharing ? "Showing their screen" : "Connected",
            presses: [sharing ? press("Stop sharing", "stopPresenting") : can ? press("Show their screen", "usePresentation") : null, press("Remove", "removePresenter", {}, LAPTOP_GONE)].filter(Boolean) }];
        }
      }
      const knock = op && presenter.knock ? { label: presenter.knock.label, line: "wants to present", presses: ["allowKnock", "declineKnock"].map((type, i) => answerTo(R.PROMPTS.laptop(presenter.knock.label), i, type, { knockId: presenter.knock.id })) } : null;

      // People at the door, and in the room.
      const at = has("door") ? (st.door || []) : [];
      const fresh = at.filter((d) => !d.waiting);
      // People who came with the room's helper code (the service's own list, not the Mac's). Only the owner's own page has it.
      const code = m.own && m.owner && m.door ? m.door : { asks: [] };
      const wanting = (code.asks || []).map((a) => {
        const roles = ["moderator", "operator"].filter((role) => role !== "operator" || code.operatorFree);
        const prompt = R.PROMPTS.helper(a.name || "Someone", roles);
        return { name: a.name || "Someone", line: "wants to help", email: a.guest ? "Not signed in" : a.email || "",
          presses: roles.concat("no").map((role, i) => {
            const key = "helper:" + a.person + ":" + a.ask + ":" + role;
            return answerTo(prompt, i, "helperAnswer", { person: a.person, ask: a.ask, role }, { key, busy: !!busy[key], disabled: off || !!busy[key] });
          }) };
      });
      const answer = (label, allow, list, kind) => press(label, "door", { allow, ids: list.map((d) => d.id) }, kind ? { kind } : {});
      const door = at.map((d) => ({ id: d.id, name: d.name || "Someone", line: d.waiting ? "is waiting" : "wants to come in",
        presses: R.PROMPTS.door(d.name || "Someone").presses.slice(0, d.waiting ? 1 : 2).map((x) => answer(x.words, x.kind === "main", [d], x.kind)) }));
      const doorAll = fresh.length > 1 ? [answer("Let all in", true, fresh), answer("Not now to all", false, fresh)] : [];
      // Two groups (day 28). Participants: the Host and everyone in the room. Team: presenters and their laptops, the
      // second camera, moderators and operators. The Mac says which with `tier`; an older one says nothing, and then only
      // what this page knows itself (moderators, operators, laptops) is under Team. "Message" opens the conversation.
      const writable = R.writable(m);
      // Presenters are written to by everyone here, the host's own page too.
      const presenters = R.presenters(st);
      const listed = st.people || [];
      const message = (id) => (writable.some((w) => w.id === id) ? [{ label: "Message", talk: id, key: "message:" + id, args: {} }] : []);
      const removal = (p, name) => (has("remove") && p && p.remove === true && (p.role !== "operator" || !!m.owner)
        ? [press("Remove", "removePerson", { personId: p.id }, ask("person", R.PROMPTS.removePerson(name, m.owner ? "you" : "the host")))] : []);
      // An Operator's: that person's sound and camera, by how each is now, in our own menu.
      const media = (p, name) => {
        if (!op || !has("personMedia") || !p) return [];
        const item = (label, what) => ({ id: what, name: label, face: false, press: press(label, "personMedia", { personId: p.id, what }) });
        const items = [p.sound === "mute" && item("Mute", "mute"), p.sound === "ask" && item("Ask to unmute", "askUnmute"),
          p.video === "stop" && item("Turn off camera", "stopVideo"), p.video === "ask" && item("Ask to turn on camera", "askVideo")].filter(Boolean);
        return items.length ? [{ label: "Mic and camera", key: "media:" + p.id, busy: items.some((x) => x.press.busy), disabled: off || items.some((x) => x.press.busy), menu: { title: name, items } }] : [];
      };
      // "Moderator, you"; somebody with no role is a Participant.
      // An emoji stays only while the Mac says so (and not while it is quiet, when its word is old); a hand until it is lowered.
      // "Lower hand" is looking after people, so a Moderator has it too.
      const marks = (p) => ({ hand: p && Number.isInteger(p.hand) && p.hand > 0 ? p.hand : 0, reaction: !off && p && typeof p.reaction === "string" ? p.reaction : "" });
      const lower = (p) => (has("lowerHand") && p && p.lowerHand === true && marks(p).hand ? [press("Lower hand", "lowerHand", { personId: p.id })] : []);
      const byHand = (list) => list.slice().sort((a, b) => (a.hand || 1e9) - (b.hand || 1e9));
      const row = (id, name, role, more, presses, self, you, p) => Object.assign({ id, name, line: [(role || "Participant") + (you ? ", you" : "")].concat(more).filter(Boolean).join(" \u00B7 "), presses: lower(p).concat(presses), self: !!self }, marks(p));
      const host = listed.find((p) => p.you);
      const hostRows = host || writable.length ? [row("host", (host && host.name) || "Host", "Host", [host && host.micOn === false ? "Muted" : ""], message("host"), m.own, m.own, host)] : [];
      const crew = (m.cohosts || []).filter((c) => !c.owner);
      const crewRows = crew.map((c) => {
        const p = listed.find((x) => x.id === "crew:" + c.id), name = c.name || "Someone";
        return row(c.id, name, R.ROLES[c.role] || "Moderator", [c.connected === false ? "Not connected" : ""],
          c.id === m.myId ? [] : message(c.id).concat(removal(p, name)), c.id === m.myId, c.id === m.myId, p);
      });
      // A laptop that has a box of its own is not listed a second time: the same slot, or the same name, or the only one.
      const laptopRows = listed.filter((p) => String(p.id).indexOf("laptop:") === 0);
      const boxed = (p) => String(p.id).indexOf("laptop:") === 0 && ((laptops.length === 1 && laptopRows.length === 1)
        || cards.some((c) => op && p.id === "laptop:" + c.slot) || laptops.some((l) => l.name === p.name));
      const others = listed.filter((p) => !p.you && !crew.some((c) => "crew:" + c.id === p.id) && p.id !== "crew:" + m.myId
        && !boxed(p));
      // A role held by somebody in the room is a tag on their row. In the Team, one with no role is still joining, or a
      // presenter (away or on a laptop), or a paired phone: `device` says which one is your second camera. An older Mac
      // sends no `device`, and there it is the one left over. The second camera is the one with a microphone to speak of.
      const listRow = (p) => {
        const name = p.name || "Someone", team = p.tier === "team";
        const joining = String(p.id).indexOf("joining:") === 0;
        const camera = p.device ? p.device === "camera" : team && !p.role && !p.away && !joining && String(p.id).indexOf("laptop:") !== 0;
        const role = R.ROLES[p.role] || (joining ? "Joining" : camera ? "Second camera" : p.device === "phone" ? "Phone" : p.away || team ? "Presenter" : "");
        const muted = (!team || camera) && p.micOn === false;
        const stop = op && p.stop === true && has("stopSecondCamera") ? [press("Stop using this camera", "stopSecondCamera", {}, ask("camera", R.PROMPTS.stopCamera(name)))] : [];
        return row(p.id, name, role, [p.away ? "Away" : muted ? "Muted" : ""], media(p, name).concat(stop, removal(p, name)), false, false, p);
      };
      // Hands up go to the top, after the host, in the order they went up.
      const people = hostRows.concat(byHand(others.filter((p) => p.tier !== "team").map(listRow)));
      const team = byHand(crewRows.concat(others.filter((p) => p.tier === "team").map(listRow)));
      const muteAll = op && has("muteEveryone") ? press("Mute everyone", "muteEveryone", {}) : null;
      const security = [];
      if (op && has("lock")) security.push(press(st.locked === true ? "Unlock the room" : "Lock the room", "lockRoom", { on: st.locked !== true }));
      if (op && has("whoShares")) security.push(press(st.onlyHostShares === true ? "Let everyone share" : "Only the host may share", "setOnlyHostShares", { on: st.onlyHostShares !== true }));

      const chat = has("chat") ? R.chat(st) : null;
      const talks = R.talks(m.messages, m.myId, m.seen);
      const theirs = (p) => R.presenterLines(p, m.myId, m.own, m.seen);
      const waiting = (p) => theirs(p).filter((l) => l.unread).length;
      const privately = talks.reduce((n, t) => n + t.unread, 0) + presenters.reduce((n, p) => n + waiting(p), 0);
      // The open conversation; with no Everyone here, the first person.
      const talk = m.talk || (chat ? "" : (talks[0] || writable[0] || presenters[0] || {}).id || "");
      const questions = R.questions(st, m.heard, m.now);
      const asking = !st.questionsOff && !!st.questionsLink && (!!st.questionsAnytime || rolling);
      const notes = R.noteLines(m.notes, m);

      // The Mac's card waiting for an answer: the same words and buttons. The service sends it to nobody else.
      const card = op && has("shareAsk") && st.ask && Array.isArray(st.ask.buttons) ? st.ask : null;
      const waits = card && { title: card.title, what: card.what || "", note: card.note || "",
        presses: card.buttons.map((b) => press(b.title, "shareAnswer", { askId: card.id, choice: b.id }, { kind: b.main ? "main" : b.id === "notNow" ? "wayOut" : "other" })) };

      // "LG TV is back." (the Mac's line after your screen went away), in the same place. A question wins it.
      const back = !card && op && has("shareAgain") && typeof st.again === "string" && st.again;
      const offer = back && { title: back, what: "", note: "",
        presses: ["shareAgain", "shareAgainNotNow"].map((type, i) => answerTo(R.PROMPTS.shareAgain(back), i, type, { words: back })) };

      // ---------- the room\u2019s own buttons (Operator and owner), each with its arrow for the choices about that thing
      const bar = [];
      const cameras = st.cameras || [], mics = st.microphones || [];
      const newCams = has("cameraPick") ? st.roomCameras || [] : null;
      const picked = newCams && newCams.find((c) => c.on);
      const on = picked ? (cameras.some((c) => c.id === picked.id && c.on) ? picked : null) : cameras.find((c) => c.on);
      const item = (p, name, extra) => Object.assign({ id: p.key, name, face: false, press: p }, extra || {});
      const picks = (type, arg, list, id, name, isOn) => list.map((x) => item(own(x[name], type, { [arg]: x[id] }), x[name], { chosen: isOn(x) }));
      let micItems = [];
      if (op && has("micPick")) micItems = picks("roomMicPick", "micId", [{ id: "", name: "Same as the Mac" }].concat(mics.filter((x) => x.id !== "")), "id", "name", (x) => x.id === (st.micSelection || ""));
      // Only a Mac that keeps the pick to this room says `roomMicSafe`: an older one would change the person\u2019s own setting.
      else if (op && mics.length > 1 && st.roomMicSafe === true) micItems = mics.map((x) => item(choice(x.name, "pickMic", { micId: x.id }, x.id === st.micSelection), x.name, { chosen: x.id === st.micSelection }));
      let cameraItems = [];
      // A group with nothing to change is left out.
      const group = (head, rows) => (rows.length > 1 || rows.some((x) => !x.chosen) ? [{ head }].concat(rows) : []);
      if (op) {
        cameraItems = group("Camera", newCams ? picks("roomCameraPick", "cameraId", newCams, "id", "name", (x) => !!x.on)
          : cameras.length > 1 ? cameras.map((c) => item(choice(c.name, "setCamera", { cameraId: c.id, on: true }, !!c.on), c.name, { chosen: !!c.on })) : [])
          .concat(group("Second camera", has("secondCamera") && st.secondCameras ? picks("roomSecondCamera", "cameraId", st.secondCameras, "id", "name", (x) => !!x.on) : []))
          .concat(group("Background", has("background") && st.background ? picks("roomBackground", "background", st.background, "id", "name", (x) => !!x.on) : []));
      }
      const menu = (title, items) => (items.length ? { title, items } : null);
      let starting = "";
      if (op) {
        if (has("mic") && typeof st.micOn === "boolean") {
          bar.push(press(st.micOn ? "Mic" : "Mic off", "setRoomMic", { on: !st.micOn }, { id: "mic", tone: st.micOn ? "" : "offair", hint: st.micOn ? "Mute the room\u2019s microphone" : "Unmute the room\u2019s microphone", menu: menu("Microphone", micItems) }));
        }
        if (cameras.length) {
          const last = on || picked || cameras.find((c) => c.id === m.lastCamera) || (cameras.length === 1 ? cameras[0] : null);
          const more = menu("Camera", cameraItems);
          if (on) bar.push(press("Camera", "setCamera", { cameraId: on.id, on: false }, { id: "camera", hint: "Turn the camera off", menu: more }));
          else if (last) bar.push(press("Camera off", "setCamera", { cameraId: last.id, on: true }, { id: "camera", tone: "offair", hint: "Turn the camera on", menu: more }));
          else bar.push({ id: "camera", label: "Camera off", tone: "offair", choose: true, disabled: off, hint: "Choose a camera", menu: more });
        }
        const t = m.room && Number.isInteger(m.room.takeNo) && m.room.recording !== "off" ? { take: m.room.takeNo } : {};
        const down = st.countdown;
        const counts = has("countdown") && down && !rolling && !st.countingDown ? (down.choices || []).map((n) => item(own(n + " seconds", "roomCountdown", { seconds: n }), n ? n + " seconds" : "No count down", { chosen: down.seconds === n })) : [];
        const during = !rolling || st.saving || st.takeBusy ? [] : (has("mark") ? [item(press("Mark this moment", "roomMark", {}), "Mark this moment")] : [])
          .concat(st.clip && st.clip.available ? CLIPS.map(([minutes, label]) => item(press(label, "clip", { minutes }), label)) : []);
        if (rolling) {
          bar.push(press("Stop", "stopRecording", t, Object.assign({ id: "record", tone: "stop", key: "stopRecording", busy: !!busy.stopRecording, disabled: off || !!st.saving || !!busy.stopRecording, menu: menu("While recording", during) },
            ask("stop", R.PROMPTS.stop()))));
          if (!st.saving && !st.takeBusy) bar.push(press(st.paused ? "Resume" : "Pause", "setPaused", { on: !st.paused }, { id: "pause" }));
        } else if (st.countingDown && has("cancelCountdown")) {
          starting = "Starting\u2026";
          bar.push(press("Cancel", "cancelCountdown", {}, { id: "record", tone: "stop", hint: "Cancel the count down" }));
        } else if (st.countingDown) bar.push({ id: "record", label: "Starting\u2026", status: true });
        else if (st.saving) bar.push({ id: "record", label: "Saving\u2026", status: true });
        else if (st.takeBusy) bar.push({ id: "record", label: "Please wait", status: true });
        else if (card && card.record) bar.push({ id: "record", label: "Not recording yet", status: true });
        else bar.push(press("Record", "record", {}, { id: "record", tone: "record", menu: menu("Count down", counts) }));
        // Share: what can start now, or (an older Mac) what the room last shared, asked first.
        const share = st.share, shares = has("sharePick") ? st.shares || [] : [];
        if (card) { /* One question, one place. */ }
        else if (shares.length) {
          const now = shares.filter((x) => x.on);
          const rows = [["screen", "Screens"], ["window", "Apps"], ["whiteboard", "Whiteboard"], ["laptop", "Laptops"]].reduce((all, [kind, head]) => all.concat(group(head, picks("roomShare", "targetId", shares.filter((x) => x.kind === kind), "id", "name", (x) => !!x.on))), []);
          const stop = has("shareStop") ? [item(press("Stop sharing", "shareStop", {}), "Stop sharing", { danger: true })] : [];
          bar.push({ id: "share", label: now.length ? "Sharing" : "Share", choose: true, pressed: now.length > 0, disabled: off, hint: now.length ? "Sharing " + now.map((x) => x.name).join(", ") : "Share a screen",
            menu: { title: now.length ? "Sharing " + now.map((x) => x.name).join(", ") : "Share", items: stop.concat(rows) } });
        } else if (share && share.on && has("shareStop")) bar.push(press("Stop sharing", "shareStop", {}, { id: "share", pressed: true }));
        else if (share && !share.on && has("shareStart")) bar.push(press("Share", "shareStart", { shareId: share.id }, Object.assign({ id: "share", key: "shareStart", hint: "Share the screen" },
          ask("share", R.PROMPTS.share(theMac, share.name)))));
      }

      // ---------- Recording: each layout as the Mac draws it
      const laid = op && has("layout") ? once(st.layouts, "title") : [];
      // "Same as my view" and Auto have no tiles of their own: drawn from what is here now. The host's view is the screen with
      // up to four people at its side, or everyone in a grid; Auto records the screen with whoever talks, or the talker large.
      const screen = [st.share].concat(st.shares, st.slideCards).some((x) => x && (x.on || x.onAir)) || !!(presenter.connected && st.roomShown);
      const tile = (x, y, w, h, k) => ({ x, y, w, h, k: k || "person" });
      const asNow = () => {
        const n = Math.min(screen ? 4 : 12, Math.max(1, listed.filter((p) => p.tier !== "team").length));
        if (screen) return [tile(0.02, 0.06, 0.75, 0.88, "screen")].concat(Array.from({ length: n }, (_, i) => tile(0.79, 0.5 - n * 0.115 + i * 0.23 + 0.01, 0.19, 0.21)));
        const cols = Math.ceil(Math.sqrt(n)), rows = Math.ceil(n / cols), w = 0.96 / cols, h = 0.92 / rows;
        return Array.from({ length: n }, (_, i) => tile(0.02 + (i % cols) * w + 0.01, 0.04 + Math.floor(i / cols) * h + 0.01, w - 0.02, h - 0.02));
      };
      const talking = () => (screen ? [tile(0.03, 0.08, 0.68, 0.84, "screen"), tile(0.74, 0.34, 0.23, 0.32)] : [tile(0.03, 0.06, 0.94, 0.88)]);
      const tilesOf = (l) => (l.id === "same" ? asNow() : l.id === "auto" ? talking() : l.tiles || null);
      const layoutCards = laid.map((l) => Object.assign(choice(l.title, "setRoomLayout", { layout: l.id }, l.id === st.layout), { id: l.id, tiles: tilesOf(l), group: l.group || "main" }));
      // ---------- Displays: one card a real screen
      const WHO = { audience: "Everyone sees this", mine: "Only the host sees this", nothing: "Nothing on it", new: "" };
      const known = st.displayChoices || [];
      const displays = op && has("display") ? once(st.displays, "id").map((d) => {
        const show = d.show || { kind: "nothing", tiles: [] };
        const waiting = waitingFor("roomDisplay"), picking = waiting && waiting.args.displayId === d.id ? waiting.args.choice : null;
        const offered = (d.choices || []).map((id) => known.find((c) => c.id === id)).filter(Boolean).map((c) => Object.assign({ named: c.kind + " " + c.title }, c));
        const choices = once(offered, "named").map((c) => Object.assign(own(c.title, "roomDisplay", { displayId: d.id, choice: c.id },
          { chosen: picking ? picking === c.id : show.layout ? c.id === show.layout : c.kind === show.kind }), { id: c.id, tiles: c.tiles || [], group: c.kind }));
        const next = picking && known.find((c) => c.id === picking), fresh = show.kind === "new";
        return { id: d.id, fresh, name: d.name || "A screen", title: fresh ? (d.name || "A screen") + " was connected. What should it show?" : d.name || "A screen",
          what: fresh && !next ? "" : (next || show).title || "", who: WHO[(next || show).kind] || "", tiles: (next || show).tiles || [], kind: (next || show).kind, open: fresh || m.pick === "display:" + d.id, choices };
      }).sort((a, b) => (b.fresh ? 1 : 0) - (a.fresh ? 1 : 0)) : [];

      // ---------- a phone\u2019s Controls tab, and an older Mac\u2019s audience screen switches
      const groups = [];
      const flip = (label, type, args, isOn, extra) => press(label, type, args, Object.assign({ toggle: true, chosen: isOn }, extra || {}));
      const inRoom = [], audience = st.audience;
      if (op && audience && !has("display")) {
        if (has("audience")) inRoom.push(flip("Audience screen", "setAudience", { on: !audience.on }, !!audience.on, { key: "audience" }));
        if (has("audiencePart")) for (const x of audience.parts || []) inRoom.push(flip(x.title, "setAudiencePart", { part: x.id, on: !x.on }, !!x.on, { part: true, key: "part:" + x.id }));
      }
      const turn = (x, key) => flip("Reactions", x.type, { on: !st[x.word] }, st[x.word], { key: key || x.word, busy: !!busy[key || x.word], disabled: off || !!busy[key || x.word] });
      // Which of them show: under a "Reactions" switch while it is on, the same choice in both places. A press sends the whole
      // choice; one still on its way is what the next press builds on.
      const chosen = op && has("shownReactions") && st.shownReactions && Array.isArray(st.shownReactions.list) ? st.shownReactions : null;
      const which = (x, place) => (chosen && st[x.word] ? [R.shownRow(chosen, { open: m.pick === "shown:" + place || m.pick === "shown+:" + place, adding: m.pick === "shown+:" + place, place, off,
        press: (label, list, everything, key, full) => press(label, "setShownReactions", { list, everything }, { key, busy: false, disabled: off || !!full }) })] : []);
      const audienceRows = inRoom.concat(toAudience ? [turn(toAudience)].concat(which(toAudience, "audience")) : []);
      const recordingRows = toRecording ? [turn(toRecording)].concat(which(toRecording, "recording")) : [];
      let asksQuestions = null;
      if (op && has("questions")) {
        const waiting = questions.filter((q) => q.status === "new").length, turnOn = !!st.questionsOff;
        asksQuestions = flip("Questions", "setQuestions", { on: turnOn }, !turnOn, Object.assign({ key: "questions" }, !turnOn && waiting ? ask("questionsOff", R.PROMPTS.questionsOff(waiting)) : {}));
      }
      // The join card on the audience screen: an Operator\u2019s and a Moderator\u2019s, only while the Mac says it would show.
      const join = st.joinCardCan === true ? press(st.showJoinCard ? "Hide join card" : "Show join card", "setJoinCard", { on: !st.showJoinCard }, { id: "joinCard" }) : null;
      if (op) {
        if (layoutCards.length) groups.push({ head: "Recording layout", layouts: true, rows: layoutCards });
        if (displays.length) groups.push({ head: "Displays", displays, rows: [] });
        if (recordingRows.length) groups.push({ head: "Recording", rows: recordingRows });
        if (toAudience) groups.push({ head: "Audience screen", rows: [turn(toAudience)].concat(which(toAudience, "audience")) });
        if (inRoom.length || asksQuestions || join) groups.push({ head: "In the room", rows: inRoom.concat(asksQuestions || [], join || []) });
        // A list opens in place; the row says what is chosen now. Nothing to choose between: no row.
        const pick = (head, id, items) => { const rows = items.filter((x) => x.press); if (rows.length) groups.push({ head, pick: id, now: (rows.find((x) => x.chosen) || {}).name || "", open: m.pick === id, rows: rows.map((x) => Object.assign({}, x.press, { chosen: x.chosen, disabled: off || x.chosen || x.press.busy })) }); };
        const under = (head) => { const at = cameraItems.findIndex((x) => x.head === head), rest = at < 0 ? [] : cameraItems.slice(at + 1), end = rest.findIndex((x) => x.head); return end < 0 ? rest : rest.slice(0, end); };
        pick("Camera", "camera", under("Camera"));
        pick("Microphone", "microphone", micItems);
        pick("Second camera", "second", under("Second camera"));
        pick("Background", "background", under("Background"));
        if (rolling && !st.saving && !st.takeBusy) groups.push({ head: "While recording", rows: [press(st.paused ? "Resume recording" : "Pause recording", "setPaused", { on: !st.paused })]
          .concat(has("mark") ? [press("Mark this moment", "roomMark", {})] : [], st.clip && st.clip.available ? CLIPS.map(([minutes, label]) => press(label, "clip", { minutes })) : []) });
      }
      // Closing the room is the owner's alone, in the Mac's own words about what is lost.
      const closeRoom = m.owner && has("close") && st.close ? press("End", "closeRoom", { token: st.close.token }, Object.assign({ key: "closeRoom", danger: true }, ask("close", R.PROMPTS.closeRoom(st.close)))) : null;
      if (closeRoom) groups.push({ head: "", rows: [closeRoom] });

      function chatPanel() {
        const theirName = (id) => (presenters.find((p) => p.id === id) || {}).name || (m.names || {})[id] || "Presenter";
        const here = talk && writable.find((w) => w.id === talk), had = talk && talks.find((t) => t.id === talk);
        const name = (id) => (id === "host" ? (writable[0] || {}).name || "Host" : (writable.find((w) => w.id === id) || {}).name || (m.names || {})[id] || (talks.find((t) => t.id === id) || {}).name || "Someone");
        // Everyone, then the private conversations newest first (the one you just opened too).
        const known = talks.map((t) => t.id);
        if (talk && !had && !R.isPresenter(talk)) known.unshift(talk);
        const gone = R.isPresenter(talk) && !presenters.some((p) => p.id === talk) ? [{ id: talk, label: theirName(talk), count: 0 }] : [];
        const chips = (chat ? [{ id: "", label: "Everyone", count: talk ? R.unread(chat, m.chatSeen) : 0 }] : [])
          .concat(presenters.map((p) => ({ id: p.id, label: p.name || "Presenter", count: p.id === talk ? 0 : waiting(p) })), gone)
          .concat(known.map((id) => ({ id, label: name(id), count: id === talk ? 0 : (talks.find((t) => t.id === id) || {}).unread || 0 })));
        const row = writable.length > 0 || known.length > 0 || presenters.length > 0 || gone.length > 0;
        // The Team under its own head, the others under Participants; with no Team there is one plain list.
        const all = presenters.map((p) => ({ id: p.id, name: p.name || "Presenter", role: "Presenter" })).concat(writable);
        const teamOnes = all.filter((w) => w.id !== "host"), inRoomOnes = all.filter((w) => w.id === "host");
        const under = (head, list) => (list.length ? [{ head }].concat(list) : []);
        const menu = teamOnes.length ? under("Participants", inRoomOnes).concat(under("Team", teamOnes)) : inRoomOnes;
        const base = { id: "chat", title: "Chat", talk, chips: row ? chips : [], menu };
        if (!talk) return Object.assign(base, { rows: chat || [], empty: !chat ? "Chat isn\u2019t available from here." : chat.length ? "" : "Nothing written yet.", none: !chat, place: "Message everyone", canWrite: !!chat && !off, sending: !!busy.chatSend });
        if (R.isPresenter(talk)) {
          const there = presenters.find((p) => p.id === talk), lines = theirs(there), name = theirName(talk);
          return Object.assign(base, { presenter: true, note: R.TEAM, rows: lines, empty: there && !lines.length ? "Nothing written yet." : "",
            place: there ? "Message " + name : name + " has left", canWrite: !!there && !off, sending: !!busy.presenterChat });
        }
        const left = !here, person = name(talk), lines = had ? had.lines : [];
        // A private line goes to the service, so it does not wait for the Mac.
        return Object.assign(base, { private: true, rows: lines, empty: lines.length ? "" : "Only you and " + (talk === "host" ? "the host" : person) + " see this.",
          place: left ? person + " has left" : "Message " + (talk === "host" ? "the host" : person), canWrite: !left && !!m.live, sending: m.sendingTo === talk });
      }
      function questionsPanel() {
        const shown = R.shownId(questions);
        const closed = !!st.questionsOff || (!asking && !st.questionsLink);
        const empty = questions.length ? "" : closed ? (op ? "Questions are off." : "Questions are off. The host or an Operator turns them on.") : asking ? "Nothing asked yet." : "Questions open when the recording starts.";
        // A Moderator has no switches: only an Operator is offered the way to turn them on.
        const turnOn = closed && op && !m.own && has("questions") ? press("Turn on questions", "setQuestions", { on: true }) : null;
        // A question of the room\u2019s own team says who added it, to the team alone.
        const who = (q) => (!q.added ? q.name || "No name" : q.added.asker || "Added by " + (q.added.id === m.myId || (q.added.id === "host" && m.own) ? "you" : q.added.name));
        // Only while people can ask: off, or not open yet, the words above stand.
        const ask = !closed && asking && has("questions") ? { off } : null;
        return { id: "questions", title: "Questions", ask, empty, turnOn: asksQuestions ? null : turnOn, flip: asksQuestions, join, joinBy: join && st.showJoinCard && m.state.showJoinCard ? st.joinCardBy || "" : "", rows: questions.map((q) => {
          const isOn = q.status === "shown", act = (action, label, args) => press(label, "question", Object.assign({ action, questionId: q.id }, args || {}));
          // Hidden, a question cannot be brought back: the Mac asks, and so does this page, in its words.
          const hide = act("remove", "Hide");
          hide.confirm = R.PROMPTS.hideQuestion();
          return { id: q.id, text: q.text, by: [who(q), st.everyoneSees && q.votes ? q.votes + (q.votes === 1 ? " vote" : " votes") : ""].filter(Boolean).join(" \u00B7 "), on: isOn,
            presses: isOn ? [act("hide", "Take off")] : [act("show", "Show", { expect: shown }), act("answered", "Answered"), hide] };
        }) };
      }
      function feedbackPanel() {
        // Before, during (paused too: the line is kept at the paused moment) and after the recording.
        const stopped = !rolling && !st.countingDown && !!(m.rolled || notes.length || st.saved);
        return { id: "feedback", title: "Feedback", rows: notes, canWrite: rolling && !off,
          empty: rolling ? (notes.length ? "" : "Nothing written yet.") : stopped ? "The recording has stopped." : "The recording hasn\u2019t started yet.",
          hint: !rolling && !stopped ? "Feedback you write is kept at its moment in the recording." : "" };
      }
      function peoplePanel() {
        const alone = !door.length && !wanting.length && !knock && !laptops.length && !team.some((p) => !p.self) && people.every((p) => p.self);
        return { id: "people", title: "Participants", count: visitors.length > 1 ? visitors.length + " waiting" : "", door, doorAll, wanting, knock, laptops, people, team, muteAll, security, note: st.locked === true ? "Locked. Nobody new can join." : st.straightIn === true ? "People come straight in" : "", empty: alone ? "Nobody else is here." : "" };
      }

      // Somebody at the door and somebody wanting to help are answered under the head, one at a time: the rest wait in People.
      const visitors = [
        ...wanting.map((d) => ({ who: d.name, title: R.PROMPTS.helper(d.name, []).title, note: d.email, presses: d.presses })),
        ...(knock ? [{ who: knock.label, title: R.PROMPTS.laptop(knock.label).title, note: "", presses: knock.presses }] : []),
        ...door.filter((d) => d.line !== "is waiting").map((d) => ({ who: d.name, title: d.name + " wants to come in", note: "", presses: d.presses })),
      ].map((x) => Object.assign({ kind: "visitor", what: "", key: x.presses[0].key }, x));
      const question = waits || offer;
      // A Moderator has no strip: nothing stands above the panels, and the count says somebody is at the door.
      const strip = question ? Object.assign({ kind: "ask", more: 0 }, question) : op && visitors.length ? Object.assign({ more: visitors.length - 1 }, visitors[0]) : null;

      // What is on the screen is being read: every open panel, or a phone\u2019s tab.
      const seeing = (id) => !m.away && (wide ? open.indexOf(id) >= 0 : tab === id);
      const count = {
        people: (knock ? 1 : 0) + fresh.length + wanting.length,
        chat: !seeing("chat") ? R.unread(chat || [], m.chatSeen) + privately : 0,
        questions: questions.filter((q) => q.status === "new").length,
        feedback: seeing("feedback") ? 0 : notes.filter((n) => !n.mine && !(m.noteSeen || {})[n.id]).length,
      };
      // How many hands are up, on the Participants button, open or not.
      const handsUp = ((st.people || []).filter((p) => marks(p).hand)).length;
      const tabs = dock(count).map((t) => (t.id === "people" && handsUp ? Object.assign(t, { hands: handsUp }) : t));
      // For the tab\u2019s title: what is new in what is not being looked at.
      const unread = Object.keys(count).reduce((n, id) => n + (seeing(id) ? 0 : count[id]), 0);
      const controls = () => ({ id: "controls", title: "Controls", groups, empty: groups.length ? "" : "Nothing to change from here." });
      const recording = () => ({ id: "recording", title: "Recording", cards: layoutCards, rows: recordingRows });
      const displaysPanel = () => ({ id: "displays", title: "Displays", displays, rows: audienceRows, head: toAudience && !inRoom.length ? "Audience screen" : "" });
      const make = { controls, recording, displays: displaysPanel, chat: chatPanel, questions: questionsPanel, feedback: feedbackPanel, people: peoplePanel };
      const panel = wide ? null : make[tab](), panelsOpen = wide ? open.map((id) => make[id]()) : null;

      // Every press that asks first, by its key: an open question goes (or follows the new words) when its button does.
      const asks = {};
      const shown = [].concat(bar, closeRoom || [], asksQuestions || [], people, team, laptops, ...groups.map((g) => g.rows), ...(panelsOpen || [panel]).map((p) => (p.id === "questions" ? p.rows : [])));
      for (const x of shown.concat(...shown.map((r) => r.presses || []))) if (x && x.confirm) asks[x.key] = x;
      // The live picture(s), by the names used everywhere else. Two only while this Mac draws an audience screen and the
      // service tells them apart; a Mac that lists none is an older one, which sends the host\u2019s own view.
      function pictures() {
        const list = Array.isArray(st.previews) ? st.previews : null, two = op && !off && !!m.picNamed && !!list && list.indexOf("audience") >= 0;
        const own = m.own ? "Your view on the Mac" : "The host\u2019s view";
        return {
          two, pick: two && m.picture === "audience" ? "audience" : "recording", rolling: !!list && !!st.recording,
          names: { recording: !list ? own : st.recording ? "Recording" : "Recording preview", audience: "Audience screen" },
        };
      }
      return {
        title: R.title(st.sessionName, "Room"), unread, role: who, tag, link, off, ready: true, op, wide, bar, tabs, tab, panel, cards: panelsOpen, strip, visitors, asks, closeRoom,
        pics: pictures(),
        picture: op,
        // At the picture\u2019s edge for an Operator, beside the Questions heading for a Moderator.
        crowd: off ? [] : R.crowd(st.crowd),
        take: starting || (take && rolling ? R.takeWords(take, m.now) : rolling ? (st.paused ? "Paused" : "Recording") : ""),
        paused: !!st.paused,
        clock: take && rolling ? R.clock(take.ms(m.now)) : "",
        notice: quiet ? "Buttons come back when " + (m.own ? "your Mac" : "the host") + " is back." : "",
        // The Mac's one problem line, and after Stop what became of the recording.
        alert: typeof st.alert === "string" ? st.alert : "",
        saved: !st.saved || rolling || st.saving || st.countingDown ? "" : st.saved.failed ? "Nothing usable was saved."
          : (m.own ? "Saved on your Mac, " : "Saved, ") + R.clock((st.saved.seconds || 0) * 1000),
        ask: question || null,
      };
    };
  }
  if (typeof module !== "undefined" && module.exports) module.exports = add;
  else add(root.RoomsRules);
})(typeof window !== "undefined" ? window : globalThis);
