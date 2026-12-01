// Copies an extracted DDI root into the guest under PREFIX and loads testmanagerd from there.
//   node ddi-install.js DDI_ROOT_DIR [PREFIX=/var/jb/Developer]
// Use it with the output of patch-ddi.py: testmanagerd links its frameworks at absolute paths, which
// patch-ddi.py rewrote to /var/jb/Developer (the sealed System volume has no /System/Developer).
// The DYLD_* variables in the launchd job below are kept but have no effect (dyld ignores them there).
// /Library/LaunchDaemons is read-only on the guest: the job's plist stays under PREFIX and
// ci/wda-up.sh loads it again at every boot (services.load).
const fs = require('node:fs');
const path = require('node:path');
const { VphonedClient } = require('../ci/vphoned.js');

const root = process.argv[2];
const prefix = process.argv[3] || '/var/jb/Developer';
const c = new VphonedClient({ cid: Number(process.env.CID || 3), timeoutMs: 300000 });
const t0 = Date.now();
const log = (...a) => console.log(`[${((Date.now() - t0) / 1000).toFixed(1)}s]`, ...a);

function walk(dir, out = []) {
  for (const e of fs.readdirSync(dir, { withFileTypes: true })) {
    const p = path.join(dir, e.name);
    if (e.isDirectory()) walk(p, out); else out.push(p);
  }
  return out;
}
const isMachO = (buf) => buf.length > 4 && [0xcafebabe, 0xfeedfacf, 0xcffaedfe, 0xbebafeca].includes(buf.readUInt32BE(0));

(async () => {
  const files = walk(root).filter((p) => !p.includes('/LaunchDaemons/'));
  log(`${files.length} files -> ${prefix}`);
  let exec = 0;
  for (const p of files) {
    const rel = path.relative(root, p);
    const dst = `${prefix}/${rel}`;
    const st = fs.lstatSync(p);
    if (st.isSymbolicLink()) {
      await c.rpc('files.mkdir', { path: path.posix.dirname(dst) }).catch(() => {});
      await c.rpc('files.symlink', { target: fs.readlinkSync(p), link: dst, replace: true });
      continue;
    }
    const data = fs.readFileSync(p);
    await c.rpc('files.mkdir', { path: path.posix.dirname(dst) }).catch(() => {});
    await c.upload(dst, data);
    if (isMachO(data) || (st.mode & 0o111)) { await c.rpc('files.chmod', { path: dst, mode: '755' }); exec++; }
  }
  log(`copied (${exec} executables)`);

  const plist = `<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>Label</key><string>com.apple.dt.testmanagerd</string>
  <key>Program</key><string>${prefix}/usr/libexec/testmanagerd</string>
  <key>EnableTransactions</key><true/>
  <key>EnablePressuredExit</key><true/>
  <key>MachServices</key><dict>
    <key>com.apple.dt.testmanagerd.control</key><true/>
    <key>com.apple.dt.testmanagerd.runner</key><true/>
    <key>com.apple.dt.testmanagerd.uiprocess</key><true/>
  </dict>
  <key>EnvironmentVariables</key><dict>
    <key>DYLD_FRAMEWORK_PATH</key><string>${prefix}/Library/PrivateFrameworks:${prefix}/Library/Frameworks</string>
    <key>DYLD_LIBRARY_PATH</key><string>${prefix}/usr/lib</string>
  </dict>
  <key>UserName</key><string>mobile</string>
  <key>POSIXSpawnType</key><string>Interactive</string>
</dict></plist>
`;
  const pl = `${prefix}/LaunchDaemons/com.apple.dt.testmanagerd.plist`;
  await c.rpc('files.write', { path: pl, content: plist });
  log('plist written', pl);
  const ld = await c.rpc('services.load', { paths: [pl], override: true }).catch((e) => ({ error: e.message }));
  log('services.load', JSON.stringify(ld).slice(0, 400));
  const st = await c.rpc('services.status', { label: 'com.apple.dt.testmanagerd' });
  log('status', JSON.stringify(st));
})().catch((e) => { log('ERR', e.message); process.exit(1); });
