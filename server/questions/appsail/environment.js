'use strict';
// Which Catalyst environment a request is in. The gateway sends it in `x-zc-environment` and the SDK picks the Data Store by that same
// header (catalyst.initialize(req)), so it is the one thing that already decides where a row goes. No header = Development, as the SDK reads it.
const isProduction = (req) => String((req && req.headers && req.headers['x-zc-environment']) || '').toLowerCase() === 'production';

module.exports = { isProduction };
