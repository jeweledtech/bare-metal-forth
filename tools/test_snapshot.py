#!/usr/bin/env python3
"""test_snapshot.py - the full run from throwaway clones (make test-snapshot).

Clones both repos at fixed commits into CLONES snapshot folders under
$TMPDIR/forthos-snapshot, builds in each, and runs every target on the
Makefile's test: line, split across the clones by the timing table
(TIMING: one file outside every tree, written back after each passing
run; a target with no entry is named and costed at 30 s); each clone
runs its share one target at a time. The real trees
are only read, apart from one result file, build/test-snapshot.txt.

Gate: every clone must build the same image hashes. A difference from
the real tree's build/ images is recorded, not a stop. Any target whose
own log has a line starting with SKIP or SKIPPED (optionally indented
or in brackets) fails the run; test-public-clone's checks start with
PASS:/FAIL:, so the skips it checks for do not count.

Limits (owner 2026-12-03, private TASK_X64_FIRST_LEAF 16f): each target
runs in a session of its own, with a limit of 3 x its timing entry, at
least 60 s and never over 600 s. Past it, the target is stopped by its
recorded PID (every process in that session, TERM then KILL) and fails,
with a LIMIT line. A passing run writes back no time over 3 x the entry
(at least 30 s): it names the target with both times and leaves the entry.
A target with no entry (owner 2026-12-05) runs its first run under the
ceiling, 600 s, and its measured time is written back as usual: the refusal
above needs an entry to compare with.

Usage: test_snapshot.py --private-repo PATH [--clones N]
                        [--public REF] [--private REF] [--targets 'T ...']
"""
import argparse
import hashlib
import os
import re
import shutil
import signal
import subprocess
import sys
import tempfile
import threading
import time

PUB = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
ROOT = os.path.join(tempfile.gettempdir(), 'forthos-snapshot')
MARK = '.forthos-snapshot'
IMAGES = ['combined.img', 'bmforth.img', 'kernel.bin', 'blocks.img', 'test.img']
# Inputs in no repo (ignored in public, absent from private): copied from
# the real tree, each hash recorded. A missing one fails the setup.
OUTSIDE_GIT = ['tools/translator/tests/data/' + n + '.sys'
               for n in ('i8042prt', 'beep', 'floppy', 'pci', 'serial')]
SKIP = re.compile(r'^\s*\[?SKIP(PED)?\b')
running, stop = {}, threading.Event()
# The timing table: one place for every tree, worktree and clone (owner
# 2026-12-02); FORTHOS_TIMING names another. Each passing run writes its
# measured seconds back; a target with no entry is named, at the default.
TIMING = os.environ.get('FORTHOS_TIMING') or os.path.join(
    os.path.expanduser('~'), '.local', 'state', 'forthos', 'test-timing.tsv')
DEFAULT_COST = 30
LIMIT_X, LIMIT_FLOOR, LIMIT_CEILING = 3, 60, 600
WRITE_X, WRITE_FLOOR = 3, 30
GRACE = 10   # seconds between TERM (the recipes' traps kill their QEMUs) and KILL


def read_table(path):
    rows = {}
    if os.path.exists(path):
        for ln in open(path):
            s, rc, t = ln.rstrip('\n').split('\t')
            rows[t] = (int(s), rc)
    return rows


def load_costs(path, targets):
    known = read_table(path)
    notes = [f'timing: no entry for {t}; costed at {DEFAULT_COST} s (the default)'
             for t in targets if t not in known]
    return {t: known[t][0] if t in known else DEFAULT_COST for t in targets}, notes


def limit_for(entry):
    return min(LIMIT_CEILING, max(LIMIT_FLOOR, LIMIT_X * entry))


def first_runs(path, targets):
    """The targets with no timing entry: this run is their first."""
    known = read_table(path)
    return {t for t in targets if t not in known}


def target_limit(t, cost, first, with_mirror=False):
    """A first run (no entry) gets the ceiling; any other, limit_for its entry.
    With test-mirror run inside test-vocabs, the limit holds both."""
    parts = [t] + (['test-mirror'] if with_mirror else [])
    if any(p in first for p in parts):
        return LIMIT_CEILING
    return limit_for(sum(cost.get(p, DEFAULT_COST) for p in parts))


def save_costs(path, measured):
    rows, notes = read_table(path), []
    for t, s in measured.items():
        if t in rows and s > max(WRITE_FLOOR, WRITE_X * rows[t][0]):
            notes.append(f'timing: {t} measured {s} s, entry {rows[t][0]} s: over 3 x the entry '
                         f'(at least {WRITE_FLOOR} s); the entry is left for the owner')
            continue
        rows[t] = (s, '0')
    os.makedirs(os.path.dirname(path), exist_ok=True)
    open(path + '.tmp', 'w').write(''.join(f'{s}\t{rc}\t{t}\n' for t, (s, rc) in rows.items()))
    os.replace(path + '.tmp', path)
    return notes


def in_session(sid):
    pids = []
    for d in os.listdir('/proc'):
        if d.isdigit():
            try:
                if os.getsid(int(d)) == sid:
                    pids.append(int(d))
            except OSError:
                pass
    return pids


def stop_session(p):
    """Every process in the session p leads: TERM to its group, then KILL to
    each, again until none is left (a fork chain still makes new ones)."""
    try:
        os.killpg(p.pid, signal.SIGTERM)
    except ProcessLookupError:
        pass
    try:
        p.wait(GRACE)
    except subprocess.TimeoutExpired:
        pass
    for _ in range(100):
        left = [q for q in in_session(p.pid) if q != os.getpid()]
        if not left:
            break
        for q in left:
            try:
                os.kill(q, signal.SIGKILL)
            except ProcessLookupError:
                pass
        time.sleep(0.1)
    p.wait()
    return in_session(p.pid)


def run_target(cmd, cwd, env, log, limit, name, slot=None):
    """One target in a session of its own, its output to log. Returns
    (seconds, exit, note, pid); past limit, exit is 'limit' and the note says so."""
    s = time.time()
    with open(log, 'w') as f:
        p = subprocess.Popen(cmd, cwd=cwd, env=env, stdout=f, stderr=subprocess.STDOUT,
                             start_new_session=True)
        if slot is not None:
            running[slot] = p
        try:
            rc, note = p.wait(limit), ''
        except subprocess.TimeoutExpired:
            left = stop_session(p)
            rc = 'limit'
            note = (f'LIMIT {name} stopped at {round(time.time() - s)} s: its limit {limit} s '
                    f'(3 x its entry, at least {LIMIT_FLOOR}, at most {LIMIT_CEILING}); pid {p.pid}; '
                    f'counted a failure' + (f'; still running: {left}' if left else ''))
        running.pop(slot, None)
    return round(time.time() - s), rc, note, p.pid


def sh(args, cwd, **kw):
    return subprocess.run(args, cwd=cwd, check=True, capture_output=True,
                          text=True, **kw).stdout


def sha(path):
    return hashlib.sha256(open(path, 'rb').read()).hexdigest() if os.path.exists(path) else '-'


def port_base(path):
    b = int(sh(['cksum'], '/', input=path).split()[0])
    return 2200 + (b % 34) * 200


def port_uses():
    """Every (offset, form) any target's QEMU uses from its port base."""
    import json
    t = json.load(open(os.path.join(PUB, 'tools', 'qemu_ports.json')))
    return sorted({(e['offset'], e['form']) for r in t.values()
                   for f in r.values() for e in f if 'offset' in e})


def pick_bases(n, real_base, is_free=None):
    """n port blocks (200 ports each, 2200 up to 8800), skipping the real
    tree's and any block where a port some target would use is busy: one
    line for each block skipped, naming the busy port and the block taken
    in its place. Whatever holds the port is not touched. No n free blocks:
    fails by name."""
    if is_free is None:
        sys.path.insert(0, os.path.join(PUB, 'tools'))
        import ports_free
        is_free = ports_free.free
    uses, bases, notes, skipped = port_uses(), [], [], []
    for b in range(2200, 9000, 200):
        if len(bases) == n:
            break
        if b == real_base:
            continue
        busy = next((b + o for o, f in uses if not is_free(b + o, f)), None)
        if busy is None:
            bases.append(b)
            while skipped:
                sb, sp = skipped.pop(0)
                notes.append(f'ports: port {sp} busy in block {sb}; '
                             f'clone {len(bases) - 1} moved to block {b} '
                             f'(the holder is not touched)')
        else:
            skipped.append((b, busy))
    if len(bases) < n:
        sys.exit(f'test-snapshot: REFUSED: no free port block for clone '
                 f'{len(bases)} of {n} (2200-8800, every port a target uses '
                 f'checked; busy: {" ".join(str(p) for _, p in skipped)})')
    return bases, notes


def lane_build(i, pub_c, priv_c, priv_real):
    lane = os.path.join(ROOT, f'lane{i}')
    pub, priv = os.path.join(lane, 'forthos'), os.path.join(lane, 'forthos-vocabularies')
    for src, dst, c in ((PUB, pub, pub_c), (priv_real, priv, priv_c)):
        sh(['git', 'clone', '--quiet', '--no-hardlinks', '--no-checkout', src, dst], ROOT)
        sh(['git', '-c', 'advice.detachedHead=false', 'checkout', '--quiet', c], dst)
    for f in OUTSIDE_GIT:
        os.makedirs(os.path.dirname(os.path.join(pub, f)), exist_ok=True)
        shutil.copy2(os.path.join(PUB, f), os.path.join(pub, f))
    env = dict(os.environ, PRIVATE_REPO=priv)
    sh(['python3', 'tools/sync_copies.py', '--private', priv], pub, env=env)
    for goal in ([], ['combined', 'forth-test-image']):
        sh(['make', '--no-print-directory', f'PRIVATE_REPO={priv}'] + goal, pub, env=env)
    return lane, pub, priv, {n: sha(os.path.join(pub, 'build', n)) for n in IMAGES}


def run_lane(i, lane, pub, priv, base, share, results, cost, limits, first=frozenset()):
    logs = os.path.join(lane, 'logs')
    os.makedirs(logs, exist_ok=True)
    env = dict(os.environ, PRIVATE_REPO=priv)
    for t in share:
        if stop.is_set():
            results[t] = (0, 'not run', [], i, [])
            continue
        extra = ['-o', 'test-mirror'] if t == 'test-vocabs' and 'test-mirror' in share else []
        log = os.path.join(logs, t + '.log')
        # test-mirror runs inside test-vocabs here, so that run's limit holds both
        lim = target_limit(t, cost, first, bool(extra))
        secs, rc, note, _ = run_target(['make', '--no-print-directory', t, f'PRIVATE_REPO={priv}',
                                        f'TEST_PORT_BASE={base}'] + extra, pub, env, log, lim, t, i)
        if note:
            limits.append(note)
            print(note, flush=True)
        lines = open(log, errors='replace').read().splitlines()
        results[t] = (secs, rc, [ln for ln in lines if SKIP.match(ln)], i, lines[-30:])


def interrupt(signum, _frame):
    stop.set()
    for p in list(running.values()):
        try:
            os.killpg(p.pid, signal.SIGTERM)   # the recipes' traps kill their QEMUs by PID
        except ProcessLookupError:
            pass


def qemu_left(root=None):
    root = root or ROOT
    left = []
    for d in os.listdir('/proc'):
        if not d.isdigit() or int(d) == os.getpid():
            continue
        try:
            cmd = open(f'/proc/{d}/cmdline', 'rb').read().replace(b'\0', b' ').decode(errors='replace')
        except (OSError, ValueError):
            continue
        if 'qemu-system' in cmd and root in cmd:
            left.append(d)
    return left


def remove_root(root, wait):
    """Remove the snapshot's folder once no QEMU of its own is left, waiting
    up to `wait` seconds for the recipes' traps to end them (private
    TASK_X64_FIRST_LEAF 17b: a stopped run kept the folder for a QEMU already
    on its way out). Returns whether it was removed."""
    t0 = time.time()
    while qemu_left(root) and time.time() - t0 < wait:
        time.sleep(0.2)
    if qemu_left(root) or not os.path.isfile(os.path.join(root, MARK)):
        return False
    shutil.rmtree(root)
    return True


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument('--private-repo', required=True)
    ap.add_argument('--clones', type=int, default=1)
    ap.add_argument('--public', default='HEAD')
    ap.add_argument('--private', default='HEAD')
    ap.add_argument('--targets', default='', help='a subset of the test: line (default: all of it)')
    a = ap.parse_args()
    priv_real = os.path.abspath(os.path.join(PUB, a.private_repo))
    if not os.path.isdir(os.path.join(priv_real, '.git')):
        sys.exit(f'test-snapshot: FAIL: no private repo at {priv_real}')
    missing = [f for f in OUTSIDE_GIT if not os.path.isfile(os.path.join(PUB, f))]
    if missing:
        sys.exit(f'test-snapshot: FAIL: input outside git missing in the real tree: {" ".join(missing)}')
    if os.path.exists(ROOT):
        sys.exit(f'test-snapshot: REFUSED: {ROOT} is left from an earlier run; remove it first')
    pub_c = sh(['git', 'rev-parse', a.public + '^{commit}'], PUB).strip()
    priv_c = sh(['git', 'rev-parse', a.private + '^{commit}'], priv_real).strip()
    real_base = port_base(PUB)
    bases, port_notes = pick_bases(a.clones, real_base)
    head = [f'public  {pub_c}  {PUB}', f'private {priv_c}  {priv_real}', f'clones  {a.clones}',
            f'ports   {" ".join(map(str, bases))} (real tree {real_base})'] + port_notes
    for name, tree in (('public', PUB), ('private', priv_real)):
        st = sh(['git', '--no-optional-locks', 'status', '--porcelain'], tree).splitlines()
        head += [f'not included ({name}, uncommitted): {ln[3:]}' for ln in st if not ln.startswith('??')]
        n = sum(ln.startswith('??') for ln in st)
        if n:
            head.append(f'not included ({name}, untracked): {n} paths (git status shows them)')
    for ln in head:
        print(ln, flush=True)
    os.makedirs(ROOT)
    open(os.path.join(ROOT, MARK), 'w').write(f'{os.getpid()}\n')
    signal.signal(signal.SIGINT, interrupt)
    signal.signal(signal.SIGTERM, interrupt)
    t0, results, rc_all = time.time(), {}, 1
    try:
        built = [lane_build(i, pub_c, priv_c, priv_real) for i in range(a.clones)]
        hashes = built[0][3]
        head += [f'{f} sha256 {sha(os.path.join(PUB, f))} (outside git, copied from the real tree)'
                 for f in OUTSIDE_GIT]
        for n in IMAGES:
            real = sha(os.path.join(PUB, 'build', n))
            head.append(f'image {n} {hashes[n]}  real build/: {"same" if real == hashes[n] else "differs (" + real[:16] + ")"}')
        if any(b[3] != hashes for b in built):
            head += [f'lane{i} {b[3]}' for i, b in enumerate(built)]
            head.append('GATE FAIL: the clones built different images (build not reproducible)')
            return 1
        targets = sh(['sed', '-n', 's/^test: //p', 'Makefile'], built[0][1]).split()
        if a.targets:
            unknown = [t for t in a.targets.split() if t not in targets]
            if unknown:
                head.append(f'REFUSED: not on the test: line: {" ".join(unknown)}')
                return 1
            targets = [t for t in targets if t in a.targets.split()]
            head.append(f'SUBSET: {len(targets)} targets, not a full run')
        cost, notes = load_costs(TIMING, targets)
        first = first_runs(TIMING, targets)
        head.append(f'timing  {TIMING}')
        head += notes
        for n in notes:
            print(n, flush=True)
        groups = [[t] for t in targets if t not in ('test-mirror', 'test-vocabs')]
        groups.append(['test-mirror', 'test-vocabs'])
        load, share = [0] * a.clones, [set() for _ in range(a.clones)]
        for g in sorted(groups, key=lambda g: -sum(cost.get(t, 30) for t in g)):
            k = load.index(min(load))
            share[k].update(g)
            load[k] += sum(cost.get(t, 30) for t in g)
        limits = []
        threads = [threading.Thread(target=run_lane, args=(i, b[0], b[1], b[2], bases[i],
                                    [t for t in targets if t in share[i]], results, cost, limits, first))
                   for i, b in enumerate(built)]
        for th in threads:
            th.start()
        for th in threads:
            while th.is_alive():
                th.join(1)
        bad = [t for t in targets if t not in results or results[t][1] != 0 or results[t][2]]
        rc_all = 1 if bad or stop.is_set() else 0
        head += limits
        if rc_all == 0:
            kept = save_costs(TIMING, {t: results[t][0] for t in targets})
            head.append(f'timing  written back: {len(targets) - len(kept)} targets')
            head += kept
            for n in kept:
                print(n, flush=True)
        rows = ['seconds\texit\tskips\tlane\ttarget']
        for t in targets:
            s, rc, sk, ln, _ = results.get(t, (0, 'not run', [], '-', []))
            rows.append(f'{s}\t{rc}\t{len(sk)}\t{ln}\t{t}')
        head += rows
        for t in targets:
            if t in results and results[t][2]:
                head += [f'skip {t}: {x.strip()}' for x in results[t][2]]
        for t in bad:
            if t in results and results[t][1] != 0:
                head += [f'--- {t} exit {results[t][1]}, last lines:'] + results[t][4]
        head.append(f'TOTAL {round(time.time() - t0)} s  ' +
                    ('PASS' if rc_all == 0 else f'FAIL ({len(bad)}: {" ".join(bad)})'))
    except subprocess.CalledProcessError as e:
        head.append(f'SETUP FAIL: {" ".join(e.cmd)}\n{e.stdout}\n{e.stderr}')
    finally:
        if not remove_root(ROOT, GRACE) and os.path.isdir(ROOT):
            head.append(f'QEMU still running from the snapshot after {GRACE} s '
                        f'(pids {" ".join(qemu_left())}); {ROOT} kept')
        os.makedirs(os.path.join(PUB, 'build'), exist_ok=True)
        out = os.path.join(PUB, 'build', 'test-snapshot.txt')
        open(out, 'w').write('\n'.join(head) + '\n')
        print('\n'.join(head[4:]), flush=True)
        print(f'Result: {out}')
    return rc_all


if __name__ == '__main__':
    sys.exit(main())
