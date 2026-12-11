# KAYTOS

Desktop client for an HnsMatchSystem (CS 1.6 Hide'n'Seek) server: live player
count, match history with round-by-round stats, player search and profiles,
plus the Trick Jump server: tricks by tier, records, top 10 per trick and who
completed what.

The switcher at the top of the menu picks a section: **HNS Matches** (home,
matches, players, 5v5 and 1v1 ranked) or **Trick Jump** (home, tricks by tier,
leaderboard), with CS:GO coming. Each section has its own menu.

## Run from source
    npm install
    npm start

## Release a new version
    1. Change "version" in package.json (e.g. 0.2.0)
    2. Push to GitHub, then Actions -> Release -> Run workflow
    The installer is built on Windows and published; the app's Update button picks it up.

## Where things are
- `main.js` - window, settings (saved in %APPDATA%/KAYTOS/config.json), data bridge
- `preload.js` - the only functions the window can call
- `src/a2s.js` - live server query (same packets as the in-game server browser)
- `src/data/sample.js` - sample data; the real database source will provide the
  same five functions (home, matches, match, players, player)
- `renderer/` - screens (index.html, styles.css, app.js) and bundled fonts
- `api/` - the KAYTOS service (Cloudflare Worker); `api/src/tj.js` is Trick Jump
- `server/` - game server plugins; `server/trickjump/` is the Trick Jump plugin,
  its settings and the trigger file for hns_floppytown (`tools/` makes trigger
  files from any map .bsp)

Fonts: Inter and Space Grotesk, SIL Open Font License (see renderer/fonts).
