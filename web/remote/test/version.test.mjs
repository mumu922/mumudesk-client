import test from 'node:test';
import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const root = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..', '..', '..');

const version = (await readFile(path.join(root, 'MUMUDESK_VERSION'), 'utf8')).trim();
const channel = version.includes('-rc') ? 'rc' : version.includes('-beta') ? 'beta' : 'stable';

test('remote entry and console links match the product version and channel', async () => {
  const html = await readFile(path.join(root, 'web/remote/index.html'), 'utf8');
  assert.ok(html.includes('data-version="' + version + '"'));
  assert.ok(html.includes('data-channel="' + channel + '"'));
  for (const asset of ['remote.css', 'src/page.js']) {
    assert.ok(html.includes('/remote/' + asset + '?v=' + version + '"'));
  }
  const app = await readFile(path.join(root, 'web/frontend/js/app.js'), 'utf8');
  assert.ok(app.includes("REMOTE_ASSET_VERSION = '" + version + "'"));
  assert.match(app, /\/remote\/index\.html\?v=\$\{REMOTE_ASSET_VERSION\}/);
  assert.match(app, /\/remote\/remote\.css\?v=\$\{REMOTE_ASSET_VERSION\}/);
  assert.match(app, /\/remote\/src\/page\.js\?v=\$\{REMOTE_ASSET_VERSION\}/);
  const page = await readFile(path.join(root, 'web/remote/src/page.js'), 'utf8');
  assert.match(page, /dataset\.channel/);
  const remote = await readFile(path.join(root, 'web/remote/index.html'), 'utf8');
  assert.match(remote, /src="\/assets\/mumu-cat\.svg"/);
});

test('no web remote link retains a stale cache key', async () => {
  const fs = await import('node:fs/promises');
  const files = [];
  async function visit(directory) {
    for (const entry of await fs.readdir(directory, { withFileTypes: true })) {
      const file = path.join(directory, entry.name);
      if (entry.isDirectory()) await visit(file);
      else if (/\.(?:html|js|mjs|css)$/.test(entry.name)) files.push(file);
    }
  }
  await visit(path.join(root, 'web'));
  for (const file of files) {
    const source = await readFile(file, 'utf8');
    for (const match of source.matchAll(/(?:\/remote\/|remote\.css|src\/page\.js)[^\s"'?]*\?v=([0-9][\w.-]*)/g)) {
      assert.equal(match[1], version, path.relative(root, file));
    }
  }
});
