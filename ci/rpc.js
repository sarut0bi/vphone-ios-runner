#!/usr/bin/env node
// One vphoned RPC from the command line, through the Node client (it stops reading at Content-Length;
// vphone-linux's tools/vphoned.sh waits for vphoned to close the connection, ~30 s after it answers).
//   node ci/rpc.js METHOD ['{"json":"params"}'] [timeout_s]        env CID (default 3)
//   node ci/rpc.js health
// Examples:
//   node ci/rpc.js screen.unlock '{"timeout_ms":60000}'
//   node ci/rpc.js apps.info '{"bundle_id":"com.apple.mobilesafari"}'
//   node ci/rpc.js system.shutdown '{"force":true}'
const { VphonedClient } = require('./vphoned.js');

const [method, params = '{}', timeout = '300'] = process.argv.slice(2);
if (!method) { console.error('usage: node ci/rpc.js METHOD [JSON_PARAMS] [TIMEOUT_S]'); process.exit(2); }
const c = new VphonedClient({ cid: Number(process.env.CID || 3), timeoutMs: Number(timeout) * 1000 });
const req = method === 'health'
  ? c.request('GET', '/v1/health')
  : c.request('POST', '/v1/rpc', JSON.stringify({ method, params: JSON.parse(params), id: 1 }));
req.then((r) => { process.stdout.write(r.body.toString() + '\n'); })
  .catch((e) => { console.error('ERR', e.message); process.exit(1); });
