// Greenroom Rooms: the invite and helper pages were written for the everyday app. In a room they say "room" and "helpers",
// never crew or session (day 18). The roles keep their names, Moderator and Operator, as the invite mail does (day 23).
//   words(text) -> the room's version of a fixed line of the page, or the text unchanged
//   use(document) -> rewrites what is on the page now and whatever is drawn later
// Whole lines only, so nothing a person typed is rewritten. Only a room's pages load or call this.
"use strict";
(function (root) {
  const R = {};
  const LINES = {
    // Joining (/join/)
    "Join the crew - Greenroom": "Help in a room - Greenroom",
    "Run the session. Keep the record.": "Run the room. Keep the recording.",
    "Greenroom crew": "Greenroom",
    "Opening the crew page": "Opening the room",
    "Open the crew page": "Open the room",
    "Join the crew": "Help in a room",
    "Sign in to join the crew": "Sign in to help in this room",
    "You are not on a crew yet": "Nobody has asked you to help yet",
    "Ask the host to add your email to their session as an operator or a moderator. Then come back to this page.": "Ask the host to add your email to their room as an Operator or a Moderator. Then come back to this page.",
    "This page opens by itself when the host starts the session. You can leave it open.": "This page opens by itself when the host opens the room. You can leave it open.",
    "This session ended before you joined.": "This room closed before you joined.",
    "The host ended it, so this invite is used up.": "The host closed it, so this invite is used up.",
    "This session was cancelled": "This room was cancelled",
    "This session never took place": "This room never opened",
    "Crew join by invite. Ask the host to add the email you are signed in with.": "You need an invite. Ask the host to add the email you are signed in with.",
    // The helper's page (/cohost/)
    "Crew join by invite, signed in on Greenroom’s own address.": "You need an invite, signed in on Greenroom’s own address.",
    "The host's Greenroom app needs updating before this session can run.": "The host's Greenroom app needs updating before this room can open.",
    "The Mac removed this console or turned off control from the web. Open it again from your Sessions list if you want it back.": "The Mac removed this page or turned off control from the web. Open it again from your list if you want it back.",
    "Sign in to Greenroom on the web with the account that runs this session, then open the console from your Sessions list.": "Sign in to Greenroom on the web with the account that runs this room, then open it from your list.",
    "That did not work. Try again from your Sessions list.": "That did not work. Try again from your list.",
    // What the server says when it refuses a helper.
    "The crew joins by invite now. Ask the host to add your email.": "You need an invite. Ask the host to add your email.",
    "That person is not in the session.": "That person is not in the room.",
    "This session has reached 2000 messages.": "This room has reached 2000 messages.",
    "This session has reached 600 notes.": "This room has reached 600 pieces of feedback.",
    "Too many of those in one session.": "Too many of those in one room.",
    "This session is full.": "This room is full.",
    "Only the host can end the session.": "Only the host can end the room.",
    "This session is not open on the web yet. Check that Greenroom is running it.": "This room is not open on the web yet. Check that Greenroom is running it.",
    "The Mac turned off control from the web for this session.": "The Mac turned off control from the web for this room.",
    "They have already joined. Remove them from the crew instead.": "They have already joined. Remove them from the helpers instead.",
    "This session has not started yet.": "This room is not open yet.",
    "This session has ended.": "This room has closed.",
    "The host removed you from this session.": "The host took you out of the room.",
    "Only the session's owner can invite operators.": "Only the host can invite an Operator.",
    "That is a lot of people for one session.": "That is a lot of people for one room.",
    "This session is over, so that invite can no longer be used.": "This room has closed, so that invite can no longer be used.",
    "This scheduled session was cancelled.": "This room was cancelled.",
    "This scheduled session has expired.": "This room has expired.",
    "Signing in is optional for a moderator. It ties your name to your Zoho account.": "Signing in ties your name to your Zoho account.",
    "Operators sign in with a Zoho account, so the host knows who is running the show.": "Operators sign in with a Zoho account, so the host knows who is running the room.",
    "The session ended": "The room closed",
    "The session ended.": "The room closed.",
    "Session ended": "Room closed",
    "Session unavailable": "Room unavailable",
    "That session has ended. Ask the host for the new code.": "That room has closed. Ask the host for the new code.",
    "This session is not live any more. Open the console again from your Sessions list if it is.": "This room is not open any more. Open it again from your list if it is.",
    "The host closed this session.": "The host closed this room.",
    "The host closed this session. Nothing more to do here.": "The host closed this room. Nothing more to do here.",
    "The host ended this session.": "The host closed this room.",
    "The host is ending the session.": "The host is closing the room.",
    "Open in Sessions": "Open your list",
    "You are no longer on the crew": "You are no longer helping in this room",
    "You are no longer on the crew here.": "You are no longer helping in this room.",
    "The host took you off the crew.": "The host took you out of the room.",
    "Session": "Room",
    "Session name. Enter saves, Escape cancels.": "Room name. Enter saves, Escape cancels.",
    "Rename the session": "Rename the room",
    "Couldn’t rename the session.": "Couldn’t rename the room.",
    "Couldn’t find this session. Reload the page and try again.": "Couldn’t find this room. Reload the page and try again.",
    "Save the last few minutes. It is in Recordings after the session.": "Save the last few minutes. It is in Recordings after the room.",
    "Clipped. It’s in Recordings after the session.": "Clipped. It’s in Recordings after the room.",
    "The Mac starts recording this session.": "The Mac starts recording this room.",
    "Add feedback for the crew": "Add feedback",
    "Write feedback for the crew": "Write feedback",
    "One thread for the host and the crew. Saved with the session.": "One thread for the host and the helpers. Saved with the room.",
    "Everyone on the crew sees all of it.": "Everyone helping sees all of it.",
    "Left the session": "Left the room",
    "Private, saved with the session": "Private, saved with the room",
    "Private between the two of you. Saved with the session.": "Private between the two of you. Saved with the room.",
    "Shared with the crew": "Shared with the helpers",
    "Crew": "Helpers",
    "Invite crew": "Invite helpers",
    "Runs the show with you. Two at most.": "Records, shows screens and takes questions. Two at most.",
    "Looks after questions and notes.": "Looks after questions and feedback.",
    "Shows their screen. Not part of the crew.": "Shows their screen. Not one of the helpers.",
    "Sign in to run the show": "Sign in to run the room",
    // The seats on the helpers page: the role's name, then what it does, as two text nodes.
    "run the show": "run the room",
  };
  // Lines with a name or a number in them.
  const SHAPES = [
    [/^(.+) ended this session\.$/, (m) => m[1] + " closed this room."],
    [/^(.+) left the session\. You can read the thread, not add to it\.$/, (m) => m[1] + " left the room. You can read the thread, not add to it."],
    [/^This session has reached (\d+) sections\.$/, (m) => "This room has reached " + m[1] + " sections."],
  ];
  R.words = (text) => {
    const t = String(text == null ? "" : text), core = t.trim();
    if (!core) return t;
    let out = Object.prototype.hasOwnProperty.call(LINES, core) ? LINES[core] : null;
    if (out === null) for (const [shape, say] of SHAPES) { const m = shape.exec(core); if (m) { out = say(m); break; } }
    return out === null ? t : t.replace(core, () => out);
  };

  const ATTRS = ["placeholder", "aria-label", "title"];
  function walk(node) {
    if (node.nodeType === 3) { const next = R.words(node.nodeValue); if (next !== node.nodeValue) node.nodeValue = next; return; }
    if (node.nodeType !== 1 || /^(SCRIPT|STYLE|TEXTAREA)$/.test(node.tagName) && !node.hasAttribute("placeholder")) return;
    for (const a of ATTRS) if (node.hasAttribute(a)) { const was = node.getAttribute(a), next = R.words(was); if (next !== was) node.setAttribute(a, next); }
    for (const child of node.childNodes) walk(child);
  }
  R.use = (doc) => {
    doc.documentElement.setAttribute("data-room", "");   // for words a stylesheet draws (join.css)
    doc.title = R.words(doc.title);
    walk(doc.body);
    new root.MutationObserver((changes) => {
      for (const c of changes) {
        if (c.type === "childList") c.addedNodes.forEach(walk);
        else walk(c.target);
      }
    }).observe(doc.body, { subtree: true, childList: true, characterData: true, attributes: true, attributeFilter: ATTRS });
  };
  if (typeof module !== "undefined" && module.exports) module.exports = R;
  else root.RoomWords = R;
})(typeof window !== "undefined" ? window : globalThis);
