// Passwords and login tokens.
// Passwords: PBKDF2-SHA256 with a random salt. Tokens: signed with TOKEN_SECRET.
import { HttpError, now, ensureSetting, randomText } from './db.js';

const ITERATIONS = 100000;
const TOKEN_HOURS = 12;
const enc = new TextEncoder();

function b64(bytes) {
  let s = '';
  for (const b of new Uint8Array(bytes)) s += String.fromCharCode(b);
  return btoa(s).replace(/\+/g, '-').replace(/\//g, '_').replace(/=+$/, '');
}

function unb64(text) {
  const s = atob(text.replace(/-/g, '+').replace(/_/g, '/'));
  return Uint8Array.from(s, (c) => c.charCodeAt(0));
}

function sameBytes(a, b) {
  if (a.length !== b.length) return false;
  let diff = 0;
  for (let i = 0; i < a.length; i++) diff |= a[i] ^ b[i];
  return diff === 0;
}

export function sameText(a, b) {
  return sameBytes(enc.encode(String(a)), enc.encode(String(b)));
}

async function pbkdf2(password, salt, iterations) {
  const key = await crypto.subtle.importKey('raw', enc.encode(password), 'PBKDF2', false, ['deriveBits']);
  return new Uint8Array(await crypto.subtle.deriveBits({ name: 'PBKDF2', hash: 'SHA-256', salt, iterations }, key, 256));
}

export async function hashPassword(password) {
  const salt = crypto.getRandomValues(new Uint8Array(16));
  const hash = await pbkdf2(password, salt, ITERATIONS);
  return `pbkdf2$${ITERATIONS}$${b64(salt)}$${b64(hash)}`;
}

export async function checkPassword(password, stored) {
  const [kind, iter, salt, hash] = String(stored).split('$');
  if (kind !== 'pbkdf2') return false;
  const test = await pbkdf2(password, unb64(salt), Number(iter));
  return sameBytes(test, unb64(hash));
}

export function validPassword(password) {
  return typeof password === 'string' && password.length >= 8 && password.length <= 128;
}

export function validUsername(name) {
  return typeof name === 'string' && /^[A-Za-z0-9_.\-]{3,32}$/.test(name);
}

// The signing secret: TOKEN_SECRET if set, otherwise one the service makes
// once and keeps in the database.
async function tokenSecret(db, env) {
  if (env.TOKEN_SECRET && env.TOKEN_SECRET.length >= 32) return env.TOKEN_SECRET;
  return ensureSetting(db, 'token_secret', () => randomText(48));
}

async function hmacKey(secret) {
  if (!secret || secret.length < 32) {
    throw new HttpError(503, 'The login secret is missing.');
  }
  return crypto.subtle.importKey('raw', enc.encode(secret), { name: 'HMAC', hash: 'SHA-256' }, false, ['sign', 'verify']);
}

export async function makeToken(db, env, userId) {
  return signPayload(db, env, { uid: userId, exp: now() + TOKEN_HOURS * 3600 });
}

// Signs any small payload (admin logins use {uid}, Steam players use {sid, kind: 'p'}).
export async function signPayload(db, env, payload) {
  const body = b64(enc.encode(JSON.stringify(payload)));
  const sig = await crypto.subtle.sign('HMAC', await hmacKey(await tokenSecret(db, env)), enc.encode(body));
  return body + '.' + b64(sig);
}

export async function readToken(db, env, token) {
  const [body, sig] = String(token || '').split('.');
  if (!body || !sig) return null;
  let ok = false;
  try {
    ok = await crypto.subtle.verify('HMAC', await hmacKey(await tokenSecret(db, env)), unb64(sig), enc.encode(body));
  } catch {
    return null;
  }
  if (!ok) return null;
  const data = JSON.parse(new TextDecoder().decode(unb64(body)));
  if (!data.exp || data.exp < now()) return null;
  return data;
}

// What each panel role may do.
export const ROLE_PERMS = {
  watcher: ['view', 'kick', 'slay', 'map'],
  admin: ['view', 'kick', 'slay', 'map', 'ban', 'unban', 'whitelist', 'tricks'],
  owner: ['view', 'kick', 'slay', 'map', 'ban', 'unban', 'whitelist', 'tricks', 'admins', 'users']
};

export function can(user, perm) {
  return Boolean(user && (ROLE_PERMS[user.role] || []).includes(perm));
}
