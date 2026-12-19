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

function enabledFromEnv(env = process.env) {
  const channelId = String(env.DATASTREAMS_CHANNEL_ID || '').trim();
  const userId = String(env.DATASTREAMS_USER_ID || '').trim();
  return channelId && userId ? { channelId, userId } : null;
}

// sdk() returns {DataStreams, DataStreamsWebSocket} (@zcatalyst/datastreams); getApp() returns the Catalyst app object those classes take.
function makeDataStreamsChannel({ channelId, userId, getApp, sdk, setTimer = setTimeout, clearTimer = clearTimeout, log = (m) => console.error(m) }) {
  let handler = () => {};
  let reconnectHandler = () => {};
  let socket = null, gen = 0, attempt = 0, timer = null, watch = null, stopped = true;
  const say = (e) => (e && e.message ? e.message : String(e));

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
      ws.on('open', () => { if (mine !== gen) return; attempt = 0; ws.subscribe('0'); if (resync) { try { reconnectHandler(); } catch (e) { log('data streams resync failed: ' + say(e)); } } });
      ws.on('message', (event) => {
        if (mine !== gen) return;
        try { handler(event && event.data); } catch (e) { log('data streams handler failed: ' + say(e)); }
        try { ws.sendAck(); } catch (_) { /* gone */ }
      });
      // A code 1000 right after our own unsubscribe is expected. Node's client closes and reopens by itself once at the start: only act if it stays down.
      ws.on('error', (err) => { if (mine !== gen || (err && err.code === 1000)) return; log('data streams error: ' + say(err)); later(mine, true); });
      ws.on('close', () => {
        if (mine !== gen) return;
        clearTimer(watch);
        watch = setTimer(() => { if (mine === gen && !(ws.isConnected && ws.isConnected())) later(mine, true); }, 5000);
      });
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
