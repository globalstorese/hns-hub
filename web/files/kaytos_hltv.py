#!/usr/bin/env python3
"""KAYTOS demo recorder for CS 1.6. Runs on a small Linux server (set up by tools/hltv/cloud-config).

It asks our game servers every few seconds who is playing. With enough players it joins with HLTV (one slot) and records, when
they are gone it leaves again, packs the demos and sends them to kaytos.xyz (Demos page). Only standard Python.
It looks for a newer version of itself on kaytos.xyz while nothing is recorded."""
import gzip, json, os, pty, re, select, signal, socket, struct, subprocess, sys, time, urllib.request
VERSION = 1
SERVERS = [{'key': 'intruder', 'title': 'Mix - Intruder', 'addr': ('134.255.234.186', 27015), 'port': 27100}]
MIN_PLAYERS, GONE_S, MIN_SECS = 2, 60, 60
NAME = 'KAYTOS TV'
SITE = os.environ.get('KT_SITE', 'https://kaytos.xyz'); HOME = os.environ.get('KT_HOME', '/opt/kaytos'); KEY = open(HOME + '/key').read().strip()
if os.environ.get('KT_TEST'): SERVERS[0]['addr'] = ('127.0.0.1', int(os.environ['KT_TEST'])); GONE_S = 6; MIN_SECS = 5
LOG = []; again = 0.0
def log(*a):
    s = time.strftime('%m-%d %H:%M:%S ') + ' '.join(map(str, a)); print(s, flush=True); LOG.append(s[:300]); del LOG[:-150]

def call(method, path, data=None, kind='application/json', tries=1):
    for i in range(tries):
        try:
            r = urllib.request.Request(SITE + '/api/demo16/' + path, data=data, method=method, headers={'authorization': 'Bearer ' + KEY, 'content-type': kind, 'user-agent': 'kaytos-hltv/%d' % VERSION})
            with urllib.request.urlopen(r, timeout=60) as f: return json.loads(f.read())
        except Exception as e:
            if hasattr(e, 'read'): e = '%s %s' % (e, e.read()[:200])
            log('site:', path, e)
            if i + 1 < tries: time.sleep(5 * (i + 1))
    return None

def query(addr, what):
    """who is on the server: names, or None when it does not answer"""
    s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM); s.settimeout(1.5)
    try:
        s.connect(addr); ch = b'\xff\xff\xff\xff'
        for _ in range(4):
            s.send(b'\xff\xff\xff\xff' + what + ch); d = s.recv(8192)
            if d[4:5] == b'A': ch = d[5:9]; continue
            return d[4:]
    except OSError: return None
    finally: s.close()
def players(addr):
    d = query(addr, b'U')
    if not d or d[:1] != b'D': return None
    out, i = [], 2
    try:
        for _ in range(d[1]):
            e = d.index(b'\0', i + 1); n = d[i + 1:e].decode('utf-8', 'replace'); i = e + 9
            if n and n != NAME: out.append(n)
    except ValueError: pass
    return out

def head(path):
    """map and length out of the demo itself; length 0 = it was not closed properly"""
    with open(path, 'rb') as f:
        h = f.read(544)
        if h[:6] != b'HLDEMO' or len(h) < 544: return None
        z = lambda b: b.split(b'\0')[0].decode('latin1'); m = z(h[16:276]); off = struct.unpack('<i', h[540:544])[0]; secs = 0.0
        if off > 0:
            f.seek(off); n = struct.unpack('<i', (f.read(4) + b'\0' * 4)[:4])[0]
            for _ in range(min(max(n, 0), 64)):
                e = f.read(92)
                if len(e) < 92: break
                secs = max(secs, struct.unpack('<f', e[76:80])[0])
        return m, secs

class Tv:
    """one HLTV that is on a server"""
    def __init__(s, srv):
        s.srv = srv; s.dir = HOME + '/hltv'; s.t0 = time.time(); s.seen = []; s.lines = b''; s.rec = False; s.last = time.time()
        env = dict(os.environ, LD_LIBRARY_PATH='.', TERM='dumb', MALLOC_PERTURB_='255')      # 255: new memory is all zero, HLTV of ReHLDS relies on that
        s.pid, s.fd = pty.fork()
        if s.pid == 0:
            os.chdir(s.dir); os.execve('./hltv', ['./hltv', '-port', str(srv['port'])], env)
        time.sleep(3)
        for c in ('name "%s"' % NAME, 'hostname "%s"' % NAME, 'nomaster 1', 'publicgame 0', 'maxclients 1', 'rate 100000', 'updaterate 60', 'delay 10', 'chatmode 0', 'autoretry 1', 'connect %s:%d' % srv['addr']): s.cmd(c); time.sleep(.3)
        log(srv['key'], 'HLTV joins')
    def cmd(s, c):
        try: os.write(s.fd, (c + '\n').encode())
        except OSError: pass
    def pump(s):
        while True:
            r, _, _ = select.select([s.fd], [], [], 0)
            if not r: break
            try: d = os.read(s.fd, 65536)
            except OSError: return False
            if not d: return False
            s.lines += d
            *full, s.lines = s.lines.split(b'\n')
            for l in full:
                l = re.sub(rb'[^ -~]', b'', l).decode().strip()
                if l: log(s.srv['key'], '|', l)
        return True
    def tick(s, names):
        for n in names or []:
            if n not in s.seen: s.seen.append(n)
        if not s.rec and time.time() - s.t0 > 8: s.rec = True; s.cmd('record kt_%s_%d' % (s.srv['key'], int(time.time())))
        return s.pump()
    def close(s):
        for c, w in (('stoprecording', 2), ('disconnect', 1.5), ('quit', 2)): s.cmd(c); time.sleep(w); s.pump()
        try: os.kill(s.pid, signal.SIGKILL)
        except OSError: pass
        try: os.waitpid(s.pid, 0); os.close(s.fd)
        except OSError: pass
        log(s.srv['key'], 'HLTV left')

def demos():
    for r, _, f in os.walk(HOME + '/hltv'):
        for n in f:
            if n.startswith('kt_') and n.endswith('.dem'): yield os.path.join(r, n)
def finish(busy, who):
    """packs and sends every demo nobody writes to any more"""
    global again
    if time.time() < again: return
    for p in sorted(demos(), key=os.path.getmtime):
        k = os.path.basename(p).split('_')[1]; st = os.stat(p)
        if time.time() - st.st_mtime < (90 if k in busy else 2): continue
        srv = next((x for x in SERVERS if x['key'] == k), None); h = head(p); keep = HOME + '/done/' + os.path.basename(p)
        if not srv or not h or h[1] < MIN_SECS:
            log('not sent:', os.path.basename(p), h, st.st_size); os.replace(p, keep + '.short'); continue
        start = int(st.st_mtime - h[1]); did = str(start) + '%02d' % SERVERS.index(srv); raw = st.st_size; g = keep + '.gz'
        with open(p, 'rb') as a, gzip.open(g, 'wb', 6) as z:
            while (b := a.read(1 << 20)): z.write(b)
        size = os.path.getsize(g); parts = 0; ok = True
        with open(g, 'rb') as f:
            while ok and (b := f.read(1400000)): ok = call('PUT', '%s/part/%d' % (did, parts), b, 'application/octet-stream', 5); parts += 1
        name = 'kt_%s_%s.dem' % (time.strftime('%m%d_%H%M', time.gmtime(start)), re.sub(r'[^\w-]', '', h[0].replace('.bsp', '').split('/')[-1])[:24])
        m = re.sub(r'^maps/|\.bsp$', '', h[0])
        if ok and call('POST', did + '/end', json.dumps(dict(map=m, server=srv['title'], secs=int(h[1]), raw=raw, size=size, parts=parts, start=start, file=name, players=who.get(k, []))).encode(), tries=5): os.remove(p); log('sent:', name, '%.0f s' % h[1], raw, '->', size)
        else: log('will send again in 5 min:', os.path.basename(p)); os.remove(g); again = time.time() + 300; return
def tidy():
    """the packed demos stay here too, for 30 days or 15 GB"""
    d = HOME + '/done/'; total = 0
    for p in sorted((d + n for n in os.listdir(d)), key=os.path.getmtime, reverse=True):
        total += os.path.getsize(p)
        if total > 15e9 or time.time() - os.path.getmtime(p) > 30 * 86400: os.remove(p)
def update():
    me = os.path.abspath(__file__)
    if os.environ.get('KT_TEST'): return
    try:
        with urllib.request.urlopen(urllib.request.Request(SITE + '/files/kaytos_hltv.py', headers={'user-agent': 'kaytos-hltv'}), timeout=30) as f: new = f.read()
        if new == open(me, 'rb').read() or b'KAYTOS demo recorder' not in new[:200]: return
        compile(new, 'new', 'exec')
    except Exception as e: log('update:', e); return
    open(me + '.new', 'wb').write(new); os.replace(me + '.new', me); log('new version'); os.execv(sys.executable, [sys.executable, me])

def main():
    os.makedirs(HOME + '/done', exist_ok=True); tv, gone, who, state = {}, {}, {}, {}; beat = look = 0; log('recorder', VERSION)
    signal.signal(signal.SIGTERM, lambda *a: sys.exit(0))
    try:
        while True:
            for s in SERVERS:
                k = s['key']; names = players(s['addr']); state[k] = len(names) if names is not None else -1
                if k in tv:
                    if names is not None and len(names) >= MIN_PLAYERS: gone.pop(k, None)
                    else: gone.setdefault(k, time.time())
                    alive = tv[k].tick(names); who[k] = tv[k].seen
                    if not alive or time.time() - gone.get(k, time.time()) > GONE_S: tv.pop(k).close(); gone.pop(k, None)
                elif names and len(names) >= MIN_PLAYERS: tv[k] = Tv(s)
            finish(tv, who)
            if time.time() - beat > 60: beat = time.time(); call('POST', 'beat', json.dumps(dict(version=VERSION, recording=[s['title'] for s in SERVERS if s['key'] in tv], players=state, free=os.statvfs(HOME).f_bavail * os.statvfs(HOME).f_frsize, log=LOG[-120:])).encode())
            if time.time() - look > 600 and not tv: look = time.time(); tidy(); update()
            time.sleep(5)
    finally:
        for t in tv.values(): t.close()
main()
