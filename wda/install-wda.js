// Uploads a prepared WebDriverAgent .ipa (wda/prepare-wda.py) into the guest and installs it.
//   node wda/install-wda.js WDA-vphone.ipa        (env CID: the guest's vsock CID, default 3)
// Prints the app's bundle and data container paths; the data container's tmp/ is where
// wda-up.sh puts the XCTest configuration.
const fs = require('node:fs');
const { VphonedClient } = require('../ci/vphoned.js');

const ipa = process.argv[2];
if (!ipa) { console.error('usage: node wda/install-wda.js WDA-vphone.ipa'); process.exit(2); }
const c = new VphonedClient({ cid: Number(process.env.CID || 3), timeoutMs: 600000 });

(async () => {
  const guest = '/var/root/Library/Caches/WDA-vphone.ipa';
  await c.upload(guest, fs.readFileSync(ipa));
  const r = await c.rpc('apps.install', { path: guest });
  console.log('install:', r.msg || JSON.stringify(r));
  const i = await c.rpc('apps.info', { bundle_id: 'com.facebook.WebDriverAgentRunner.xctrunner' });
  console.log('entitlements:', JSON.stringify(i.entitlements));
  console.log('bundle_path:', i.bundle_path);
  console.log('data_path:', i.data_path);
})().catch((e) => { console.error('ERR', e.message); process.exit(1); });
