'use strict';
// The real Catalyst Data Streams channel behind fanout.js's relay (docs/specs/session-ledger.md "Scale", S6). NOT exercised against the real
// service yet (tests use a fake sdk): the owner must make the channel first (see the spec's console steps).
//
// One publisher and one subscriber per AppSail instance, both server-side:
//   publish: DataStreams.publishData(channelId, text)           (admin; needs the Catalyst app of a recent request: `getApp()`)
//   subscribe: DataStreams.getTokenPair(channelId, {userId}) -> DataStreamsWebSocket({url, zuid: token['wss-id'], key}); on `open` subscribe('0');
//              on every `message` hand the text on, THEN sendAck(); never subscribe('-2').
//   reconnect: unsubscribe the old socket, fresh token, subscribe('0'), and tell the caller to reload its state from the Data Store (`onReconnect`).
// Env: DATASTREAMS_CHANNEL_ID, DATASTREAMS_USER_ID (an app user of the channel, User Roles access). Unset = not enabled.

const BACKOFF_MS = [1000, 2000, 5000, 10000, 30000];
const WATCH_MS = 15000;   // how long the client may take to come back on its own before we reconnect

function enabledFromEnv(env = process.env) {
  const channelId = String(env.DATASTREAMS_CHANNEL_ID || '').trim();
  const userId = String(env.DATASTREAMS_USER_ID || '').trim();
  return channelId && userId ? { channelId, userId } : null;
}

// sdk() returns {DataStreams, DataStreamsWebSocket} (@zcatalyst/datastreams); getApp() returns the Catalyst app object those classes take.
function makeDataStreamsChannel({ channelId, userId, getApp, sdk, selfTest = false, setTimer = setTimeout, clearTimer = clearTimeout, log = (m) => console.error(m) }) {
  let handler = () => {};
  let reconnectHandler = () => {};
  let socket = null, gen = 0, attempt = 0, timer = null, watch = null, stopped = true, lastLog = 0, heard = false, pinged = false;
  const say = (e) => { if (e && e.message) return e.message; try { return JSON.stringify(e, (k, v) => (k === 'key' || k === 'target' ? undefined : v)).slice(0, 400); } catch (_) { return String(e); } };

  async function publish(text) {
    const { DataStreams } = sdk();
    const ds = new DataStreams(await getApp());
    await ds.publishData(channelId, text);
  }
  function release() {
    clearTimer(timer); clearTimer(watch);
    const old = socket; socket = null;
    if (old) { try { old.unsubscribe(); } catch (_) { /* never subscribed */ } try { old.close(); } catch (_) { /* gone */ } }
  }
  function later(mine, resync) {
    if (stopped || mine !== gen) return;
    clearTimer(timer);
    timer = setTimer(() => connect(resync), BACKOFF_MS[Math.min(attempt++, BACKOFF_MS.length - 1)]);
  }
  async function connect(resync = false) {
    if (stopped) return;
    release();
    const mine = ++gen;
    try {
      const { DataStreams, DataStreamsWebSocket } = sdk();
      const token = await new DataStreams(await getApp()).getTokenPair(channelId, { userId });
      if (stopped || mine !== gen) return;
      const ws = new DataStreamsWebSocket({ url: token.url, zuid: token['wss-id'], key: token.key });
      socket = ws;
      // Subscribe on this socket's FIRST open only: the client reopens by itself (1-2 s after connecting, then every 27 min) and keeps the
      // subscription; subscribing again on that reopen is refused by the service ({"error":"subscribe"}).
      let subscribed = false;
      ws.on('open', () => { if (mine !== gen) return; attempt = 0; if (subscribed) return; subscribed = true; ws.subscribe('0');
        // Once per process: publish a ping, so the log shows 'receiving' when the round trip works (the relay ignores it: no session key).
        if (selfTest && !pinged) { pinged = true; publish(JSON.stringify({ ping: Date.now() })).catch((e) => log('data streams self-test publish failed: ' + say(e))); } if (resync) { try { reconnectHandler(); } catch (e) { log('data streams resync failed: ' + say(e)); } } });
      ws.on('message', (event) => {
        if (mine !== gen) return;
        if (!heard) { heard = true; log('data streams: receiving (first message on this instance)'); }
        try { handler(event && event.data); } catch (e) { log('data streams handler failed: ' + say(e)); }
        try { ws.sendAck(); } catch (_) { /* gone */ }
      });
      // A code 1000 right after our own unsubscribe is expected. Node's client closes and reopens by itself once at the start: only act if it stays down.
      // The client reconnects and resubscribes by itself (an `error` like {"error":"subscribe"} can come while it does). We only step in when
      // it STAYS down: one watchdog, never a reconnect per error, so we never tear down a socket the client is still bringing back.
      const guard = () => {
        if (mine !== gen) return;
        clearTimer(watch);
        watch = setTimer(() => { if (mine === gen && !(ws.isConnected && ws.isConnected())) later(mine, true); }, WATCH_MS);
      };
      ws.on('error', (err) => {
        if (mine !== gen || (err && err.code === 1000)) return;
        const now = Date.now(); if (now - lastLog > 60000) { lastLog = now; log('data streams error: ' + say(err)); }
        guard();
      });
      ws.on('close', guard);
    } catch (e) { log('data streams connect failed: ' + say(e)); later(mine, true); }
  }
  return {
    publish,
    onMessage(fn) { handler = fn; },
    onReconnect(fn) { reconnectHandler = fn; },
    start() { if (!stopped) return; stopped = false; return connect(false); },
    stop() { stopped = true; gen++; release(); },
  };
}

module.exports = { makeDataStreamsChannel, enabledFromEnv, BACKOFF_MS };
