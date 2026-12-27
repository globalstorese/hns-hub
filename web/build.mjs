// Builds the KAYTOS website (web-dist/) from the desktop client's pages (renderer/).
// The pages are the same; web.js replaces the desktop bridge. Run: node web/build.mjs
import { cpSync, readFileSync, writeFileSync, rmSync, mkdirSync } from 'node:fs';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';
import { createRequire } from 'node:module';

const root = join(dirname(fileURLToPath(import.meta.url)), '..');
const out = join(root, 'web-dist');
rmSync(out, { recursive: true, force: true });
mkdirSync(out, { recursive: true });
cpSync(join(root, 'renderer'), out, { recursive: true });
cpSync(join(root, 'web', 'web.js'), join(out, 'web.js'));
cpSync(join(root, 'web', '_headers'), join(out, '_headers'));
cpSync(join(root, 'web', 'inv.html'), join(out, 'inv.html'));
cpSync(join(root, 'web', 'inv-page.js'), join(out, 'inv-page.js'));
for (const f of ['pair.html', 'pair.js', 'qr.js', 'scan.html']) cpSync(join(root, 'web', f), join(out, f));
// Downloads shared by link, e.g. kaytos.xyz/files/Tidebreaker.zip
cpSync(join(root, 'web', 'files'), join(out, 'files'), { recursive: true });

// The in-game /inventory window runs in the game's own browser, which can be old.
// Its two scripts get rewritten to older JavaScript (es2015) so they run there too.
// esbuild comes with wrangler in api/; without it the scripts are copied as they are.
try {
  const esbuild = createRequire(join(root, 'api', 'package.json'))('esbuild');
  for (const [src, dst] of [['renderer/inventory.js', 'inv-inventory.js'], ['web/inv-page.js', 'inv-page.js']]) {
    const code = esbuild.transformSync(readFileSync(join(root, src), 'utf8'), { loader: 'js', target: 'es2015', minify: true, format: 'iife' }).code;
    writeFileSync(join(out, dst), code);
  }
} catch (err) {
  console.warn('inventory window: could not rewrite for old browsers (' + err.message.split('\n')[0] + ')');
  cpSync(join(root, 'renderer', 'inventory.js'), join(out, 'inv-inventory.js'));
}

const file = join(out, 'index.html');
let html = readFileSync(file, 'utf8');
const swap = (from, to) => {
  if (!html.includes(from)) throw new Error('index.html changed, cannot find: ' + from);
  html = html.replace(from, to);
};
swap("connect-src 'none'", "connect-src 'self'");
swap('<title>KAYTOS</title>', `<title>KAYTOS</title>
<meta name="viewport" content="width=device-width, initial-scale=1">
<meta name="description" content="KAYTOS Hide'n'Seek mixes for CS 1.6: queue, captains, picks and bans, stats and rankings.">
<link rel="icon" href="icon.png">`);
swap('<body>', '<body class="web">');
// Admin and Settings live in the desktop client; offer the client instead.
swap('<div class="nav-group">More</div>', `<div class="nav-group">More</div>
      <a class="nav nav-util" href="https://github.com/globalstorese/hns-hub/releases/latest" target="_blank" rel="noopener" title="Desktop app">
        <svg viewBox="0 0 24 24" aria-hidden="true"><path d="M12 4v11M7 10l5 5 5-5M5 20h14"/></svg>Desktop app</a>`);
swap('<script src="admin.js"></script>', '<script src="web.js"></script>\n<script src="admin.js"></script>');
writeFileSync(file, html);
console.log('web-dist ready');
