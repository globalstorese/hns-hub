# KAYTOS

Desktop client for an HnsMatchSystem (CS 1.6 Hide'n'Seek) server: live player
count, match history with round-by-round stats, player search and profiles.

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

Fonts: Inter and Space Grotesk, SIL Open Font License (see renderer/fonts).
