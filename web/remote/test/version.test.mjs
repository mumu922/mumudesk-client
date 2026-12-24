import test from 'node:test';
import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const root = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..', '..', '..');

test('remote entry and console links use the rc17 version and expose channel metadata', async () => {
  const html = await readFile(path.join(root, 'web/remote/index.html'), 'utf8');
  assert.match(html, /data-version="1\.1\.13-rc17"/);
  assert.match(html, /data-channel="rc"/);
  assert.equal((html.match(/\?v=1\.1\.13-rc17/g) || []).length, 2);
  const app = await readFile(path.join(root, 'web/frontend/js/app.js'), 'utf8');
  assert.match(app, /REMOTE_ASSET_VERSION = '1\.1\.13-rc17'/);
  assert.match(app, /\/remote\/index\.html\?v=\$\{REMOTE_ASSET_VERSION\}/);
  assert.match(app, /\/remote\/remote\.css\?v=\$\{REMOTE_ASSET_VERSION\}/);
  assert.match(app, /\/remote\/src\/page\.js\?v=\$\{REMOTE_ASSET_VERSION\}/);
  const page = await readFile(path.join(root, 'web/remote/src/page.js'), 'utf8');
  assert.match(page, /dataset\.channel/);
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
    assert.doesNotMatch(source, /\/remote\/[^\s"']*\?v=1\.1\.11/, path.relative(root, file));
    assert.doesNotMatch(source, /(?:remote\.css|src\/page\.js)\?v=1\.1\.13-rc(?:[1-9]|1[0-5])(?:\D|$)/, path.relative(root, file));
  }
});
