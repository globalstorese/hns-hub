// Reads the .ktm files of kaytos_moves.sp. Works in Node and in the browser.
// Header: "KTM" 1, tickrate i32, unix time i32, server tick i32, map (length byte + text). Then records:
//  1 chunk : slot team mode count(u8 each), length u16, tick i32, x y z i32 (1/16 unit), pitch yaw u16 (1/65536 turn), keys u16,
//            then count-1 commands: bits u8 [1 = xyz change i8 x3, 2 = xyz change i16 x3, 4 = pitch yaw u16, 8 = keys u16, bits 4-5 = ticks since the last command]
//  2 who   : slot u8, steam account id u32 (0 = bot)
//  3 event : tick i32, kind, a, b, c (1 death victim killer knife, 2 spawn slot team, 3 round start mode, 4 round end winner)
const KEYS = { W: 1, S: 2, A: 4, D: 8, JUMP: 16, DUCK: 32, USE: 64, ATTACK: 128, ATTACK2: 256, WALK: 512, GROUND: 1024, DUCKED: 2048, LADDER: 4096, WATER: 8192 };
function readMoves(buffer) {
  const v = new DataView(buffer), end = v.byteLength;
  if (v.getUint8(0) !== 75 || v.getUint8(1) !== 84 || v.getUint8(2) !== 77) throw new Error('not a .ktm file');
  let p = 4;
  const i32 = () => { p += 4; return v.getInt32(p - 4, true); }, u32 = () => i32() >>> 0, u16 = () => { p += 2; return v.getUint16(p - 2, true); }, i16 = () => { p += 2; return v.getInt16(p - 2, true); }, u8 = () => v.getUint8(p++), i8 = () => v.getInt8(p++);
  const deg = (a) => (a > 32767 ? a - 65536 : a) * 360 / 65536;
  const out = { version: v.getUint8(3), tickrate: i32(), started: i32(), firstTick: i32(), map: '', who: [], events: [], chunks: [], cut: false };
  for (let n = u8(); n > 0; n--) out.map += String.fromCharCode(u8());
  while (p < end) {
    const at = p;
    try {
      const type = u8();
      if (type === 2) out.who.push({ slot: u8(), account: u32() });
      else if (type === 3) out.events.push({ tick: i32(), kind: u8(), a: u8(), b: u8(), c: u8() });
      else if (type === 1) {
        const c = { slot: u8(), team: u8(), mode: u8(), rows: [] }, count = u8(), len = u16();
        let tick = i32(), x = i32(), y = i32(), z = i32(), pi = u16(), ya = u16(), k = u16();
        const stop = p + len; if (stop > end) throw new RangeError();
        const push = () => c.rows.push([tick, x / 16, y / 16, z / 16, deg(pi), deg(ya), k]);
        push();
        for (let i = 1; i < count; i++) {
          const b = u8();
          if (b & 1) { x += i8(); y += i8(); z += i8(); } else if (b & 2) { x += i16(); y += i16(); z += i16(); }
          if (b & 4) { pi = u16(); ya = u16(); }
          if (b & 8) k = u16();
          tick += (b >> 4) & 3; push();
        }
        if (p !== stop) throw new Error('bad chunk at ' + at);
        out.chunks.push(c);
      } else throw new Error('unknown record ' + type + ' at ' + at);
    } catch (e) { if (e instanceof RangeError) { out.cut = true; break; } throw e; }   // the server was stopped while writing
  }
  return out;
}
if (typeof module !== 'undefined') module.exports = { readMoves, KEYS };
