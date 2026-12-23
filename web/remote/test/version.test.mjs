import test from 'node:test';
import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const root = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..', '..', '..');

test('remote assets use one rc5 cache version and expose channel metadata', async () => {
  const html = await readFile(path.join(root, 'web/remote/index.html'), 'utf8');
  assert.match(html, /data-version="1\.1\.13-rc5"/);
  assert.match(html, /data-channel="rc"/);
  assert.equal((html.match(/\?v=1\.1\.13-rc5/g) || []).length, 2);
  assert.doesNotMatch(html, /1\.1\.13-rc[234]/);
  const app = await readFile(path.join(root, 'web/frontend/js/app.js'), 'utf8');
  assert.match(app, /REMOTE_ASSET_VERSION = '1\.1\.13-rc5'/);
  assert.match(app, /\/remote\/index\.html\?v=\$\{REMOTE_ASSET_VERSION\}/);
  const page = await readFile(path.join(root, 'web/remote/src/page.js'), 'utf8');
  assert.match(page, /dataset\.channel/);
});
