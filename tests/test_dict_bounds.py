#!/usr/bin/env python3
"""Dictionary bounds gate: HERE must never silently cross the ceiling.

The ceiling is DICT-CEIL, read from this boot (private TASK_DICT_CEILING,
rulings FC1, FC12): the end of the type-1 entry holding 0x30000, at most
0xA0000 and base memory, never below DICT_LIMIT (0x80000, forth.asm).
Until 2026-08-24 no VAR_HERE mutation site checked it:
~60 bare adds, so a full dictionary wrote on into whatever lives
above and APPEARED to work.  This is a live defect, not a latent
one: at bare boot HERE is already 0x5E1F0 (57.6% of the region
gone, 138,768 bytes free; measured 2026-08-24), and after the G6
harness's full load 0x6221C (122,340 free).  The fix (G6 closeout
follow-on, the highest-severity open item on the docket) is one
shared refusal routine guarding four choke points:

  - ALLOT        refuse-before-mutate (the only unbounded path)
  - create_      entry check BEFORE the header stosb sequence --
                 create_ writes at HERE first and moves the pointer
                 second, so a check after the add is a check after
                 the corruption
  - comma_ / C,  check before the store
  - INTERPRET    compile-path backstop (STATE=1 only), covering the
                 ~40 inline 'add [VAR_HERE], 4' sites in compilation
                 words without editing them.  Interpret mode is NOT
                 backstopped, deliberately: that is the escape hatch
                 -- a full dictionary must still accept the recovery
                 pokes (HERE !, interpret-mode words), or the refusal
                 wedges the machine it is protecting.

Margins, derived not asserted:
  - backstop reserve: DICT_BACKSTOP is parsed from the kernel
    source below and three-way gated against its own derivation
    comment (marker DICT_BACKSTOP-DERIVATION in forth.asm; worst
    single-token laydown = BLOCK_SIZE + 15 epilogue bytes = 1039,
    the block-mode re-derivation that replaced the original
    TIB_SIZE=256 bound).
  - create_ margin: header is [LINK:4][FLAGS+LEN:1][NAME:<=31]
    [align][CFA:4] = 40 bytes before alignment; the guard uses 72
    (40 + slack), generous on purpose.

NOT covered by a green here (named so the pass count cannot be read
as "the dictionary is bounded"):
  - S" / ." / ABORT" compile-mode laydown (forth.asm labels SQUOTE,
    DOTQUOTE, ABORTQUOTE -- grep the labels, line numbers rot)
    copies stosb directly to HERE, bypassing comma_/C, and every
    guard above.  Found 2026-08-24 as an open gap here; now owned
    by its OWN red-first suite, tests/test_squote_laydown.py: the
    loops carry an in-loop `cmp edi, DICT_LIMIT - 8` guard and a
    NAMED block-boundary refusal (string_unterm_, "UNTERMINATED
    STRING").  A green in THIS suite still says nothing about
    them.  (Do not confuse DOTQUOTE, the '."' compiler, with
    DOSQUOTE, the runtime '(S")' all three compile.)

Residue decision (deliberate, not a side effect): in the GREEN
state test 4 manufactures exactly the defect class
ARCHITECTURE-CUSTODIAN.md section 3.3 names -- create_ passes its
own check, writes the header, updates LATEST (global AND the
current vocab's cell), and THEN the backstop refuses the body.
That leaves LATEST pointing at a structurally complete but
never-finished header, which every later name lookup walks (test
5's BT-REC links through it).  Walking is safe; EXECUTING it is a
wild jump, so this suite never runs BT-X.  The dangling head is
ACCEPTED here rather than unwound, with reason: it is the same
residue any mid-definition abort leaves (an ABORT" firing inside a
colon body produces the identical LATEST-reachable stub -- Bug #31,
break-mid-definition residue: STATE=1 with HERE/LATEST left
advanced, docs/bug_break_state_restore.md).  Unwind-on-abort is
that bug's fix, one mechanism for
every abort path; hiding a private unwind inside dict_full_ would
fix the guard's residue while leaving every other abort's, and the
two would then diverge.
  Since 2026-10-30 (private TASK_ABORT_ROUTES) that one mechanism
  exists: ABORT and every fired ABORT" go through abort_common, which
  rolls a definition in progress back to the HERE, LATEST and vocab
  cell ':' saved; dict_full_ ends in ABORT, so test 4 now leaves no
  stub.  The text above is the 2026-08-24 decision as it was; no
  check here pins the residue.

Red-first (pre-registered 2026-08-24, outcome recorded below the
expectations, per docket discipline):
  EXPECTED RED against the unguarded kernel, by name:
    - 'overflow ALLOT refused with a message'  (no message today)
    - 'overflow ALLOT left HERE unchanged'     (HERE moves today)
    - 'compile-path backstop fired'            (definition compiles
                                                silently today)
    - 'backstop blocked the definition'        (it runs today)
  EXPECTED GREEN both sides (positive controls): liveness, HERE
  plausibility, small-ALLOT round trip, post-restore definition.
  OUTCOME 2026-08-24: red 10/14, all four named FAILs fired for
  the pre-registered reasons (dict-bounds-red-2026-08-24.log);
  green 18/18 after the ceiling guards
  (dict-bounds-green-2026-08-24.log).

Floor extension (pre-registered 2026-08-25, against the
ceiling-only kernel; outcome recorded below):
  The ceiling guards were one-sided -- negative ALLOT could carry
  HERE below DICT_START into the sysvar/TIB/block-buffer region
  with no refusal.  EXPECTED RED, by name:
    - 'floor ALLOT refused with a message'    (passes silently
                                               today)
    - 'floor ALLOT left HERE unchanged'       (HERE lands at
                                               0x2F000 today)
    - 'large negative ALLOT attributed as underflow'
        (refused today, but as "DICT FULL" via the unsigned wrap
         above the ceiling -- a true refusal with a false
         diagnosis, the F1 defect class; green ALLOT branches on
         request sign and must say "DICT UNDERFLOW")
  EXPECTED GREEN both sides: 'large negative ALLOT refused
  (control)' (refusal happens in both states; only the
  attribution flips), 'interpreter alive after refused floor
  ALLOT', 'negative literals parse' (instrument control -- an
  unparsed negative literal would fake the floor legs green).
  OUTCOME 2026-08-25: 21/24 red -> 24/24 green, same 24 checks
  both sides.  Red: exactly the three named FAILs, landing spot
  0x2F000 hit to the byte, attribution captured as
  'DICT FULL\\r\\nok' (dict-bounds-floor-red-2026-08-25.log).
  Green: after the floor guards + sign-branched ALLOT
  (dict-bounds-floor-green-2026-08-25.log).  Different kernels,
  as they must be -- a green reusing the red's hash would mean
  the fix never assembled in.  Hashes unwrapped on purpose (a
  wrapped hash cannot be grepped or diffed, which is its job):
  red image sha256 b83802137a641a4db832ee5faac91d1a6c6f5ed22111e51a86cb03e3e6dc1b62
  green image sha256 964674c7ef002f07d2300d7dcdfd83669e10e2fc2ade810729ab10efd8ff0cfa
  Count lineage: 18 (ceiling green) -> 24 = +5 in test 3b, +1
  'negative literals parse' in test 1 -- five added in one place
  and one in another, NOT six in one.

Typed-numeral invariant: every line that pokes the dictionary
pointer carries its own DECIMAL.  The suite's val() prefix protects
its own probes; relying on that for the pokes would be the
accidental-protection pattern this project has removed four times.

Parsing discipline follows tests/test_abort.py: exact integers,
'could not determine' is a failure, echo line stripped before any
substring check.
"""
import hashlib
import re
import socket
import sys
import time

PORT = int(sys.argv[1]) if len(sys.argv) > 1 else 4597

CEILING = None              # DICT-CEIL, read from the machine (Test 1)
DICT_START = 0x30000

# BACKSTOP_MARGIN is DERIVED from the kernel source, not asserted
# here.  The parse and the three-way gate (equ value, the marker
# line's own arithmetic, the bound re-derived from BLOCK_SIZE) live
# in tests/kernel_constants.py -- one home, because this suite and
# test_squote_laydown.py briefly grew identical regexes, the same
# second-implementation drift species the gate itself polices.
# History that earns the gate (full account in the module
# docstring): a hardcoded 1024 here went stale when DICT_BACKSTOP
# moved to 2048 (test 4 kept firing only by accident of direction),
# and a --backstop0 fixture `equ 0` reached commit 9ae68d5.
import kernel_constants
kernel_constants.check_backstop_derivation()
kernel_constants.check_pool_bounds()
kernel_constants.check_phys_table()
BACKSTOP_MARGIN = kernel_constants.DICT_BACKSTOP

# Result-carries-input-hash: a quoted "Passed: N/N" must identify
# the code it ran against.  The image path comes from the caller
# (the Makefile passes $(ACTIVE_IMAGE), the same variable the QEMU
# recipe boots) so the hash is of what actually booted -- a
# hardcoded name here could identify a file QEMU never loaded,
# which is a false provenance claim, worse than no hash.
IMG = sys.argv[2] if len(sys.argv) > 2 else 'build/bmforth.img'
with open(IMG, 'rb') as f:
    print(f'input sha256 {hashlib.sha256(f.read()).hexdigest()}  {IMG}')

s = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
s.settimeout(10)
for attempt in range(20):
    try:
        s.connect(('127.0.0.1', PORT))
        break
    except (ConnectionRefusedError, OSError):
        time.sleep(0.5)
else:
    print("FAIL: connect")
    sys.exit(1)

time.sleep(2)
try:
    while True:
        s.recv(4096)
except Exception:
    pass


def send(cmd, wait=1.0):
    # Ends at the guest's prompt (tests/serial.py), not after a fixed
    # sleep and a quiet gap (4d); `wait` only sizes the budget.
    import serial as _ser
    reply, _how = _ser.send_until_prompt(s, cmd, budget=max(15.0, 5 * wait))
    return reply


def body_of(raw):
    """Drop the echoed input line (the echo contains the command's
    own characters, which would satisfy substring checks)."""
    return raw.split('\n', 1)[1] if '\n' in raw else raw


def val(expr, wait=1.5):
    raw = send(f'DECIMAL {expr} .', wait)
    body = body_of(raw)
    if '?' in body:
        return None, raw
    nums = re.findall(r'-?\d+', body)
    return (int(nums[-1]) if nums else None), raw


def poke_here(n):
    """Set the dict pointer.  DECIMAL on the line itself: the value
    being poked is the dictionary pointer, so this line must not
    depend on what BASE the previous send left behind."""
    return send(f'DECIMAL {n} HERE !', 1.0)



def hx(v):
    """Render a pointer in hex, or repr if unreadable.  Every
    pointer in a detail string uses the same radix: the 2026-08-25
    floor red printed before= in hex and after= in decimal on the
    same line, which required hand conversion to confirm the
    pre-registered landing spot -- mixed radix in diagnostics is
    this project's sticky-BASE reading hazard wearing a harness."""
    return f'0x{v:X}' if isinstance(v, int) else repr(v)

PASS = FAIL = 0


def check(name, ok, detail=''):
    global PASS, FAIL
    if ok:
        PASS += 1
        print(f'  PASS: {name}')
    else:
        FAIL += 1
        print(f'  FAIL: {name} -- {detail}' if detail else
              f'  FAIL: {name}')


def alive():
    v, _ = val('7 6 *')
    return v == 42


def here():
    """Read the dict pointer.  HERE is a DEFVAR (pushes the EQU
    address), so the value needs @ -- verified 2026-08-24:
    'HERE .' -> 28004, 'HERE @ .' -> 5E1F0 at bare boot."""
    v, raw = val('HERE @')
    return v, raw


# ---------------------------------------------------------------
print("\nTest 1: positive controls")
send('DECIMAL', 0.5)
check('interpreter alive at start', alive())
# Instrument verification for the STATE probe (the same treatment
# HERE got: print both forms before trusting either).  Test 4's
# escape-hatch leg asserts STATE @ == 0, which a broken probe --
# wrong address, value-not-address DEFVAR -- could also read.  So
# prove the probe distinguishes: it must read BOTH values.  Note
# that '[ STATE @ . ]' is the WRONG instrument on this kernel:
# '[' clears STATE before the probe runs, so it prints 0 inside a
# definition too.  An IMMEDIATE word is the right one -- it
# executes DURING compilation, reading STATE while it is 1, and
# the same word prints 0 in interpret mode.  (Residue: BT-STATE?
# and BT-PROBE stay in the dictionary; defined before h0 is
# captured so test 2's arithmetic is unaffected.  Consequence:
# this suite PERTURBS the dictionary before measuring it -- h0
# here sits above bare-boot HERE by the probes' cost (~60 bytes
# as of 2026-08-25; drifts with any probe change).  The headroom figures in
# docs/evidence/dict-headroom-2026-08-24.txt come from the G6
# harness dashboard, not from this suite's h0; keep it that way.)
send(': BT-STATE? STATE @ . ; IMMEDIATE', 1.0)
r = send('BT-STATE?', 1.0)
nums = re.findall(r'-?\d+', body_of(r))
check('STATE probe reads 0 in interpret mode',
      bool(nums) and int(nums[-1]) == 0,
      repr(body_of(r).strip()[-60:]))
r = send(': BT-PROBE BT-STATE? ;', 1.0)
nums = re.findall(r'-?\d+', body_of(r))
check('STATE probe reads 1 in compile mode',
      bool(nums) and int(nums[-1]) == 1,
      repr(body_of(r).strip()[-60:]))
# Negative-literal instrument control: test 3b's floor leg types
# a negative ALLOT.  If this kernel did not parse negative
# literals, ALLOT would never run, HERE would not move, and the
# pre-registered expected-FAIL 'floor ALLOT left HERE unchanged'
# would come back PASS in the red state -- a false green in the
# exact leg meant to expose the defect.  Verify the instrument
# can express the thing before asserting on it.
nv, raw = val('-5')
check('negative literals parse', nv == -5,
      f'got {nv!r} from {raw.strip()[-60:]!r}')
CEILING, raw = val('DICT-CEIL')
if CEILING is None:
    print(f'FAIL: DICT-CEIL not read: {raw.strip()[-60:]!r}')
    print('\nPassed: 0/1 (cannot continue without the ceiling)')
    sys.exit(1)
print(f'  the ceiling: DICT-CEIL {CEILING:#x}')
h0, raw = here()
check('HERE plausible (in dict region)',
      h0 is not None and DICT_START <= h0 < CEILING,
      f'got {h0!r} from {raw.strip()[-90:]!r}')
if h0 is None:
    print('\nPassed: 0/2 (cannot continue without a HERE reading)')
    sys.exit(1)

# ---------------------------------------------------------------
print("\nTest 2: small ALLOT round trip (guard must not tax "
      "legitimate use)")
send('DECIMAL 8 ALLOT', 1.0)
h1, raw = here()
check('8 ALLOT moved HERE by 8', h1 == h0 + 8,
      f'before={hx(h0)} after={hx(h1)}')
poke_here(h0)               # restore via direct poke (interpret
h2, _ = here()              # mode, always available by design)
check('HERE restored', h2 == h0, f'got {hx(h2)} want {hx(h0)}')

# ---------------------------------------------------------------
print("\nTest 3: overflow ALLOT is refused, before mutation")
# Size the request to cross the ceiling from wherever HERE is now,
# with 4KB to spare -- derived from this boot's own reading, not a
# frozen number.
n = (CEILING - h0) + 4096
r = send(f'DECIMAL {n} ALLOT', 2.0)
b = body_of(r)
check('overflow ALLOT refused with a message', 'DICT FULL' in b,
      repr(b.strip()[-90:]))
h3, raw = here()
check('overflow ALLOT left HERE unchanged', h3 == h0,
      f'before={hx(h0)} after={hx(h3)} (moved = unguarded)')
check('interpreter alive after refused ALLOT', alive())
if h3 is not None and h3 != h0:
    # RED-state hygiene: put the pointer back so the rest of the
    # suite still measures something.
    poke_here(h0)

# ---------------------------------------------------------------
print("\nTest 3b: floor -- negative ALLOT below DICT_START is "
      "refused")
# The guard is two-sided: below DICT_START lie the block buffers,
# TIB, and system variables, so a below-floor HERE plus one store
# is the ceiling defect with a different victim.  This probe
# demonstrates THE POINTER CROSSING THE FLOOR, deliberately not
# the corruption: the request is sized to land HERE at 0x2F000 --
# 4KB below DICT_START, in the unclaimed gap between the block
# buffers (top 0x2A200) and the dictionary -- and ALLOT stores
# nothing, so the red state measures the defect without writing
# into live sysvars.  (The store sites share the same floor check
# in the refusal routine; proving one caller fires is the same
# discipline as test 4's backstop leg.)
n = (h0 - DICT_START) + 4096    # derived from this boot's HERE
r = send(f'DECIMAL -{n} ALLOT', 2.0)
b = body_of(r)
check('floor ALLOT refused with a message', 'DICT UNDERFLOW' in b,
      repr(b.strip()[-90:]))
h3b, raw = here()
check('floor ALLOT left HERE unchanged', h3b == h0,
      f'before={hx(h0)} after={hx(h3b)} (moved = floor unguarded)')
check('interpreter alive after refused floor ALLOT', alive())
if h3b is not None and h3b != h0:
    poke_here(h0)               # RED-state hygiene
# Attribution discriminator: a LARGE negative wraps EDX above the
# ceiling unsigned, so the floor-unguarded kernel ALREADY refuses
# it -- but with "DICT FULL" for what is really an underflow (the
# F1 defect class: a true refusal carrying the wrong diagnosis).
# The green ALLOT branches on the sign of the request, so this
# same probe must say "DICT UNDERFLOW".  Refusal itself is green
# on both sides; the ATTRIBUTION is the discriminator.
r = send('DECIMAL -1000000 ALLOT', 2.0)
b = body_of(r)
check('large negative ALLOT refused (control)',
      'DICT UNDERFLOW' in b or 'DICT FULL' in b,
      repr(b.strip()[-90:]))
check('large negative ALLOT attributed as underflow',
      'DICT UNDERFLOW' in b, repr(b.strip()[-90:]))
h3c, _ = here()
if h3c is not None and h3c != h0:
    poke_here(h0)

# ---------------------------------------------------------------
print("\nTest 4: compile-path backstop fires (the guard covering "
      "the ~40 unedited inline sites)")
# Park HERE just inside the backstop margin: above CEILING-1KB so
# the backstop threshold is crossed, but with >>72 bytes below the
# ceiling so create_'s own entry check is NOT the guard that fires
# -- this leg must prove the INTERPRET backstop specifically.
park = CEILING - BACKSTOP_MARGIN + 8
poke_here(park)
r = send(': BT-X 1 ;', 2.0)
b = body_of(r)
check('compile-path backstop fired', 'DICT FULL' in b,
      repr(b.strip()[-90:]))
# Discriminator that never executes BT-X (see residue decision in
# the docstring: green leaves a dangling LATEST-reachable header
# whose body was refused; executing it is a wild jump).  Red: the
# definition completed silently, so no message and this fails too.
check('backstop blocked the definition', 'DICT FULL' in b and
      'ok' not in b.split('DICT FULL')[0].lower(),
      repr(b.strip()[-90:]))
check('interpreter alive after backstop', alive())
hb, _ = here()
# Named for what it measures: one instant, after test 3's hygiene
# poke.  The first red run proved the old name 'HERE never crossed
# the ceiling' was a lie -- it read PASS in a run where HERE had
# reached 0x81000 twelve lines earlier.
check('HERE below ceiling after backstop',
      hb is not None and hb <= CEILING,
      f'HERE={hx(hb)}')
# Escape-hatch leg: the refusal ends in ABORT, which zeroes STATE
# (forth.asm code_ABORT).  Without that, a backstop that fired on
# ';' would wedge the machine in compile mode -- the guard would
# make a full dictionary WORSE.  In the red state this passes
# trivially (the definition completed, ';' ran), so it is a
# green-side invariant, not a discriminator.
sv, raw = val('STATE @')
check('STATE cleared by refusal (escape hatch open)', sv == 0,
      f'STATE={sv!r} from {raw.strip()[-90:]!r}')
poke_here(h0)               # recovery poke: interpret mode is the
                            # deliberate escape hatch
hr, _ = here()
check('interpret-mode poke lands after refusal', hr == h0,
      f'got {hx(hr)} want {hx(h0)}')
# ---------------------------------------------------------------
print("\nTest 5: recovered -- definitions work again below the "
      "ceiling")
r = send(': BT-REC 5 5 + ;', 1.5)
check('post-restore definition compiles',
      '?' not in body_of(r) and 'DICT FULL' not in body_of(r),
      repr(body_of(r).strip()[-90:]))
v, raw = val('BT-REC')
check('post-restore definition runs (BT-REC = 10)', v == 10,
      f'got {v!r} from {raw.strip()[-90:]!r}')
check('interpreter alive at end', alive())

# ---------------------------------------------------------------
print("\nTest 6: a region lent for compiling -- every bound site "
      "reads the two cells")
# The bounds are two kernel cells (DICT-HOME leaves their address:
# +0 floor, +4 limit, +8 HERE as it was when a region was lent, 0 =
# none, +12 LATEST, +16 the current vocabulary's cell, +20 its value,
# +24 after a bound refusal's abort gave a region back: that refusal's
# message).  RG is a region of
# 4096 bytes INSIDE the dictionary: a site still comparing with the
# assembled DICT_START / DICT_LIMIT would not refuse at RG's floor or
# limit, so each refusal below is red for such a site.  One case per
# kind of site: C, / comma_ / ALLOT (both signs) / create_ / the
# compile backstop / MARKER's pairs.  The string compilers' in-loop
# guard is reached only with the backstop defeated: its case is in
# test_squote_laydown.py --backstop0.
RGN = 4096
for line in (
        'HEX',
        ': RG-LEND ( lo hi -- ) DICT-HOME >R LATEST @ R@ 0C + !',
        'CURRENT @ DUP R@ 10 + ! @ R@ 14 + ! HERE @ R@ 8 + !',
        'R@ 4 + ! DUP R> ! HERE ! ;',
        'CREATE RG 1000 ALLOT  5A5A5A5A ,  RG 1000 + CONSTANT RGE',
        'CREATE RGB 10 ALLOT',
        ': RG-L ( -- ) RG RGE RG-LEND ;',
        ': RG? ( -- f ) 280DC @ 0<> ;',
        ': RG-W ( -- n ) DICT-HOME 18 + @ DUP 2 + @ 54434944 <> IF',
        'DROP 0 EXIT THEN 6 + @ DUP 4C554620 = IF DROP 1 EXIT THEN',
        '444E5520 = IF 2 ELSE 0 THEN ;',
        'DECIMAL'):
    r = send(line, 1.0)
    if '?' in body_of(r):
        check('region helpers compile', False, repr(body_of(r)[-90:]))
rg, _ = val('RG')
rge, _ = val('RGE')
check('region laid out (RGE = RG + 4096)',
      isinstance(rg, int) and rge == rg + RGN,
      f'RG={hx(rg)} RGE={hx(rge)}')
h6, _ = here()
l6, _ = val('LATEST @')
c6, _ = val('CURRENT @ @')


def bounds():
    lo, _ = val('DICT-HOME @')
    hi, _ = val('DICT-HOME 4 + @')
    lent, _ = val('DICT-HOME 8 + @')
    return lo, hi, lent


def home_ok(what):
    """After a refusal or an abort: nothing lent, HERE, LATEST, the
    current vocabulary's newest word and both bounds as before."""
    lent, _ = val('RG?')                 # before DICT-HOME can give back
    hh, _ = here()
    ll, _ = val('LATEST @')
    cc, _ = val('CURRENT @ @')
    lo, hi, _l = bounds()
    s5, _ = val('RGE @')
    check(f'{what}: region given back, HERE, LATEST and bounds as '
          f'before, the cell past the region untouched',
          lent == 0 and hh == h6 and ll == l6 and cc == l6 and
          lo == 0x30000 and hi == CEILING and s5 == 0x5A5A5A5A,
          f'lent={lent!r} HERE={hx(hh)} want {hx(h6)} LATEST={hx(ll)} '
          f'want {hx(l6)} cell={hx(cc)} bounds={hx(lo)},{hx(hi)} '
          f'past={hx(s5)}')


check('at rest: bounds 0x30000 and the ceiling (DICT-CEIL), nothing lent',
      bounds() == (0x30000, CEILING, 0), repr(bounds()))
check('current vocabulary\'s newest word is LATEST (premise)',
      c6 == l6, f'{hx(c6)} / {hx(l6)}')

# 6a: lend, compile, give back with DICT-HOME
r = send('RG-L 17 , 34 C, HERE @ RG - RG? DICT-HOME DROP . .', 1.5)
check('lent: , and C, land in the region (5 bytes, lent flag set)',
      re.search(r'-1 5\b', body_of(r)) is not None,
      repr(body_of(r).strip()[-60:]))
v, _ = val('RG @')
w, _ = val('RG-W')
check('DICT-HOME gave back: the cell is in the region, +24 names no '
      'refusal', v == 17 and w == 0, f'RG @={v!r} why={w!r}')
home_ok('DICT-HOME')

LEGS6 = [
    ('C, at the limit', 'RG-L RGE HERE ! 1 C,', 'DICT FULL'),
    ('C, below the floor', 'RG-L RG 4 - HERE ! 1 C,', 'DICT UNDERFLOW'),
    (', at the limit', 'RG-L RGE 2 - HERE ! 1 ,', 'DICT FULL'),
    (', below the floor', 'RG-L RG 4 - HERE ! 1 ,', 'DICT UNDERFLOW'),
    ('ALLOT past the limit', f'RG-L {RGN + 1} ALLOT', 'DICT FULL'),
    ('ALLOT below the floor', 'RG-L -4 ALLOT', 'DICT UNDERFLOW'),
    ('CREATE 64 bytes under the limit',
     'RG-L RGE 64 - HERE ! CREATE RG-X', 'DICT FULL'),
    ('CREATE below the floor', 'RG-L RG 4 - HERE ! CREATE RG-X',
     'DICT UNDERFLOW'),
    ('compile backstop (a definition in the last '
     f'{BACKSTOP_MARGIN} bytes)',
     f'RG-L RGE {BACKSTOP_MARGIN - 8} - HERE ! : RG-Y 1 2 3 ;',
     'DICT FULL'),
]
for name, cmd, want in LEGS6:
    r = send('DECIMAL ' + cmd, 1.5)
    b = body_of(r)
    check(f'{name}: {want}', want in b, repr(b.strip()[-90:]))
    send('DECIMAL', 0.5)
    w, _ = val('RG-W')
    check(f'{name}: +24 holds that message and no other',
          w == (1 if want == 'DICT FULL' else 2), f'why={w!r}')
    home_ok(name)
for w in ('RG-X', 'RG-Y'):
    r = send(f"' {w}", 1.0)
    check(f'{w} is not in the dictionary', '?' in body_of(r),
          repr(body_of(r).strip()[-60:]))
    send('DECIMAL', 0.5)

# 6b: the whole region is usable: 4096 ALLOT fits exactly
r = send(f'DECIMAL RG-L {RGN} ALLOT HERE @ RGE = DICT-HOME DROP .', 1.5)
check('ALLOT of the whole region fits (HERE = limit)',
      re.search(r'-1\b', body_of(r)) is not None and
      'DICT' not in body_of(r), repr(body_of(r).strip()[-60:]))
home_ok('whole-region ALLOT')

# 6c: ABORT, and an abort inside a definition (an undefined word)
# Each follows a DICT FULL in the region, so a +24 the abort left
# alone would still name that refusal.
send(f'DECIMAL RG-L {RGN + 1} ALLOT', 1.5)
send('DECIMAL', 0.5)
w0, _ = val('RG-W')
r = send('DECIMAL RG-L 1 , ABORT', 1.5)
w, _ = val('RG-W')
check('ABORT while lent: +24 names no refusal (it named DICT FULL '
      'before)', w0 == 1 and w == 0, f'before={w0!r} after={w!r}')
home_ok('ABORT while lent')
send(f'DECIMAL RG-L {RGN + 1} ALLOT', 1.5)
send('DECIMAL', 0.5)
r = send('DECIMAL RG-L : RG-Q 1 NO-SUCH-WORD-6C ;', 1.5)
check('undefined word inside a definition in the region aborts',
      '?' in body_of(r), repr(body_of(r).strip()[-60:]))
send('DECIMAL', 0.5)
w, _ = val('RG-W')
check('abort inside a definition while lent: +24 names no refusal',
      w == 0, f'why={w!r}')
home_ok('abort inside a definition while lent')
r = send("' RG-Q", 1.0)
check('RG-Q is not in the dictionary', '?' in body_of(r),
      repr(body_of(r).strip()[-60:]))
send('DECIMAL', 0.5)

# 6d: MARKER refuses while a region is lent (before it looks for its
# check: the bare image has none bound)
r = send('DECIMAL RG-L MARKER RG-M', 1.5)
check('MARKER refused by name while a region is lent',
      'MARKER: region lent' in body_of(r),
      repr(body_of(r).strip()[-90:]))
home_ok('MARKER while lent')
r = send("' RG-M", 1.0)
check('RG-M is not in the dictionary', '?' in body_of(r),
      repr(body_of(r).strip()[-60:]))
send('DECIMAL', 0.5)

# 6e: MARKER's pairs read the limit cell.  Nothing lent; the limit
# cell alone is set to HERE + 72, so create_ passes and the pairs
# (LATEST, the vector chain, FORTH's newest, then one per vocabulary)
# run into it.  The refusal's ABORT puts the bounds back; the header
# create_ made is taken out by hand (LATEST and the vocabulary's cell).
send("DECIMAL ' DUP 'MARKER !", 1.0)
r = send('DECIMAL HERE @ 72 + DICT-HOME 4 + ! MARKER RG-N', 1.5)
b = body_of(r)
check('MARKER pairs at the limit cell: DICT FULL', 'DICT FULL' in b,
      repr(b.strip()[-90:]))
send(f'DECIMAL {l6} DUP LATEST ! CURRENT @ ! {h6} HERE ! '
     f"0 'MARKER !", 1.0)
home_ok('MARKER pairs')

# 6f: a region outside the dictionary (the count table's part of the map's
# row at 0x22C000, unused in this image): a site comparing with the
# constants refuses every store
r = send('HEX 22C000 22D000 RG-LEND 1234 , 56 C, DICT-HOME DROP '
         '22C000 @ . 22C004 C@ . DECIMAL', 1.5)
check('region outside the dictionary: , and C, land in it',
      re.search(r'1234 56\b', body_of(r)) is not None and
      'DICT' not in body_of(r), repr(body_of(r).strip()[-90:]))
home_ok('outside region')
check('interpreter alive after the region cases', alive())

print(f'\nPassed: {PASS}/{PASS + FAIL}')
s.close()
sys.exit(0 if FAIL == 0 else 1)
