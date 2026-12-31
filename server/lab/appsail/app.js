'use strict';
// Greenroom Lab's AppSail app: the real backends, then listen. Everything is wired in lab-app.js, which tests load with fakes.
const http = require('node:http');
const { storeFor } = require('./store');
const { makeLabApp } = require('./lab-app');

const PORT = process.env.X_ZOHO_CATALYST_LISTEN_PORT || 9000;
const server = http.createServer(makeLabApp({ storeFor }).handler);
process.on('SIGTERM', () => { server.close(); setTimeout(() => process.exit(0), 5000).unref(); });   // no new requests; open videos get 5 s
server.listen(PORT, () => console.log(`lab listening on ${PORT}`));
