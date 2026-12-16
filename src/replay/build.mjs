// Bundles the replay viewer (with three.js) into one classic script: renderer/replay.js.
// Needs three and esbuild: npm i --no-save three@0.170.0 esbuild && node src/replay/build.mjs
import { build } from 'esbuild';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';
const root = join(dirname(fileURLToPath(import.meta.url)), '..', '..');
await build({
  entryPoints: [join(root, 'src/replay/index.mjs')],
  bundle: true, minify: true, format: 'iife', globalName: 'KTReplay', target: 'es2020',
  outfile: join(root, 'renderer/replay.js'),
  banner: { js: '/* KAYTOS replay and live viewer - three.js (MIT) bundled, source in src/replay/ */' }
});
console.log('renderer/replay.js ready');
