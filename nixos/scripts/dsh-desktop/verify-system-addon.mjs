// 验证 dsh 内核树里的 @deepseek-ai/node-addon-system-linux-loong64：flock 真锁争用 + Landlock 启动器探测
import { createRequire } from 'node:module';
import { spawnSync } from 'node:child_process';
import { openSync, closeSync, mkdtempSync, rmSync } from 'node:fs';
import { join } from 'node:path';
import { tmpdir } from 'node:os';
const entry = process.argv[2];
const require = createRequire(join(entry, 'lib', 'flock.js'));
const manifest = require.resolve('@deepseek-ai/node-addon-system-linux-loong64/package.json');
console.log('require.resolve OK ->', manifest.replace(/^.*node_modules\//, ''));
const { tryLockExclusive } = await import(join(entry, 'lib', 'flock.js'));
const dir = mkdtempSync(join(tmpdir(), 'flock-verify-'));
const path = join(dir, 'lock');
const childSrc = (expectBusy) => `
  import { openSync } from 'node:fs';
  import { tryLockExclusive } from ${JSON.stringify(join(entry, 'lib', 'flock.js'))};
  const fd = openSync(process.argv[1], 'w');
  try { await tryLockExclusive(fd); console.log('child: acquired'); process.exit(${expectBusy} ? 2 : 0); }
  catch (e) { console.log('child:', e.code, 'errno', e.errno); process.exit(${expectBusy} && (e.code === 'EAGAIN' || e.code === 'EWOULDBLOCK') ? 0 : 3); }`;
const contender = (expect) => spawnSync(process.execPath, ['--input-type=module', '-e', childSrc(expect === 'busy'), path], { encoding: 'utf8' });
try {
  const fd = openSync(path, 'w');
  await tryLockExclusive(fd);
  console.log('parent: acquired');
  let r = contender('busy'); process.stdout.write(r.stdout);
  if (r.status !== 0) throw new Error(`争用方本应 EAGAIN，退出码 ${r.status}: ${r.stderr}`);
  closeSync(fd);
  r = contender('free'); process.stdout.write(r.stdout);
  if (r.status !== 0) throw new Error(`释放后子进程本应拿到锁，退出码 ${r.status}: ${r.stderr}`);
} finally { rmSync(dir, { recursive: true, force: true }); }
console.log('flock 插件验证通过');
const { launcherPath, probe } = await import(join(entry, 'lib', 'index.js'));
const launcher = launcherPath();
console.log('launcherPath() ->', launcher.replace(/^.*node_modules\//, ''));
const enforcement = probe(launcher, { timeoutMs: 5000 });
console.log('probe() ->', enforcement);
if (enforcement === 'unusable') throw new Error('Landlock 启动器探测为 unusable');
console.log('Landlock 启动器验证通过');
