#!/usr/bin/env python3
"""Doc drift gate — documents someone TYPES FROM must match the artifact.

DRAFT 2026-08-19. Two gates, both born from real defects:

  Gate A (grub.cfg transcription).  On 2026-08-19 a correction to
  docs/TASK_INSTALL_BOOT_ENTRY.md replaced a stale chainload menuentry
  with a HAND-RETYPED copy of the shipped one that differed in three
  ways -- missing `insmod regexp`, `sleep 10` vs `sleep 5`, and most
  seriously an INVERTED guard: `if [ -z "$found" ]; then echo...; fi`
  followed by an UNCONDITIONAL `chainloader +1`, where the shipped entry
  chainloads only inside the found-branch.  The shipped form fails
  closed on a miss; the retyped form prints the error and then chainloads
  whatever `root` happens to be.  tests/test_grub_cfg.py already gates
  "chainloader only inside found-guard" -- on the GENERATED file.  Nothing
  gated the copy in the doc.

  Gate B (runbook typed sequence).  Finding F1: RUNBOOK-G6.md's section
  3e -- the operator's literal keystrokes -- had drifted from the green
  harness in stack discipline and word order.  Every other typed block
  in that runbook cites its source line range; that convention is only a
  defense if something checks it.

Design rules, following the project's existing gate idiom:

  * FAIL CLOSED on ambiguity.  Zero matches is a failure, not a pass --
    the same rule gen-grub-cfg.py's install.fth scan uses (fatal on 0
    hits AND on >1 hits).  A gate that silently finds nothing to check
    reads as green forever.
  * ATTRIBUTE, don't just detect.  Each failure names which store
    disagreed with which authority.
  * ANCHOR EXPLICITLY.  Gate B needs two marker comments added to
    tests/test_g6_chain.py (see RUNBOOK_3E_BEGIN/END below).  A
    heuristic that guesses the region would eventually guess wrong and
    compare the runbook against the wrong lines -- worse than no gate.

Run: python3 tests/test_doc_drift.py    (prints the standard Passed: n/n)
"""

import hashlib
import os
import re
import subprocess
import sys

import run_mode

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))

PASS = 0
FAIL = 0


def check(name, ok, detail=''):
    global PASS, FAIL
    if ok:
        PASS += 1
        print(f'  PASS: {name}')
    else:
        FAIL += 1
        print(f'  FAIL: {name}' + (f' -- {detail}' if detail else ''))


def read(rel):
    with open(os.path.join(ROOT, rel), encoding='utf-8') as f:
        return f.read()


# ===================================================================
# Gate A -- no doc may carry an unmarked copy of the chainload entry
# ===================================================================
#
# Marker convention, required on every doc copy:
#
#   SHIPPED-VERBATIM  -> the block MUST be byte-equal (after unquoting
#                        and whitespace normalisation) to the menuentry
#                        in tools/pxe/grub.cfg
#   SUPERSEDED        -> the block MUST NOT be equal; it is preserved
#                        history and a marker that has become true is a
#                        marker that is now lying
#
# A block with neither marker fails.  That is the point: the failure
# mode being gated is someone pasting a menuentry into prose without
# saying which kind it is.

GRUB_CFG = 'tools/pxe/grub.cfg'
# Two of the four are private docs, scanned from the private repo's
# tracked copies (private TASK_PUBLIC_CLONE_SUITE D2); in public mode their
# 10 checks, gate A's and DD0 are not run (run_mode's line names 12).
PUBLIC_DOCS = [
    'tools/pxe/RUNBOOK-G6.md',
    'README.md',
]
PRIVATE_DOCS = [
    'docs/TASK_INSTALL_BOOT_ENTRY.md',
    'docs/specs/2026-08-05-g6-chain-design.md',
]
MODE = run_mode.resolve(ROOT, private=PRIVATE_DOCS)
DOCS_TO_SCAN = [(rel, os.path.join(ROOT, rel)) for rel in PUBLIC_DOCS]
if MODE.private:
    DOCS_TO_SCAN += [(rel, os.path.join(MODE.repo, rel)) for rel in PRIVATE_DOCS]
TOTAL = 75 if MODE.private else 61
PRIVATE_CHECKS = 14

MENUENTRY_RE = re.compile(
    r'menuentry\s+"ForthOS \(installed to disk\)"\s*\{.*?\n[>\s~]*\}',
    re.DOTALL)


def normalise(block):
    """Strip markdown quoting and collapse whitespace, so a block
    indented into a blockquote still compares equal to the artifact."""
    out = []
    for line in block.splitlines():
        line = re.sub(r'^\s*>\s?', '', line)      # blockquote prefix
        line = line.replace('~~', '')             # strikethrough
        line = ' '.join(line.split())             # collapse runs
        if line:
            out.append(line)
    return '\n'.join(out)


def tracked(repo, path):
    """path is a file git tracks in repo (inside it, ls-files lists it)."""
    rel = os.path.relpath(path, repo)
    if rel.startswith('..'):
        return False
    return subprocess.run(['git', '-C', repo, 'ls-files', '--error-unmatch', '--', rel],
                          stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL).returncode == 0


def gate_a():
    print('Gate A: chainload menuentry copies in prose')
    cfg = read(GRUB_CFG)
    shipped = MENUENTRY_RE.search(cfg)
    if not shipped:
        check('authority: menuentry found in tools/pxe/grub.cfg', False,
              'regenerate with `make grub-net` or fix this gate')
        return
    check('authority: menuentry found in tools/pxe/grub.cfg', True)
    shipped_n = normalise(shipped.group(0))

    total = 0
    for rel, path in DOCS_TO_SCAN:
        if not os.path.exists(path):
            # Tier/gitignore reality: some of these live only in the
            # private tree.  Absent is fine; SILENTLY absent is not.
            print(f'  note: {rel} not present in this checkout (tier)')
            continue
        text = open(path, encoding='utf-8').read()
        for m in MENUENTRY_RE.finditer(text):
            total += 1
            block = m.group(0)
            # Look back up to 6 lines for the marker.
            head = text[:m.start()].splitlines()[-6:]
            context = '\n'.join(head)
            verbatim = 'SHIPPED-VERBATIM' in context
            superseded = 'SUPERSEDED' in context
            where = f'{rel}:{text[:m.start()].count(chr(10)) + 1}'

            check(f'{where} carries exactly one marker',
                  verbatim ^ superseded,
                  'need SHIPPED-VERBATIM or SUPERSEDED (not both, not '
                  'neither) within 6 lines above the block')
            if verbatim:
                check(f'{where} SHIPPED-VERBATIM matches grub.cfg',
                      normalise(block) == shipped_n,
                      'doc copy differs from the generated artifact')
            elif superseded:
                check(f'{where} SUPERSEDED really differs',
                      normalise(block) != shipped_n,
                      'marked superseded but identical to shipped -- '
                      'the marker is now false')

    # Fail closed: finding nothing means the regex rotted, not that
    # every doc is clean.  The blocks are in the private docs, so in
    # public mode this check is one of the 12 not run.
    if MODE.private:
        check('gate A found at least one doc copy to check', total > 0,
              'zero menuentry blocks found in any scanned doc -- the '
              'MENUENTRY_RE or DOCS_TO_SCAN list has gone stale')

    # DD0 (private TASK_PUBLIC_CLONE_SUITE D2): a scanned doc this repo
    # does not track must be the private repo's tracked copy, never an
    # untracked file on this disk (two were, with the 08-19 corrections
    # in neither repo until 2026-11-01).
    if MODE.private:
        stray = [path for _, path in DOCS_TO_SCAN
                 if not tracked(ROOT, path) and not tracked(MODE.repo, path)]
        check('DD0 each scanned doc not tracked here is the private repo\'s tracked copy',
              not stray, f'scanned, tracked in neither repo: {stray}')

    # Counting assertion: a block matcher that swallows two entries as
    # one match passes all marker checks but silently drops coverage.
    # Count raw declarations independently of the block matcher.
    DECL_RE = re.compile(
        r'menuentry\s+"ForthOS \(installed to disk\)"')
    for rel, path in DOCS_TO_SCAN:
        if not os.path.exists(path):
            continue
        text = open(path, encoding='utf-8').read()
        declared = len(DECL_RE.findall(text))
        matched = len(MENUENTRY_RE.findall(text))
        if declared > 0:
            check(f'{rel}: every menuentry block terminated',
                  declared == matched,
                  f'{declared} declared vs {matched} matched -- a block '
                  'ran past its closing brace and swallowed the next')


# ===================================================================
# Gate B -- RUNBOOK-G6.md 3e must equal what the harness types
# ===================================================================
#
# REQUIRES two marker comments in tests/test_g6_chain.py bracketing the
# stage-2 install sequence:
#
#     # --8<-- RUNBOOK-3E-BEGIN
#     ...expect(...)/send(...) calls...
#     # --8<-- RUNBOOK-3E-END
#
# Add them at the flag-checked LBA 0 probe and after the DEPTH check.

HARNESS = 'tests/test_g6_chain.py'
RUNBOOK = 'tools/pxe/RUNBOOK-G6.md'

BEGIN = '# --8<-- RUNBOOK-3E-BEGIN'
END = '# --8<-- RUNBOOK-3E-END'
BEGIN_3A = '# --8<-- RUNBOOK-3A-BEGIN'
END_3A = '# --8<-- RUNBOOK-3A-END'

# expect(name, expr, want, ...) -> expr is the typed expression.
EXPECT_RE = re.compile(r"expect\(\s*'[^']*'\s*,\s*'([^']*)'")
# val('expr') -> wraps as 'DECIMAL expr .', so the typed expression
# is the argument; it appears on the stack as a consumed value.
VAL_RE = re.compile(r"val\(\s*'([^']*)'")
# send('CMD', wait) -> typed verbatim, no trailing '.'
SEND_RE = re.compile(r"send\(\s*'([^']*)'")
# send(f'CMD {a} ...', wait) -> typed verbatim with Python-derived
# fields.  Gate B (3e) deliberately EXCLUDES f-sends (the ESP pokes
# are fixture-derived and the runbook derives them differently);
# gate B-3a must PARSE them, because its one f-send -- the catalog
# range THRU -- is exactly the line being gated.  The counting
# backstop forces this: an unparsed f-send is a raw-count mismatch.
FSEND_RE = re.compile(r"send\(\s*f'([^']*)'")


# Independent call-site counter for the gate B counting backstop.
# Must NOT share machinery with the per-line parser — the whole point
# is to catch cases where the joiner or per-line parse drops a call.
# Counts expect/val/send — the three forms that produce typed Forth.
# Does NOT count fatal/print/close_ch/qemu_kill — those are harness
# scaffolding the operator never types.
CALL_SITE_RE = re.compile(r'\b(?:expect|val|send)\(')


def harness_sequence(begin=BEGIN, end=END, fstrings=False):
    text = read(HARNESS)
    if begin not in text or end not in text:
        return None
    region = text.split(begin, 1)[1].split(end, 1)[0]

    # Count raw call sites BEFORE any joining or parsing, so the
    # counting assertion is independent of the joiner.
    raw_call_count = len(CALL_SITE_RE.findall(region))

    # Join continuation lines: Python calls can span multiple lines.
    # Collapse lines that start with whitespace (continuation) into
    # the preceding line so the regex sees the full call.
    raw_lines = region.splitlines()
    joined = []
    for line in raw_lines:
        if joined and line and line[0] in ' \t' and not line.lstrip().startswith('#'):
            joined[-1] += ' ' + line.strip()
        else:
            joined.append(line)
    seq = []
    for line in joined:
        # Lines with '# runbook-exempt:' are harness scaffolding the
        # operator never types (liveness probes, Python-side extractions).
        # The reason after the colon is mandatory — a bare exempt is a
        # gate someone turned off without saying why.
        if '# runbook-exempt:' in line:
            reason = line.split('# runbook-exempt:', 1)[1].strip()
            check('exemption states a reason', bool(reason),
                  f'bare exemption on: {line.strip()[:70]}')
            n = len(CALL_SITE_RE.findall(line))
            check('exempt line carries exactly one call', n == 1,
                  f'{n} call sites on one exempt line -- split them')
            raw_call_count -= n
            continue
        m = EXPECT_RE.search(line)
        if m:
            seq.append(('expr', m.group(1).strip()))
            continue
        m = VAL_RE.search(line)
        if m:
            # val() sends 'DECIMAL <expr> .' — same as a consumed expr
            seq.append(('expr', m.group(1).strip()))
            continue
        if fstrings:
            m = FSEND_RE.search(line)
            if m:
                seq.append(('bare', m.group(1).strip()))
                continue
        m = SEND_RE.search(line)
        if m and not m.group(1).startswith(':'):
            # f-strings (ESP pokes) and colon definitions are excluded
            # unless fstrings=True: in 3e they are fixture-derived; in
            # 3a the f-send IS the gated line.  Colon definitions are
            # helper defs either way.
            seq.append(('bare', m.group(1).strip()))
    return seq, raw_call_count


def runbook_sequence():
    text = read(RUNBOOK)
    m = re.search(r'^### 3e\..*?^```forth\n(.*?)^```',
                  text, re.DOTALL | re.MULTILINE)
    if not m:
        return None
    seq = []
    for line in m.group(1).splitlines():
        line = re.sub(r'\\.*$', '', line).strip()   # drop \ comments
        # Standalone DECIMAL KEPT as of 2026-08-23. The skip was
        # 3e-specific -- the 3a parser keeps every non-empty line,
        # and gate B-3a has been green comparing 3a's two DECIMAL
        # tokens all along -- so the two parsers were silently
        # divergent, and 3e's opening DECIMAL (a typed operator
        # step) was invisible to the gate protecting typed steps.
        # This ends the inconsistency; the harness types both 3e
        # DECIMALs non-exempt so the sides stay symmetric.
        if not line:
            continue
        if line.endswith(' .'):
            seq.append(('expr', line[:-2].strip()))
        else:
            seq.append(('bare', line))
    return seq


def gate_b():
    print('Gate B: RUNBOOK-G6.md 3e vs the green harness')
    result = harness_sequence()
    rs = runbook_sequence()

    if result is None:
        check('harness carries RUNBOOK-3E markers', False,
              f'add {BEGIN} / {END} around the stage-2 install calls in '
              f'{HARNESS}')
        return
    hs, raw_call_count = result
    check('harness carries RUNBOOK-3E markers', True)

    if rs is None:
        check('runbook 3e forth block located', False,
              'no ```forth block under "### 3e." -- section renamed?')
        return
    check('runbook 3e forth block located', True)

    check('gate B has a non-empty sequence to compare',
          len(hs) > 0 and len(rs) > 0, f'harness={len(hs)} runbook={len(rs)}')

    # Counting backstop: the continuation-line joiner and per-line
    # parser can silently drop calls (two calls glued onto one line,
    # unrecognised call form).  Count raw call sites independently.
    check('gate B parsed every call in the region',
          raw_call_count == len(hs),
          f'{raw_call_count} call sites vs {len(hs)} parsed -- the '
          'continuation joiner collapsed two calls onto one line, or '
          'a call form is unrecognised')

    # Compare pairwise so the FIRST divergence is named, rather than
    # dumping two lists and making a human diff them at 1am.
    for i in range(max(len(hs), len(rs))):
        h = hs[i] if i < len(hs) else None
        r = rs[i] if i < len(rs) else None
        if h == r:
            continue
        check(f'step {i + 1} agrees', False,
              f'harness={h!r} runbook={r!r}')
        return
    check(f'all {len(rs)} typed steps agree, in order', True)

    # The specific F1 invariants, asserted by name so a regression is
    # attributable rather than just "step 9 differs".
    words = [e for _, e in rs]
    try:
        i_arm = next(i for i, w in enumerate(words) if w == 'GPT-ARM')
        i_moe = next(i for i, w in enumerate(words)
                     if w.startswith('MAKE-OWN-ENT'))
        check('F1: GPT-ARM precedes MAKE-OWN-ENT', i_arm < i_moe,
              'the old order hands GPT-ARM\'s flag to ADD-PARTITION '
              'as its entry pointer')
    except StopIteration:
        check('F1: both GPT-ARM and MAKE-OWN-ENT present', False)

    check('F1: MAKE-OWN-ENT probes a COPY of its flag',
          any(w.startswith('MAKE-OWN-ENT') and 'DUP 0= 0=' in w
              for w in words),
          'bare "MAKE-OWN-ENT ." consumes the entry address')

    check('F1: no bare -1 sanity line',
          not any(w.strip() == '-1' for w in words),
          'prints a literal and proves nothing; ADD-BOOT-ENTRY . belongs '
          'in that slot')


# ===================================================================
# Gate B-3a -- RUNBOOK-G6.md 3a must equal what the harness types
# ===================================================================
#
# Born 2026-08-20, the day the THRU-before-AHCI-INIT mechanism was
# confirmed as BASE stickiness: 3a became the second typed block with
# a cited source, its first line grew a load-bearing DECIMAL, and
# nothing gated it.  A marker that promises a gate with no gate behind
# it is FREE-SLOT's shape (comments asserting callers it didn't have),
# so the 3A markers and this gate land in the same commit.
#
# NOT a copy of gate B: the harness sends 'DECIMAL 575 653 THRU' with
# session-derived numbers; the runbook necessarily writes
# 'DECIMAL <first> <last> THRU' because the numbers come off the desk
# generator against THAT session's blocks.img.  A literal compare
# fails on a correct doc.  Normalisation rule: collapse ONLY tokens
# that are f-string fields ({a}), doc placeholders (<first>), or bare
# integers to '#'.  Word tokens still compare exactly -- the rule must
# not be able to bless 'USING AHCI' vs 'USING INSTALL'.

PLACEHOLDER_RE = re.compile(r'\{[^}]*\}|<[^>]*>|^\d+$')


def norm_3a(typed):
    return ' '.join('#' if PLACEHOLDER_RE.fullmatch(t) else t
                    for t in typed.split())


def runbook_3a_sequence():
    text = read(RUNBOOK)
    m = re.search(r'^### 3a\..*?^```forth\n(.*?)^```',
                  text, re.DOTALL | re.MULTILINE)
    if not m:
        return None
    seq = []
    for line in m.group(1).splitlines():
        line = re.sub(r'\\.*$', '', line).strip()   # drop \ comments
        # A standalone or leading DECIMAL is KEPT: the DECIMAL is
        # payload this gate exists to protect. (The 3e parser
        # dropped bare DECIMAL until 2026-08-23; both now agree.)
        if not line:
            continue
        seq.append(('bare', line))
    return seq


def gate_b_3a():
    print('Gate B-3a: RUNBOOK-G6.md 3a vs the green harness')
    result = harness_sequence(BEGIN_3A, END_3A, fstrings=True)
    rs = runbook_3a_sequence()

    if result is None:
        check('harness carries RUNBOOK-3A markers', False,
              f'add {BEGIN_3A} / {END_3A} around the load-and-init '
              f'sends in {HARNESS}')
        return
    hs, raw_call_count = result
    check('harness carries RUNBOOK-3A markers', True)

    if rs is None:
        check('runbook 3a forth block located', False,
              'no ```forth block under "### 3a." -- section renamed?')
        return
    check('runbook 3a forth block located', True)

    check('gate B-3a has a non-empty sequence to compare',
          len(hs) > 0 and len(rs) > 0,
          f'harness={len(hs)} runbook={len(rs)}')

    check('gate B-3a parsed every call in the region',
          raw_call_count == len(hs),
          f'{raw_call_count} call sites vs {len(hs)} parsed -- the '
          'continuation joiner collapsed two calls onto one line, or '
          'a call form is unrecognised')

    hn = [(k, norm_3a(e)) for k, e in hs]
    rn = [(k, norm_3a(e)) for k, e in rs]
    for i in range(max(len(hn), len(rn))):
        h = hn[i] if i < len(hn) else None
        r = rn[i] if i < len(rn) else None
        if h == r:
            continue
        check(f'step {i + 1} agrees', False,
              f'harness={h!r} runbook={r!r}')
        return
    check(f'all {len(rn)} typed steps agree, in order', True)

    # The specific invariants, asserted by name so a regression is
    # attributable rather than just "step N differs".
    words = [e for _, e in rn]
    # Every THRU, not the first line: since 2026-11-11 (private
    # TASK_KERNEL_PAD_HEADROOM) the first line is SURVEYOR's
    # LOAD-VOCAB, which types no block number; the invariant is about
    # typed block numbers, so it holds for each THRU line.
    thrus = [w for w in words if w.endswith(' THRU')]
    check('BASE: every typed THRU line is DECIMAL-prefixed',
          bool(thrus) and all(w.startswith('DECIMAL ') for w in thrus),
          'confirmed 2026-08-20: AHCI-INIT leaves BASE=16 and boot '
          'base on the GRUB-memdisk path is HEX; a bare range '
          f'misparses into the metacompiler TARGET blocks ({thrus})')
    try:
        i_thru = next(i for i, w in enumerate(words)
                      if w.endswith('THRU'))
        i_init = next(i for i, w in enumerate(words)
                      if w == 'AHCI-INIT')
        check('THRU precedes AHCI-INIT (order kept as typed)',
              i_thru < i_init,
              'ordering is retired as MECHANISM, kept as the typed '
              'sequence; the doc has no authority to differ from the '
              'harness')
    except StopIteration:
        check('both THRU and AHCI-INIT present', False)
    try:
        i_also = next(i for i, w in enumerate(words)
                      if w == 'ALSO SURVEYOR')
        i_using = next(i for i, w in enumerate(words)
                       if w == 'USING INSTALL')
        check('DOVOC trap: ALSO SURVEYOR precedes USING INSTALL',
              i_also < i_using,
              'USING replaces the top of the search order; an ALSO '
              'issued after it is lost')
    except StopIteration:
        check('both ALSO SURVEYOR and USING INSTALL present', False)


# ---------------------------------------------------------------------------
# Gate C -- the register's "Python reds" table must equal the *_RED_
# identifiers in tests/*.py (owner ruling 2026-09-28: one register, two
# readers; the C-suite union check in suite_census.py reads the other table)
# ---------------------------------------------------------------------------
REGISTER = 'docs/evidence/x64-open-register-2026-09-20.md'
RED_ID = re.compile(r'\b[a-z0-9]+_RED_[A-Za-z0-9_]+\b')


def gate_c():
    print('Gate C: register "Python reds" vs *_RED_ identifiers in tests/*.py')
    reg = read(REGISTER)
    m = re.search(r'^## Python reds \((\d+)\)\n(.*?)(?=^## )', reg, re.M | re.S)
    if not m:
        check('register has a "## Python reds (N)" section', False)
        return
    check('register has a "## Python reds (N)" section', True)
    stated = int(m.group(1))
    rows = [l for l in m.group(2).splitlines() if l.startswith('|')][2:]
    listed = set()
    for l in rows:
        cells = [c.strip() for c in l.strip().strip('|').split('|')]
        if len(cells) > 1 and cells[1].startswith('`') and cells[1].endswith('`'):
            listed.add(cells[1].strip('`'))
    check(f'heading count ({stated}) = rows ({len(rows)})', stated == len(rows))
    found = set()
    tests = os.path.join(ROOT, 'tests')
    for f in sorted(os.listdir(tests)):
        if f.endswith('.py') and f != os.path.basename(__file__):
            found |= set(RED_ID.findall(open(os.path.join(tests, f)).read()))
    print(f'  register lists {len(listed)}: {sorted(listed)}')
    print(f'  tests/*.py carry {len(found)}: {sorted(found)}')
    check('every register row names a red a test carries',
          listed <= found, f'register only: {sorted(listed - found)}')
    check('every red a test carries is in the register',
          found <= listed, f'tests only: {sorted(found - listed)}')


# ---------------------------------------------------------------------------
# Gate D -- the Forth-83 quick reference (docs/forth83_quick_reference.html)
# against its two authorities: forth.asm's dictionary for what the kernel
# has, and Forth-83 itself for each word's word set (private
# TASK_QUICKREF_FIX). The page listed 16 absent words as available and
# called W@ and W! Forth-83 words. FORTH83.TXT is the standard's text,
# copied unchanged (its notice forbids unmarked changes), so a copy that
# is absent or differs from FORTH83_SHA fails D4.
# ---------------------------------------------------------------------------
QUICKREF = 'docs/forth83_quick_reference.html'
KERNEL_ASM = 'src/kernel/forth.asm'
FORTH83 = 'docs/references/FORTH83.TXT'
FORTH83_SHA = 'f51c38c81ef1461f57d5987db6f2a18f0bef0eca776b27fe17271acf9bc13629'
# NASM quotes a name with " ' or `; names holding a " use ' (S" ." ABORT").
DEF_NAME = re.compile(r'^\s*DEF(?:CODE|WORD|VAR|CONST)\s+(?:"([^"]*)"|\'([^\']*)\'|`([^`]*)`)', re.M)
LAYER_LABELS = {'Nucleus', 'Device', 'Interpreter', 'Compiler', 'layer', 'none'}
# Precedence: a word in two places takes the first (WORDS is App. B's,
# not App. C's proposal).
TIER_NAMES = [('R', 'Required, 12'), ('D', 'Double Number Extension, 13'),
              ('A', 'Assembler Extension, 14'), ('S', 'System Extension, 15'),
              ('C', 'Controlled Reference, 16'), ('U', 'Uncontrolled Reference, App. B'),
              ('X', 'Experimental proposal, App. C')]


def forth83_tiers(text):
    """{code: set of names}, read from the standard's own sections: the
    layer lists of 12.1-15.1, the glossary entries of 16, App. B, App. C."""
    lines = text.split('\n')

    def span(begin, end):
        i = next(n for n, ln in enumerate(lines) if begin in ln and '....' not in ln)
        j = next((n for n in range(i + 1, len(lines)) if end and end in lines[n]), len(lines))
        return lines[i + 1:j]

    def layers(begin, end):
        names = set()
        for ln in span(begin, end):
            if ln.startswith(' ' * 11):
                names |= {w for w in ln.split() if not w.isdigit() and w not in LAYER_LABELS}
        return names

    def glossary(begin, end):
        names = set()
        for ln in span(begin, end):
            m = re.match(r'^      (\S+) {2,}\S', ln)
            name = m.group(1) if m else ''
            # not a section number, a page number or a wrapped prose line
            if name and not re.match(r'^(\d+\.)+\d*$|^[A-E]\.$|^\d+$', name) \
                    and not re.search('[a-z]', name):
                names.add(name)
        return names

    return {
        'R': layers('12.1 The Required Word Set Layers', '12.2 '),
        'D': layers('13.1 The Double Number Extension Word Set Layers', '13.2 '),
        'A': layers('14.1 The Assembler Extension Word Set Layers', '14.2 '),
        'S': layers('15.1 The System Extension Word Set Layers', '15.2 '),
        'C': glossary('16.  CONTROLLED REFERENCE WORDS', 'APPENDIX A.'),
        'U': glossary('APPENDIX B.  UNCONTROLLED REFERENCE WORDS', 'APPENDIX C.'),
        'X': glossary('APPENDIX C.  EXPERIMENTAL PROPOSALS', None),
    }


def gate_d():
    print('Gate D: the Forth-83 quick reference')
    for rel in (QUICKREF, KERNEL_ASM, FORTH83):
        p = os.path.join(ROOT, rel)
        h = hashlib.sha256(open(p, 'rb').read()).hexdigest() if os.path.exists(p) else 'ABSENT'
        print(f'  input sha256 {h}  {rel}')
    page = read(QUICKREF)
    kernel = {''.join(m) for m in DEF_NAME.findall(read(KERNEL_ASM))}
    cats = re.findall(r"\{ name:'([^']+)', words:\[(.*?)\] \}", page)
    pills = [w for _, ws in cats for w in re.findall(r"'([^']*)'", ws)]
    m_missing = re.search(r'const MISSING = \[(.*?)\];', page)
    m_tier = re.search(r'const TIER = \{(.*?)\};', page, re.S)
    missing = set(re.findall(r"'([^']*)'", m_missing.group(1))) if m_missing else set()
    tier = dict(re.findall(r"'([^']*)'\s*:\s*'([A-Z])'", m_tier.group(1))) if m_tier else {}
    print(f'  {len(cats)} categories, {len(pills)} pills, kernel {len(kernel)} names')
    check('D1 the page carries CATS, MISSING and TIER',
          bool(pills) and m_missing is not None and m_tier is not None,
          f'CATS pills {len(pills)}, MISSING {m_missing is not None}, '
          f'TIER {m_tier is not None}')

    spaced = [w for w in pills if w != w.strip() or len(w.split()) != 1]
    check('D2 every pill is one word', not spaced, f'{len(spaced)}: {spaced}')

    words = [w.strip() for w in pills]
    absent = {w for w in words if w not in kernel}
    unmarked, wrong = sorted(absent - missing), sorted(missing - absent)
    check('D3 MISSING is exactly the words forth.asm does not define',
          not unmarked and not wrong,
          f'absent, unmarked {len(unmarked)}: {unmarked}; marked, defined '
          f'{len(wrong)}: {wrong}')

    p83 = os.path.join(ROOT, FORTH83)
    have = hashlib.sha256(open(p83, 'rb').read()).hexdigest() if os.path.exists(p83) else None
    if have != FORTH83_SHA:
        check('D4 each word tagged with its Forth-83 word set (N = not in Forth-83)', False,
              f'{FORTH83} absent' if have is None else f'{FORTH83} is not the original text: sha256 {have}')
    else:
        sets = forth83_tiers(open(p83, encoding='latin-1').read())
        bad = []
        for w in words:
            want = next((c for c, _ in TIER_NAMES if w in sets[c]), 'N')
            got = tier.get(w, 'R')
            if want != got:
                bad.append(f'{w} {got}->{want}')
        print(f'  Forth-83 sets: ' + ', '.join(f'{c} {len(sets[c])}' for c, _ in TIER_NAMES))
        check('D4 each word tagged with its Forth-83 word set (N = not in Forth-83)',
              not bad, f'{len(bad)}: {bad}')

    counts = re.findall(r'\b\d+-word\b', page)
    check('D5 no word count on the page', not counts, f'{len(counts)}: {counts}')


# ---------------------------------------------------------------------------
# Gate E -- RAM-USABLE's fixed rows (private TASK_X64_FIRST_LEAF 67, owner
# rulings U1, K2). forth.asm's fixed_rows copies, by hand, the [lo, hi) of
# every row docs/ARCHITECTURE.md's memory map lists from 1 MB to 0x3400000;
# RAM-USABLE checks each against the machine's map. A row added to one and
# not the other must fail here: E2 and E3 plant one on each side and must
# see the compare fail.
# The tags (E4, E5) are checked up to MAP_TOP, the top of the map's highest
# row: GFX-FB's back-buffer, 0x3400000 to 0x3BFFFFF, [placed] by gfx.fth
# (private TASK_VECTOR_GRAPHICS, owner ruling VG4). E6 holds that row to
# gfx.fth's own GFB-USUAL and GFB-MAX; E7 plants another size and must see
# E6's compare fail. fixed_rows stays the rows below ROWS_TOP: no fixed row
# lies above it.
# ---------------------------------------------------------------------------
ARCH_DOC = 'docs/ARCHITECTURE.md'
ROWS_LO, ROWS_TOP = 0x100000, 0x3400000
MAP_TOP = 0x3C00000
GFX_FTH = 'forth/dict/gfx.fth'
DOC_ROW = re.compile(r'^(0x[0-9A-Fa-f]+) - (0x[0-9A-Fa-f]+)\s', re.M)


ROW_TAG = re.compile(r'\[(fixed|placed)\]')


def doc_rows_tagged(text, top=ROWS_TOP):
    """([lo, hi), tag) of each map row from ROWS_LO to top (the doc's
    hi is the last byte); tag is 'fixed', 'placed' or None, the first
    [fixed] or [placed] on the row's own line (private FUTURE-TODO 59, G2)."""
    out = []
    for m in DOC_ROW.finditer(text):
        lo, hi = int(m.group(1), 16), int(m.group(2), 16) + 1
        if lo >= ROWS_LO and hi <= top:
            eol = text.find('\n', m.end())
            t = ROW_TAG.search(text, m.end(), eol if eol >= 0 else len(text))
            out.append(((lo, hi), t.group(1) if t else None))
    return sorted(out)


def doc_rows(text):
    """[lo, hi) of each map row tagged [fixed] from ROWS_LO to ROWS_TOP:
    RAM-USABLE checks those; [placed] rows are given by REGION."""
    return [r for r, t in doc_rows_tagged(text) if t == 'fixed']


def asm_rows(text):
    """[lo, hi) pairs between fixed_rows: and fixed_rows_end:, or None."""
    m = re.search(r'^fixed_rows:\n(.*?)^fixed_rows_end:', text, re.M | re.S)
    if not m:
        return None
    return sorted((int(a, 16), int(b, 16)) for a, b in
                  re.findall(r'^\s*dd\s+(0x[0-9A-Fa-f]+),\s*(0x[0-9A-Fa-f]+)\s*$', m.group(1), re.M))


def gfx_row(fth):
    """[lo, hi) gfx.fth asks REGION for: GFB-USUAL and GFB-MAX, both hex
    constants; None when either is not found."""
    c = dict((n, int(v, 16)) for v, n in
             re.findall(r'^([0-9A-Fa-f]+) CONSTANT (GFB-USUAL|GFB-MAX)\s*$', fth, re.M))
    if len(c) != 2:
        return None
    return (c['GFB-USUAL'], c['GFB-USUAL'] + c['GFB-MAX'])


def gfx_row_agrees(doc, fth):
    """True when the map has gfx.fth's row, tagged [placed], and it is the
    map's highest row, ending at MAP_TOP."""
    want = gfx_row(fth)
    rows = doc_rows_tagged(doc, MAP_TOP)
    return (want is not None and (want, 'placed') in rows
            and want[1] == MAP_TOP and max(r for r, _ in rows) == want), want


def rows_agree(doc, asm):
    d, a = doc_rows(doc), asm_rows(asm)
    return a is not None and len(d) > 0 and d == a, d, a


def gate_e():
    print('Gate E: RAM-USABLE fixed_rows (forth.asm) vs ARCHITECTURE.md [fixed] rows, 1 MB to 0x3400000')
    doc, asm = read(ARCH_DOC), read(KERNEL_ASM)
    ok, d, a = rows_agree(doc, asm)
    fmt = lambda rs: ' '.join(f'{lo:X}-{hi:X}' for lo, hi in rs) if rs is not None else 'no fixed_rows'
    print(f'  doc {len(d)}: {fmt(d)}')
    print(f'  asm {len(a) if a is not None else 0}: {fmt(a)}')
    check('E1 fixed_rows holds exactly the [fixed] map rows from 1 MB to 0x3400000', ok,
          f'doc only {sorted(set(d) - set(a or []))}; asm only {sorted(set(a or []) - set(d))}')
    planted_doc = doc.replace('\n0x1000000 - ', '\n0x22C000 - 0x22FFFF    16 KB       [fixed] planted\n0x1000000 - ', 1)
    check('E2 planted: a row added to ARCHITECTURE.md only fails the compare',
          planted_doc != doc and not rows_agree(planted_doc, asm)[0])
    planted_asm = asm.replace('\nfixed_rows_end:', '\n    dd 0x0022C000, 0x00230000\nfixed_rows_end:', 1)
    check('E3 planted: a row added to fixed_rows only fails the compare',
          planted_asm != asm and not rows_agree(doc, planted_asm)[0])
    untagged = lambda text: [f'{lo:X}-{hi:X}' for (lo, hi), t in doc_rows_tagged(text, MAP_TOP) if t is None]
    u = untagged(doc)
    check('E4 every map row from 1 MB to 0x3C00000 is tagged [fixed] or [placed]', not u,
          f'untagged: {u}')
    planted_u = doc.replace('\n0x1000000 - ', '\n0x22C000 - 0x22FFFF    16 KB       planted\n0x1000000 - ', 1)
    check('E5 planted: an untagged row fails E4', planted_u != doc and len(untagged(planted_u)) > len(u))
    fth = read(GFX_FTH)
    ok6, want = gfx_row_agrees(doc, fth)
    check("E6 the map's highest row is gfx.fth's GFB-USUAL and GFB-MAX, tagged [placed]", ok6,
          'gfx.fth asks for ' + (f'{want[0]:X}-{want[1]:X}' if want else 'nothing found'))
    planted_fth = fth.replace('\n800000 CONSTANT GFB-MAX', '\n400000 CONSTANT GFB-MAX', 1)
    check('E7 planted: another GFB-MAX in gfx.fth fails E6',
          planted_fth != fth and not gfx_row_agrees(doc, planted_fth)[0])


# Gate F (private FUTURE-TODO 59, owner ruling R1): the application region
# is placed (APP-BASE); the writer's files name each address APP-BASE +
# offset, never a literal inside the region's usual slot. Private: the
# files are the private repo's.
APP_LO, APP_HI = 0x2800000, 0x3400000
WRITER_GLOBS = ['forth/dict/urw-*.fth', 'forth/dict/urwriter.fth', 'tests/forth/urw-*.fth',
                'tests/forth/urwriter.fth']
# urw-samples.fth holds pixel sums (T-LINE's second result), not addresses;
# some fall in the range by value.
WRITER_SKIP = {'tests/forth/urw-samples.fth'}
# The one statement that places the region, the same in each of the
# writer's vocabularies that uses it (no vocabulary of theirs is loaded by
# all; REGION gives every later one the first one's base): its usual slot is
# the only literal allowed. It keeps BASE.
APP_PLACE = '2800000 C00000 S" APP-BASE" REGION'


def app_literals(text):
    """(line, token) of each number in [APP_LO, APP_HI), read in the base
    in force (HEX/DECIMAL, DECIMAL at the start); comments and strings
    skipped."""
    hits, base = [], 10
    for n, line in enumerate(text.split('\n'), 1):
        if APP_PLACE in line:
            continue
        toks, i = line.split(), 0
        while i < len(toks):
            t = toks[i]
            if t == '\\':
                break
            if t == '(' or t == '.(':
                while i < len(toks) and not toks[i].endswith(')'):
                    i += 1
            elif t in ('."', 'S"', 'C"', 'ABORT"'):
                while i < len(toks) and not (toks[i].endswith('"') and (i > 0 and toks[i] != t)):
                    i += 1
            elif t.upper() == 'HEX':
                base = 16
            elif t.upper() == 'DECIMAL':
                base = 10
            else:
                try:
                    v = int(t, base)
                except ValueError:
                    v = None
                if v is not None and APP_LO <= v < APP_HI:
                    hits.append((n, t))
            i += 1
    return hits


def gate_f():
    print('Gate F: no literal in 0x2800000-0x33FFFFF in the writer\'s files (APP-BASE + offset)')
    if not MODE.private:
        print('  not run (public mode)')
        return
    import glob
    hits = []
    for g in WRITER_GLOBS:
        for f in sorted(glob.glob(os.path.join(MODE.repo, g))):
            if os.path.relpath(f, MODE.repo) in WRITER_SKIP:
                continue
            for n, t in app_literals(open(f).read()):
                hits.append(f'{os.path.relpath(f, MODE.repo)}:{n} {t}')
    print(f'  {len(hits)} literal(s)' + ''.join(f'\n    {h}' for h in hits))
    check('F1 the writer\'s files hold no literal in the application region', not hits, f'{len(hits)} found')
    planted = 'HEX\n2D00000 CONSTANT X\nDECIMAL 50012160 CONSTANT Y ( 2800000 ) \\ 2800000\n' + APP_PLACE + '\n'
    check('F2 planted: a hex and a decimal literal are found, a comment and the placing line are not',
          [t for _, t in app_literals(planted)] == ['2D00000', '50012160'])


if __name__ == '__main__':
    gate_a()
    print()
    gate_b()
    print()
    gate_b_3a()
    print()
    gate_c()
    print()
    gate_d()
    print()
    gate_e()
    print()
    gate_f()
    print('\n' + MODE.line(PASS, TOTAL, MODE.not_run(PRIVATE_CHECKS)))
    sys.exit(0 if FAIL == 0 and PASS == TOTAL else 1)
