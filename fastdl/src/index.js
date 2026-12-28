// FastDL worker. CS 1.6 files come from public/ (static assets). CS:GO maps are too big for
// static assets (25 MB a file), so /csgo/maps/<map>.bsp(.bz2) is streamed from the csgo-maps
// branch of the repo. The CS:GO server uses sv_downloadurl "<this address>/csgo".
const CSGO_SRC = 'https://raw.githubusercontent.com/globalstorese/hns-hub/csgo-maps/maps/';
const MAP_FILE = /^\/csgo\/maps\/([A-Za-z0-9_.\-]{1,64}\.(?:bsp|bsp\.bz2))$/;

export default {
  async fetch(request, env) {
    const url = new URL(request.url);
    const m = url.pathname.match(MAP_FILE);
    if (m && (request.method === 'GET' || request.method === 'HEAD')) {
      const res = await fetch(CSGO_SRC + m[1], { cf: { cacheTtl: 86400, cacheEverything: true } });
      if (!res.ok) return new Response('Not found', { status: 404 });
      return new Response(request.method === 'HEAD' ? null : res.body, {
        headers: {
          'content-type': 'application/octet-stream',
          'content-length': res.headers.get('content-length') || '',
          'cache-control': 'public, max-age=86400'
        }
      });
    }
    // models and pictures of the CS:GO server (KAYTOS shirts) are small: public/csgo/
    // and so are the .nav files: the game asks for one at every join, until it has it
    if (/^\/csgo\/(models|materials)\/|^\/csgo\/maps\/[^/]+\.nav(\.bz2)?$/.test(url.pathname)) return env.ASSETS.fetch(request);
    if (url.pathname.startsWith('/csgo/')) return new Response('Not found', { status: 404 });
    return env.ASSETS.fetch(request);
  }
};
