"""Makefile wiring gate: every test-* target is in `test:` or is
exempted WITH a reason.

History that earns the gate: two suites were found orphaned from the
`test:` aggregate -- test-survey (2026-07, finding_survey_tests
resolution) and test-squote-laydown (2026-08-30, caught by headline
lineage: 905 unchanged after adding a 63-check suite).  A third,
test-network, was found not merely orphaned but BROKEN (NameError on
a stale return, unrunnable) -- orphaning is what hid the breakage.
The `test:` line is a hand-maintained list; this gate makes the
third silent orphan impossible rather than merely embarrassing.
Third granularity of "what calls this?": FREE-SLOT was a word with
no caller, dict_under_ nearly a label with no branch, these are
suites with no aggregate.

An exemption is a CLAIM that the suite should not run in the sweep,
and the claim must be true -- reasons are load-bearing, checked
non-empty, and an exemption for a target that IS wired (or does not
exist) is stale and fails.  Entries marked "grandfathered" say so
explicitly: skip must not read like a pass (gate discipline,
2026-07-28).

Scripts too (2026-10-28, TASK_TEST_WIRING_SCRIPTS): a target can only
be missing from `test:` if it exists.  tests/test_reload_vocab.py never
had one, so neither half above could see it.  Every file tracked
directly under tests/ must be reached by a recipe, or carry an
exemption with a reason, in the same classes.

This gate is subject to its own rule: test-make-wiring must appear
in `test:`.  A gate absent from the aggregate is the exact defect
it polices.

SCOPE NOTE (2026-09-04): this suite is the host-side build-tooling
gate generally, not just Makefile wiring.  The embed-stripper red
fixture below is an embed-vocabs.py behavior check; it lives here
because this is the sweep's only pure-Python no-QEMU gate suite,
and because it is this suite's own finding applied once more: the
stripper's sys.exit branch executes only in a state the tree never
contains, so without a pinned red a refactor that drops it passes
every build in silence.
"""
import hashlib
import os
import re
import subprocess
import sys
import shutil
import time
import tempfile

MAKEFILE = os.path.normpath(os.path.join(
    os.path.dirname(os.path.abspath(__file__)), '..', 'Makefile'))
ROOT_DIR = os.path.dirname(MAKEFILE)

# Three classes, three different claims -- kept apart so the debt
# stays countable instead of becoming prose inside a reason string
# (the place debt goes to become permanent).  The counts are
# printed; "N grandfathered, N broken" is a number someone watches
# shrink.
#
# EXEMPT: verified deliberate.  The claim "this should not run in
# the sweep" has been checked and is true.
EXEMPT = {
    'test-squote-laydown-backstop0':
        'needs the throwaway -DDICT_BACKSTOP=0 image (make backstop0);'
        ' one-shot liveness proof with its own evidence total, pinned'
        ' out of the sweep by the suite docstring',
    'test-arm64-boot':
        'parked: owner ruling B 2026-11-13 (ARM64 as a platform'
        ' ForthOS runs on); files stay, not run or maintained',
    'test-meta-b6b':
        'parked: owner ruling B 2026-11-13 (metacompiler);'
        ' files stay, not run or maintained',
    'test-window-focus':
        'parked: owner ruling 2026-11-13 (window-system extras'
        ' only where translated programs need them); files stay',
    'test-timed':
        'times the suite: runs every test: target with timestamps;'
        ' wiring it into test: would recurse',
    'test-snapshot':
        'runs every test: target from throwaway clones;'
        ' wiring it into test: would recurse',
}
# GRANDFATHERED: outside `test:` when this gate landed (2026-08-30);
# deliberateness UNVERIFIED, review owed.  A deferred claim, not a
# true one -- each entry either moves to EXEMPT with a verified
# reason, gets wired, or gets repaired.
GRANDFATHERED = {
    'test-cortexm':
        'needs ARM Cortex-M QEMU',
    'test-flush':
        'bulk SAVE-BUFFERS known issue (bug #21 family)',
    'test-ahci-write':
        'needs AHCI scratch disk',
    'test-meta':
        'long QEMU metacompiler chain',
}
# BROKEN: cannot run at all; repair owed.  Orphaning is what hid
# the breakage -- a suite outside the aggregate never runs, so it
# rots silently.
BROKEN = {
}
ALL_EXEMPT = {**EXEMPT, **GRANDFATHERED, **BROKEN}
if len(ALL_EXEMPT) != len(EXEMPT) + len(GRANDFATHERED) + len(BROKEN):
    print('FAIL: a target appears in more than one exemption class')
    sys.exit(1)

passed = 0
failed = 0


def check(name, ok, detail=''):
    global passed, failed
    if ok:
        passed += 1
        print(f'  PASS: {name}')
    else:
        failed += 1
        print(f'  FAIL: {name}' + (f' -- {detail}' if detail else ''))


with open(MAKEFILE, 'rb') as f:
    _raw = f.read()
print(f'input sha256 {hashlib.sha256(_raw).hexdigest()}  {MAKEFILE}')
src = _raw.decode()

targets = set(re.findall(r'^(test-[A-Za-z0-9_-]+):', src, re.M))
# The tests whose recipes are in the private repo's mk/private.mk are
# named here on one line, PRIVATE_TESTS, the stub rule's targets.
_pt = re.search(r'^PRIVATE_TESTS = (.*)$', src, re.M)
targets = sorted(targets | set(_pt.group(1).split() if _pt else []))
# The aggregate line, with backslash continuations folded so the
# gate survives the line being wrapped.  Folded BEFORE the search:
# a regex that tries to span the continuation inline can succeed
# greedily on the first physical line alone (the `(?:\\\n...)*`
# branch legally matches zero times and multiline $ accepts the
# spot), and a successful match is never backtracked into -- the
# wrapped-Makefile fixture caught exactly that (9 deps for 17).
_folded = src.replace('\\\n', ' ')
m = re.search(r'^test:(.*)$', _folded, re.M)
if not m:
    print('FAIL: no `test:` aggregate target found')
    sys.exit(1)
wired = set(m.group(1).split())

# Class counts, printed on EVERY run including green: the
# grandfathered and broken counts are standing debt markers, and a
# number that appears only on failure is never watched.
_wired_suites = [t for t in targets if t in wired]
print(f'\ntest-make-wiring: {len(_wired_suites)} wired, '
      f'{len(EXEMPT)} exempt, {len(GRANDFATHERED)} grandfathered '
      f'(review owed), {len(BROKEN)} broken (repair owed); '
      f'{len(targets)} test-* targets, {len(wired)} deps on `test:`')

print('\nMembership: every test-* target wired or exempted')
_class_of = {}
for name, entries in (('exempt', EXEMPT),
                      ('grandfathered', GRANDFATHERED),
                      ('broken', BROKEN)):
    for t in entries:
        _class_of[t] = name
for t in targets:
    if t in wired:
        check(f'{t} wired into test:', True)
    elif t in ALL_EXEMPT:
        cls = _class_of[t]
        reason = ALL_EXEMPT[t]
        check(f'{t} {cls} with reason', bool(reason.strip()),
              'empty reason -- an exemption without a reason is an '
              'orphan with paperwork')
        print(f'        reason: {reason}')
    else:
        check(f'{t} wired or exempt', False,
              'orphaned suite -- wire it into `test:` or exempt it '
              'WITH a true reason')

print('\nStaleness: every exemption names a real, unwired target')
for e in sorted(ALL_EXEMPT):
    cls = _class_of[e]
    if e not in targets:
        check(f'{cls} entry {e} names an existing target', False,
              'target gone -- delete the entry')
    elif e in wired:
        check(f'{cls} entry {e} still unwired', False,
              'target is wired now -- the entry is stale, delete it '
              '(for BROKEN entries: the repair that wired it must '
              'also remove the entry, not leave a lie about a suite '
              'that now works)')
    else:
        check(f'{cls} entry {e} valid (exists, unwired)', True)

print('\nScripts: every tracked tests/ file reached by a recipe')
# The target checks above never see a script that no target names:
# tests/test_reload_vocab.py had no recipe from the day it landed, so
# `make test` never ran it (TASK_TEST_WIRING_SCRIPTS, 2026-10-28).
# Reached = (a) basename or stem a whole token in a non-comment Makefile
# line (stems: VOCAB_TESTS_ALL and GUI_TESTS_ALL name scripts without
# .py), or (b) imported, or named in a quoted string, in a non-comment
# line of a file already reached; transitive.  Comments, docstring prose
# and documents do not reach.  Static: named by a recipe, not passing.
#
# SCRIPT_EXEMPT: verified deliberate, as EXEMPT above.
SCRIPT_EXEMPT = {
}
# SCRIPT_GRANDFATHERED: unreached when this check landed; deliberateness
# unverified, review owed (wire, exempt with a verified reason, delete).
_SCRIPT_UNREVIEWED = (
    'reached by no recipe when the script check landed (2026-10-28); not'
    ' run by make test; review owed: wire it, exempt it with a verified'
    ' reason, or delete it')
SCRIPT_GRANDFATHERED = {
    'tests/eviction_flush_test.py': _SCRIPT_UNREVIEWED,
    'tests/iv_roundtrip_test.py': _SCRIPT_UNREVIEWED,
    'tests/probe_crc32_kat.py': _SCRIPT_UNREVIEWED,
    'tests/probe_crc32_literals.py': _SCRIPT_UNREVIEWED,
    'tests/test-catalog-resolver.sh': _SCRIPT_UNREVIEWED,
    'tests/test_ahci_blk_reader.py': _SCRIPT_UNREVIEWED,
    'tests/test_ahci_blk_writer.py': _SCRIPT_UNREVIEWED,
    'tests/test_asm_vocab.py': _SCRIPT_UNREVIEWED,
    'tests/test_blk_writer_vector.py': _SCRIPT_UNREVIEWED,
    'tests/test_catalog_registry.py': _SCRIPT_UNREVIEWED,
    'tests/test_dump.py': _SCRIPT_UNREVIEWED,
    'tests/test_dword_attrs.py': _SCRIPT_UNREVIEWED,
    'tests/test_fe_strip_all_cr.py': _SCRIPT_UNREVIEWED,
    'tests/test_interrupts.py': _SCRIPT_UNREVIEWED,
    'tests/test_ne2000.py': _SCRIPT_UNREVIEWED,
    'tests/test_pci_enum.py': _SCRIPT_UNREVIEWED,
    'tests/test_persist_quick.py': _SCRIPT_UNREVIEWED,
    'tests/test_ps2_keyboard.py': _SCRIPT_UNREVIEWED,
    'tests/test_shutdown.py': _SCRIPT_UNREVIEWED,
    'tests/test_vga_graphics.py': _SCRIPT_UNREVIEWED,
}
# The grandfather list may only shrink (owner 2026-10-28), pinned by
# name: every entry must be in this frozen set of the 23 found when the
# check landed.  Removing a name is allowed; adding or swapping one is
# not -- a new script is wired, or exempted with a verified reason.  The
# set is hashed too (sorted names, newline after each), so widening it
# means changing the pinned sha256, which the task doc records.
SCRIPT_GRANDFATHERED_FROZEN = frozenset({
    'tests/eviction_flush_test.py',
    'tests/iv_roundtrip_test.py',
    'tests/probe_crc32_kat.py',
    'tests/probe_crc32_literals.py',
    'tests/test-catalog-resolver.sh',
    'tests/test_ahci_blk_reader.py',
    'tests/test_ahci_blk_writer.py',
    'tests/test_asm_vocab.py',
    'tests/test_blk_writer_vector.py',
    'tests/test_catalog_registry.py',
    'tests/test_dump.py',
    'tests/test_dword_attrs.py',
    'tests/test_fe_strip_all_cr.py',
    'tests/test_interrupts.py',
    'tests/test_ne2000.py',
    'tests/test_pci_enum.py',
    'tests/test_persist_quick.py',
    'tests/test_pit_timer.py',
    'tests/test_ps2_keyboard.py',
    'tests/test_shutdown.py',
    'tests/test_vga_graphics.py',
    'tests/test_vocab_dedup.py',
})
SCRIPT_GRANDFATHERED_FROZEN_SHA256 = (
    '96b10c03a9d0e2786416416ac611286d52134c74da9e0c849ec098dfdc0ee5bd')
SCRIPT_ALL = {**SCRIPT_EXEMPT, **SCRIPT_GRANDFATHERED}
_ls = subprocess.run(['git', '-C', ROOT_DIR, 'ls-files', 'tests'],
                     capture_output=True, text=True)
if _ls.returncode != 0:
    check('git ls-files lists the tracked tests/ files', False,
          f'rc={_ls.returncode} {_ls.stderr.strip()!r} -- a skip must '
          'not read like a pass')
    scripts = []
else:
    scripts = sorted(f for f in _ls.stdout.split() if f.count('/') == 1)
# The count above is of TRACKED files, so a script still untracked when
# this runs is silently left out of it (private TASK_FORTH83_VOCAB's miss:
# 175 predicted as 174, the red read before `git add`). Any untracked,
# non-ignored file under tests/ fails instead (private TASK_TESTS_UNTRACKED).
_un = subprocess.run(['git', '-C', ROOT_DIR, 'ls-files', '--others',
                      '--exclude-standard', 'tests'],
                     capture_output=True, text=True)
untracked = sorted(_un.stdout.split()) if _un.returncode == 0 else None
check('no untracked, non-ignored file under tests/',
      untracked == [],
      f'rc={_un.returncode} {_un.stderr.strip()!r}' if untracked is None
      else f'{len(untracked)}: {untracked[:8]} -- track it, ignore it, or '
      'move it out of tests/')


def _token(x):
    return r'(?<![\w.-])' + re.escape(x) + r'(?![\w-])'


def _code(text):
    return '\n'.join(l for l in text.split('\n')
                     if not l.lstrip().startswith('#'))


_mk_code = _code(_folded)
reached = {f for f in scripts
           if re.search(_token(os.path.basename(f)), _mk_code)
           or re.search(_token(os.path.splitext(os.path.basename(f))[0]),
                        _mk_code)}
# This file never reaches anything: its quoted names are exemption
# entries, not runs (miss 1: the grandfather table reached all 23).
_SELF = 'tests/test_make_wiring.py'
_todo = sorted(reached - {_SELF})
while _todo:
    with open(os.path.join(ROOT_DIR, _todo.pop()), errors='replace') as f:
        _body = _code(f.read())
    for s in scripts:
        if s in reached:
            continue
        b = os.path.basename(s)
        st = os.path.splitext(b)[0]
        if (re.search(r'^\s*(import\s+[\w\s,]*\b' + re.escape(st)
                      + r'\b|from\s+' + re.escape(st) + r'\s+import)',
                      _body, re.M)
                or re.search(r'[\'"][^\'"\n]*\b' + re.escape(b) + r'[\'"]',
                             _body)):
            reached.add(s)
            if s != _SELF:
                _todo.append(s)
_unreached = [s for s in scripts if s not in reached]
print(f'test-make-wiring scripts: {len(scripts)} tracked, {len(reached)} '
      f'reached, {len(SCRIPT_EXEMPT)} exempt, {len(SCRIPT_GRANDFATHERED)} '
      f'grandfathered (review owed), '
      f'{len([s for s in _unreached if s not in SCRIPT_ALL])} unreached')
for s in scripts:
    if s in reached:
        check(f'{s} reached by a recipe', True)
    elif s in SCRIPT_ALL:
        cls = 'exempt' if s in SCRIPT_EXEMPT else 'grandfathered'
        check(f'{s} {cls} with reason', bool(SCRIPT_ALL[s].strip()),
              'empty reason -- an orphan with paperwork')
    else:
        check(f'{s} reached by a recipe', False,
              'no recipe runs it -- wire it, or exempt it WITH a true '
              'reason')
_frozen_sha = hashlib.sha256(''.join(
    n + '\n' for n in sorted(SCRIPT_GRANDFATHERED_FROZEN)).encode()).hexdigest()
check('script grandfather frozen set is the pinned one',
      _frozen_sha == SCRIPT_GRANDFATHERED_FROZEN_SHA256,
      f'sha256 {_frozen_sha} -- the frozen set changed; it may not grow')
_new = sorted(set(SCRIPT_GRANDFATHERED) - SCRIPT_GRANDFATHERED_FROZEN)
check('every grandfathered script is in the frozen set', not _new,
      f'not frozen: {_new} -- the list only shrinks; wire the script or '
      'exempt it with a verified reason')
for e in sorted(SCRIPT_ALL):
    if e not in scripts:
        check(f'script entry {e} names a tracked file', False,
              'not tracked -- delete the entry')
    elif e in reached:
        check(f'script entry {e} still unreached', False,
              'a recipe reaches it now -- the entry is stale, delete it')
    else:
        check(f'script entry {e} valid (tracked, unreached)', True)

print('\nSelf-application')
check('this gate (test-make-wiring) is itself in test:',
      'test-make-wiring' in wired,
      'a gate absent from the aggregate is the defect it polices')

print('\nSub-make -k: test-translator')
# The recipe, continuations folded: its rule line, then each tab line.
_tt = re.search(r'^test-translator:.*\n((?:\t.*\n)*)', _folded, re.M)
check('test-translator runs the translator suite under -k',
      bool(_tt) and '$(MAKE) -k -C tools/translator test' in _tt.group(1),
      'without -k a failing sub-target hides every later one '
      '(TASK_ROS_NOTEPAD_SLICE_B option (B))')
# A stale copy of a private file fails by name before the suite (owner
# 2026-12-06: the S1-S2 pins once read green from a copy that predated
# them): the recipe runs check-sync, and stops if it fails, before the
# translator suite.
_tb = _tt.group(1) if _tt else ''
_cs, _ts = _tb.find('$(MAKE) --no-print-directory check-sync'), _tb.find('$(MAKE) -k -C tools/translator test')
check('test-translator runs check-sync first, so a stale copy fails by name',
      0 <= _cs < _ts and '|| exit 1' in _tb[_cs:_ts],
      f'check-sync at {_cs}, the suite at {_ts}')

print('\nEmbed-stripper red fixture: unclosed ( refuses the build')
# The stripper's sys.exit branch (348912b) executes only in a state
# the tree never contains -- every build and every sweep passes
# whether the branch exists or not.  This pins it: the fixture is
# the real 2026-09-03 failure shape (wrapped stack comment), and
# the assertion requires the SPECIFIC refusal -- exit non-zero AND
# stderr naming the fixture AND 'unclosed' -- so a misspelled path,
# a traceback, or a missing interpreter fails loudly instead of
# satisfying a bare rc != 0.  Success requires presence of
# evidence, not absence of trouble.
#
# The diagnostic's wording is CONTRACTUAL: naming the file and the
# unclosed ( is what the gate is for.  If this goes red after a
# message reword, restore the naming in embed-vocabs.py -- do not
# loosen the assertion to whatever the code happens to say.
#
# A missing fixture kills the suite before its Passed: line
# (open() below is unguarded) -- a STATED choice: the fixture is
# this check's evidence, and running without it would be the gate
# passing in a state nobody produced.  Cost: the wiring checks
# above die with it, and the sweep drops to 28 Passed: lines,
# which is itself the loud signal.
ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
FIXTURE = os.path.join(ROOT, 'tests', 'fixtures',
                       'unclosed-paren.fth-broken')
STRIPPER = os.path.join(ROOT, 'tools', 'embed-vocabs.py')
with open(FIXTURE, 'rb') as f:
    print(f'input sha256 {hashlib.sha256(f.read()).hexdigest()}'
          f'  {FIXTURE}')
with tempfile.NamedTemporaryFile(suffix='.bin') as tmp:
    proc = subprocess.run(
        [sys.executable, STRIPPER, tmp.name, FIXTURE],
        capture_output=True, text=True)
check('embed-vocabs.py refuses unclosed ( with named diagnostic',
      proc.returncode != 0
      and 'unclosed' in proc.stderr
      and 'unclosed-paren.fth-broken' in proc.stderr,
      f'rc={proc.returncode} stderr={proc.stderr.strip()!r} -- '
      f'the refusal branch is gone or no longer names its evidence')

# write-catalog.py's card guard rule (owner ruling RF19, 2026-12-19):
# loaded from blocks, WORD stops at each block's end, so a guard
# (pci-enum.fth's EMBED-IF-CARD ... }EMBED) that opens in one block and
# closes in the next would compile what it drops. A planted file whose
# guard opens on line 15 (block 0) and closes on line 17 (block 1) is
# refused, by name, before the image is written; the control, closed on
# line 16, is not refused for it.
def _planted(close_line):
    lines = [''] * 14 + ['0 0 EMBED-IF-CARD']
    lines += ['1 DROP'] * (close_line - 16) + ['}EMBED', 'DECIMAL']
    return '\n'.join(lines) + '\n'
_wc = os.path.join(ROOT, 'tools', 'write-catalog.py')
_wc_out = {}
for _tag, _close in (('crosses', 17), ('control', 16)):
    with tempfile.TemporaryDirectory() as _td:
        os.makedirs(os.path.join(_td, 'dict'))
        with open(os.path.join(_td, 'dict', 'planted.fth'), 'w') as _f:
            _f.write(_planted(_close))
        _img = os.path.join(_td, 'blocks.img')
        with open(_img, 'wb') as _f:
            _f.write(bytes(1 << 20))
        _p = subprocess.run([sys.executable, _wc, _img, os.path.join(_td, 'dict')],
                            capture_output=True, text=True)
        with open(_img, 'rb') as _f:
            _same = _f.read() == bytes(1 << 20)
        _wc_out[_tag] = (_p.returncode, _p.stdout + _p.stderr, _same)
_rc, _txt, _same = _wc_out['crosses']
check('write-catalog.py refuses a guard that crosses a block, by name, before the image',
      _rc != 0 and 'planted.fth:15 EMBED-IF-CARD closes at line 17, in the next block' in _txt
      and _same
      and 'in the next block' not in _wc_out['control'][1],
      f'crosses: rc={_rc} image unchanged={_same} {_txt.strip()[-160:]!r}; '
      f'control: {_wc_out["control"][1].strip()[-160:]!r}')

# The snapshot's timing table (owner 2026-12-02, private TASK_X64_FIRST_LEAF
# 8g): a target with no entry is named with the default it is costed at,
# not costed silently; a passing run writes the measured seconds back.
try:
    from importlib.machinery import SourceFileLoader
    snap = SourceFileLoader('test_snapshot', os.path.join(
        ROOT, 'tools', 'test_snapshot.py')).load_module()
    with tempfile.TemporaryDirectory() as d:
        tab = os.path.join(d, 't.tsv')
        open(tab, 'w').write('12\t0\ttest-a\n')
        cost, notes = snap.load_costs(tab, ['test-a', 'test-b'])
        snap.save_costs(tab, {'test-b': 7, 'test-a': 15})
        cost2, notes2 = snap.load_costs(tab, ['test-a', 'test-b'])
    ok = (cost == {'test-a': 12, 'test-b': 30} and notes ==
          ['timing: no entry for test-b; costed at 30 s (the default)']
          and cost2 == {'test-a': 15, 'test-b': 7} and notes2 == [])
    detail = f'{cost} {notes} then {cost2} {notes2}'
except Exception as e:  # the red: no load_costs / save_costs yet
    ok, detail = False, repr(e)
check('test_snapshot.py names a target with no timing entry and its '
      'default; a passing run writes the seconds back', ok, detail)

# The snapshot's limits (owner 2026-12-03, private TASK_X64_FIRST_LEAF 16f):
# test-public-clone ran 6275 s against an entry of 2 s, passed, and wrote
# 6275 back as its normal time. A target's limit is 3 x its entry, at least
# 60 s, never over 600 s; a run past it is stopped by its recorded PID and
# fails. A passing run writes back no time over 3 x the entry (at least 30 s):
# it names the target, the old and the new time, and leaves the entry.
try:
    got = {e: snap.limit_for(e) for e in (2, 30, 100, 448, 6275)}
    ok, detail = got == {2: 60, 30: 90, 100: 300, 448: 600, 6275: 600}, str(got)
except Exception as e:
    ok, detail = False, repr(e)
check('test_snapshot.py limit: 3 x the entry, floor 60 s, ceiling 600 s',
      ok, detail)
try:
    with tempfile.TemporaryDirectory() as d:
        tab = os.path.join(d, 't.tsv')
        open(tab, 'w').write('2\t0\ttest-a\n100\t0\ttest-c\n12\t0\ttest-d\n'
                             '2\t0\ttest-e\n')
        notes = snap.save_costs(tab, {'test-a': 6275, 'test-b': 7,
                                      'test-c': 250, 'test-d': 37,
                                      'test-e': 29})
        rows = snap.read_table(tab)
    want_rows = {'test-a': (2, '0'), 'test-b': (7, '0'), 'test-c': (250, '0'),
                 'test-d': (12, '0'), 'test-e': (29, '0')}
    want_notes = [
        'timing: test-a measured 6275 s, entry 2 s: over 3 x the entry '
        '(at least 30 s); the entry is left for the owner',
        'timing: test-d measured 37 s, entry 12 s: over 3 x the entry '
        '(at least 30 s); the entry is left for the owner']
    ok = rows == want_rows and notes == want_notes
    detail = f'{rows} {notes}'
except Exception as e:
    ok, detail = False, repr(e)
check('test_snapshot.py writes back no time over 3 x the entry (floor 30 s), '
      'names it and leaves the entry', ok, detail)
# A target with no entry (owner 2026-12-05, after test-x64b's first snapshot:
# costed at the 30 s default, it was stopped at 90 s and needed about 91 s).
# On its first run its limit is the ceiling, 600 s, and the run writes its
# measured time back as usual: the refusal of a time over 3 x the entry needs
# an entry. Here the made-up test-new has no entry and runs 98 s, longer than
# the default's limit (90 s), as data, so this check does not wait for it.
try:
    with tempfile.TemporaryDirectory() as d:
        tab = os.path.join(d, 't.tsv')
        open(tab, 'w').write('12\t0\ttest-a\n')
        cost, _ = snap.load_costs(tab, ['test-a', 'test-new'])
        first = snap.first_runs(tab, ['test-a', 'test-new'])
        lim = {t: snap.target_limit(t, cost, first) for t in ('test-a', 'test-new')}
        notes = snap.save_costs(tab, {'test-new': 98})
        rows = snap.read_table(tab)
    ok = (first == {'test-new'} and lim == {'test-a': 60, 'test-new': 600}
          and lim['test-new'] > 98 > snap.limit_for(snap.DEFAULT_COST)
          and notes == [] and rows.get('test-new') == (98, '0'))
    detail = f'first {first} limits {lim} notes {notes} rows {rows}'
except Exception as e:  # the red: no first_runs / target_limit yet
    ok, detail = False, repr(e)
check('test_snapshot.py: a target with no entry runs under the ceiling (600 s) '
      'on its first run, and its time is written back', ok, detail)
# The same, through the path the snapshot takes (owner 2026-12-05): run_lane
# runs `make <target>` in a folder whose Makefile has two made-up targets that
# really sleep 3 s. The default limit is made 1 s (default cost 0, floor 1 s)
# and the ceiling 10 s for the test. test-new has no entry: it must finish and
# its time be written back as a passing snapshot writes it (save_costs with
# the lane's seconds). The control, test-old, has an entry of 0 s: it must be
# stopped at its 1 s limit, with its LIMIT line.
try:
    saved = (snap.DEFAULT_COST, snap.LIMIT_FLOOR, snap.LIMIT_CEILING)
    snap.DEFAULT_COST, snap.LIMIT_FLOOR, snap.LIMIT_CEILING = 0, 1, 10
    try:
        with tempfile.TemporaryDirectory() as d:
            open(os.path.join(d, 'Makefile'), 'w').write(
                'test-new:\n\tsleep 3\ntest-old:\n\tsleep 3\n')
            tab = os.path.join(d, 't.tsv')
            open(tab, 'w').write('0\t0\ttest-old\n')
            names = ['test-new', 'test-old']
            cost, _ = snap.load_costs(tab, names)
            first = snap.first_runs(tab, names)
            results, limits = {}, []
            snap.run_lane(0, os.path.join(d, 'lane'), d, d, 0, names, results,
                          cost, limits, first)
            snap.save_costs(tab, {t: results[t][0] for t in names
                                  if results[t][1] == 0})
            rows = snap.read_table(tab)
    finally:
        snap.DEFAULT_COST, snap.LIMIT_FLOOR, snap.LIMIT_CEILING = saved
    new, old = results['test-new'], results['test-old']
    ok_new = new[1] == 0 and new[0] >= 3 and rows.get('test-new') == (new[0], '0')
    ok_old = (old[1] == 'limit' and rows.get('test-old') == (0, '0')
              and any(n.startswith('LIMIT test-old stopped at 1 s: its limit 1 s')
                      for n in limits))
    detail = f'test-new {new[:2]} test-old {old[:2]} rows {rows} limits {limits}'
except Exception as e:
    ok_new = ok_old = False
    detail = repr(e)
check('test_snapshot.py run_lane: a made-up target with no entry that sleeps 3 s '
      'finishes under the ceiling and its time is written back', ok_new, detail)
check('test_snapshot.py run_lane: the control, an entry of 0 s, is stopped at '
      'its 1 s limit with its LIMIT line', ok_old, detail)
try:
    with tempfile.TemporaryDirectory() as d:
        log = os.path.join(d, 'x.log')
        t0 = time.time()
        s, rc, note, pid = snap.run_target(
            ['sh', '-c', 'sleep 600 & sleep 600 & wait'], d, dict(os.environ),
            log, 2, 'test-x')
        took = time.time() - t0
        time.sleep(0.5)
        left = []
        for p in os.listdir('/proc'):
            if p.isdigit():
                try:
                    if os.getsid(int(p)) == pid:
                        left.append(p)
                except OSError:
                    pass
    ok = (rc == 'limit' and took < 2 + 15 and f'pid {pid}' in note
          and note.startswith('LIMIT test-x') and not left)
    detail = f'rc {rc!r}, {took:.1f} s, note {note!r}, left {left}'
except Exception as e:
    ok, detail = False, repr(e)
check('test_snapshot.py stops a target past its limit by its recorded PID, '
      'fails it, leaves no process', ok, detail)

# make's own database of rules, read once for the checks below and for
# the private half.
db = subprocess.run(['make', '-pRrq', '-f', MAKEFILE, '.WIRING-NONE'],
                    cwd=ROOT_DIR, capture_output=True, text=True).stdout

# Every generated test input depends on what it carries (owner 2026-12-03,
# private TASK_X64_FIRST_LEAF 17a): the build/ files in the in-machine test
# images' lists, the four images and the volumes they attach list the
# Makefile (their lists, addresses and flags are its text), and every corpus
# file their recipe names or the script it runs reads; the two boot images
# list the boot gate their recipe runs on them.
def _rules(text):
    rules, cur = {}, None
    for ln in text.split('\n'):
        if ln.startswith('\t') and cur:
            rules[cur][1].append(ln[1:])
            continue
        if ln.startswith('#') and cur:   # make's notes between a rule and its recipe
            continue
        cur = None
        m = re.match(r'^([^#\s:=][^:=]*?):(?![:=])(.*)$', ln)
        if m and not ln.startswith('.'):
            for t in m.group(1).split():
                r = rules.setdefault(t, [[], []])
                r[0] += [p for p in m.group(2).split() if p != '|']
            cur = m.group(1).split()[0] if len(m.group(1).split()) == 1 else None
    return rules


def _prereqs(rules, t):
    pre, rec = list(rules.get(t, [[], []])[0]), list(rules.get(t, [[], []])[1])
    for pat, (pp, rr) in rules.items():
        if '%' in pat and pat != t:
            a, b = pat.split('%', 1)
            if t.startswith(a) and t.endswith(b) and len(t) >= len(a) + len(b):
                stem = t[len(a):len(t) - len(b)]
                pre += [p.replace('%', stem) for p in pp]
                rec = rec or [x.replace('$*', stem) for x in rr]
    return pre, rec


def _mk_var(v):
    return subprocess.run(['make', '-s', '--no-print-directory', '-f', MAKEFILE,
                           '--eval', f'pv-wiring: ; @echo $({v})', 'pv-wiring'],
                          cwd=ROOT_DIR, capture_output=True, text=True).stdout.split()


_vars = {}


def _var(v):
    if v not in _vars:
        _vars[v] = _mk_var(v)
    return _vars[v]


rules = _rules(db)
corpus = (_mk_var('CORPUS_ROOT') or [''])[0]
inputs = sorted({f for v in ('TEST_FTH', 'NTFS_READ_FTH', 'X64A_FTH', 'X64B_FTH', 'URW_FONTS_FTH')
                 for f in _mk_var(v) if f.startswith('build/')}
                | {f for v in ('TEST_IMG', 'TEST_NTFS_IMG', 'TEST_X64_IMG', 'TEST_X64B_IMG',
                               'TEST_URW_FONTS_IMG', 'NTFS_READ_IMG', 'URW_FILES_IMG')
                   for f in _mk_var(v)})
no_mk, no_corpus = [], []
for t in inputs:
    pre, rec = _prereqs(rules, t)
    if 'Makefile' in pre:
        no_mk.append(t)
    # make's database prints recipes unexpanded: expand their variables first
    text = re.sub(r'\$\((\w+)\)', lambda m: ' '.join(_var(m.group(1))), ' '.join(rec))
    named = set(re.findall(re.escape(corpus) + r'/[\w./-]+', text)) if corpus else set()
    for sc in re.findall(r'bash (\S+\.sh)', text):
        sc = os.path.join(ROOT_DIR, sc)
        if os.path.isfile(sc):
            named |= {corpus + '/' + p for p in
                      re.findall(r'\$CORPUS/([\w./-]+)', open(sc).read())}
    no_corpus += [f'{t} <- {c}' for c in sorted(named) if c not in pre]
check('every generated test input lists the corpus files it reads',
      not no_corpus, f'{len(no_corpus)} missing: {"; ".join(no_corpus)}')
no_gate = [t for t in ('build/bmforth.img', 'build/bmforth-free.img')
           if 'tools/boot_gate.py' not in _prereqs(rules, t)[0]]
check('the two boot images list the boot gate', not no_gate, f'missing: {no_gate}')

# The card guard's IDs (owner ruling RF14, 2026-12-19): the product's
# stream guards rtl8168.fth on exactly 10EC:8168; the planted ID 1234:1111
# (QEMU's VGA) is in the card test image's recipe and nowhere else.
def _expand(rec):
    return re.sub(r'\$\((\w+)\)', lambda m: ' '.join(_var(m.group(1))), ' '.join(rec))
prod = _expand(_prereqs(rules, 'build/embedded.bin')[1])
card = _expand(_prereqs(rules, 'build/embedded-card.bin')[1])
planted = [ln for ln in open(os.path.join(ROOT_DIR, 'Makefile')).read().splitlines()
           if '1234:1111' in ln and not ln.lstrip().startswith('#')]
check('the product stream guards rtl8168.fth on exactly 10EC:8168; 1234:1111 only in '
      'the card test image\'s recipe',
      re.findall(r'--card (\S+)', prod) == ['forth/dict/rtl8168.fth=10EC:8168']
      and '--card-as' not in prod and '--unguard' not in prod and '1234:1111' not in prod
      and '--card-as 10EC:8168=1234:1111' in card
      and planted == ['CARD_TEST_IDS = 10EC:8168=1234:1111'],
      f'product {prod!r}; card {card!r}; Makefile lines {planted}')

# A stopped run removes its temporary clone (owner 2026-12-03, private
# TASK_X64_FIRST_LEAF 17b): 16f's limit stopped test_public_clone and left
# its 91 MB clone, and a stopped snapshot kept its folder while a QEMU was
# still on its way out.
def _session_left(sid):
    left = []
    for p in os.listdir('/proc'):
        if p.isdigit():
            try:
                if os.getsid(int(p)) == sid:
                    left.append(p)
            except OSError:
                pass
    return left


try:
    import glob
    import signal
    with tempfile.TemporaryDirectory() as d:
        env = dict(os.environ, TMPDIR=d)
        for k in ('MAKEFLAGS', 'MFLAGS', 'MAKELEVEL', 'PRIVATE_REPO'):
            env.pop(k, None)
        p = subprocess.Popen([sys.executable, os.path.join(ROOT, 'tests', 'test_public_clone.py')],
                             cwd=ROOT, env=env, stdout=subprocess.DEVNULL,
                             stderr=subprocess.DEVNULL, start_new_session=True)
        t0 = time.time()
        while time.time() - t0 < 60 and not glob.glob(os.path.join(d, 'pubclone-*', 'w', 'pub', 'Makefile')):
            time.sleep(0.1)
        made = bool(glob.glob(os.path.join(d, 'pubclone-*')))
        os.kill(p.pid, signal.SIGTERM)
        try:
            rc = p.wait(20)
        except subprocess.TimeoutExpired:
            rc = 'still running'
        time.sleep(0.3)
        kept = glob.glob(os.path.join(d, 'pubclone-*'))
        left = _session_left(p.pid)
        for q in left:
            try:
                os.kill(int(q), signal.SIGKILL)
            except OSError:
                pass
    ok, detail = made and rc != 'still running' and not kept and not left, \
        f'clone made {made}, exit {rc}, kept {kept}, processes left {left}'
except Exception as e:
    ok, detail = False, repr(e)
check('test_public_clone, stopped by TERM, removes its clone and leaves no process', ok, detail)

try:
    with tempfile.TemporaryDirectory() as d:
        root = os.path.join(d, 'forthos-snapshot')
        os.makedirs(os.path.join(root, 'lane0'))
        open(os.path.join(root, snap.MARK), 'w').write('0\n')
        q = subprocess.Popen([sys.executable, '-c', 'import time; time.sleep(2)',
                              'qemu-system-x86_64', root])
        t0 = time.time()
        gone = snap.remove_root(root, 10)
        took = time.time() - t0
        q.wait()
    ok = gone and not os.path.exists(root) and 1.5 < took < 10
    detail = f'removed {gone}, exists {os.path.exists(root)}, {took:.1f} s'
except Exception as e:
    ok, detail = False, repr(e)
check('test_snapshot.py waits for its QEMUs to go, then removes its folder', ok, detail)

# The snapshot's port blocks (owner 2026-12-03, private TASK_X64_FIRST_LEAF
# 19a): a published port inside a clone's block (3000, then 3010) failed
# test-smoke by PORT BUSY. A block with any busy port, at any offset a target
# uses, is skipped with a line naming the port and the block moved to; the
# holder is never touched; no free block left fails by name.
import socket as _socket
try:
    # One real port held at +10 in a block B; only B's ports are measured
    # (the bind rule of ports_free), every other block counts as free, so
    # ports other runs hold (a snapshot's own clones) cannot move the answer.
    sys.path.insert(0, os.path.join(ROOT, 'tools'))
    import ports_free as _pf
    hold = _socket.socket(_socket.AF_INET, _socket.SOCK_STREAM)
    blk = None
    for b in range(2200, 8000, 200):
        if not all(_pf.free(b + o, f) for o, f in snap.port_uses()):
            continue
        try:
            hold.bind(('127.0.0.1', b + 10))
            blk = b
            break
        except OSError:
            continue
    hold.listen(1)
    try:
        inb = lambda port, form: (_pf.free(port, form)
                                  if blk <= port < blk + 200 else True)
        nb = (blk - 2200) // 200 + 1
        base1, notes1 = snap.pick_bases(nb, None, is_free=inb)
    finally:
        hold.close()
    want = [b for b in range(2200, 9000, 200) if b != blk][:nb]
    held = blk + 10
    ok = (base1 == want and len(notes1) == 1
          and f'port {held} busy in block {blk}' in notes1[0]
          and f'moved to block {blk + 200}' in notes1[0])
    detail = f'held {held}: {base1} {notes1}, want {want}'
except Exception as e:  # the red: no pick_bases yet
    ok, detail = False, repr(e)
check('test_snapshot.py skips a port block with a busy port (offset +10) '
      'and names the port and the block it moved to', ok, detail)
try:
    snap.pick_bases(1, None, is_free=lambda port, form: False)
    ok, detail = False, 'no refusal'
except SystemExit as e:
    ok, detail = 'no free port block' in str(e), str(e)
except Exception as e:
    ok, detail = False, repr(e)
check('test_snapshot.py fails by name when no free port block is left',
      ok, detail)
# The snapshot's default lanes (owner 2026-12-13, after two twelve-lane
# runs of 490 s each against 546 s at ten; ten was the owner's of
# 2026-12-06): CLONES ?= 12, and twelve port blocks exist.
m = re.search(r'^CLONES \?= (\d+)$', open(MAKEFILE).read(), re.M)
try:
    tb = snap.pick_bases(12, None, is_free=lambda port, form: True)[0]
except (SystemExit, Exception) as e:
    tb = repr(e)
check("the snapshot's default is twelve lanes (CLONES ?= 12), each with its port block",
      bool(m) and m.group(1) == '12' and isinstance(tb, list) and len(tb) == 12,
      f'CLONES ?= {m.group(1) if m else "absent"}; port blocks {tb}')

# A block holds its lines with nothing between them, so a line of exactly 64
# columns runs into the next one (private TASK_X64_FIRST_LEAF 43, owner
# 2026-12-06): the simple harness's SIN line, 64 columns ending in ";", and
# SWD's line after it, beginning with ":", were read as one word ";:" and the
# suite aborted. make-test-image refuses that pair by name; the same lines with
# SIN's broken at 63 columns, as fixed, still build.
SIN64 = '  0 EHN ! 0 EHEN ! 0 EHOV ! 0 EHNE ! 0 EHTOP ! 0 SWN ! 0 SHF ! ;'
SWD1 = ': SWD ( new old alo ahi -- ) SWN @ 4 < IF SWN @ 4 * CELLS'


def maker_on(lines):
    with tempfile.TemporaryDirectory() as td:
        prod, src = os.path.join(td, 'prod.img'), os.path.join(td, 'x.fth')
        with open(prod, 'wb') as f:
            f.write(bytes(115200 + 4096))
        with open(src, 'w') as f:
            f.write('\n'.join(lines) + '\n')
        r = subprocess.run([sys.executable, os.path.join(ROOT, 'tools', 'make-test-image.py'),
                            prod, os.path.join(td, 'out.img'), src],
                           capture_output=True, text=True)
        return r.returncode, (r.stdout + r.stderr).replace(td + '/', '')


rc, out = maker_on(['\\ the lines that bit', SIN64, SWD1])
check('make-test-image refuses a 64-column line ending in ; before one '
      'beginning with :, by name (the two that ran together as ;:)',
      len(SIN64) == 64 and rc != 0 and
      'x.fth:2 is 64 characters ending in ";" before line 3' in out, out.strip()[:200])
rc, out = maker_on(['\\ the same lines as fixed',
                    '  0 EHN ! 0 EHEN ! 0 EHOV ! 0 EHNE ! 0 EHTOP ! 0 SWN !',
                    '  0 SHF ! ;', SWD1])
check('make-test-image builds the same lines with the first broken at 63',
      rc == 0, out.strip()[:200])

# Generalised (owner 2026-12-06, after 4b): any line of exactly 64 columns
# whose last character is not a blank runs into the next line's first
# character, whatever the two words are. The refused pair is a real one, from
# an archived rtl8139.fth that no image builds: "OR" then "CONSTANT". A
# string's text runs on the same way. Where it cannot matter the maker
# builds: a \ comment reaching column 64 (it ends at the line), and the 16th
# line of a block (the block's parse ends there).
ORL = 'INT-ROK INT-RER OR INT-TOK OR INT-TER OR INT-RXOVW OR INT-PUN OR'
rc, out = maker_on(['\\ a pair that is not ; and :', ORL, 'CONSTANT INT-ALL'])
check('make-test-image refuses any word a full line runs into the next, '
      'by name (OR then CONSTANT, read as ORCONSTANT)',
      len(ORL) == 64 and rc != 0 and
      'x.fth:2 is 64 characters ending in "OR" before line 3, which begins '
      'with "CONSTANT"; in a block they run together as "ORCONSTANT"' in out,
      out.strip()[:240])
STR = '  S" a message long enough to reach the last column of its line:'
rc, out = maker_on(['\\ a string', STR, 'here" TYPE'])
check('make-test-image refuses a string a full line runs into the next',
      len(STR) == 64 and rc != 0 and
      'x.fth:2 is 64 characters inside a string that runs on into line 3'
      in out, out.strip()[:240])
CMT = '1 2 + DROP  \\ a comment that runs to the very end of its line ..'
rc, out = maker_on(['\\ a comment', CMT, ': X ;'])
check('make-test-image builds a full line whose column 64 is in a \\ comment',
      len(CMT) == 64 and rc == 0, out.strip()[:240])
rc, out = maker_on(['\\ line ' + str(i) for i in range(1, 16)]
                   + [ORL, 'CONSTANT INT-ALL'])
check('make-test-image builds a full line that is the 16th of its block',
      rc == 0, out.strip()[:240])

# The same refusal guards the product (owner 2026-12-06): write-catalog, which
# packs forth/dict's vocabularies into blocks, refuses a full line that runs
# into the next, by name; the same vocabulary with the line broken builds.


def catalog_on(lines):
    with tempfile.TemporaryDirectory() as td:
        os.mkdir(os.path.join(td, 'd'))
        img = os.path.join(td, 'b.img')
        with open(img, 'wb') as f:
            f.write(bytes(1024 * 2048))
        with open(os.path.join(td, 'd', 'x.fth'), 'w') as f:
            f.write('\n'.join(lines) + '\n')
        r = subprocess.run([sys.executable, os.path.join(ROOT, 'tools', 'write-catalog.py'),
                            img, os.path.join(td, 'd') + '/'],
                           capture_output=True, text=True)
        return r.returncode, (r.stdout + r.stderr).replace(td + '/d/', '')


rc, out = catalog_on(['\\ CATALOG: JOINTEST', '\\ a pair', ORL, 'CONSTANT INT-ALL'])
check('write-catalog refuses a product line that runs into the next, by name '
      '(OR then CONSTANT, read as ORCONSTANT)',
      rc != 0 and 'x.fth:3 is 64 characters ending in "OR" before line 4, '
      'which begins with "CONSTANT"; in a block they run together as '
      '"ORCONSTANT"' in out, out.strip()[-240:])
rc, out = catalog_on(['\\ CATALOG: JOINTEST', '\\ the same, broken',
                      ORL[:-3], 'OR CONSTANT INT-ALL'])
check('write-catalog builds the same vocabulary with the line broken',
      rc == 0, out.strip()[-240:])

# test-x64mt (what its image reads is pinned in the private half).
print("\ntest-x64mt")
check('test-x64mt is in test:', 'test-x64mt' in wired)

# A start file of two typed lines (private TASK_X64_FIRST_LEAF 69r, owner
# rulings N1d, O1) is make-test-image.py --start-at's: the second line
# begins at the one block that starts with the marker line.
print('\nmake-test-image --start-at')
_mk = os.path.join(ROOT, 'tools', 'make-test-image.py')
with tempfile.TemporaryDirectory() as d:
    prod, img = os.path.join(d, 'p.bin'), os.path.join(d, 't.img')
    open(prod, 'wb').write(b'P' * 512)
    blk = lambda t: t.encode().ljust(64) + b' ' * 960
    open(img, 'wb').write(b'P' * 512 + blk('banner') + blk('\\ one') + blk('\\ two')
                          + blk('\\ check.fth - last'))
    open(img + '.start', 'w').write('S" V" LOAD-VOCAB\nDECIMAL 70 73 THRU\n')
    def _at(marker):
        r = subprocess.run([sys.executable, _mk, '--start-at', marker, prod, img,
                            os.path.join(d, 'o.start')], capture_output=True, text=True)
        got = open(os.path.join(d, 'o.start')).read() if r.returncode == 0 else ''
        return r.returncode, got, r.stdout + r.stderr
    rc, got, out = _at('\\ check.fth ')
    check('make-test-image --start-at: the first read stops before the marked block, '
          'the last typed line reads the banner and from that block on',
          rc == 0 and got == 'S" V" LOAD-VOCAB\nDECIMAL 70 72 THRU\n'
          'DECIMAL 70 70 THRU 73 73 THRU\n', (got or out)[-200:])
    rc, got, out = _at('\\ absent ')
    check('make-test-image --start-at refuses a marker no block starts with, by name',
          rc != 0 and 'absent' in out and 'no block' in out, out[-200:])
    rc, got, out = _at('\\ ')
    check('make-test-image --start-at refuses a marker more than one block starts with',
          rc != 0 and '3 blocks' in out, out[-200:])

# --card (private TASK_X64_FIRST_LEAF, slice (f); owner rulings Y7, Y7a): a
# card types no long start line. The build writes one more generated block,
# after every other, holding `: RUN-CARD ... ;`, its body the start line's
# pieces, and OUT.card, the one short line the card carries: DECIMAL, that
# block's number, LOAD RUN-CARD. The product part and the start line are as
# without it.
def _card(lines, card=True):
    with tempfile.TemporaryDirectory() as td:
        prod, src = os.path.join(td, 'prod.img'), os.path.join(td, 'x.fth')
        out = os.path.join(td, 'out.img')
        open(prod, 'wb').write(bytes(115200 + 4096))
        open(src, 'w').write('\n'.join(lines) + '\n')
        r = subprocess.run([sys.executable, _mk] + (['--card'] if card else [])
                           + [prod, out, src], capture_output=True, text=True)
        rd = lambda q, m='r': open(q, m).read() if os.path.exists(q) else None
        return (r.returncode, r.stdout + r.stderr, rd(out, 'rb'), rd(out + '.start'),
                rd(out + '.card'))


_src = ['\\ PRELOAD: SHA256', '\\ PRELOAD: RTC', ': X 1 ;']
rc0, out0, img0, st0, cd0 = _card(_src, card=False)
rc1, out1, img1, st1, cd1 = _card(_src)
_m = re.match(r'^DECIMAL (\d+) (\d+) THRU$', (st0 or '').split('LOAD-VOCAB ')[-1].strip())
_blk = int(_m.group(2)) + 1 if _m else -1
check('make-test-image --card: OUT.card is the one line DECIMAL <block> LOAD RUN-CARD, '
      'the block the one after the last the start line reads',
      rc1 == 0 and cd1 == f'DECIMAL {_blk} LOAD RUN-CARD\n'
      and f'card line: DECIMAL {_blk} LOAD RUN-CARD' in out1, (cd1 or out1)[-200:])
_cb = (img1 or b'')[-1024:].decode('ascii', 'replace')
_rows = [_cb[i:i + 64].rstrip() for i in range(0, 1024, 64)]
_body = ' '.join(r.strip() for r in _rows if r and not r.startswith('\\'))
check('make-test-image --card: the last block defines RUN-CARD, its body RC-QUIET, '
      'then the start line\'s pieces in order, compiled in decimal',
      rc1 == 0 and st0 is not None
      and _body.startswith('DECIMAL : RC-EMPTY ')
      and _body.endswith(': RUN-CARD RC-QUIET ' + st0.strip() + ' ;'), _body[-200:])
# A key's release reaches the machine after the typed line has started to
# run (found on hardware 2026-12-12: the runner fails a case that ends with
# a byte in the keyboard's buffer). RC-QUIET empties the buffer and waits
# until no byte has come for 100 timer ticks, a second at the rate the
# kernel sets at boot (TICK-HZ-BOOT; 19 at a BIOS's 18.2 a second until
# 2026-12-13), before
# anything is read; a held key repeats, so it is waited out.
check('make-test-image --card: RC-QUIET empties the keyboard\'s buffer and waits until '
      'no byte has come for 100 timer ticks',
      ': RC-EMPTY ( -- ) KB-RING-COUNT @ DUP KB-RING-TAIL @ + 15 AND KB-RING-TAIL ! '
      'NEGATE KB-RING-COUNT +! ;' in _body
      and 'TICK-COUNT @ OVER - 100 < 0= UNTIL' in _body
      and ': RC-QUIET ( -- ) BEGIN RC-WAIT 0= UNTIL ;' in _body, _body[:300])
check('make-test-image --card: the image is the one made without it plus that one '
      'block, the start line the same; without --card no OUT.card',
      rc0 == 0 and rc1 == 0 and img1 is not None and img0 is not None
      and img1[:-1024] == img0 and st1 == st0 and cd0 is None, out1[-200:])
rc2, out2, _i, _s, cd2 = _card(['\\ PRELOAD: SHA256', '\\ SETUP: SHA256 GO', ': X 1 ;'])
check('make-test-image --card refuses, by name, a start line that holds a SETUP or '
      'PAYLOAD piece (its word is not found when RUN-CARD is compiled)',
      rc2 != 0 and '--card' in out2 and 'SETUP' in out2 and cd2 is None, out2[-200:])

# test-x64h (what its image reads is pinned in the private half).
print('\ntest-x64h')
check('test-x64h is in test:', 'test-x64h' in wired)
# test-x64s (the same; a private image and target of its own beside
# test-x64h's, so that one's time and ROOM stay as they are).
print('\ntest-x64s')
check('test-x64s is in test:', 'test-x64s' in wired)
# test-x64n (the same; a private image and target of its own beside
# test-x64h's and test-x64s's, so that their time and ROOM stay as they are).
print('\ntest-x64n')
check('test-x64n is in test:', 'test-x64n' in wired)
# test-x64sm (the same; a private image and target of its own beside
# test-x64s's, so that one's time and ROOM stay as they are).
print('\ntest-x64sm')
check('test-x64sm is in test:', 'test-x64sm' in wired)
# test-x64hm (the same; a private image and target of its own beside
# test-x64sm's, so that one's time and ROOM stay as they are).
print('\ntest-x64hm')
check('test-x64hm is in test:', 'test-x64hm' in wired)
# test-x64hn (the same; a private image and target of its own beside
# test-x64hm's).
print('\ntest-x64hn')
check('test-x64hn is in test:', 'test-x64hn' in wired)
# test-x64lz (the same; a private image and target of its own beside
# test-x64hn's).
print('\ntest-x64lz')
check('test-x64lz is in test:', 'test-x64lz' in wired)
# test-x64bz (the same; a private image and target of its own beside
# test-x64lz's).
print('\ntest-x64bz')
check('test-x64bz is in test:', 'test-x64bz' in wired)
# test-x64xw (the same; a private image and target of its own beside
# test-x64bz's).
print('\ntest-x64xw')
check('test-x64xw is in test:', 'test-x64xw' in wired)
# test-x64rn (the same; a private image and target of its own beside
# test-x64xw's).
print('\ntest-x64rn')
check('test-x64rn is in test:', 'test-x64rn' in wired)

# test-x64ln (the same; a private image and target of its own beside
# test-x64rn's, driven by a script of its own).
print('\ntest-x64ln')
check('test-x64ln is in test:', 'test-x64ln' in wired)

# test-ide (the same; a private image and target of its own).
print('\ntest-ide')
check('test-ide is in test:', 'test-ide' in wired)

# test-office (the same; a private image and target of its own).
print('\ntest-office')
check('test-office is in test:', 'test-office' in wired)

# test-cd (the same; a private image and target of its own).
print('\ntest-cd')
check('test-cd is in test:', 'test-cd' in wired)
# R7a a, R11: SHA256, RTC and MACHINE are read in only where asked for. A
# PRELOAD line is the whole image's, so their suites are test-x64h's, and
# test-forth's image, whose suites' ROOM lines would move, holds none.
check('test-forth\'s image holds none of the three vocabularies\' suites',
      not {'sha256.fth', 'rtc.fth', 'machine.fth'}
      & {os.path.basename(f) for f in _var('TEST_FTH')},
      ' '.join(os.path.basename(f) for f in _var('TEST_FTH')))

# test-pubvocab (private TASK_X64_FIRST_LEAF 69d, owner ruling S1): the
# suites of the public vocabularies SHA256, RTC, MACHINE and CPUINFO in an image of
# their own that a public clone builds and runs: no private file, no
# private repo. (test-x64h reads the same three files; they cost its
# suites no room.)
print('\ntest-pubvocab')
check('test-pubvocab is in test:', 'test-pubvocab' in wired)
# card-guard.fth added 2026-12-19 (owner ruling RF9): pci-enum.fth's
# EMBED-IF-CARD, in the product kernel's image, public; was the four files.
check('test-pubvocab\'s image holds the runner, the four vocabularies\' suites '
      'and the card guard\'s',
      _var('TEST_PUBVOCAB_FTH') ==
      ['tests/forth/runner.fth', 'tests/forth/sha256.fth', 'tests/forth/rtc.fth',
       'tests/forth/machine.fth', 'tests/forth/card-guard.fth',
       'tests/forth/cpuinfo.fth', 'tests/forth/cipher.fth'],
      ' '.join(_var('TEST_PUBVOCAB_FTH')))
_prec = ' '.join(_prereqs(rules, 'test-pubvocab')[1])
check('test-pubvocab starts the launcher three times, on its own image, expected file '
      'and port: by its start line, then twice by the card\'s line typed on the keyboard, '
      'Enter released after 100 ms and after 2 s',
      _prec.count('tests/forth_launch.py') == 3
      and _prec.count(' tests/forth/pubvocab-expected.txt') == 3
      and _prec.count('$(TEST_PORT_BASE)+147') == 3
      and '--start $(TEST_PUBVOCAB_IMG).card --keys 100 ' in _prec
      and '--start $(TEST_PUBVOCAB_IMG).card --keys 2000 ' in _prec
      and 'tools/make-test-image.py --card $(COMBINED) $@'
      in ' '.join(_prereqs(rules, 'build/test-pubvocab.img')[1]), _prec[-400:])
check('test-pubvocab needs nothing private',
      bool(_prec) and 'PRIVATE_REPO' not in _prec and 'RUN_MODE' not in _prec
      and 'FULL_ONLY' not in ' '.join(_prereqs(rules, 'test-pubvocab')[0]), _prec[-300:])

# The launcher's --raw (private TASK_X64_FIRST_LEAF 69e, F; owner ruling
# V7: the launcher sees a translated program's own bytes on the serial
# line, with host cases of its own). forth_launch.raw_check is given the
# bytes read, the two marker texts and the bytes wanted; it answers None
# for a match, else what is wrong. No machine is booted here.
print('\nthe launcher\'s raw-bytes check')
sys.path.insert(0, os.path.join(ROOT_DIR, 'tests'))
try:
    import forth_launch
    _rc = getattr(forth_launch, 'raw_check', None)
except Exception as e:          # the launcher must import without a machine
    _rc = None
    print(f'  (forth_launch not imported: {type(e).__name__}: {e})')


def _raw(body, begin=b'\r\nPROGRAM-OUT-BEGIN\r\n', end=b'PROGRAM-OUT-END\r\n'):
    if _rc is None:
        return 'no raw_check'
    return _rc(b'ok \r\nW4 E1 C7 ' + begin + body + end + b'\r\nXL fault:  at 00000000\r\n',
               'PROGRAM-OUT-BEGIN', 'PROGRAM-OUT-END', b'FORTHOS\r\n')


_r = _raw(b'FORTHOS\r\n')
check('raw: the bytes between the two markers are the file\'s: a match', _r is None, str(_r))
_r = _raw(b'FORTHOS\n')
check('raw: a missing CR is not a match, and both byte strings are shown in hex',
      isinstance(_r, str) and '46 4f 52 54 48 4f 53 0d 0a' in _r
      and '46 4f 52 54 48 4f 53 0a' in _r, str(_r))
_r = _raw(b'FORTHOS\r\n\x00')
check('raw: an extra byte is not a match',
      isinstance(_r, str) and '46 4f 52 54 48 4f 53 0d 0a 00' in _r, str(_r))
_r = _raw(b'FORTHOS\r\n', begin=b'\r\n')
check('raw: no begin line is not a match, and says so',
      isinstance(_r, str) and 'PROGRAM-OUT-BEGIN' in _r, str(_r))
_r = _raw(b'FORTHOS\r\n', end=b'')
check('raw: no end marker is not a match, and says so',
      isinstance(_r, str) and 'PROGRAM-OUT-END' in _r, str(_r))

# The private recipes are not in this Makefile (owner rulings Z2, AE8, AE9,
# 2026-12-12): the recipes that build and run the private test images are in
# the private repo's mk/private-a.mk and mk/private-b.mk, each read through
# an include where its text stood, both on one wildcard test. Without the
# files each of those tests skips by its guard, and a private build file
# asked for by name stops with one line.
print('\nthe private recipes')
_sl = src.split('\n')
_inc = [i for i, ln in enumerate(_sl) if 'mk/private-' in ln
        and not ln.startswith('#') and not ln.startswith('\t')]
_guard = 'ifeq ($(words $(PRIVATE_MK)),2)'
check('the Makefile reads $(PRIVATE_REPO)/mk/private-a.mk and mk/private-b.mk through '
      'one include each, both inside one wildcard test, the stubs in the first\'s '
      'else branch',
      len(_inc) == 3
      and _sl[_inc[0]] == 'PRIVATE_MK := $(wildcard $(PRIVATE_REPO)/mk/private-a.mk '
      '$(PRIVATE_REPO)/mk/private-b.mk)'
      and _sl[_inc[1]] == 'include $(PRIVATE_REPO)/mk/private-a.mk'
      and _sl[_inc[1] - 1] == _guard and _sl[_inc[1] + 1] == 'else'
      and _sl[_inc[2]] == 'include $(PRIVATE_REPO)/mk/private-b.mk'
      and _sl[_inc[2] - 1] == _guard and _sl[_inc[2] + 1] == 'endif'
      and _pt is not None and set(_pt.group(1).split()) <= wired,
      f'{len(_inc)} lines name them: {[_sl[i] for i in _inc]}')
_held = [w for w in ('x64_twin_shrink', 'X64H_STAGE', 'xl_calltable.py', '-t prog64',
                     '-t units64', 'HOSTNAME.EXE', 'tools/x64ref')
         if w in src]
_tool = subprocess.run(['git', '-C', ROOT_DIR, 'ls-files', 'tools/x64_twin_shrink.py'],
                       capture_output=True, text=True).stdout.strip()
check('the Makefile holds no private recipe, and the tool the private recipes run '
      'is not tracked here', not _held and not _tool,
      f'in the Makefile: {_held}; tracked: {_tool!r}')
with tempfile.TemporaryDirectory() as d:
    _tb = os.path.join(d, 'build')
    _r = subprocess.run(['make', '-s', '--no-print-directory', '-f', MAKEFILE,
                         f'PRIVATE_REPO={os.path.join(d, "absent")}', f'BUILD={_tb}',
                         f'{_tb}/x64-host-prog.fth'],
                        cwd=ROOT_DIR, capture_output=True, text=True)
_o = (_r.stdout + _r.stderr).strip().split('\n')
check('without the two files a private build file asked for by name stops with one '
      'line, "<target> needs the private vocabularies (PRIVATE_REPO not found)"',
      _r.returncode != 0 and _o[0] ==
      f'{_tb}/x64-host-prog.fth needs the private vocabularies (PRIVATE_REPO not found)'
      and not any('No rule' in ln for ln in _o), ' | '.join(_o)[-300:])

# The kernel's hooks and MARKER-CHECK (owner ruling TM25). A marker's check
# sweeps the kernel's variables, the dictionary and the stacks, but not the
# kernel image's own data cells; the cells the kernel runs a word through
# are asked by name instead. So the list must keep up with the kernel:
# every DEFVAR whose name ends in -HOOK or -VEC, and every cell whose value
# reaches execute_xt, is to be read by name ( NAME @ ) in MK-RUN
# (forth/dict/marker-check.fth) or in RL-VECTORS, which MK-RUN runs
# (forth/dict/catalog-resolver.fth).
def _colon_body(rel, word):
    code = []
    for ln in open(os.path.join(ROOT_DIR, rel)).read().split('\n'):
        t = ln.split()
        if '\\' in t:
            t = t[:t.index('\\')]
        code += t
    i = next((k for k in range(len(code) - 1)
              if code[k] == ':' and code[k + 1] == word), None)
    return [] if i is None else code[i:code.index(';', i)]


def _kernel_hooks(asm):
    """{forth name or '<label>': where}: the cells a marker's check must name."""
    lines = asm.split('\n')
    forth_name = {}                      # kernel label -> the word that gives it
    hooks = {}
    for n, ln in enumerate(lines, 1):
        m = re.match(r'\s*DEF(?:VAR|CONST)\s+"([^"]+)"\s*,\s*\w+\s*,\s*(\w+)', ln)
        if m:
            forth_name[m.group(2)] = m.group(1)
            if ln.lstrip().startswith('DEFVAR') and re.search(r'-(HOOK|VEC)$', m.group(1)):
                hooks[m.group(1)] = f'DEFVAR, line {n}'
    for n, ln in enumerate(lines, 1):
        if not re.match(r'\s*call\s+execute_xt\b', ln):
            continue
        cell = None
        for back in range(n - 2, max(n - 14, 0), -1):
            m = re.match(r'\s*mov\s+eax\s*,\s*(.+?)\s*(;.*)?$', lines[back])
            if m:
                c = re.match(r'\[(\w+)\]$', m.group(1))
                cell = c.group(1) if c else None
                break
        name = forth_name.get(cell, f'<{cell}>' if cell else f'<line {n}>')
        hooks.setdefault(name, f'execute_xt, line {n}')
    return hooks


def _named(body, name):
    return any(body[k] == name and body[k + 1] == '@' for k in range(len(body) - 1))


_asm = open(os.path.join(ROOT_DIR, 'src/kernel/forth.asm')).read()
_mk = (_colon_body('forth/dict/marker-check.fth', 'MK-RUN')
       + _colon_body('forth/dict/catalog-resolver.fth', 'RL-VECTORS'))
_hooks = _kernel_hooks(_asm)
_gap = sorted(f'{k} ({v})' for k, v in _hooks.items() if not _named(_mk, k))
print('\nthe kernel\'s hooks and a marker\'s check')
check('MK-RUN runs RL-VECTORS, and the kernel has hooks to ask after',
      'RL-VECTORS' in _mk and len(_hooks) >= 2, f'{sorted(_hooks)}')
check('every kernel cell that is a hook (a DEFVAR named -HOOK or -VEC, or a cell run '
      'through execute_xt) is read by name in MK-RUN or RL-VECTORS',
      not _gap, 'not named: ' + ', '.join(_gap))
_fx = _kernel_hooks('DEFVAR "NEW-HOOK", NEW_HOOK, new_hook\n'
                    'DEFVAR "SEND-VEC", SEND_VEC, send_vec\n'
                    'DEFVAR "PLAIN", PLAIN, plain\n'
                    '    mov eax, [odd_cell]\n    test eax, eax\n    call execute_xt\n'
                    '    mov eax, ebx\n    call execute_xt\n')
check('the reading itself: a new -HOOK, a new -VEC, a cell with no word and a value '
      'from no cell are all found; a plain variable is not',
      sorted(_fx) == ['<line 8>', '<odd_cell>', 'NEW-HOOK', 'SEND-VEC'], f'{sorted(_fx)}')

# The private half (owner rulings Z2c, AE4): the checks that pin the private
# recipes' file names and order are in the private repo's
# tests/test_make_wiring_private.py, run here in this script's names when
# the private repo is there (tests/run_mode.py). Without it the last line
# says how many were not run.
PRIVATE_CHECKS = 33
STAMP_EVIDENCE = []
sys.path.insert(0, os.path.join(ROOT_DIR, 'tests'))
import run_mode
_mode = run_mode.resolve(ROOT_DIR, private=['mk/private-a.mk', 'mk/private-b.mk',
                                            'tests/test_make_wiring_private.py'])
if _mode.private:
    print('\nthe private recipes (mk/private-a.mk, mk/private-b.mk)')
    _ph = os.path.join(_mode.repo, 'tests', 'test_make_wiring_private.py')
    _before = passed + failed
    exec(compile(open(_ph).read(), _ph, 'exec'))
    if passed + failed - _before != PRIVATE_CHECKS:
        failed += 1
        print(f'  FAIL: the private half ran {passed + failed - 1 - _before} checks, '
              f'not the {PRIVATE_CHECKS} pinned here')
    print(f'\nPassed: {passed}/{passed + failed} (private mode: PRIVATE_REPO {_mode.repo})')
else:
    print(f'\nPassed: {passed}/{passed + failed + PRIVATE_CHECKS} '
          f'(public mode: {_mode.not_run(PRIVATE_CHECKS)}, PRIVATE_REPO absent)')
if STAMP_EVIDENCE:
    print('Stamp evidence (the stamp check failed; build/wiring-stamps):')
    print('\n'.join(STAMP_EVIDENCE))
sys.exit(0 if failed == 0 else 1)
