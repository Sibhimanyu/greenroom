'use strict';
// The notify layer behind an interface (docs/specs/session-ledger.md "Scale", S6). The ledger and the co-host path say WHAT happened; the
// fan-out carries it to whoever is listening.
//
//   fanout.publish(key, message)       message = {type:'record', event} | {type:'live', key, value, seq, at}   (key = the session key)
//   fanout.subscribe(handler)          handler(key, message): called for every publish this fan-out delivers; returns an unsubscribe function
//
// (a) makeLocalFanout(): in this process only. Right while AppSail runs ONE instance: the streams a client is connected to live in that process.
// (b) Catalyst Data Streams (not built): publish() from any instance to a channel per session, clients subscribe to the channel directly (WebSocket,
//     48 h retention), so a second instance's publish reaches every client. It drops in as another object with the same two methods; nothing
//     in ledger.js or cohost.js changes. The owner is choosing between pinning AppSail to one instance and Data Streams.

function makeLocalFanout({ log = (m) => console.error(m) } = {}) {
  const handlers = new Set();
  return {
    kind: 'local',
    publish(key, message, meta = { remote: false }) {
      for (const h of [...handlers]) { try { h(key, message, meta); } catch (e) { log('fanout handler failed: ' + (e && e.message ? e.message : String(e))); } }
    },
    subscribe(handler) { handlers.add(handler); return () => handlers.delete(handler); },
  };
}

// (b) Between instances. Data Streams channels are made in the console, one for the whole app, so a browser must NEVER subscribe to it (it would
// receive every session, private messages included). It is a SERVER-TO-SERVER relay: every AppSail instance publishes what it did once, every
// instance (itself included) receives it, skips what it made itself (`i` = the origin instance), and hands the rest to ITS OWN streams. Browsers keep
// their SSE to our server. `channel` = {publish(text), onMessage(fn), start(), stop()} (datastreams-channel.js, or a fake in tests).
// A message too big for one relay hop (> maxBytes) is replaced by a poke: the other instances read the new row from the Data Store.
// Delivery through Data Streams is one message per ~300 ms per subscriber (it needs an ack each), so a burst of changes is slow to cross; a
// browser connected to the instance that made the change is never behind it.
function makeRelayFanout({ channel, instanceId, local = makeLocalFanout(), maxBytes = 8000, onResync = () => {}, log = (m) => console.error(m) }) {
  channel.onMessage((text) => {
    let env; try { env = JSON.parse(text); } catch (_) { return; }
    if (!env || env.i === instanceId || typeof env.s !== 'string' || !env.m || typeof env.m !== 'object') return;
    local.publish(env.s, env.m, { remote: true });
  });
  if (channel.onReconnect) channel.onReconnect(() => { try { onResync(); } catch (e) { log('relay resync failed: ' + (e && e.message ? e.message : String(e))); } });
  return {
    kind: 'relay',
    instanceId,
    publish(key, message) {
      local.publish(key, message, { remote: false });
      let text = JSON.stringify({ s: key, i: instanceId, m: message });
      if (text.length > maxBytes) text = JSON.stringify({ s: key, i: instanceId, m: { type: 'poke', seq: message.event && message.event.seq } });
      Promise.resolve().then(() => channel.publish(text)).catch((e) => log('relay publish failed: ' + (e && e.message ? e.message : String(e))));
    },
    subscribe(handler) { return local.subscribe(handler); },
    start() { return channel.start && channel.start(); },
    stop() { return channel.stop && channel.stop(); },
  };
}

module.exports = { makeLocalFanout, makeRelayFanout };
