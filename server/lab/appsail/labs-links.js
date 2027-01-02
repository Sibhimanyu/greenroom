'use strict';
// Create links (LA11; ../API-labs.md): a lab is made only with one. Signed with the key of live sessions' permissions under a tag of its own,
// so neither passes for the other. It names the address it is for, when it ends, and the id the new lab will get: a second use finds that lab.
// Nothing is stored. Never log a link or its address.
const L = require('./labs-rules');

const TAG = 'greenroom-lab-create-v1';
const LIFE_MS = 7 * 24 * 60 * 60 * 1000;

function makeLinks({ permits }) {
  function make(email, now) {
    const ends = now + LIFE_MS;
    return { link: permits.seal(TAG, { place: L.newId(), email: L.lower(email), ends }), ends };
  }
  // -> {place, email} | null (not ours, changed, or ended). Whether it has been used is the caller's to look up.
  function read(link, now) {
    const said = permits.unseal(TAG, link);
    return said && L.isId(said.place) && Number(said.ends) > now ? { place: said.place, email: String(said.email) } : null;
  }
  return { ready: permits.ready, make, read };
}

module.exports = { makeLinks, TAG, LIFE_MS };
