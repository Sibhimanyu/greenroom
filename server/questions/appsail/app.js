'use strict';
// Greenroom audience questions: one AppSail app (Node 20, node:http). It serves the web pages AND their API, so each
// environment (development, production) has its own pages talking to its own API.
//   /, /ask/, /present/, /cohost/, ...  the pages (static.js; files copied into ./public by scripts/appsail-site.sh)
//   /<CODE>      302 to /ask/#<CODE> (the old audience links)
//   /api/questions/...  the JSON API (core.js), /api/questions/session/:code/stream is SSE; POST /api/questions/<code>/react is an audience reaction (reactions.js)
//   /api/stage/...      the presenter path and the hop device's: knock, admit, WebRTC signals (stage.js), link check (the presenter code is the questions code)
//   /api/cohost/...     the co-host path: join with the session code, knock, state relay, actions, preview, uploads (cohost.js)
//   /api/account/...   who is signed in (me), the Mac's device link and the devices list (auth.js); the crew's POST /api/cohost/<code>/signin binds a crew session to that user
//   /api/library/...   saved sessions: mine and shared with me (library.js); packages (a full session in the owner's WorkDrive, packages.js)
//   /api/plans/..., /api/invite/...   planned sessions and crew invites: the owner's routes and the invitee's link page and join (plans.js; crew-invites.md)
//   /api/schedule/upcoming       One Upcoming: plans + own Zoom meetings (upcoming.js)
//   /api/account/connections/... Connections: WorkDrive's state and the encrypted own-app credentials (connections.js)
//   /api/workdrive/... connect WorkDrive once per account (the server-side Zoho client), short-lived tokens for the Mac (workdrive.js)
//   /health      health check
// Data lives in the Data Store; nothing here is the truth.
// This file only builds the real backends and listens; every route and module is wired in server-app.js (makeApp), which tests load with fakes.

const http = require('node:http');
const { storeFor } = require('./store');
const { makeApp } = require('./server-app');

const PORT = process.env.X_ZOHO_CATALYST_LISTEN_PORT || 9000;
const app = makeApp({ storeFor });
const server = http.createServer(app.handler);

process.on('SIGTERM', () => { app.modules.changes.closeAll(); server.close(() => process.exit(0)); });   // the feed's streams would hold close() open
server.listen(PORT, () => console.log(`questions listening on ${PORT}`));
