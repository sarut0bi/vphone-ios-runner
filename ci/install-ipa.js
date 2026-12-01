#!/usr/bin/env node
// Uploads an .ipa into the guest and installs it with vphoned (which signs it inside the guest:
// an unsigned build is fine). Prints the installed app's bundle id, bundle and data paths.
//   node ci/install-ipa.js App.ipa [bundle_id]          env CID (default 3)
const fs = require('node:fs');
const path = require('node:path');
const { VphonedClient } = require('./vphoned.js');

const [ipa, bundleId] = process.argv.slice(2);
if (!ipa) { console.error('usage: node ci/install-ipa.js App.ipa [bundle_id]'); process.exit(2); }
const c = new VphonedClient({ cid: Number(process.env.CID || 3), timeoutMs: 600000 });

(async () => {
  const t0 = Date.now();
  const guest = `/var/root/Library/Caches/${path.basename(ipa)}`;
  await c.upload(guest, fs.readFileSync(ipa));
  const r = await c.rpc('apps.install', { path: guest });
  console.log(`install (${((Date.now() - t0) / 1000).toFixed(1)} s):`, r.msg || JSON.stringify(r).slice(0, 300));
  if (bundleId) {
    const i = await c.rpc('apps.info', { bundle_id: bundleId });
    console.log('bundle_path:', i.bundle_path);
    console.log('data_path:', i.data_path);
  }
})().catch((e) => { console.error('ERR', e.message); process.exit(1); });
