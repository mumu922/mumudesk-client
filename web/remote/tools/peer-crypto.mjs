// Run in a separate directory with its own package.json after
// npm install --ignore-scripts --save-exact tweetnacl@1.0.3 @noble/hashes@2.5.1 esbuild@0.28.2
import { copyFileSync, mkdirSync, readFileSync, writeFileSync } from 'node:fs';
import { createRequire } from 'node:module';
import { resolve } from 'node:path';

const installed = JSON.parse(readFileSync('package-lock.json')).packages;
for (const [name, digest] of Object.entries({
  tweetnacl: '6rt+RN7aOi1nGMyC4Xa5DdYiukl2UWCbcJft7YhxReBGQD7OAM8Pbxw6YMo4r2diNEA8FEmu32YOn9rhaiE5yw==',
  '@noble/hashes': 'mhnBGOEFngMqupzVZ3fN0kiDrb5SMM9mXnG3FE4FlUSR+wRlaUr1P5GGvTc7aaiZfW5ZtDwPMILuy7IyNpIE4g==',
  esbuild: 'HKVLS8dvII+xoKW9kmqxbRKrnWEXfJJr/FZhhJmiqIB0e053QNYFqOBouTMO/k5sID4MvCiUCvv8b9M4h32wIA==',
})) {
  if (installed['node_modules/' + name]?.integrity !== 'sha512-' + digest) throw Error('Unexpected npm archive: ' + name);
}
const output = new URL('../src/vendor/peer-crypto/', import.meta.url);
const { build } = createRequire(resolve('package.json'))('esbuild');
const result = await build({
  stdin: {
    contents: `export {default as nacl} from 'tweetnacl';
      export {blake2b} from '@noble/hashes/blake2.js';
      export {sha256} from '@noble/hashes/sha2.js';`,
    resolveDir: process.cwd(),
  },
  banner: { js: '// TweetNaCl 1.0.3 + @noble/hashes 2.5.1. See accompanying licenses and tools/peer-crypto.mjs.' },
  define: { self: 'globalThis' },
  bundle: true, format: 'esm', platform: 'browser', minify: true, write: false,
});
mkdirSync(output, { recursive: true });
writeFileSync(new URL('index.js', output), result.outputFiles[0].contents);
copyFileSync('node_modules/tweetnacl/LICENSE', new URL('LICENSE-tweetnacl.txt', output));
copyFileSync('node_modules/@noble/hashes/LICENSE', new URL('LICENSE-noble-hashes.txt', output));
