import { test } from 'node:test';
import assert from 'node:assert/strict';
import { mkdtemp, writeFile, readFile, rm } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { spawnSync } from 'node:child_process';
import { createHash } from 'node:crypto';
import { fileURLToPath } from 'node:url';
import { releaseManifestFromEnv } from '../apps/api/src/lib/release.ts';

test('manifest hash, Unicode, dotenv escaping and API validation round-trip', async () => {
  const dir = await mkdtemp(join(tmpdir(), 'bmkg-release-'));
  try {
    const apk = join(dir, 'app.apk');
    const log = join(dir, 'changelog.json');
    const prefix = join(dir, 'release');
    const changelog = ["Perbaikan café 😀 '$HOME' # saldo", 'Baris dengan \\ dan "kutip"'];
    await writeFile(apk, 'release fixture');
    await writeFile(log, JSON.stringify(changelog));
    const run = (url, build = '2') => spawnSync(process.execPath, [fileURLToPath(new URL('./prepare-release-manifest.mjs', import.meta.url)), apk, '1.0.1', build, url, log, prefix], { encoding: 'utf8' });
    assert.equal(run('https://releases.example.com/app.apk').status, 0);
    const payload = JSON.parse(await readFile(`${prefix}.json`, 'utf8'));
    assert.equal(payload.sha256, createHash('sha256').update('release fixture').digest('hex'));
    assert.deepEqual(payload.changelog, changelog);
    const env = Object.fromEntries((await readFile(`${prefix}.env`, 'utf8')).trim().split('\n').map((line) => {
      const i = line.indexOf('=');
      return [line.slice(0, i), line.slice(i + 2, -1).replaceAll("\\'", "'")];
    }));
    assert.equal(releaseManifestFromEnv(env).sha256, payload.sha256);
    assert.equal(run('http://releases.example.com/app.apk').status, 1);
    assert.equal(run('https://releases.example.com/app.apk', '9007199254740993').status, 1);
  } finally {
    await rm(dir, { recursive: true, force: true });
  }
});
