#!/usr/bin/env python3
"""Offline gates for the GRUB-PXE cfg pipeline.

Three disciplines under test (spec D2 / Section 2):
1. Converter pin: cells->text is verified against the frozen
   lowercase forms computed at mint time by the INDEPENDENT
   authority (uuid.UUID(bytes_le=...)), not by code under test.
2. Scan fatality: the install.fth pattern-scan is fatal on zero
   hits AND on multiple hits (single-source-of-truth, the
   VBR-LBA-OFF discipline).
3. Drift gate: committed tools/pxe/grub.cfg == generated, entry
   order frozen in the BIOS branch (0=memdisk, 1=chainload, then
   2=URWriter graphics: memdisk with `vbe`, private TASK_UNICORN_WRITER
   Phase 1, appended so 0 and 1 keep their numbers), one UEFI
   multiboot2 entry in the other, timeout=5, default=0,
   biosdisk+probe GUID loop (search has no --part-uuid at all),
   and chainloader only inside the found-guard.
"""
import hashlib
import importlib.util
import os
import subprocess
import sys
import tempfile

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
GEN = os.path.join(ROOT, 'tools', 'pxe', 'gen-grub-cfg.py')
FTH = os.path.join(ROOT, 'forth', 'dict', 'install.fth')
COMMITTED = os.path.join(ROOT, 'tools', 'pxe', 'grub.cfg')
USB = os.path.join(ROOT, 'tools', 'make-uefi-usb.sh')

PASS = FAIL = 0


def check(name, ok, detail=''):
    global PASS, FAIL
    if ok:
        PASS += 1
        print(f'  PASS: {name}')
    else:
        FAIL += 1
        print(f'  FAIL: {name}' + (f' -- {detail}' if detail else ''))


# ---- self-describing log: hash the inputs BEFORE running them ----
# Any transcript quoting "Passed: N/N" must carry proof of WHICH
# bytes produced it; see tests/test_g6_chain.py for the long-form
# rationale.  Duplicated rather than factored into a shared helper
# on purpose: a suite's provenance must not depend on another file
# being importable, or the one failure mode it exists to survive
# (wrong/missing code) is the one that suppresses it.
#
# All five, not just this file.  Test 3 is a DRIFT GATE comparing
# COMMITTED against what GEN produces from FTH, so a log naming
# only the harness would attest to a comparison whose two sides
# could both have moved.  BEFORE exec_module, which RUNS GEN.
_unreadable = []
for _label, _p in (('harness', os.path.abspath(__file__)),
                   ('gen-grub-cfg', GEN),
                   ('install.fth', FTH),
                   ('grub.cfg', COMMITTED),
                   ('make-uefi-usb.sh', USB)):
    try:
        with open(_p, 'rb') as _f:
            _h = hashlib.sha256(_f.read()).hexdigest()
    except OSError as _e:
        _h = '<UNREADABLE>'
        _unreadable.append(f'{_label} ({_p}): {_e}')
    print(f'input sha256 {_h}  {_label}')
# COUNTED (+1 to N), not a bare raise: an unreadable input must
# produce a parseable FAIL plus a "Passed: N/M" line.  A traceback
# gives a scraper nothing, which is indistinguishable from
# "never ran".
check('all declared inputs readable', not _unreadable,
      '; '.join(_unreadable))

spec = importlib.util.spec_from_file_location('gencfg', GEN)
gencfg = importlib.util.module_from_spec(spec)
spec.loader.exec_module(gencfg)

print('Test 1: converter pin (independent-authority text forms)')
TG = [0x4E011D24, 0x45E89E20, 0xEB8549BC, 0x3285C614]
UG = [0x32BA60FB, 0x4D4C4548, 0x80FB39A4, 0x312B57CE]
check('type GUID text',
      gencfg.cells_to_uuid(TG) ==
      '4e011d24-9e20-45e8-bc49-85eb14c68532')
# probe --part-uuid returns LOWERCASE (verified live at GRUB CLI
# 2026-08-09: `echo $puuid` printed 32ba60fb-...-ce572b31).
# cells_to_uuid produces lowercase, which matches probe output
# directly -- no case conversion needed at template time.
check('uniq GUID text (lowercase, matches GRUB probe output)',
      gencfg.cells_to_uuid(UG) ==
      '32ba60fb-4548-4d4c-a439-fb80ce572b31')

print('Test 2: install.fth scan')
cells = gencfg.scan_install_fth(FTH)
check('scan finds the four FOS-UG cells', cells == UG,
      f'got {[hex(c) for c in cells]}')

print('Test 3: scan fatality (zero and multiple hits)')


def scan_dies(body):
    with tempfile.NamedTemporaryFile('w', suffix='.fth',
                                     delete=False) as f:
        f.write(body)
        path = f.name
    try:
        gencfg.scan_install_fth(path)
        return False
    except SystemExit:
        return True
    finally:
        os.unlink(path)


check('zero hits fatal', scan_dies('\\ nothing here\n'))
with open(FTH) as f:
    dup = f.read() + '\n32BA60FB CONSTANT FOS-UG0\n'
check('duplicate hit fatal', scan_dies(dup))

print('Test 4: drift gate (committed == generated)')
gen = subprocess.run([sys.executable, GEN], capture_output=True,
                     text=True, cwd=ROOT)
check('generator exits 0', gen.returncode == 0, gen.stderr[:200])
committed = open(COMMITTED).read() if os.path.exists(COMMITTED) \
    else '<missing>'
check('committed grub.cfg matches generator byte-for-byte',
      committed == gen.stdout,
      'regenerate: python3 tools/pxe/gen-grub-cfg.py '
      '-o tools/pxe/grub.cfg')

print('Test 5: frozen shape pins')
lines = gen.stdout.splitlines()
# Two branches (owner 2026-10-12, UEFI network boot): the BIOS (`pc`)
# branch keeps the frozen two entries in order -- GRUB numbers the entries
# of the branch it runs, so default=0 is still memdisk on a BIOS client --
# and the UEFI branch holds the one multiboot2 entry.
pc_i = [i for i, l in enumerate(lines) if l == 'if [ "$grub_platform" = "pc" ]; then']
else_i = [i for i, l in enumerate(lines) if l == 'else']
fi_i = [i for i, l in enumerate(lines) if l == 'fi']
branches = len(pc_i) == 1 and len(else_i) == 1 and len(fi_i) == 1 and pc_i[0] < else_i[0] < fi_i[0]
check('one pc/else/fi platform branch around every entry', branches)
ents = [i for i, l in enumerate(lines) if l.startswith('menuentry')]
pc_ents = [i for i in ents if branches and pc_i[0] < i < else_i[0]]
efi_ents = [i for i in ents if branches and else_i[0] < i < fi_i[0]]
check('every menuentry inside a branch', branches and len(pc_ents) + len(efi_ents) == len(ents))
check('exactly three BIOS menuentries', len(pc_ents) == 3)
check('BIOS entry 0 is memdisk',
      len(pc_ents) == 3 and 'memdisk' in lines[pc_ents[0]])
check('BIOS entry 1 is chainload',
      len(pc_ents) == 3 and 'installed' in lines[pc_ents[1]])
# Entry 2 (owner 2026-11-01, TASK_UNICORN_WRITER Phase 1): the dedicated
# graphics label.  Same image as entry 0; memdisk's command line carries
# `vbe`, the only thing that makes the kernel's vbe_stub set a mode.
ent2 = lines[pc_ents[2]:pc_ents[2] + 4] if len(pc_ents) == 3 else []
check('BIOS entry 2 is URWriter: memdisk harddisk vbe, /forth.img',
      ent2 == ['menuentry "ForthOS - URWriter (graphics)" {',
               '    linux16 /memdisk harddisk vbe',
               '    initrd16 /forth.img', '}'], repr(ent2))
check('only entry 2 passes vbe to memdisk',
      sum(1 for l in lines if l.startswith('    linux16 ') and ' vbe' in l) == 1)
efi_body = lines[efi_ents[0]:fi_i[0]] if len(efi_ents) == 1 else []
check('one UEFI menuentry: multiboot2 + module2 /forth.img, efi_gop',
      len(efi_ents) == 1 and '    multiboot2 /forth.img' in efi_body
      and '    module2 /forth.img' in efi_body and '    insmod efi_gop' in efi_body)
check('timeout=5', 'set timeout=5' in lines)
check('default=0', 'set default=0' in lines)
# probe comparison line carries the canonical GUID (lowercase,
# matching probe output -- see Test 1 pin).
check('probe comparison with canonical GUID',
      any('32ba60fb-4548-4d4c-a439-fb80ce572b31' in l and
          'puuid' in l for l in lines))
check('no line continuations anywhere',
      not any(l.rstrip().endswith('\\') for l in lines))
for mod in ('biosdisk', 'part_gpt', 'probe', 'regexp', 'chain'):
    check(f'insmod {mod} explicit',
          any(l.strip() == f'insmod {mod}' for l in lines))

# chainloader +1 must appear EXACTLY ONCE and ONLY inside the
# found-guard.  Structural check: it sits on the same line as
# the if-found test ('if [ "$found" = "1" ]').  This is the
# fail-closed discipline: a no-match must never chainload.
cl_lines = [l for l in lines if 'chainloader +1' in l]
check('chainloader +1 appears exactly once',
      len(cl_lines) == 1,
      f'found {len(cl_lines)} occurrences')
check('chainloader only inside found-guard',
      len(cl_lines) == 1 and
      '$found' in cl_lines[0] and
      '"1"' in cl_lines[0],
      cl_lines[0].strip() if cl_lines else '<missing>')
# Fail-closed: the else branch must show the distinctive error
check('no-match echo is distinctive',
      any('ForthOS: partition GUID not found' in l for l in lines))

print('Test 6: --override-guid (leg C producer, never a hand edit)')
ov = subprocess.run(
    [sys.executable, GEN, '--override-guid',
     'deadbeef-dead-4eef-8ead-beefdeadbeef'],
    capture_output=True, text=True, cwd=ROOT)
check('override exits 0', ov.returncode == 0, ov.stderr[:200])
check('override guid present',
      'deadbeef-dead-4eef-8ead-beefdeadbeef' in ov.stdout)
check('canonical guid absent under override',
      '32ba60fb' not in ov.stdout)
# Override changes exactly the comparison line (the one with the
# GUID in the probe loop), nothing else.
check('override changes ONLY the comparison line',
      len([1 for a, b in zip(gen.stdout.splitlines(),
                             ov.stdout.splitlines()) if a != b])
      == 1 and
      len(gen.stdout.splitlines()) == len(ov.stdout.splitlines()))

print('Test 7: grub-script-check syntax validation')
# grub-script-check (from grub-common) validates GRUB script
# SYNTAX ONLY -- it does NOT prove bootability; leg A is the
# bootability gate.  If the binary is absent, FAIL loudly (house
# rule: a skip must never read like a pass).
gsc = subprocess.run(['which', 'grub-script-check'],
                     capture_output=True)
if gsc.returncode != 0:
    check('grub-script-check binary present',
          False, 'apt install grub-common')
else:
    with tempfile.NamedTemporaryFile('w', suffix='.cfg',
                                     delete=False) as f:
        f.write(gen.stdout)
        cfg_path = f.name
    try:
        r = subprocess.run(['grub-script-check', cfg_path],
                           capture_output=True, text=True)
        check('grub-script-check passes (SYNTAX ONLY, '
              'not bootability -- leg A is the bootability gate)',
              r.returncode == 0, r.stderr[:200])
    finally:
        os.unlink(cfg_path)

print('Test 8: USB stick menu has no URWriter entry yet (open criterion)')
# DECISIONS.md "boot.bin touched for the BIOS VBE opt-in": Phase 1 merged
# with one criterion open, graphics from USB as well as PXE (private
# TASK_URW_USB_GRAPHICS). The stick's menu is the GRUBCFG heredoc in
# tools/make-uefi-usb.sh. This pins today's absence so the record cannot
# go stale: when a USB URWriter entry lands, this FAILS on purpose. Then
# close the criterion in DECISIONS.md and the task doc and replace this
# test with the positive pin. Parse exact: the heredoc must be found
# exactly once and be non-empty, or the absence check proves nothing.
with open(USB, encoding='utf-8') as _f:
    _usb = _f.read().splitlines()
_open = [i for i, l in enumerate(_usb) if l.rstrip().endswith("<< 'GRUBCFG'")]
_close = [i for i, l in enumerate(_usb) if l == 'GRUBCFG']
_body = (_usb[_open[0] + 1:_close[0]]
         if len(_open) == 1 and len(_close) == 1 and _close[0] > _open[0]
         else [])
check('stick menu located: one GRUBCFG heredoc in make-uefi-usb.sh, '
      'with menuentries',
      any(l.strip().startswith('menuentry') for l in _body),
      f'opens {len(_open)}, closes {len(_close)}, {len(_body)} lines')
check('stick menu has no URWriter entry and no vbe '
      '(open: private TASK_URW_USB_GRAPHICS; failing = it landed, close the record)',
      bool(_body) and not any('URWriter' in l or 'vbe' in l.split()
                              for l in _body))

print('Test 9: USB stick menu carries the test image, never as the default')
# TASK_FORTH_TEST_RUNNER step 9: BIOS entry 1 boots /forth-test.img by the
# same memdisk path as entry 0 (the HP's stick boots with BOOT-MODE 1,
# owner 2026-11-14); default=0 keeps the product first.
_pc = _body[:_body.index('else')] if 'else' in _body else []
_ents = [i for i, l in enumerate(_pc) if l.strip().startswith('menuentry')]
_e1 = [l.strip() for l in _pc[_ents[1]:_ents[2]]] if len(_ents) >= 3 else []
check('stick BIOS entry 1 is the test image: memdisk raw, /forth-test.img',
      'linux16 /memdisk raw' in _e1 and 'initrd16 /forth-test.img' in _e1,
      f'{_e1}')
check('stick default=0 and forth-test.img in no other BIOS entry',
      'set default=0' in [l.strip() for l in _body]
      and sum('forth-test.img' in l for l in _pc) == 1)
# The test image on a UEFI boot too: UEFI entry 1 loads /forth-test.img as
# entry 0 loads /forth.img (multiboot2 kernel, the image as the module).
_efi = _body[_body.index('else'):] if 'else' in _body else []
_uents = [i for i, l in enumerate(_efi) if l.strip().startswith('menuentry')]
_u0 = [l.strip() for l in _efi[_uents[0]:_uents[1]]] if len(_uents) >= 3 else []
_u1 = [l.strip() for l in _efi[_uents[1]:_uents[2]]] if len(_uents) >= 3 else []
check('stick UEFI entry 1 is the test image: multiboot2 and module2 /forth-test.img, '
      'efi_gop, the stick found by that file; entry 0 still /forth.img alone',
      'multiboot2 /forth-test.img' in _u1 and 'module2 /forth-test.img' in _u1
      and 'insmod efi_gop' in _u1
      and 'search --no-floppy --set=root --file /forth-test.img' in _u1
      and 'multiboot2 /forth.img' in _u0
      and not any('forth-test.img' in l for l in _u0), f'{_u1}')

print(f'\nPassed: {PASS}/{PASS + FAIL}')
sys.exit(1 if FAIL else 0)
