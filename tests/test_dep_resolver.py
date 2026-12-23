#!/usr/bin/env python3
"""DEP-RESOLVER checks a driver's full list of vocabularies before anything
loads (private TASK_DEP_RESOLVER, sections 4 and 5).

  python3 tests/test_dep_resolver.py <port>          the checks
  python3 tests/test_dep_resolver.py <port> today    what LOAD-VOCAB does
                                                     with the same fixtures;
                                                     prints, checks nothing

Fixtures: one-block vocabularies whose names start with Z, added to a copy
of forth/dict and packed by tools/write-catalog.py into a copy of
build/blocks.img, behind build/bmforth.img; all under build/dep-resolver.d,
never forth/dict or build/combined.img. Their files sort last, so every
shipped vocabulary keeps its place before them.

Five boots, on <port> to <port>+4:
  A  R1-R8, G1, G2 and the two rows whose drivers a free image lacks
  B  G3: rtl8139 and ne2k_pci in the machine
  C  G4: one card whose row names a missing vocabulary, one good card
  D  R9a: 27,647 bytes free     E  R9b: 27,648 bytes free
G5 (DEPTH, the search order's cells and CURRENT as before the call) is
checked after every case. "HERE unchanged" is measured after DEP-RESOLVER
itself is loaded. The room test's free bytes are counted by a word typed
here (ZFREE), not by a word of DEP-RESOLVER.
"""
import atexit, glob, hashlib, os, re, shutil, subprocess, sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
sys.path.insert(0, os.path.join(ROOT, 'tests'))
sys.path.insert(0, os.path.join(ROOT, 'tools'))
import qemu_pid               # noqa: E402
import serial as ser          # noqa: E402
import run_mode               # noqa: E402
import catalog_layout         # noqa: E402

PORT = int(sys.argv[1])
TODAY = sys.argv[2:3] == ['today']
B = os.path.join(ROOT, 'build')
D = os.path.join(B, 'dep-resolver.d')
IMG, IDE = os.path.join(D, 'image.img'), os.path.join(D, 'ide.img')
PF = os.path.join(D, 'qemu.pid')
CELLS = 'HEX ' + ' '.join(f'{0x28020 + 4 * i:X} @ .' for i in range(10)) + ' DECIMAL'
CALLER = 'ONLY FORTH ALSO CATALOG-RESOLVER ALSO DEP-RESOLVER DEFINITIONS DECIMAL'
FLOOR, PER_BLOCK = 8192, 1024
atexit.register(qemu_pid.kill_pidfile, PF)
PASS = FAIL = 0


def check(name, ok, detail=''):
    global PASS, FAIL
    if ok:
        PASS += 1
        print(f'  PASS: {name}', flush=True)
    else:
        FAIL += 1
        print(f'  FAIL: {name}' + (f' -- {detail}' if detail else ''), flush=True)


# ---- fixtures
def fixture(name, requires=(), body=()):
    lines, row = [f'\\ CATALOG: {name}'], '\\ REQUIRES:'
    for r in requires:
        if len(row) + 1 + len(r) > 60:
            lines.append(row)
            row = '\\ REQUIRES:'
        row += ' ' + r
    if requires:
        lines.append(row)
    lines += ['\\ dependency check fixture (build/dep-resolver.d only)',
              f'VOCABULARY {name}', f'{name} DEFINITIONS', *body, 'FORTH DEFINITIONS']
    assert len(lines) <= 16 and all(len(l) < 64 for l in lines), name
    return name, '\n'.join(lines) + '\n'


def chain(prefix, n):
    names = [f'{prefix}{i:02d}' for i in range(1, n + 1)]
    return [fixture(a, [b]) for a, b in zip(names, names[1:])] + [fixture(names[-1])], names


K, KN = chain('ZK', 10)                     # R6
L, LN = chain('ZL', 17)                     # R7
WN = [f'ZW{i:02d}' for i in range(1, 33)]   # R8: ZW00 and 32 more
FIXTURES = dict(
    [fixture('ZCA', ['ZCB']), fixture('ZCB', ['ZCA']),                      # R1
     fixture('ZCUA', ['ZCUB']), fixture('ZCUB', ['ZCUA'], ['ALSO ZCUA']),   # R2
     fixture('ZSELF', ['ZSELF']),                                           # R3
     fixture('ZMU', ['ZNONE']),                                             # R4
     fixture('ZMUU', ['ZNONE'], ['ALSO ZNONE']),                            # R5
     fixture('ZW00', WN), fixture('ZV00', WN[:31]),                         # R8, and 32 names
     fixture('ZDA', ['ZDB', 'ZDC']), fixture('ZDB', ['ZDD']),               # G1
     fixture('ZDC', ['ZDD']), fixture('ZDD', (), ['1 ZDCNT +!'])]
    + K + L + [fixture(n) for n in WN])


def build_image(mode):
    kernel = os.path.join(B, 'bmforth.img')
    for need in (kernel, os.path.join(B, 'blocks.img'), os.path.join(B, 'vbr.bin')):
        if not os.path.exists(need):
            sys.exit(f'NO INPUT: {need} (make combined)')
    if os.path.isdir(D):
        shutil.rmtree(D)
    os.makedirs(os.path.join(D, 'dict'))
    for f in glob.glob(os.path.join(ROOT, 'forth', 'dict', '*.fth')):
        shutil.copy(f, os.path.join(D, 'dict'))
    for name, text in FIXTURES.items():
        open(os.path.join(D, 'dict', f'zz-{name.lower()}.fth'), 'w').write(text)
    blocks = os.path.join(D, 'blocks.img')
    shutil.copy(os.path.join(B, 'blocks.img'), blocks)
    r = subprocess.run([sys.executable, os.path.join(ROOT, 'tools', 'write-catalog.py'), blocks,
                        os.path.join(D, 'dict') + '/', '--raw', f'VBR-TEMPLATE={os.path.join(B, "vbr.bin")}'],
                       capture_output=True, text=True)
    if r.returncode != 0:
        sys.exit('FIXTURE: write-catalog failed:\n' + '\n'.join(
            l for l in (r.stdout + r.stderr).splitlines() if 'Lint OK' not in l)[-900:])
    with open(IMG, 'wb') as out:
        out.write(open(kernel, 'rb').read() + open(blocks, 'rb').read())
    shutil.copy(IMG, IDE)
    cat = catalog_layout.read_catalog(blocks)
    miss = [n for n in FIXTURES if n not in cat]
    if miss or 'ZNONE' in cat:
        sys.exit(f'FIXTURE WRONG: not in the scratch catalog {miss}; ZNONE there: {"ZNONE" in cat}')
    print('inputs (sha256):')
    for p in (os.path.join(ROOT, 'forth', 'dict', 'catalog-resolver.fth'),
              os.path.join(ROOT, 'forth', 'dict', 'dep-resolver.fth'), os.path.abspath(__file__), kernel, IMG):
        h = hashlib.sha256(open(p, 'rb').read()).hexdigest()[:16] if os.path.exists(p) else 'ABSENT'
        print(f'  {h}  {p}')
    print(f'fixtures: {len(FIXTURES)} vocabularies in the scratch catalog ({len(cat)} entries)', flush=True)
    return cat


# ---- one boot
class Boot:
    def __init__(self, port, what, extra=()):
        qemu_pid.kill_pidfile(PF)
        shutil.copy(IMG, IDE)
        r = subprocess.run(['qemu-system-i386', '-drive', f'file={IMG},format=raw,if=floppy', '-m', '256',
                            '-drive', f'file={IDE},format=raw,if=ide,index=1', *extra,
                            '-serial', f'tcp:127.0.0.1:{port},server=on,wait=off',
                            '-display', 'none', '-snapshot', '-daemonize', '-pidfile', PF], capture_output=True)
        qemu_pid.check_launch(r, PF, port, what)
        self.s = ser.connect_and_sync(port, budget=60)
        self.send('ONLY FORTH DEFINITIONS DECIMAL')

    def send(self, cmd, budget=60.0):
        reply, how = ser.send_until_prompt(self.s, cmd, budget=budget)
        if how != 'prompt':
            print(f'    (read of {cmd[:40]!r} ended by {how})', flush=True)
        return reply.split('\r\n', 1)[1] if '\r\n' in reply else ''

    def num(self, cmd):
        t = self.send('DECIMAL ' + cmd)
        n = re.findall(r'-?\d+', t)
        return int(n[-1]) if n and '?' not in t else None

    def here(self):
        return self.num('HERE @ .')

    def cells(self):
        return self.send(CELLS).replace('ok', '').split()

    def present(self, names):
        """The names whose vocabulary word is in the dictionary."""
        got = []
        for i in range(0, len(names), 3):
            part = names[i:i + 3]
            t = self.send(' '.join(f'S" {n}" VOCAB-PRESENT? 0<> .' for n in part))
            flags = re.findall(r'-?\d+', t)
            if '?' in t or len(flags) != len(part):
                return None
            got += [n for n, f in zip(part, flags) if f == '-1']
        return got

    def settle(self):
        """Empty the stack, whatever a case left on it; its depth before."""
        n = self.num('DEPTH .')
        if n:
            self.send(' '.join(['DROP'] * min(n, 16)))
        return n

    def load_resolver(self):
        """DEP-RESOLVER from the scratch blocks, then the caller's order."""
        h0 = self.here()
        t = self.send('ALSO CATALOG-RESOLVER S" DEP-RESOLVER" LOAD-VOCAB', 120)
        ok = '?' not in t and 'not found' not in t and 'rolled back' not in t
        t2 = self.send(CALLER)
        h1 = self.here()
        return ok and '?' not in t2, (h1 or 0) - (h0 or 0), (t + t2).strip()[-80:]

    def call(self, word, name, budget=120.0):
        """S" name" word: its code, what it printed, HERE's move, G5."""
        self.send(CALLER)
        before, h0 = self.cells(), self.here()
        t = self.send(f'S" {name}" {word} 4711 . .', budget)
        m = re.search(r'4711 (-?\d+)', t)
        left = self.settle()
        after, h1 = self.cells(), self.here()
        return {'code': int(m.group(1)) if m else None, 'text': t[:m.start()].strip() if m else t.strip(),
                'grew': (h1 or 0) - (h0 or 0),
                # a word that never ran (no code) has not kept anything
                'g5': m is not None and left == 0 and after == before and len(before) == 10,
                'g5why': f'DEPTH {left}, cells {before} -> {after}'}

    def close(self):
        try:
            self.s.close()
        finally:
            qemu_pid.kill_pidfile(PF)


def refused(b, tag, name, code, ends, absent):
    """A refusal: the code, the line's end, HERE where it was, nothing loaded."""
    r = b.call('DEPS-LOAD', name)
    line = f'{name} refused ({code}): {ends}'
    there = b.present(absent)
    check(f'{tag} S" {name}" DEPS-LOAD: code {code}, "{line}", HERE unchanged, none of {len(absent)} loaded',
          r['code'] == code and line in r['text'] and r['grew'] == 0 and there == [],
          f"code {r['code']}, HERE +{r['grew']}, loaded {there}, said {r['text'][-90:]!r}")
    check(f'G5 after {tag}: DEPTH 0, order and CURRENT as before', r['g5'], r['g5why'])


# ---- what LOAD-VOCAB does today with the same fixtures (section 2's table)
def today():
    b = Boot(PORT, 'dep-resolver today')
    try:
        b.send('VARIABLE ZDCNT  0 ZDCNT !')
        rows = [('R1 cycle of two, unused', 'ZCA', ['ZCA', 'ZCB']),
                ('R2 cycle of two, used', 'ZCUA', ['ZCUA', 'ZCUB']),
                ('R4 missing, unused', 'ZMU', ['ZMU']),
                ('R5 missing, used', 'ZMUU', ['ZMUU']),
                ('R6 chain of 10', 'ZK01', KN),
                ('G1 diamond', 'ZDA', ['ZDA', 'ZDB', 'ZDC', 'ZDD']),
                ('G2 the diamond a second time', 'ZDA', ['ZDA', 'ZDB', 'ZDC', 'ZDD'])]
        for label, name, names in rows:
            b.send('ONLY FORTH ALSO CATALOG-RESOLVER DEFINITIONS DECIMAL')
            h0 = b.here()
            t = b.send(f'S" {name}" LOAD-VOCAB', 120)
            b.send('ONLY FORTH ALSO CATALOG-RESOLVER DEFINITIONS DECIMAL')
            left, h1 = b.settle(), b.here()
            there = b.present(names)
            said = [l.strip() for l in t.replace('\r', '').split('\n') if l.strip() and l.strip() != 'ok']
            print(f'{label}: S" {name}" LOAD-VOCAB', flush=True)
            print(f'    said: {said if said else "nothing"}')
            print(f'    in the dictionary after: {there}')
            print(f'    not there: {[n for n in names if n not in (there or [])]}')
            print(f'    HERE +{(h1 or 0) - (h0 or 0)}, DEPTH {left}', flush=True)
        print(f'    ZDD compiled {b.num("ZDCNT @ .")} time(s)', flush=True)
    finally:
        b.close()


MODE = run_mode.resolve(ROOT, private=('forth/dict/ahci.fth',), tree=('forth/dict/ahci.fth',))
CAT = build_image(MODE)
if TODAY:
    today()
    sys.exit(0)

# ---- boot A
b = Boot(PORT, 'dep-resolver A')
try:
    b.send('VARIABLE ZDCNT  0 ZDCNT !')
    ok, size, said = b.load_resolver()
    check('S0 S" DEP-RESOLVER" LOAD-VOCAB: no ?, and the five words are found',
          ok and '?' not in b.send("' DEP-PLAN DROP ' .DEP-PLAN DROP ' DEPS-LOAD DROP ' CARDS-PLAN DROP ' CARDS-LOAD DROP"),
          said)
    print(f"    DEP-RESOLVER's compiled size: {size} bytes", flush=True)
    b.settle()

    refused(b, 'R1', 'ZCA', 2, 'ZCA > ZCB > ZCA', ['ZCA', 'ZCB'])
    refused(b, 'R2', 'ZCUA', 2, 'ZCUA > ZCUB > ZCUA', ['ZCUA', 'ZCUB'])
    refused(b, 'R3', 'ZSELF', 2, 'ZSELF > ZSELF', ['ZSELF'])
    refused(b, 'R4', 'ZMU', 1, 'ZNONE not in the catalog, needed by ZMU', ['ZMU'])
    refused(b, 'R5', 'ZMUU', 1, 'ZNONE not in the catalog, needed by ZMUU', ['ZMUU'])
    refused(b, 'R7', 'ZL01', 3, 'chain too deep at ZL17', LN)
    r = b.call('DEP-PLAN', 'ZL02')
    check('R7 a chain of 16 (ZL02) plans: code 0, HERE unchanged', r['code'] == 0 and r['grew'] == 0,
          f"code {r['code']}, HERE +{r['grew']}, said {r['text'][-90:]!r}")
    refused(b, 'R8', 'ZW00', 4, 'too many at ZW32', ['ZW00'] + WN)
    r = b.call('DEP-PLAN', 'ZV00')
    check('R8 32 names (ZV00) plan: code 0, HERE unchanged', r['code'] == 0 and r['grew'] == 0,
          f"code {r['code']}, HERE +{r['grew']}, said {r['text'][-90:]!r}")

    r = b.call('DEPS-LOAD', 'ZK01', 240)
    there = b.present(KN)
    check('R6 S" ZK01" DEPS-LOAD, a chain of 10: code 0, all 10 in the dictionary',
          r['code'] == 0 and there == KN, f"code {r['code']}, there {there}, said {r['text'][-90:]!r}")
    check('G5 after R6: DEPTH 0, order and CURRENT as before', r['g5'], r['g5why'])

    r = b.call('DEP-PLAN', 'ZDA')
    plan = b.send('.DEP-PLAN').replace('ok', '').split()
    check('G1 S" ZDA" DEP-PLAN, the diamond: code 0, .DEP-PLAN prints ZDD ZDB ZDC ZDA (needed ones first, ZDD once)',
          r['code'] == 0 and r['grew'] == 0 and plan == ['ZDD', 'ZDB', 'ZDC', 'ZDA'],
          f"code {r['code']}, HERE +{r['grew']}, plan {plan}")
    r = b.call('DEPS-LOAD', 'ZDA', 240)
    there, cnt = b.present(['ZDA', 'ZDB', 'ZDC', 'ZDD']), b.num('ZDCNT @ .')
    check('G1 S" ZDA" DEPS-LOAD: code 0, the four in the dictionary, ZDD compiled once',
          r['code'] == 0 and there == ['ZDA', 'ZDB', 'ZDC', 'ZDD'] and cnt == 1,
          f"code {r['code']}, there {there}, ZDD compiled {cnt} time(s), said {r['text'][-90:]!r}")
    check('G5 after G1: DEPTH 0, order and CURRENT as before', r['g5'], r['g5why'])
    r = b.call('DEPS-LOAD', 'ZDA', 240)
    cnt = b.num('ZDCNT @ .')
    check('G2 S" ZDA" DEPS-LOAD again: code 0, HERE unchanged, ZDD still compiled once',
          r['code'] == 0 and r['grew'] == 0 and cnt == 1, f"code {r['code']}, HERE +{r['grew']}, ZDD {cnt}")
    check('G5 after G2: DEPTH 0, order and CURRENT as before', r['g5'], r['g5why'])

    # The two rows whose drivers are private. In the full image AHCI is
    # embedded, so there already; RTL8168 is embedded for its card alone
    # (not in this machine), so its plan is itself, from the catalog. In a
    # free image neither is there, nor in its catalog.
    for name in ('AHCI', 'RTL8168'):
        r = b.call('DEP-PLAN', name)
        if MODE.private:
            plan = b.send('.DEP-PLAN').replace('ok', '').split()
            want = [] if name == 'AHCI' else [name]
            check(f'F S" {name}" DEP-PLAN, full image: code 0, the plan is {want}',
                  r['code'] == 0 and r['grew'] == 0 and plan == want and name in CAT
                  and b.present([name]) == [name][:1 - len(want)],
                  f"code {r['code']}, plan {plan}, said {r['text']!r}")
        else:
            line = f'{name} refused (1): {name} not in the catalog'
            check(f'F S" {name}" DEP-PLAN, free image: code 1, "{line}"',
                  r['code'] == 1 and r['text'].endswith(line) and r['grew'] == 0 and name not in CAT,
                  f"code {r['code']}, said {r['text']!r}")
finally:
    b.close()

# ---- boot B: G3
NICS = ('-device', 'rtl8139', '-device', 'ne2k_pci')
b = Boot(PORT + 1, 'dep-resolver B', NICS)
try:
    b.load_resolver()
    b.send(CALLER)
    before, h0 = b.cells(), b.here()
    t = b.send('CARDS-PLAN', 120)
    h1 = b.here()
    check('G3 CARDS-PLAN, the dry run: names RTL8139 and NE2000, HERE unchanged, neither loaded',
          'RTL8139' in t and 'NE2000' in t and h1 == h0 and b.present(['RTL8139', 'NE2000']) == [],
          f'HERE +{(h1 or 0) - (h0 or 0)}, said {t.strip()[-160:]!r}')
    t = b.send('CARDS-LOAD', 240)
    left, after = b.settle(), b.cells()
    there = b.present(['RTL8139', 'NE2000'])
    check('G3 CARDS-LOAD with rtl8139 and ne2k_pci: both in the dictionary, no refusal',
          there == ['RTL8139', 'NE2000'] and 'refused' not in t and '?' not in t, f'there {there}, said {t.strip()[-200:]!r}')
    bases = b.send('ALSO NE2000 NE-BASE @ . PREVIOUS ALSO RTL8139 RTL-BASE @ . PREVIOUS').replace('ok', '').split()
    check('G3 neither started: NE-BASE 0 and RTL-BASE 0, and the start word NE2K-INIT is printed',
          bases == ['0', '0'] and 'NE2K-INIT' in t, f'bases {bases}, said {t.strip()[-200:]!r}')
    check('G5 after G3: DEPTH 0, order and CURRENT as before', '?' not in t and left == 0 and after == before,
          f'DEPTH {left}, cells {before} -> {after}')
    b.send(': ZFREE DICT-CEIL HERE @ - HERE @ DICT-HOLE NIP < IF DICT-HOLE SWAP - - THEN ;')
    free = b.num('ZFREE .')
    check(f'G3 free dictionary after both are loaded: at least {FLOOR} bytes',
          there == ['RTL8139', 'NE2000'] and free is not None and free >= FLOOR, f'{free}, there {there}')
    print(f'    free dictionary bytes after G3: {free}', flush=True)
finally:
    b.close()

# ---- boot C: G4. The machine's own e1000 (8086:100E, a row with no
# vocabulary) is given a newer row that names ZNONE; it is found first.
b = Boot(PORT + 2, 'dep-resolver C', ('-device', 'rtl8139'))
try:
    b.load_resolver()
    t0 = b.send('ALSO PCI-IDS HEX 8086 100E S" test card" CARD ZNONE -')
    b.send(CALLER)
    before = b.cells()
    t = b.send('CARDS-LOAD', 240)
    left, after = b.settle(), b.cells()
    there = b.present(['RTL8139'])
    line = 'ZNONE refused (1): ZNONE not in the catalog'
    check(f'G4 one refused card, one good card: "{line}", then RTL8139 is in the dictionary',
          '?' not in t0 and line in t and there == ['RTL8139'] and t.find(line) < t.rfind('RTL8139'),
          f'row {t0.strip()!r}, there {there}, said {t.strip()[-200:]!r}')
    check('G5 after G4: DEPTH 0, order and CURRENT as before', '?' not in t and left == 0 and after == before,
          f'DEPTH {left}, cells {before} -> {after}')
finally:
    b.close()

# ---- boots D and E: R9, the room refusal. RTL8139's blocks from the
# scratch catalog; PCI-ENUM and HARDWARE are embedded, so already there.
first, last = CAT['RTL8139']
NEED = (last - first + 1) * PER_BLOCK + FLOOR

def room(tag, port, free):
    b = Boot(port, f'dep-resolver {tag}')
    try:
        b.load_resolver()
        b.send(': ZFREE DICT-CEIL HERE @ - HERE @ DICT-HOLE NIP < IF DICT-HOLE SWAP - - THEN ;')
        b.send(f'ZFREE {free} - ALLOT')
        got = b.num('ZFREE .')
        r = b.call('DEPS-LOAD', 'RTL8139', 240)
        there = b.present(['RTL8139'])
        if tag == 'R9a':
            line = f'RTL8139 refused (5): needs {NEED}, free {free}'
            check(f'R9a RTL8139 with {free} bytes free: code 5, "{line}", HERE unchanged, not loaded',
                  got == free and r['code'] == 5 and line in r['text'] and r['grew'] == 0 and there == [],
                  f"free {got}, code {r['code']}, HERE +{r['grew']}, there {there}, said {r['text'][-90:]!r}")
        else:
            check(f'R9b RTL8139 with {free} bytes free: code 0, RTL8139 in the dictionary',
                  got == free and r['code'] == 0 and there == ['RTL8139'],
                  f"free {got}, code {r['code']}, there {there}, said {r['text'][-90:]!r}")
        check(f'G5 after {tag}: DEPTH 0, order and CURRENT as before', r['g5'], r['g5why'])
    finally:
        b.close()


room('R9a', PORT + 3, NEED - 1)
room('R9b', PORT + 4, NEED)

TOTAL = 37                                     # the same checks in both modes
print('\n' + MODE.line(PASS, TOTAL, 'the free kernel'))
sys.exit(0 if FAIL == 0 and PASS == TOTAL else 1)
