'use strict';

// Steam server query (A2S) for GoldSrc / ReHLDS servers.
// The same packets the in-game server browser sends: server info and player list.
// https://developer.valvesoftware.com/wiki/Server_queries

const dgram = require('dgram');

const HEADER = Buffer.from([0xff, 0xff, 0xff, 0xff]);
const INFO_REQUEST = Buffer.concat([HEADER, Buffer.from('TSource Engine Query\0', 'latin1')]);

function parseAddress(address) {
  const text = String(address).trim();
  const match = /^([A-Za-z0-9.\-]+)(?::(\d{1,5}))?$/.exec(text);
  if (!match) {
    throw new Error('Server address should look like 1.2.3.4:27015');
  }
  const port = match[2] ? Number(match[2]) : 27015;
  if (port < 1 || port > 65535) {
    throw new Error('Port must be between 1 and 65535');
  }
  return { host: match[1], port };
}

class Reader {
  constructor(buf, offset) { this.buf = buf; this.pos = offset; }
  byte() { return this.buf.readUInt8(this.pos++); }
  short() { const v = this.buf.readInt16LE(this.pos); this.pos += 2; return v; }
  long() { const v = this.buf.readInt32LE(this.pos); this.pos += 4; return v; }
  float() { const v = this.buf.readFloatLE(this.pos); this.pos += 4; return v; }
  string() {
    const end = this.buf.indexOf(0, this.pos);
    if (end === -1) throw new Error('Bad server reply');
    const s = this.buf.toString('utf8', this.pos, end);
    this.pos = end + 1;
    return s;
  }
}

// Sends a packet and resolves with the first reply whose type byte is wanted.
// Handles the challenge step newer servers ask for.
function request(socket, target, packet, wanted, timeoutMs, withChallenge) {
  return new Promise((resolve, reject) => {
    let done = false;
    const timer = setTimeout(() => finish(new Error('No reply from the server')), timeoutMs);

    function finish(err, value) {
      if (done) return;
      done = true;
      clearTimeout(timer);
      socket.removeListener('message', onMessage);
      err ? reject(err) : resolve(value);
    }

    function onMessage(msg) {
      if (msg.length < 5 || msg.readInt32LE(0) !== -1) return;
      const type = msg[4];
      if (type === 0x41 && msg.length >= 9) {
        // Challenge: resend with the 4 bytes the server gave us.
        const challenge = msg.subarray(5, 9);
        socket.send(withChallenge(challenge), target.port, target.host);
        return;
      }
      if (wanted.includes(type)) {
        finish(null, msg);
      }
    }

    socket.on('message', onMessage);
    socket.send(packet, target.port, target.host, (err) => { if (err) finish(err); });
  });
}

function parseInfo(msg) {
  const type = msg[4];
  const r = new Reader(msg, 5);
  if (type === 0x49) {
    // Newer format ("I")
    r.byte(); // protocol
    const name = r.string();
    const map = r.string();
    const folder = r.string();
    r.string(); // game
    r.short(); // app id
    const players = r.byte();
    const maxPlayers = r.byte();
    const bots = r.byte();
    return { name, map, folder, players, maxPlayers, bots };
  }
  // Old GoldSrc format ("m")
  r.string(); // address
  const name = r.string();
  const map = r.string();
  const folder = r.string();
  r.string(); // game
  const players = r.byte();
  const maxPlayers = r.byte();
  return { name, map, folder, players, maxPlayers, bots: 0 };
}

function parsePlayers(msg) {
  const r = new Reader(msg, 5);
  const count = r.byte();
  const list = [];
  for (let i = 0; i < count && r.pos < msg.length; i++) {
    r.byte(); // index
    const name = r.string();
    const score = r.long();
    const seconds = r.float();
    if (name) list.push({ name, score, seconds: Math.max(0, Math.round(seconds)) });
  }
  return list;
}

async function queryServer(address, timeoutMs = 2500) {
  const target = parseAddress(address);
  const socket = dgram.createSocket('udp4');
  socket.on('error', () => {});
  try {
    const infoMsg = await request(socket, target, INFO_REQUEST, [0x49, 0x6d], timeoutMs,
      (challenge) => Buffer.concat([INFO_REQUEST, challenge]));
    const info = parseInfo(infoMsg);

    let list = null;
    try {
      const askPlayers = (challenge) => Buffer.concat([HEADER, Buffer.from([0x55]), challenge]);
      const playersMsg = await request(socket, target, askPlayers(HEADER), [0x44], timeoutMs, askPlayers);
      list = parsePlayers(playersMsg);
    } catch {
      list = null; // Some servers hide the player list; the count still works.
    }

    return { ...info, list, address: target.host + ':' + target.port };
  } finally {
    socket.close();
  }
}

module.exports = { queryServer, parseAddress };
