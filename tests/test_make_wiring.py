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
    'tests/test_pit_timer.py': _SCRIPT_UNREVIEWED,
    'tests/test_ps2_keyboard.py': _SCRIPT_UNREVIEWED,
    'tests/test_ps2_mouse.py': _SCRIPT_UNREVIEWED,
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
    'tests/test_ps2_mouse.py',
    'tests/test_shutdown.py',
    'tests/test_vga_graphics.py',
    'tests/test_vocab_dedup.py',
})
SCRIPT_GRANDFATHERED_FROZEN_SHA256 = (
    '7b6fc13e0e6bfd95cd0713670984021c9127b575e481a109f4c1a3f1ccefe158')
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

# A generated test input depends on what it carries (owner 2026-12-03,
# private TASK_X64_FIRST_LEAF 16f): build/x64-22220-prog.fth's list of
# programs is in its recipe, so the Makefile is a prerequisite, and so is the
# corpus file it translates. 16e's first run used a stale copy.
db = subprocess.run(['make', '-pRrq', '-f', MAKEFILE, '.WIRING-NONE'],
                    cwd=ROOT_DIR, capture_output=True, text=True).stdout
m = re.search(r'^build/x64-22220-prog\.fth:(.*)$', db, re.M)
pre = m.group(1).split() if m else []
# (17a, the owner's revision: its stamp, not the whole Makefile)
check('build/x64-22220-prog.fth lists its stamp and the corpus file',
      'build/stamps/x64-22220-prog.fth.stamp' in pre and any(p.endswith('hp_19045_notepad/notepad.exe')
                                for p in pre), f'prerequisites {pre}')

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
check(f'no generated test input lists the whole Makefile ({len(inputs)} inputs)',
      len(inputs) >= 30 and not no_mk, f'{len(no_mk)} do: {" ".join(no_mk)}')
# 17a, revised by the owner (2026-12-03): each input depends on exactly what
# carries its inputs. A recipe's list, address or mode in this Makefile is
# written to a stamp, build/stamps/<name>.stamp, rewritten only when its
# content changes, and the input depends on it; an unrelated edit rebuilds
# nothing. The pattern-rule inputs (xl-flagforms-N, xl-flagstores-x,
# x64-ref-*) carry theirs in their own name.
CARRIED = ['build/' + n for n in (
    'leaf-407c67.fth', 'prog-401d33.fth', 'prog-401d14.fth', 'prog-401648.fth',
    'prog-40429c.fth', 'x64-6f0-prog.fth', 'x64-a10-prog.fth', 'x64-leaf-prog.fth',
    'x64-22220-prog.fth', 'x64-22a8-prog.fth', 'x64-store-prog.fth', 'x64-store0-prog.fth',
    'x64-store2-prog.fth', 'x64-heap-prog.fth', 'x64-heap2-prog.fth', 'x64-hfree-prog.fth',
    'x64-mcpys-prog.fth', 'x64-25090-prog.fth', 'x64-27314-prog.fth', 'x64-shp-prog.fth',
    'x64-sdell-prog.fth', 'x64-atom-prog.fth', 'x64-stklim-prog.fth', 'x64-sse-prog.fth',
    'x64-divsh-prog.fth', 'x64-fence-prog.fth', 'x64-ssemv-prog.fth', 'x64-retps-prog.fth', 'x64-reps-prog.fth', 'x64-repsf-prog.fth', 'x64-cpuid-prog.fth', 'x64-xmmsave-prog.fth', 'x64-jcca-prog.fth', 'x64-xmmimp-prog.fth', 'x64-xjunk-prog.fth', 'x64-vroom-prog.fth', 'x64-units-prog.fth', 'x64-units-units.fth', 'x64-gdisp-prog.fth', 'x64-fjoin-prog.fth', 'x64-teb-prog.fth', 'x64-host-prog.fth', 'x64-host-units.fth', 'x64-ovl-units-u.fth', 'x64-ovl-vroom-u.fth', 'x64-ovl-ovl-u.fth',
    'xl-flagforms64.fth', 'test.img', 'test-ntfs.img', 'test-x64.img', 'test-x64b.img', 'test-x64c.img',
    'test-urw-fonts.img', 'test-e820.img', 'test-pubvocab.img', 'test-region.img', 'test-region-24.img', 'test-region-app.img')]
# 18c: a cut that splits one generated whole into two suites is stamped once,
# and every file it splits depends on that one stamp.
CUTS = {'x64-ref-store-cut': ['build/x64-ref-store-hi.fth', 'build/x64-ref-store-lo.fth'],
        'flag-kind-cut': [f'build/xl-flag{k}-{w}.fth' for k in ('forms', 'shifts')
                          for w in '421']}
no_stamp, unlisted = [], []
for t in inputs:
    pre, rec = _prereqs(rules, t)
    explicit = bool(rules.get(t, [[], []])[1])
    text = ' '.join(rec)
    carries = explicit and bool(re.search(r'-t \w+|\bfor \w+ in\b|make-test-image', text))
    if carries and t not in CARRIED:
        unlisted.append(t)
    if t in CARRIED and f'build/stamps/{os.path.basename(t)}.stamp' not in pre:
        no_stamp.append(t)
for cut, files in CUTS.items():
    for t in files:
        if f'build/stamps/{cut}.stamp' not in _prereqs(rules, t)[0]:
            no_stamp.append(f'{t} ({cut})')
check(f'each input whose recipe carries a list, address or mode depends on its '
      f'stamp ({len(CARRIED)})', not no_stamp and not unlisted,
      f'no stamp: {" ".join(no_stamp)}; carries but not named here: {" ".join(unlisted)}')
# The stamp check's evidence (private TASK_X64_FIRST_LEAF 20f; owner
# 2026-12-03): each parse's stamp folder is kept in build/wiring-stamps/pNN
# (cleared here first), and "moved" means the stamp's file time or its
# content changed. When the check fails, every stamp that moved in each step
# is printed after the Passed: line (inside the snapshot's last 30 lines),
# with both times, whether the content is the same, and both contents; the
# same text goes to build/wiring-stamps/evidence.txt.
STAMP_KEEP = os.path.join(ROOT_DIR, 'build', 'wiring-stamps')
STAMP_STEPS, STAMP_EVIDENCE = [], []
try:
    shutil.rmtree(STAMP_KEEP, ignore_errors=True)
    os.makedirs(STAMP_KEEP, exist_ok=True)
    with tempfile.TemporaryDirectory() as d:
        tb = os.path.join(d, 'build')
        nparse = [0]

        def _parse(extra=(), mk=MAKEFILE):
            subprocess.run(['make', '-s', '--no-print-directory', '-f', mk, f'BUILD={tb}']
                           + list(extra) + ['--eval', 'pv-stamps: ; @:', 'pv-stamps'],
                           cwd=ROOT_DIR, capture_output=True, text=True)
            sd = os.path.join(tb, 'stamps')
            got = {n: (os.stat(os.path.join(sd, n)).st_mtime_ns,
                       open(os.path.join(sd, n)).read())
                   for n in (os.listdir(sd) if os.path.isdir(sd) else [])}
            nparse[0] += 1
            keep = os.path.join(STAMP_KEEP, f'p{nparse[0]:02d}')
            if os.path.isdir(sd):
                shutil.copytree(sd, keep, copy_function=shutil.copy2)
            with open(keep + '.args', 'w') as f:
                f.write(' '.join(list(extra) + ([f'-f {mk}'] if mk != MAKEFILE else [])) + '\n')
            return got

        def _moved(a, b, step=None):
            mv = sorted(n for n in set(a) | set(b) if a.get(n) != b.get(n))
            if step:
                STAMP_STEPS.append((step, a, b, mv))
            return mv
        s0 = _parse()
        same = _moved(s0, _parse(), 'an unchanged parse')
        progs = _parse(['X64_22220_PROGS=140022220 140023A10'])
        one = _moved(s0, progs, 'a changed program list (X64_22220_PROGS)')
        s1 = _parse()
        lst = _moved(s1, _parse(['URW_FONTS_FTH=tests/forth/runner.fth']),
                     'a changed image list (URW_FONTS_FTH)')
        s3 = _parse()
        cutmv = _moved(s3, _parse(['X64_STORE_CUT=30']), 'a changed store cut (X64_STORE_CUT)')
        s2 = _parse()
        mk2 = os.path.join(d, 'Makefile')
        txt = open(MAKEFILE).read().replace('Running Makefile wiring gate...',
                                            'Running the Makefile wiring gate...')
        open(mk2, 'w').write(txt + '\n# an unrelated edit\n')
        other = _moved(s2, _parse(mk=mk2), 'an unrelated Makefile edit')
        # A stamp read back with its trailing newline kept (private
        # TASK_X64_FIRST_LEAF 20i: make 4.3's $(file <) keeps it in some
        # parses, depending on string lengths) must not be rewritten. Each
        # stamp gets one more newline; one parse; none may move.
        s4 = _parse()
        sd = os.path.join(tb, 'stamps')
        for n in s4:
            with open(os.path.join(sd, n), 'a') as f:
                f.write('\n')
        s4 = {n: (os.stat(os.path.join(sd, n)).st_mtime_ns,
                  open(os.path.join(sd, n)).read()) for n in s4}
        kept = _moved(s4, _parse(), 'a stamp read back with its newline kept')
    ok = (len(s0) == len(CARRIED) + len(CUTS) and not same
          and one == ['x64-22220-prog.fth.stamp'] and lst == ['test-urw-fonts.img.stamp']
          and cutmv == ['x64-ref-store-cut.stamp', 'x64-store-prog.fth.stamp',
                        'x64-store0-prog.fth.stamp']
          and not other and not kept)
    detail = (f'{len(s0)} stamps; unchanged parse moved {same}; a changed program list '
              f'moved {one}; a changed image list moved {lst}; a changed store cut moved '
              f'{cutmv}; an unrelated edit moved {other}; with a newline kept moved '
              f'{len(kept)} of {len(s4)}')
except Exception as e:
    ok, detail = False, repr(e)
check('a changed list moves its one stamp, a changed cut both its parts; an unrelated '
      'Makefile edit moves none, nor a stamp read back with its newline kept',
      ok, detail)
if not ok:
    for step, a, b, mv in STAMP_STEPS:
        for n in mv:
            ta, ca = a.get(n, (None, None))
            tb_, cb = b.get(n, (None, None))
            STAMP_EVIDENCE += [
                f'{step}: {n} time {ta} -> {tb_}, content '
                + ('the same' if ca == cb else 'differs'),
                f'  before: {ca!r}', f'  after:  {cb!r}']
    with open(os.path.join(STAMP_KEEP, 'evidence.txt'), 'w') as f:
        f.write('\n'.join(STAMP_EVIDENCE) + '\n')
check('every generated test input lists the corpus files it reads',
      not no_corpus, f'{len(no_corpus)} missing: {"; ".join(no_corpus)}')
no_gate = [t for t in ('build/bmforth.img', 'build/bmforth-free.img')
           if 'tools/boot_gate.py' not in _prereqs(rules, t)[0]]
check('the two boot images list the boot gate', not no_gate, f'missing: {no_gate}')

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
# The snapshot's default lanes (owner 2026-12-06, after the ten-lane trial:
# 482 s against 548 s at eight): CLONES ?= 10, and ten port blocks exist.
m = re.search(r'^CLONES \?= (\d+)$', open(MAKEFILE).read(), re.M)
try:
    tb = snap.pick_bases(10, None, is_free=lambda port, form: True)[0]
except (SystemExit, Exception) as e:
    tb = repr(e)
check("the snapshot's default is ten lanes (CLONES ?= 10), each with its port block",
      bool(m) and m.group(1) == '10' and isinstance(tb, list) and len(tb) == 10,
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

# XL-MEM64's own twin image (private TASK_X64_FIRST_LEAF 69r, owner rulings
# M2, N2-N4): test-x64mt holds XL-MEM64 with store's sweep on the slim
# checker (xl-x64-g.fth) and never the full one; test-x64t holds neither
# XL-MEM64 nor store's sweep; test-x64 keeps XL-MEM64, and every image that
# reads xl-x64-check.fth reads xl-x64-g.fth just before it.
print("\nXL-MEM64's own twin image")
_names = {v: [os.path.basename(f) for f in _var(v)]
          for v in ('X64A_FTH', 'X64B_FTH', 'X64T_FTH', 'X64BT_FTH', 'X64MT_FTH')}
check('test-x64mt is in test:', 'test-x64mt' in wired)
_mt = _names['X64MT_FTH']
check('test-x64mt reads XL-MEM64, store\'s sweep, the slim checker and its guard, '
      'and not xl-x64-check.fth',
      all(n in _mt for n in ('xl-mem64-cases.fth', 'x64-sw-store.fth', 'xl-x64-g.fth',
                             'xl-slimchk.fth', 'xl-twin64.fth'))
      and 'xl-x64-check.fth' not in _mt, ' '.join(_mt))
check('test-x64t reads neither XL-MEM64 nor store\'s sweep; test-x64 keeps XL-MEM64',
      not {'xl-mem64-cases.fth', 'x64-sw-store.fth', 'x64-store2-prog.fth'}
      & set(_names['X64T_FTH']) and 'xl-mem64-cases.fth' in _names['X64A_FTH']
      and 'xl-fstore64b-cases.fth' in _names['X64T_FTH'])
_gbad = [v for v in ('X64A_FTH', 'X64B_FTH', 'X64T_FTH', 'X64BT_FTH')
         if 'xl-x64-check.fth' not in _names[v] or 'xl-x64-g.fth' not in _names[v]
         or _names[v].index('xl-x64-g.fth') + 1 != _names[v].index('xl-x64-check.fth')]
check('every image that reads xl-x64-check.fth reads xl-x64-g.fth just before it',
      not _gbad, f'not so in: {_gbad}')

# The abort run (private TASK_X64_FIRST_LEAF 69r, owner rulings N1d, O1):
# test-x64mt boots a second, small image whose first typed line ends in a
# real abort inside a suite with the thread record page on, and whose second
# reads the check suite, the one RESULT the launcher matches. The start
# file of two lines is make-test-image.py --start-at's: the second begins
# at the one block that starts with the marker line.
print('\nThe abort run')
check('the abort image reads, in order, the three base files, the marker, teb\'s '
      'image, xl-teb64.fth, the planted abort and, last, the check suite',
      [os.path.basename(f) for f in _var('X64AB_FTH')] ==
      ['x64.fth', 'xl-block64.fth', 'xl-win64.fth', 'xl-tebab-m.fth',
       'x64-ab-tebimg.fth', 'xl-teb64.fth', 'xl-tebab-a.fth', 'xl-tebab-b.fth'],
      ' '.join(_var('X64AB_FTH')))
_rec = ' '.join(_prereqs(rules, 'test-x64mt')[1])
check('test-x64mt starts the launcher twice, the second time on the abort image '
      'with its two-line start file and its own expected line',
      _rec.count('tests/forth_launch.py') == 2 and
      '--start $(BUILD)/test-x64ab.start' in _rec and 'x64ab-expected.txt' in _rec, _rec[-300:])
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
# until no byte has come for 19 timer ticks, about a second, before
# anything is read; a held key repeats, so it is waited out.
check('make-test-image --card: RC-QUIET empties the keyboard\'s buffer and waits until '
      'no byte has come for 19 timer ticks',
      ': RC-EMPTY ( -- ) KB-RING-COUNT @ DUP KB-RING-TAIL @ + 15 AND KB-RING-TAIL ! '
      'NEGATE KB-RING-COUNT +! ;' in _body
      and 'TICK-COUNT @ OVER - 19 < 0= UNTIL' in _body
      and ': RC-QUIET ( -- ) BEGIN RC-WAIT 0= UNTIL ;' in _body, _body[:300])
check('make-test-image --card: the image is the one made without it plus that one '
      'block, the start line the same; without --card no OUT.card',
      rc0 == 0 and rc1 == 0 and img1 is not None and img0 is not None
      and img1[:-1024] == img0 and st1 == st0 and cd0 is None, out1[-200:])
rc2, out2, _i, _s, cd2 = _card(['\\ PRELOAD: SHA256', '\\ SETUP: SHA256 GO', ': X 1 ;'])
check('make-test-image --card refuses, by name, a start line that holds a SETUP or '
      'PAYLOAD piece (its word is not found when RUN-CARD is compiled)',
      rc2 != 0 and '--card' in out2 and 'SETUP' in out2 and cd2 is None, out2[-200:])
_irec = ' '.join(_prereqs(rules, 'build/test-x64h.img')[1])
check('test-x64h\'s image is built with --card (the HP card boots this image)',
      'tools/make-test-image.py --card $(COMBINED) $@' in _irec, _irec[-300:])

# The planted suite has a name of its own (owner ruling P1): the abort
# image's copy of teb's image opens XL-TEBPLANT64, never XL-TEB64, so its
# "RESULT ... ABORT" line cannot be read as the real suite's.
_abimg = os.path.join(ROOT_DIR, 'build', 'x64-ab-tebimg.fth')
_abtxt = open(_abimg).read() if os.path.exists(_abimg) else ''
_abrec = ' '.join(_prereqs(rules, 'build/x64-ab-tebimg.fth')[1])
check('the abort image\'s copy of teb\'s image is made from build/x64-ref-tebimg.fth '
      'and opens the suite XL-TEBPLANT64',
      'build/x64-ref-tebimg.fth' in _prereqs(rules, 'build/x64-ab-tebimg.fth')[0]
      and 'XL-TEBPLANT64' in _abrec
      and (not _abtxt or ('SUITE XL-TEBPLANT64\n' in _abtxt
                          and 'SUITE XL-TEB64\n' not in _abtxt)), _abrec[-200:])

# test-x64h (private TASK_X64_FIRST_LEAF 69d, owner rulings R7, R7a, R8):
# the imports on HOSTNAME.EXE's success path, an image of its own. The
# models are read once, before the suites, after the suites of the three
# public vocabularies they use; each suite stages the file,
# then reads _initterm's row, the call table and its own files. The table
# of the HP's copy is made with the per-program rows file (its grant
# list); the changed copy's table without it, and the changed-copy suite
# reads the HP's table first, for the grant it must be refused.
print('\ntest-x64h')
check('test-x64h is in test:', 'test-x64h' in wired)
check('test-x64h reads the three base files, the three vocabularies\' suites, the '
      'page, the models, then seven suites: the table, the two functions, the changed '
      'copy, the library image based at 180000000, the page on for good, the whole run, '
      'the whole run against the reference bytes',
      [os.path.basename(f) for f in _var('X64H_FTH')] ==
      ['x64.fth', 'xl-block64.fth', 'xl-win64.fth', 'sha256.fth', 'rtc.fth',
       'machine.fth', 'xl-teb64.fth', 'xl-host64.fth', 'x64-hostimg.fth', 'xl-iterm64.fth', 'xc-host64.fth', 'xl-host64-check.fth',
       'xl-host64-cases.fth',
       'x64-hostfnimg.fth', 'xl-iterm64.fth', 'xc-host64.fth', 'xl-host64-check.fth',
       'x64-host-prog.fth', 'xl-hostfn64-cases.fth',
       'x64-hostximg.fth', 'xl-iterm64.fth', 'xc-host64.fth', 'xl-hostx64-mid.fth',
       'xc-hostx64.fth', 'xl-hostx64-cases.fth',
       'x64-ordimg.fth', 'xc-dll180.fth', 'xl-ord64-cases.fth',
       'xl-tebon64-cases.fth',
       'x64-hostrunimg.fth', 'xl-iterm64.fth', 'xc-host64.fth', 'xl-host64-check.fth',
       'xl-ovl64.fth', 'x64-host-units.fth', 'xl-hostrun64-cases.fth',
       'x64-hostrefimg.fth', 'x64-hostref.fth', 'xl-iterm64.fth', 'xc-host64.fth',
       'xl-host64-check.fth', 'xl-ovl64.fth', 'x64-host-units.fth',
       'xl-hostref64-cases.fth'],
      ' '.join(os.path.basename(f) for f in _var('X64H_FTH')))
# R7a a, R11: SHA256, RTC and MACHINE are read in only where asked for. A
# PRELOAD line is the whole image's, so their suites are test-x64h's, and
# test-forth's image, whose suites' ROOM lines would move, holds none.
check('test-forth\'s image holds none of the three vocabularies\' suites',
      not {'sha256.fth', 'rtc.fth', 'machine.fth'}
      & {os.path.basename(f) for f in _var('TEST_FTH')},
      ' '.join(os.path.basename(f) for f in _var('TEST_FTH')))
_hrec = ' '.join(_prereqs(rules, 'build/xc-host64.fth')[1])
_xrec = ' '.join(_prereqs(rules, 'build/xc-hostx64.fth')[1])
check('the HP copy\'s table is made with the per-program rows file; the changed '
      'copy\'s from build/hostx.exe, without it',
      'xl-host64-rows.txt' in _hrec and 'hp_19045_hostname/HOSTNAME.EXE' in _hrec
      and '$(BUILD)/hostx.exe' in _xrec and 'xl-host64-rows.txt' not in _xrec,
      (_hrec + ' | ' + _xrec)[-300:])
# 69e, T2 (owner ruling V6a): the fourth suite's image is our own, a
# library based at 180000000 (tools/translator/tests/dll180.asm), staged
# as the others are; its table is made from that image with the shared
# rows alone.
_dpre, _drec = _prereqs(rules, 'build/x64dll180.exe')
_opre, _orec = _prereqs(rules, 'build/x64-ordimg.fth')
check('the library image is assembled from our own dll180.asm and staged for XL-ORD64',
      any(p.endswith('tools/translator/tests/dll180.asm') for p in _dpre)
      and '$(NASM)' in ' '.join(_drec)
      and 'build/x64dll180.exe' in _opre and 'XL-ORD64' in ' '.join(_orec),
      (' '.join(_dpre) + ' | ' + ' '.join(_orec))[-300:])
_lrec = ' '.join(_prereqs(rules, 'build/xc-dll180.fth')[1])
check('its table is made from build/x64dll180.exe, the shared rows alone',
      '$(BUILD)/x64dll180.exe' in _lrec and 'xl-win64-rows.txt' in _lrec
      and 'xl-host64-rows.txt' not in _lrec, _lrec[-300:])
# 69e, A (owner rulings V1, V2): the whole run's suite stages the HP's
# copy again; its units file opens with the overlay on (the whole program
# does not fit the dictionary) and holds -t units64 of the entry and the
# three functions reached only by pointer.
_rpre, _rrec = _prereqs(rules, 'build/x64-hostrunimg.fth')
_upre, _urec = _prereqs(rules, 'build/x64-host-units.fth')
_utxt = ' '.join(_urec)
check('the whole run\'s suite stages the HP\'s HOSTNAME.EXE as XL-HOSTRUN64',
      'hp_19045_hostname/HOSTNAME.EXE' in ' '.join(_rrec)
      and 'XL-HOSTRUN64' in ' '.join(_rrec), ' '.join(_rrec)[-300:])
# 69f (owner rulings X4c, Y5, Y6): the seventh suite stages the same copy
# under its own name; the reference bytes come from the private
# tests/forth/hostname-ref.txt, written out as HREF and HREF-N.
_fpre, _frec = _prereqs(rules, 'build/x64-hostrefimg.fth')
_bpre, _brec = _prereqs(rules, 'build/x64-hostref.fth')
check('the reference suite stages the same copy as XL-HOSTREF64; its reference '
      'bytes are made from the private tests/forth/hostname-ref.txt as HREF, HREF-N',
      'hp_19045_hostname/HOSTNAME.EXE' in ' '.join(_frec)
      and 'XL-HOSTREF64' in ' '.join(_frec)
      and any(p.endswith('tests/forth/hostname-ref.txt') for p in _bpre)
      and 'CREATE HREF' in ' '.join(_brec) and 'HREF-N' in ' '.join(_brec),
      (' '.join(_frec) + ' | ' + ' '.join(_bpre) + ' | ' + ' '.join(_brec))[-300:])
check('its units file turns the overlay on, then -t units64 of the HP\'s copy at '
      'the entry and the three table targets (X64_HOST_UNITS)',
      'RAM-USABLE OV-ON' in _utxt and '-t units64' in _utxt
      and 'hp_19045_hostname/HOSTNAME.EXE' in _utxt
      and _utxt.index('RAM-USABLE OV-ON') < _utxt.index('-t units64')
      and _var('X64_HOST_UNITS') ==
      ['0x140001C10,0x140001910,0x140001CB0,0x1400019F0'], _utxt[-300:])
_trec = ' '.join(_prereqs(rules, 'test-x64h')[1])
check('test-x64h starts the launcher once, on its own image, expected file and port',
      _trec.count('tests/forth_launch.py') == 1 and '$(TEST_X64H_IMG)' in _trec
      and 'x64h-expected.txt' in _trec and '$(TEST_PORT_BASE)+146' in _trec,
      _trec[-300:])
# 69e, F (owner ruling V7): the launcher compares the serial line's bytes
# between the whole run's two markers with the private file's nine bytes.
check('test-x64h\'s launcher line compares the raw bytes between PROGRAM-OUT-BEGIN and '
      'PROGRAM-OUT-END with hostrun64-out.bin',
      '--raw PROGRAM-OUT-BEGIN PROGRAM-OUT-END $(PRIVATE_REPO)/tests/forth/hostrun64-out.bin'
      in _trec, _trec[-300:])

# test-pubvocab (private TASK_X64_FIRST_LEAF 69d, owner ruling S1): the
# suites of the public vocabularies SHA256, RTC and MACHINE in an image of
# their own that a public clone builds and runs: no private file, no
# private repo. (test-x64h reads the same three files; they cost its
# suites no room.)
print('\ntest-pubvocab')
check('test-pubvocab is in test:', 'test-pubvocab' in wired)
check('test-pubvocab\'s image holds the runner and the three vocabularies\' suites',
      _var('TEST_PUBVOCAB_FTH') ==
      ['tests/forth/runner.fth', 'tests/forth/sha256.fth', 'tests/forth/rtc.fth',
       'tests/forth/machine.fth'], ' '.join(_var('TEST_PUBVOCAB_FTH')))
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

print(f'\nPassed: {passed}/{passed + failed}')
if STAMP_EVIDENCE:
    print('Stamp evidence (the stamp check failed; build/wiring-stamps):')
    print('\n'.join(STAMP_EVIDENCE))
sys.exit(0 if failed == 0 else 1)
