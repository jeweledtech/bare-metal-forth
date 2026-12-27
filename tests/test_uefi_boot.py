#!/usr/bin/env python3
"""UEFI-3/4 gate: the FORTHBOOT stick boots whichever way the machine
offers.  The same stick replica is booted under OVMF (UEFI, no CSM:
multiboot2 kernel, blocks served from the GRUB module, framebuffer console)
and under SeaBIOS (legacy: GRUB BIOS, memdisk) (docs/TASK_UEFI_3_4.md).

Was UEFI-1's registered red (the stick boots to ok under OVMF,
docs/evidence/uefi-1-prereg-2026-09-28.md), XFAIL until UEFI-3; retired
in the register 2026-10-12.

  H1  grub-file --is-x86-multiboot2 accepts combined.img.
  H2  the header, read from the image: 8-aligned, inside the first 32 KiB,
      checksum; the address tag loads the kernel only (load_addr 0x7E00,
      load_end = 0x7E00 + KERNEL_PADDED_SIZE, header_addr consistent with
      the file offset); the entry tag points into the kernel.
  H3  the console font: forth.asm FONT_BLK = write-catalog FONT_RESERVED,
      and the image carries `FNT1` (first 1, 255 glyphs) there, each
      with a shape but for the space and character 255.
  H4  the stick script writes the font's license (FONT-LICENSE.txt, SIL OFL)
      next to forth.img; the replica carries it too.
  OVMF:
  B1  control: GRUB's UEFI menu title reaches serial (else INSTRUMENT FAIL).
  B2  the kernel's report: `MB2: module <start>-<end>`, a line per window
      (two: the console buffers left 0x80000 for window 1),
      no `REFUSED` (a module inside a window is moved above them
      first: `MB2: module moved to <start>-<end>`).
  B3  banner + ok.  B4  `MB2: framebuffer console on`.
  B5  `MB2: ACPI RSDP bytes n, SMBIOS entry point bytes m, EFI system
      table t type T, ACPI root r type R, memory map k kept d dropped`:
      n > 0, and m > 0 or t != 0 (GRUB 2.12 under OVMF passes no SMBIOS
      tag; SMBIOS then comes from the EFI configuration table); T and R
      firmware types (2-4), k > 0, d = 0, neither marked ForthOS memory
      (docs/TASK_HAL_FWMEM.md).
  I1  BLK_IMAGE_BASE (0x28098) = the module's final start, as reported.
  U1  BOOT-MODE = 3.  U2  HELLO-APP loads from the module.
  U3  AUTO-DETECT-REPORT says `Boot: UEFI (multiboot2)`.  U4  DEPTH 0.
  F1  after PAGE and `.( UEF) .( I4)` (so only the output, not the echo,
      spells it) and four characters past ASCII, a QEMU screen dump shows
      UEFI4 and those four drawn in the image's font,
      pixel for pixel, at a cell-aligned position.
  U10-U13 / L10-L13 (HAL phase 0, QEMU told -smbios type=1,manufacturer=
      ForthGate,product=Phase0 and -cpu qemu64,vendor=ForthGateCPU): SMBIOS
      SYSTEM. reads those strings; CPUID the vendor and PAE/SSE2/HYPERVISOR 1,
      AVX 0; ACPI-TABLES lists FACP and APIC with good checksums, through the
      XSDT from the multiboot2 RSDP copy (OVMF) or the RSDT from the legacy
      scan (SeaBIOS); DEPTH 0.
  U14 (OVMF): SMBIOS. and ACPI-TABLES print each firmware address they
      follow, with its memory map type, from the follow check itself: the
      EFI system table (= B5's t), the configuration table, the SMBIOS entry
      point and table, the ACPI XSDT (= B5's r, type R); types 2-4.  Where
      the length is known the line gives the range checked, start-last: the
      SMBIOS table (last = start + SMBIOS.'s own len - 1) and the XSDT (last
      = r + its header length - 1, read in the guest).
  U15 (OVMF): FW-FOLLOW? refuses, by name and owner, the module start
      (module), 0x7E00 (window 1), 0x100000 (window 2), and the console's
      text buffer FB_SHADOW (window 1: the console buffers moved out of
      0x80000-0xA0000, private TASK_UNICORN_WRITER Phase 2 slice (b)),
      flag 0 each; the system table passes (-1, silent).  DEPTH 0.
  U15a (OVMF; private TASK_DICT_CEILING, rulings FC4a, FC13): 0x80000 is
      refused by window 1 (`Probe at 00080000: ForthOS memory (window 1),
      not followed`, flag 0): window 1 runs from 0x500 to DICT-CEIL.  Was
      (to 2026-12-20, window 1 ending at 0x80000): 0x80000 passes.
  U22 (OVMF; private TASK_DICT_CEILING, rulings FC1, FC12): DICT-CEIL is
      A0000, the end of OVMF's type-1 entry at 0 (A0000h at most; no
      base memory on a multiboot2 boot, MMAP-FROM 1).
  U17 / L15: FW-SPAN? checks a range: 0xFFF00 is firmware memory (not
      ForthOS's, map type not 1: the control), and 0xFFF00 len 0x200 ends
      inside window 2; refused `Probe at 000FFF00-001000FF: ForthOS memory
      (window 2), not followed`, flag 0.
  U18 / L16: the same start with len 0x100 (ends 0xFFFFF) passes, silent;
      0xFFFFFF00 len 0x800 passes (the end saturates at 4 GiB: no wrap into
      window 1); FW-FOLLOW? at 0xFFF00 (the start alone) passes.
  U19 (OVMF): S3a's program window, 0x2400000-0x24FFFFF, on a UEFI boot
      (private TASK_S3B_FIRST_FUNCTION_WITH_CALLS ruling 9): XL-BLOCK loads
      from blocks, XL-CLAIM 0, the window ours, MB2-OWNED-IN 0 over it,
      MB2-MEMTYPE 1 at its first and last byte, the module start owned
      (3); XL-FREE, DEPTH 0.
  U20 (OVMF; private TASK_X64_FIRST_LEAF 67, owner ruling U3): the fixed
      rows pass RAM-USABLE's check on a UEFI boot, where OVMF puts ACPI NVS
      at 0x800000 (the type-1 entry at 1 MB ends there): MMAP-FROM 1, and
      RAM-USABLE answers figure (a), every type-1 byte below 4 GiB, with no
      "RAM too small"; DEPTH 0.
  U21a (OVMF; private TASK_X64_FIRST_LEAF 70, owner rulings AG4a, AG7):
      the product image still moves to its usual slot, 0x400000; GRUB
      loads it at 0x100000, so the copy overlaps its source and runs
      backward.  The module's 32-bit sum, taken in the machine over
      BLK_IMAGE_BASE and the image's size, equals the image file's.
  U21 (OVMF; rulings AG1, AG3, AG4, AG7): a stand-in of 5,050,880 bytes
      (the card image's size: this image, then a fixed pseudo-random
      fill) on a second replica.  Its usual slot meets OVMF's ACPI NVS at
      0x800000, so the kernel takes the first fit on 64 KB from 0x400000:
      `MB2: module moved to 00900000-00DD1200`, no REFUSED, banner and ok,
      BLK_IMAGE_BASE 900000, the module's sum equal to the stand-in's,
      RAM-USABLE without "RAM too small"; REGION keeps off the module (a
      probe whose usual slot is 0x900000 is placed at 0xDE0000, the first
      granule past it) and MAP-BASE gets its usual slot 0x1000000.
  U21b (OVMF; ruling AG4b): MB2-FIT ( size -- addr | 0 ), the routine the
      boot's move uses, on the stand-in's boot.  The host reads the kept
      map (MB2-MMAP) and the info block's range (`MB2: info block`) and
      finds the largest run of free 64 KB granules from 0x400000 (type 1,
      off the windows, the kernel, its stacks, the fixed rows, the info
      block, the module, and FB-WC's tables, WC-BASE to WC-BASE + 16 KB,
      when the machine's WC-BASE is not 0: the boot placed them by REGION,
      write-combining on (private TASK_FB_WC, owner ruling WE7)); MB2-FIT answers that run's start for its
      size, and 0 with `MB2: REFUSED: no type-1 run holds the module (size
      <s>)` for one granule more.  The boot's own two-instruction branch
      from a 0 to mb2_refuse is reviewed, not run: no firmware here can
      give a map GRUB boots in that holds no run for a module GRUB put in
      a window (measured: GRUB needs about 20 MB under OVMF, the module
      at most 7 MB; GRUB's cutmem faults under OVMF).
  U16 / L14: BIOS. reads the type 0 QEMU was told (-smbios type=0,
      vendor=ForthGateBIOS,version=P0.1).
  U9 / L9: PCI-TYPES on the xHCI: under OVMF its 64-bit BAR printed in full,
      equal to QEMU's own `info pci` BAR0 (0xC000000000 with the default CPU),
      and flagged `above 4 GiB: unreachable`; under SeaBIOS
      an 8-digit base below 4 GiB, no flag.
  U5-U8 / L5-L8 (both legs): the display contract's FB-BASE = FB_SHADOW (OVMF)
      / 0xB8000 (SeaBIOS);
      HELLO-RUN's form and notepad's editor (entered with the New button,
      so RAW-SCAN's wait runs) leave their text in that memory (pmemsave),
      the form with inverse-video cells (6b, so S1 compares colours too);
      back at the prompt, DEPTH 0.  On OVMF, S1/S2: all 2,000 cells of the
      screen dump equal that memory drawn in the font and the VGA palette,
      the cell CURSOR-CELL holds (read with pmemsave) with glyph rows 14-15
      in its foreground, and no other cell so drawn.  Was (to 2026-10-29,
      before the drawn cursor): every cell plain.
  C1-C4 (OVMF, window step 2b, private TASK_WINDOW_CURSOR_UEFI): the
      drawn cursor, found on the dump as the one cell whose rows 14-15
      are foreground over its character.  C1 typing Z: the cell after Z.
      C2 typing Y: the cell after Y (it moved; Y plain).  C3 Ctrl+W into a
      KEY-based window (TH: 40 5 CURSOR-AT): cell 440.  C4 Ctrl+W back:
      the cell after the console's typed Q.
  SeaBIOS, the same image:
  L0  banner + ok.  L1  BOOT-MODE = 1.  L2  HELLO-APP loads from blocks.
  L3  AUTO-DETECT-REPORT says `Boot: BIOS (memdisk)`.  L4  DEPTH 0.

Exit 0 all pass, 1 a gate fails, 3 an instrument control fails (no score).

The image is built the way tools/make-uefi-usb.sh builds the stick, but
rootless and without any block device: sgdisk on a file, mkfs.fat on a
file, mtools to populate, dd to place.  grub.cfg is read from the
script's heredoc at run time (rule 28: test the shipped artifact), and
the grub-mkstandalone block is asserted to be the one replayed here.
Not exercised: the i386-pc half (grub-install needs a device; OVMF
never reads it).

usage: test_uefi_boot.py <serial port> <monitor port> [combined.img]
"""
import atexit
import hashlib
import struct
import os
import re
import shutil
import socket
import subprocess
import sys
import tempfile
import time

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
sys.path.insert(0, os.path.join(ROOT, 'tests'))
import qemu_pid          # noqa: E402
import serial as ser     # noqa: E402

PORT = int(sys.argv[1]) if len(sys.argv) > 1 else 4474
MON = int(sys.argv[2]) if len(sys.argv) > 2 else 4476
SCRIPT = os.path.join(ROOT, 'tools', 'make-uefi-usb.sh')
ASM = os.path.join(ROOT, 'src', 'kernel', 'forth.asm')
IMG = sys.argv[3] if len(sys.argv) > 3 else os.path.join(ROOT, 'build', 'combined.img')
OUT = os.path.join(ROOT, 'build', 'uefi-stick-test.img')
_asm = open(os.path.join(ROOT, 'src', 'kernel', 'forth.asm')).read()
SHADOW = '%X' % int(re.search(r'^FB_SHADOW\s+equ\s+(0x[0-9A-Fa-f]+)', _asm, re.M).group(1), 16)
OVMF_CODE = '/usr/share/OVMF/OVMF_CODE_4M.fd'
OVMF_VARS = '/usr/share/OVMF/OVMF_VARS_4M.fd'
MEMDISK = '/usr/lib/syslinux/memdisk'
BANNER = 'Bare-Metal Forth v0.1 - Ship Builders System'   # forth.asm msg_welcome (H0 checks it)
WAIT = 60
DISK_MIB = 64

# The script's grub-mkstandalone block, replayed below.  If the script
# changes, this test must change with it -- it FAILs rather than drift.
MKSTANDALONE = '''grub-mkstandalone --format=x86_64-efi \\
    --output="$MOUNTPOINT/EFI/BOOT/BOOTX64.EFI" \\
    --locales="" \\
    --fonts="" \\
    --themes="" \\
    "boot/grub/grub.cfg=$MOUNTPOINT/boot/grub/grub.cfg"'''


def die(code, msg):
    print(msg)
    sys.exit(code)


def run(argv, **kw):
    r = subprocess.run(argv, capture_output=True, text=True, **kw)
    if r.returncode != 0:
        die(3, f'INSTRUMENT FAIL: {" ".join(argv[:3])} ... rc {r.returncode}: '
               f'{(r.stderr or r.stdout).strip()[:300]}')
    return r


print(f'input sha256 {hashlib.sha256(open(IMG, "rb").read()).hexdigest()}  {IMG}')
src = open(SCRIPT).read()
print(f'script sha256 {hashlib.sha256(src.encode()).hexdigest()}  tools/make-uefi-usb.sh')

# ---- drift guards: FAIL, never XFAIL ----
m = re.search(r"<< 'GRUBCFG'\n(.*?)\nGRUBCFG\n", src, re.S)
if not m:
    die(1, 'FAIL: no GRUBCFG heredoc in make-uefi-usb.sh (the stick config moved)')
grub_cfg = m.group(1) + '\n'
if MKSTANDALONE not in src:
    die(1, 'FAIL: make-uefi-usb.sh grub-mkstandalone block is not the one this test replays')
efi_branch = grub_cfg.split('\nelse\n', 1)
if len(efi_branch) != 2:
    die(1, 'FAIL: grub.cfg has no UEFI (else) branch to anchor the control on')
t = re.search(r'menuentry "([^"]+)"', efi_branch[1])
if not t:
    die(1, 'FAIL: the UEFI branch has no menuentry title')
# GRUB draws the title truncated to the menu width, and the title holds a
# UTF-8 em dash: the control is the title's first 40 characters, matched
# on serial decoded as UTF-8 (first run: latin-1 + full title never matched).
CONTROL = t.group(1)[:40]
print(f'control: the UEFI branch title {CONTROL!r} must reach serial')

# ---- the stick's BIOS half, rootless ----
# make-uefi-usb.sh runs `grub-install --target=i386-pc` on the device; that
# needs root (and grub-bios-setup, which it calls, needs an openable root
# device).  Laid out here by hand, the way grub-bios-setup embeds GRUB on a
# GPT disk: boot.img's code in the protective MBR, pointing at core.img in
# the BIOS-boot partition, and core.img's first-sector blocklist pointing at
# the rest of it.  The bytes differ from grub-install's (core.img here
# embeds the modules grub.cfg's BIOS branch needs instead of loading them
# from /boot/grub/i386-pc); the boot path is the stick's: BIOS -> GRUB ->
# grub.cfg's `pc` branch -> linux16 memdisk -> forth.img.
BIOS_MODULES = ['biosdisk', 'part_gpt', 'fat', 'normal', 'configfile', 'test',
                'echo', 'linux16', 'reboot', 'search']
KERNEL_SECTOR = 0x5C       # boot.img: LBA of core.img's first sector (u64)
BLOCKLIST = 0x200 - 12     # core.img sector 0 (diskboot): u64 start, u16 len, u16 segment


def bios_half(disk, bios_lba, bios_sectors, work):
    core = os.path.join(work, 'core.img')
    run(['grub-mkimage', '-O', 'i386-pc', '-o', core, '-p', '(hd0,gpt2)/boot/grub'] + BIOS_MODULES)
    c = bytearray(open(core, 'rb').read())
    c += b'\0' * (-len(c) % 512)
    n = len(c) // 512
    if n > bios_sectors:
        die(3, f'INSTRUMENT FAIL: core.img is {n} sectors, the BIOS-boot partition {bios_sectors}')
    struct.pack_into('<QHH', c, BLOCKLIST, bios_lba + 1, n - 1, 0x820)
    boot = open('/usr/lib/grub/i386-pc/boot.img', 'rb').read()
    with open(disk, 'r+b') as f:
        mbr = bytearray(f.read(512))
        mbr[:0x1B8] = boot[:0x1B8]          # keep the protective MBR's table + signature
        struct.pack_into('<Q', mbr, KERNEL_SECTOR, bios_lba)
        f.seek(0)
        f.write(mbr)
        f.seek(bios_lba * 512)
        f.write(c)
    return n


def mon_cmd(cmd):
    """One HMP command over the monitor socket, read to the next prompt."""
    m = socket.create_connection(('127.0.0.1', MON), timeout=5)
    buf, t0 = b'', time.time()
    while not buf.rstrip().endswith(b'(qemu)') and time.time() - t0 < 5:
        buf += m.recv(4096)
    m.sendall((cmd + '\n').encode())
    buf, t0 = b'', time.time()
    while not buf.rstrip().endswith(b'(qemu)') and time.time() - t0 < 10:
        buf += m.recv(4096)
    m.close()
    return buf.decode('ascii', 'replace')


def font_from_image():
    """The font as the kernel finds it: block FONT_BLK of the image."""
    off = 512 + KPS + FONT_BLK * 1024
    return data[off:off + 16 + 255 * 16]


def screen_matches(ppm, text):
    """(ok, detail): TEXT drawn as 8x16 glyphs (light grey 0xAAAAAA on black)
    at some cell-aligned position of the screen dump, pixel for pixel."""
    if not os.path.exists(ppm):
        return False, '(no screen dump)'
    raw = open(ppm, 'rb').read()
    m = re.match(rb'P6\s+(\d+)\s+(\d+)\s+(\d+)\s', raw)
    if not m:
        return False, f'(not a P6 dump: {raw[:16]!r})'
    w, h = int(m.group(1)), int(m.group(2))
    px = raw[m.end():]
    font = font_from_image()
    if font[:4] != b'FNT1':
        return False, '(no font in the image)'

    def cell_ok(cx, cy, c):
        for r in range(16):
            bits = font[16 + (ord(c) - 1) * 16 + r]
            row = (cy * 16 + r) * w * 3
            for b in range(8):
                o = row + (cx * 8 + b) * 3
                on = bits >> (7 - b) & 1
                if px[o:o + 3] != (b'\xaa\xaa\xaa' if on else b'\x00\x00\x00'):
                    return False
        return True
    for cy in range(min(25, h // 16)):
        for cx in range(min(80, w // 8) - len(text) + 1):
            if all(cell_ok(cx + i, cy, c) for i, c in enumerate(text)):
                return True, f'(found at cell {cx},{cy} on a {w}x{h} dump)'
    return False, f'({text!r} not found on a {w}x{h} dump)'


# VGA's 16 colours, as fb_cell draws an attribute byte (bit 7 ignored)
PALETTE = [0x000000, 0x0000AA, 0x00AA00, 0x00AAAA, 0xAA0000, 0xAA00AA, 0xAA5500, 0xAAAAAA,
           0x555555, 0x5555FF, 0x55FF55, 0x55FFFF, 0xFF5555, 0xFF55FF, 0xFFFF55, 0xFFFFFF]


def screen_equals_memory(ppm, mem, cursor=None):
    """(ok, detail): every one of the 80x25 cells on the dump is MEM's
    character drawn in the image's font, fg/bg from its attribute; the
    cell CURSOR (if given) with glyph rows 14-15 in its foreground, the
    drawn cursor (window step 2b)."""
    raw = open(ppm, 'rb').read()
    m = re.match(rb'P6\s+(\d+)\s+(\d+)\s+(\d+)\s', raw)
    w = int(m.group(1))
    px = raw[m.end():]
    font = font_from_image()
    bad = []
    for cell in range(80 * 25):
        ch, at = mem[2 * cell], mem[2 * cell + 1]
        g = (ch or 0x20) - 1
        fg = PALETTE[at & 15].to_bytes(3, 'big')
        bg = PALETTE[at >> 4 & 7].to_bytes(3, 'big')
        cx, cy = cell % 80, cell // 80
        for r in range(16):
            bits = 0xFF if cell == cursor and r >= 14 else font[16 + g * 16 + r]
            row = (cy * 16 + r) * w * 3
            for b in range(8):
                o = row + (cx * 8 + b) * 3
                if px[o:o + 3] != (fg if bits >> (7 - b) & 1 else bg):
                    bad.append((cx, cy))
                    break
            else:
                continue
            break
    return not bad, f'({len(bad)} of 2000 cells differ{": first " + str(bad[:4]) if bad else ""})'


def cursor_cells(ppm, mem):
    """The cells drawn with the cursor: glyph rows 0-13 as MEM's character
    and attribute, rows 14-15 all foreground, where the font's own rows
    14-15 for that character are not already all set (window step 2b)."""
    raw = open(ppm, 'rb').read()
    m = re.match(rb'P6\s+(\d+)\s+(\d+)\s+(\d+)\s', raw)
    w = int(m.group(1))
    px = raw[m.end():]
    font = font_from_image()
    out = []
    for cell in range(80 * 25):
        ch, at = mem[2 * cell], mem[2 * cell + 1]
        g = (ch or 0x20) - 1
        if font[16 + g * 16 + 14] == 0xFF and font[16 + g * 16 + 15] == 0xFF:
            continue
        fg = PALETTE[at & 15].to_bytes(3, 'big')
        bg = PALETTE[at >> 4 & 7].to_bytes(3, 'big')
        cx, cy = cell % 80, cell // 80
        ok = True
        for r in range(16):
            bits = 0xFF if r >= 14 else font[16 + g * 16 + r]
            row = (cy * 16 + r) * w * 3
            for b in range(8):
                o = row + (cx * 8 + b) * 3
                if px[o:o + 3] != (fg if bits >> (7 - b) & 1 else bg):
                    ok = False
                    break
            if not ok:
                break
        if ok:
            out.append(cell)
    return out


failures = []
passed = 0
# The total, pinned from the check() sites and their calls (private
# TASK_TEST_COUNT_LINES): host H0 1 (private TASK_KERNEL_PAD_HEADROOM,
# banner cites, 2026-11-13), H1-H4 4; OVMF top level B2-B5, I1, F1,
# C1-C4 10; common() 18 per leg (1-4, 9, 30, discovery 5, span 2,
# screens 5), OVMF only fwmem 2 and S1/S2 2: U 22, L 18; L0 1.
# U19 (private TASK_S3B_FIRST_FUNCTION_WITH_CALLS, the catalog step,
# owner 2026-12-01): OVMF only, 1: U 23.
# U20 (private TASK_X64_FIRST_LEAF 67, ruling U3): OVMF only, 1: U 24.
# U21a, U21, U21b (private TASK_X64_FIRST_LEAF 70, rulings AG4, AG7): 3,
# U21a on the product's OVMF boot, U21 and U21b on the stand-in's: 1.
# A check that did not run counts as not passed.
# T1-T3 (the timer's rate set by the kernel on every boot path): 3 per
# leg, in common(): 21 per leg, U 27, L 21.
# U22 (DICT-CEIL A0000) and U15a (0x80000 refused by window 1; private
# TASK_DICT_CEILING, rulings FC12, FC13): OVMF only, 2: U 29.
EXPECTED = 1 + 4 + 10 + 29 + 1 + 21 + 3


def check(label, cond, detail=''):
    global passed
    print(f'[{"PASS" if cond else "FAIL"}] {label} {detail}', flush=True)
    if cond:
        passed += 1
    else:
        failures.append(label)


# ---- H0: BANNER is the kernel's own welcome string, host side ----
_mw = re.search(r"^msg_welcome:\s+db\s+'([^']*)'", _asm, re.M)
check('H0 BANNER equals forth.asm msg_welcome', bool(_mw) and _mw.group(1) == BANNER,
      f'(read {_mw.group(1)!r})' if _mw else '(no msg_welcome in forth.asm)')

# ---- H1, H2: the multiboot2 header, host side ----
r = subprocess.run(['grub-file', '--is-x86-multiboot2', IMG])
check('H1 grub-file --is-x86-multiboot2 accepts the image', r.returncode == 0, f'(rc {r.returncode})')
asm = open(ASM).read()
ORG = int(re.search(r'^KERNEL_ORG\s+equ\s+0x([0-9A-Fa-f]+)', asm, re.M).group(1), 16)
KPS = int(re.search(r'^KERNEL_PADDED_SIZE\s+equ\s+0x([0-9A-Fa-f]+)', asm, re.M).group(1), 16)
data = open(IMG, 'rb').read()
offs = [o for o in range(0, 32768, 8) if data[o:o + 4] == struct.pack('<I', 0xE85250D6)]
h2 = []
if len(offs) == 1:
    o = offs[0]
    magic, arch, hlen, csum = struct.unpack_from('<IIII', data, o)
    h2.append(('checksum', (magic + arch + hlen + csum) & 0xFFFFFFFF == 0 and arch == 0))
    tags, q = {}, o + 16
    while q < o + hlen:
        ttype, tflags, tsize = struct.unpack_from('<HHI', data, q)
        tags[ttype] = data[q:q + tsize]
        if ttype == 0:
            break
        q += (tsize + 7) & ~7
    a = tags.get(2)
    if a:
        haddr, laddr, lend, bend = struct.unpack_from('<IIII', a, 8)
        h2 += [('load_addr = KERNEL_ORG', laddr == ORG),
               ('header_addr matches the file offset', haddr - laddr == o - 512),
               ('load_end = KERNEL_ORG + KERNEL_PADDED_SIZE', lend == ORG + KPS and bend in (0, lend))]
    else:
        h2.append(('address tag present', False))
    e = tags.get(3)
    h2.append(('entry tag points into the kernel',
               bool(e) and ORG <= struct.unpack_from('<I', e, 8)[0] < ORG + KPS))
    h2.append(('end tag present', 0 in tags))
check('H2 header: one, 8-aligned, in the first 32 KiB, tags consistent',
      len(offs) == 1 and all(ok for _, ok in h2),
      f'(magic at {offs}; {[n for n, ok in h2 if not ok] or "all tags ok"})')

# ---- H4: the font's license travels with the image ----
check('H4 make-uefi-usb.sh writes FONT-LICENSE.txt next to forth.img',
      '--license "$MOUNTPOINT/FONT-LICENSE.txt"' in src)

# ---- H3: the console font, where the kernel looks for it ----
spec_wc = __import__('importlib.util').util.spec_from_file_location(
    'wc', os.path.join(ROOT, 'tools', 'write-catalog.py'))
wc = __import__('importlib.util').util.module_from_spec(spec_wc)
spec_wc.loader.exec_module(wc)
m_fb = re.search(r'^FONT_BLK\s+equ\s+(\d+)', asm, re.M)
FONT_BLK = int(m_fb.group(1)) if m_fb else -1
fres = getattr(wc, 'FONT_RESERVED', None)
check('H3 the font: FONT_BLK = write-catalog FONT_RESERVED.start, FNT1 there in the image',
      fres is not None and FONT_BLK == fres.start and font_from_image()[:6] == b'FNT1\x01\xff'
      and all(any(font_from_image()[c * 16:c * 16 + 16]) for c in range(1, 255) if c != 0x20),
      f'(FONT_BLK {FONT_BLK}, FONT_RESERVED {fres}, header {font_from_image()[:8]!r})')

for f in (OVMF_CODE, OVMF_VARS, MEMDISK, IMG):
    if not os.path.exists(f):
        die(3, f'INSTRUMENT FAIL: missing {f}')

# ---- build the stick replica, rootless ----
work = tempfile.mkdtemp(prefix='uefi1-')
try:
    mnt = os.path.join(work, 'esp')             # stands for $MOUNTPOINT
    os.makedirs(os.path.join(mnt, 'boot', 'grub'))
    os.makedirs(os.path.join(mnt, 'EFI', 'BOOT'))
    shutil.copy(MEMDISK, os.path.join(mnt, 'memdisk'))
    shutil.copy(IMG, os.path.join(mnt, 'forth.img'))
    run([sys.executable, os.path.join(ROOT, 'tools', 'make_font_blocks.py'), '--license',
         os.path.join(mnt, 'FONT-LICENSE.txt')])
    open(os.path.join(mnt, 'boot', 'grub', 'grub.cfg'), 'w').write(grub_cfg)
    run(['grub-mkstandalone', '--format=x86_64-efi',
         f'--output={mnt}/EFI/BOOT/BOOTX64.EFI',
         '--locales=', '--fonts=', '--themes=',
         f'boot/grub/grub.cfg={mnt}/boot/grub/grub.cfg'])

    with open(OUT, 'wb') as f:
        f.truncate(DISK_MIB * 1024 * 1024)
    # Determinism (owner ruling 2026-09-28): the replica's sha must repeat
    # run to run.  Measured sources of drift: sgdisk's random disk and
    # partition GUIDs, and FAT directory timestamps.  All three pinned.
    run(['sgdisk', '--zap-all', OUT])
    run(['sgdisk', '-n', '1:2048:+1M', '-t', '1:ef02', '-c', '1:BIOS Boot', OUT])
    run(['sgdisk', '-n', '2:0:0', '-t', '2:ef00', '-c', '2:EFI System', OUT])
    run(['sgdisk', '-U', 'F0E7B007-0000-4000-8000-000000000000',
         '-u', '1:F0E7B007-0000-4000-8000-000000000001',
         '-u', '2:F0E7B007-0000-4000-8000-000000000002', OUT])
    info = run(['sgdisk', '-i', '2', OUT]).stdout
    first = int(re.search(r'First sector: (\d+)', info).group(1))
    last = int(re.search(r'Last sector: (\d+)', info).group(1))
    esp = os.path.join(work, 'esp.fat')
    with open(esp, 'wb') as f:
        f.truncate((last - first + 1) * 512)
    epoch = 1790000000                          # fixed; any constant
    env = dict(os.environ, MTOOLS_SKIP_CHECK='1', SOURCE_DATE_EPOCH=str(epoch))
    # fixed volume ID; --invariant fixes the label entry's time (mkfs.fat
    # ignores SOURCE_DATE_EPOCH, measured 2026-09-28)
    run(['mkfs.fat', '-F', '32', '-n', 'FORTHBOOT', '--invariant', '-i', 'F0E7B007', esp], env=env)
    for dp, _, fs in os.walk(mnt):
        for f in fs:
            os.utime(os.path.join(dp, f), (epoch, epoch))
    for d in ('/boot', '/boot/grub', '/EFI', '/EFI/BOOT'):
        run(['mmd', '-i', esp, '::' + d], env=env)
    for rel in ('memdisk', 'forth.img', 'FONT-LICENSE.txt', 'boot/grub/grub.cfg', 'EFI/BOOT/BOOTX64.EFI'):
        run(['mcopy', '-m', '-i', esp, os.path.join(mnt, rel), '::/' + rel], env=env)
    run(['dd', f'if={esp}', f'of={OUT}', 'bs=512', f'seek={first}', 'conv=notrunc',
         'status=none'])
    nbios = bios_half(OUT, 2048, 2048, work)
    print(f'stick replica {OUT}: GPT, ESP sectors {first}-{last}, BIOS core {nbios} sectors, '
          f'sha256 {hashlib.sha256(open(OUT, "rb").read()).hexdigest()[:16]}')

    def boot(fw, img=OUT, name=None):
        """Boot a replica (the stick's by default); return (socket or None,
        serial text, ok seen).  name tags the pidfile, stderr and log."""
        name = name or fw
        # phase 0 discovery: values no firmware default can produce
        argv = ['qemu-system-x86_64', '-M', 'q35', '-m', '512',
                '-smbios', 'type=1,manufacturer=ForthGate,product=Phase0',
                '-smbios', 'type=0,vendor=ForthGateBIOS,version=P0.1',
                '-cpu', 'qemu64,vendor=ForthGateCPU']
        if fw == 'ovmf':
            vars_copy = os.path.join(work, 'vars.fd')
            shutil.copy(OVMF_VARS, vars_copy)
            argv += ['-drive', f'if=pflash,format=raw,readonly=on,file={OVMF_CODE}',
                     '-drive', f'if=pflash,format=raw,file={vars_copy}']
        pf = qemu_pid.pidfile(f'uefi-boot-{name}')
        atexit.register(qemu_pid.kill_pidfile, pf)
        errf = os.path.join(work, f'qemu-{name}.stderr')
        q = subprocess.Popen(
            argv + ['-drive', f'if=none,id=stick,format=raw,file={img}',
                    '-device', 'qemu-xhci', '-device', 'usb-storage,drive=stick',
                    '-display', 'none', '-net', 'none', '-no-reboot', '-pidfile', pf,
                    '-monitor', f'tcp:127.0.0.1:{MON},server=on,wait=off',
                    '-serial', f'tcp:127.0.0.1:{PORT},server=on,wait=on'],
            stdout=subprocess.DEVNULL, stderr=open(errf, 'w'))
        # Our QEMU owns both ports before the connect, or the run stops naming
        # why (a QEMU that exited, e.g. on an image lock).  wait=on: the guest
        # does not start until this client attaches, so no firmware or GRUB
        # output is lost before the connect.
        qemu_pid.wait_started(q, pf, [PORT, MON], f'uefi-boot ({name})', errf)
        s, t0 = None, time.time()
        while s is None and time.time() - t0 < 10:
            try:
                s = socket.create_connection(('127.0.0.1', PORT), timeout=1)
            except OSError:
                time.sleep(0.2)
        if s is None:
            die(3, f'INSTRUMENT FAIL: no serial listener on {PORT} ({fw})')
        s.settimeout(1)
        raw, ok, plain = b'', False, ''
        while time.time() - t0 < WAIT and q.poll() is None:
            try:
                d = s.recv(65536)
                if not d:
                    break
                raw += d
            except socket.timeout:
                pass
            except OSError as e:
                print(f'[{fw}] serial closed: {e!r}; QEMU stderr: {open(errf).read().strip()[-200:]!r}')
                break
            plain = re.sub(r'\x1b\[[0-9;?]*[A-Za-z]', '', raw.decode('utf-8', 'replace'))
            if plain.find(BANNER) >= 0 and plain.rstrip().endswith('ok'):
                ok = True
                break
            if re.search(r'MB2: REFUSED: [^\r\n]*\r?\n', plain):
                break                   # the kernel halts after a refusal
        open(f'{img}.{fw}.serial.log', 'w').write(plain)
        print(f'[{name}] serial: {len(plain)} bytes after {time.time() - t0:.0f} s; banner + ok: {ok}')
        for l in [l for l in plain.splitlines() if l.startswith('MB2:')]:
            print(f'  | {l}')
        return s, plain, ok, (pf, q)

    def send(s, cmd, budget=30):
        rep, how = ser.send_until_prompt(s, cmd, budget=budget)
        body = rep.split('\r\n', 1)[1] if '\r\n' in rep else ''
        print(f'>>> {cmd}\n    {body.strip()[-200:]!r}  [{how}]', flush=True)
        return body

    def last_num(b):
        v = re.findall(r'(-?[0-9A-F]+) ok', b)
        return v[-1] if v else None

    def common(fw, s, tag):
        """I2/I3 and the boot report, on either firmware."""
        b = send(s, 'DECIMAL BOOT-MODE .')
        want = '3' if fw == 'ovmf' else '1'
        check(f'{tag}1 BOOT-MODE = {want} ({"UEFI multiboot2" if fw == "ovmf" else "BIOS memdisk"})',
              last_num(b) == want, f'({b.strip()!r})')
        b = send(s, 'S" HELLO-APP" LOAD-VOCAB', 90)
        b2 = send(s, "ALSO HELLO-APP ' HELLO-RUN DROP PREVIOUS")
        check(f'{tag}2 HELLO-APP loads from blocks and HELLO-RUN is found',
              'HELLO-APP present, skipped' not in b and not re.search(r'\S+ \? ', b) and '?' not in b2,
              f'(load {b.strip()[-120:]!r}; {b2.strip()!r})')
        b = send(s, 'ONLY FORTH DEFINITIONS ALSO AUTO-DETECT AUTO-DETECT-REPORT PREVIOUS')
        want = 'Boot: UEFI (multiboot2)' if fw == 'ovmf' else 'Boot: BIOS (memdisk)'
        check(f'{tag}3 AUTO-DETECT-REPORT says {want!r}', want in b, f'({b.strip()[:160]!r})')
        b = send(s, 'ONLY FORTH DEFINITIONS DECIMAL DEPTH .')
        check(f'{tag}4 DEPTH 0', last_num(b) == '0', f'({b.strip()!r})')
        # T1-T3: the kernel sets the timer chip at boot on every path, so a
        # tick is the same length whatever the firmware left (QEMU's
        # firmwares both leave 18.2 a second).  T2 counts TICK-COUNT over
        # 3 seconds of the clock chip, each read taken with no update in
        # progress.  T3: TIMER-CHECK, the check the boot runs once, passes;
        # with IRQ0 masked at the interrupt controller it prints its
        # warning and gives 0; IRQ0 is unmasked again in the same line.
        b = send(s, 'DECIMAL TICK-HZ-BOOT .')
        check(f'{tag}T1 TICK-HZ-BOOT = 100', last_num(b) == '100', f'({b.strip()!r})')
        send(s, ': T-U 138 112 OUTB 113 INB 128 AND ; : T-S BEGIN T-U 0= UNTIL 128 112 OUTB 113 INB ; '
                ': T-E T-S BEGIN DUP T-S <> UNTIL DROP ;')
        b = send(s, ': T-R T-E TICK-COUNT @ 3 0 DO T-E LOOP TICK-COUNT @ SWAP - 0 112 OUTB ; T-R .')
        n = last_num(b)
        check(f'{tag}T2 TICK-COUNT moves 298 to 302 in 3 seconds of the clock chip (100 a second)',
              n is not None and n.isdigit() and 298 <= int(n) <= 302, f'({b.strip()!r})')
        b = send(s, 'TIMER-CHECK .')
        # (TIMER-CHECK first: a kernel without the word stops the line there,
        # before IRQ0 is masked.)
        b2 = send(s, 'TIMER-CHECK DROP 33 INB 1 OR 33 OUTB TIMER-CHECK 33 INB 254 AND 33 OUTB . DEPTH .')
        check(f'{tag}T3 TIMER-CHECK -1; with IRQ0 masked, the warning and 0; DEPTH 0',
              last_num(b) == '-1' and 'TIMER: no PIT ticks; bind another timer' in b2
              and b2.split()[-3:-1] == ['0', '0'], f'({b.strip()!r}; {b2.strip()!r})')
        # PCI-TYPES and the xHCI BAR: OVMF puts it above 4 GiB (64-bit BAR,
        # 0xC0_0000_0000, measured 2026-10-12); SeaBIOS below
        b = send(s, 'USING PCI-ENUM PCI-TYPES ONLY FORTH DEFINITIONS')
        usb = [l for l in b.splitlines() if 'USB host' in l]
        if fw == 'ovmf':
            # the truth for this run: QEMU's own view of the xHCI BAR0 (OVMF
            # places it by the CPU's address width: 0xC000000000 with the
            # default CPU, measured 2026-10-12; 0x800000000 with this gate's
            # -cpu qemu64,vendor=...)
            m = re.search(r'USB controller:.*?BAR0: 64 bit memory at 0x([0-9a-f]+)', mon_cmd('info pci'), re.S)
            bar = int(m.group(1), 16) if m else 0
            hi, lo = bar >> 32, bar & 0xFFFFFFFF
            want = f"0x{hi:08X}{lo:08X}" if hi > 0xFF else f"0x{hi:02X}{lo:08X}"
            check(f'{tag}9 PCI-TYPES: the xHCI 64-bit BAR in full ({want}, as QEMU reports it), flagged unreachable',
                  bar > 0xFFFFFFFF and any(f' MMIO {want} ' in l and 'above 4 GiB: unreachable' in l for l in usb),
                  f'(QEMU BAR0 {bar:#x}; {usb})')
        else:
            check(f'{tag}9 PCI-TYPES: the xHCI base below 4 GiB, 8 hex digits, no flag',
                  bool(usb) and re.search(r' at [0-9A-F]{2} [0-9A-F]{2} [0-9A-F]{2} MMIO [0-9A-F]{8}\b', usb[0]) is not None
                  and 'unreachable' not in usb[0], f'({usb})')
        discovery(fw, s, tag)
        screens(fw, s, tag)
        # FORTH83's DOES> on this boot path (private TASK_FORTH83_VOCAB, check D):
        # a child runs code laid in the dictionary, under OVMF and SeaBIOS
        b = send(s, 'ONLY FORTH DEFINITIONS DECIMAL S" FORTH83" LOAD-VOCAB', 90)
        b2 = send(s, 'ALSO FORTH83 : MC CREATE , DOES> @ ; 42 MC XM  XM .')
        check(f'{tag}30 FORTH83 loads and a DOES> child answers 42',
              'not found' not in b and last_num(b2) == '42', f'(load {b.strip()[-80:]!r}; {b2.strip()[-80:]!r})')

    def discovery(fw, s, tag):
        """HAL phase 0 (docs/TASK_HAL_DISCOVERY.md): SMBIOS, CPUID, ACPI,
        read-only, from this firmware."""
        for v in ('SMBIOS', 'CPUINFO', 'ACPI'):
            send(s, f'S" {v}" LOAD-VOCAB', 90)
        b = send(s, 'ONLY FORTH DEFINITIONS ALSO SMBIOS SMBIOS. SYSTEM. PREVIOUS')
        ssrc = '(EFI configuration table)' if fw == 'ovmf' else '(legacy scan)'
        check(f'{tag}10 SMBIOS {ssrc}: SYSTEM. prints Manufacturer: ForthGate, Product: Phase0',
              ssrc in b and 'Manufacturer: ForthGate' in b and 'Product: Phase0' in b, f'({b.strip()[:200]!r})')
        b = send(s, 'ALSO CPUINFO CPU-VENDOR. CPU-FEATURES. PREVIOUS')
        feats = dict(re.findall(r'\b([A-Z0-9]+) ([01])\b', b))
        check(f'{tag}11 CPUID: vendor ForthGateCPU; PAE 1, SSE2 1, HYPERVISOR 1, AVX 0',
              'Vendor: ForthGateCPU' in b and feats.get('PAE') == '1' and feats.get('SSE2') == '1'
              and feats.get('HYPERVISOR') == '1' and feats.get('AVX') == '0', f'({b.strip()[:200]!r})')
        b = send(s, 'ALSO ACPI ACPI. ACPI-TABLES PREVIOUS')
        rows = re.findall(r'^([A-Z0-9_]{4}) ([0-9A-F]{8}) len ([0-9A-F]{8}) (ok|BAD)\s*$', b, re.M)
        sigs = {r[0]: r[3] for r in rows}
        src, root = ('multiboot2 copy', 'XSDT') if fw == 'ovmf' else ('legacy scan', 'RSDT')
        check(f'{tag}12 ACPI: RSDP from the {src}, tables through the {root}, FACP and APIC with good checksums',
              src in b and f'{root} at' in b and sigs.get('FACP') == 'ok' and sigs.get('APIC') == 'ok'
              and 'BAD' not in sigs.values(), f'({b.strip()[:240]!r})')
        b = send(s, 'ONLY FORTH DEFINITIONS ALSO SMBIOS BIOS. PREVIOUS')
        btag = 'U16' if fw == 'ovmf' else 'L14'
        check(f'{btag} BIOS. prints BIOS vendor: ForthGateBIOS, BIOS version: P0.1',
              'BIOS vendor: ForthGateBIOS' in b and 'BIOS version: P0.1' in b, f'({b.strip()[:200]!r})')
        span(s, 'U' if fw == 'ovmf' else 'L')
        if fw == 'ovmf':
            fwmem(s)
            xlwin(s)
            ramfix(s)
        b = send(s, 'ONLY FORTH DEFINITIONS DECIMAL DEPTH .')
        check(f'{tag}13 DEPTH 0 after discovery', last_num(b) == '0', f'({b.strip()!r})')

    def span(s, leg):
        """U17/U18, L15/L16: FW-SPAN? checks the whole range."""
        t1, t2 = ('U17', 'U18') if leg == 'U' else ('L15', 'L16')
        send(s, 'ONLY FORTH DEFINITIONS ALSO FWMEM HEX 0 FW-SAY !')
        bo = send(s, 'FFF00 MB2-OWNED . FFF00 MB2-MEMTYPE .')
        ctl = re.findall(r'(\d+) (\d+) ok', bo)
        firmware = bool(ctl) and ctl[-1][0] == '0' and ctl[-1][1] != '1'
        print(f'(not scored) start-only check at FFF00: '
              f'{send(s, "FFF00 S\" Probe\" FW-FOLLOW? .").strip()!r}', flush=True)
        b = send(s, 'FFF00 200 S" Probe" FW-SPAN? .')
        check(f'{t1} a range from firmware memory (FFF00, control: not owned, type not 1) into window 2 '
              'is refused by name, flag 0',
              firmware and 'Probe at 000FFF00-001000FF: ForthOS memory (window 2), not followed' in b
              and last_num(b) == '0', f'(control {bo.strip()!r}; {b.strip()!r})')
        b1 = send(s, 'FFF00 100 S" Probe" FW-SPAN? .')
        b2 = send(s, 'FFFFFF00 800 S" Probe" FW-SPAN? .')
        b3 = send(s, 'FFF00 S" Probe" FW-FOLLOW? .')
        check(f'{t2} ending before the window passes, silent; a range past 4 GiB saturates (passes); '
              'the start alone passes',
              all(last_num(x) == '-1' and 'Probe' not in x and '?' not in x for x in (b1, b2, b3)),
              f'({b1.strip()!r}; {b2.strip()!r}; {b3.strip()!r})')
        send(s, 'PREVIOUS DECIMAL')

    def ramfix(s):
        """U20 (OVMF; private TASK_X64_FIRST_LEAF 67, owner ruling U3): every
        fixed row from 1 MB to 0x3400000 lies in type-1 memory or ForthOS's
        own under OVMF, whose ACPI NVS at 0x800000 ends the type-1 entry at
        1 MB; RAM-USABLE answers figure (a) (measured on the scratch build,
        -m 512) and does not refuse."""
        b = send(s, 'ONLY FORTH DEFINITIONS HEX MMAP-FROM . RAM-USABLE . DECIMAL', 30)
        b2 = send(s, 'DEPTH .')
        check('U20 RAM-USABLE on UEFI: MMAP-FROM 1, figure (a) 1F9C8000, the fixed rows pass '
              '(no "RAM too small"), DEPTH 0',
              '1 1F9C8000 ' in b and 'RAM too small' not in b and last_num(b2) == '0',
              f'({b.strip()[-160:]!r}; {b2.strip()!r})')

    # ---- U21a, U21, U21b (private TASK_X64_FIRST_LEAF 70): the module's
    # place.  The sum: 32-bit little-endian cells added modulo 2^32, the
    # same on the host and in the machine.
    def image_sum(b):
        return sum(struct.unpack(f'<{len(b) // 4}I', b)) & 0xFFFFFFFF

    def module_sum(s, size):
        send(s, 'ONLY FORTH DEFINITIONS HEX')
        send(s, ': MSUM ( a n -- s ) OVER + SWAP 0 ROT ROT DO I @ + 4 +LOOP ;')
        b = send(s, f'28098 @ {size:X} MSUM U. DECIMAL', 90)
        return last_num(b)

    def fit_keepouts(plain, mod_lo, mod_hi):
        """What MB2-FIT keeps off, read from forth.asm and the boot's
        report: the two windows, the kernel, its two stacks, the fixed
        rows, the info block, the module."""
        rows = re.search(r'^fixed_rows:\n(.*?)^fixed_rows_end:', asm, re.M | re.S)
        keep = [(int(a, 16), int(b, 16)) for a, b in
                re.findall(r'dd 0x([0-9A-Fa-f]+), 0x([0-9A-Fa-f]+)', rows.group(1) if rows else '')]
        keep += [(0x500, 0x80000), (0x100000, 0x400000), (ORG, ORG + KPS),
                 (0x500, 0x7000), (ORG + KPS, 0x28000), (mod_lo, mod_hi)]
        mi = re.search(r'MB2: info block ([0-9A-F]{8})-([0-9A-F]{8})', plain)
        if mi:
            keep.append((int(mi.group(1), 16), int(mi.group(2), 16)))
        return keep, bool(rows) and bool(mi)

    def largest_run(entries, keep):
        """The longest run of free 64 KB granules from 0x400000 below 4 GiB,
        first of its length: (start, length).  A granule is free when it
        lies wholly in type-1 entries and meets nothing in keep."""
        ones = sorted((lo, hi) for lo, hi, t in entries if t == 1)
        top = max((hi for lo, hi in ones), default=0)

        def free(g):
            e = g + 0x10000
            if any(g < hi and lo < e for lo, hi in keep):
                return False
            at = g
            for lo, hi in ones:
                if lo <= at < hi:
                    at = hi
                if at >= e:
                    return True
            return at >= e
        best, run, start, g = (0, 0), 0, 0, 0x400000
        while g < top:
            if free(g):
                if run == 0:
                    start = g
                run += 0x10000
                if run > best[1]:
                    best = (start, run)
            else:
                run = 0
            g += 0x10000
        return best

    def xlwin(s):
        """U19 (OVMF; private TASK_S3B_FIRST_FUNCTION_WITH_CALLS ruling 9):
        S3a's program window on a UEFI boot, where the boot module is in
        memory. XL-BLOCK loads from blocks; XL-CLAIM answers 0 and the
        window is ours; the kernel owns nothing in it (MB2-OWNED-IN 0); its
        first and last byte are usable RAM in the firmware's map
        (MB2-MEMTYPE 1); the control: the module's own start is owned (3);
        XL-FREE writes the whole window, and then DEPTH 0."""
        mod = boot5.get('mod', 0)
        b0 = send(s, 'ONLY FORTH DEFINITIONS DECIMAL S" XL-BLOCK" LOAD-VOCAB', 120)
        b = send(s, 'ALSO XL-BLOCK HEX XL-CLAIM . XL-MINE @ . '
                    'XL-WIN XL-WSIZE MB2-OWNED-IN . XL-WIN MB2-MEMTYPE . '
                    f'XL-WIN XL-WSIZE + 1- MB2-MEMTYPE . {mod:X} 1000 MB2-OWNED-IN .', 60)
        m = re.findall(r'((?:-?[0-9A-F]+ ){6})ok', b)
        got = m[-1].split() if m else None
        b2 = send(s, 'XL-FREE ONLY FORTH DEFINITIONS DECIMAL DEPTH .', 60)
        check('U19 the S3a window on UEFI: XL-BLOCK loads, the claim answers 0 and holds, '
              'the kernel owns none of it, its first and last byte are usable RAM (type 1), '
              'the module start is owned (3, control); XL-FREE, DEPTH 0',
              got == ['0', '-1', '0', '1', '1', '3'] and mod > 0 and last_num(b2) == '0'
              and 'XL fault' not in b,
              f'(got {got}, module {mod:#x}; {b0.strip()[-120:]!r}; {b.strip()[-160:]!r}; '
              f'{b2.strip()!r})')

    def fwmem(s):
        """U14/U15 (docs/TASK_HAL_FWMEM.md): firmware addresses are looked
        up in the multiboot2 memory map before they are followed."""
        def path(b, name):
            m = re.search(rf'^{name} at ([0-9A-F]{{8}})(?:-[0-9A-F]{{8}})? type ([0-9]+) ', b, re.M)
            return (int(m.group(1), 16), int(m.group(2))) if m else None

        def last(b, name):
            m = re.search(rf'^{name} at [0-9A-F]{{8}}-([0-9A-F]{{8}}) type ', b, re.M)
            return int(m.group(1), 16) if m else None
        b = send(s, 'ONLY FORTH DEFINITIONS ALSO SMBIOS SMBIOS. PREVIOUS')
        st, ct = path(b, 'EFI system table'), path(b, 'EFI configuration table')
        ep, tb = path(b, 'SMBIOS entry point'), path(b, 'SMBIOS table')
        named = re.search(r'SMBIOS [23]\.x table at ([0-9A-F]{8}) len ([0-9A-F]{8})', b)
        tb_last = last(b, 'SMBIOS table')
        b2 = send(s, 'ALSO ACPI ACPI-TABLES PREVIOUS')
        xs, xs_last = path(b2, 'ACPI XSDT'), last(b2, 'ACPI XSDT')
        xl = re.findall(r'([0-9A-F]+) ok', send(s, f'HEX {boot5.get("root", 0):X} 4 + @ U. DECIMAL'))
        fw_t = lambda p: p is not None and 2 <= p[1] <= 4
        check('U14 the follow check prints each firmware address with its map type: system table '
              '(= boot line), configuration table, SMBIOS entry point and table, ACPI XSDT (= boot line)',
              all(fw_t(p) for p in (st, ct, ep, tb, xs)) and bool(boot5)
              and st == (boot5['st'], boot5['st_t']) and xs == (boot5['root'], boot5['root_t'])
              and bool(named) and tb[0] == int(named.group(1), 16)
              and tb_last == tb[0] + int(named.group(2), 16) - 1
              and bool(xl) and xs_last == xs[0] + int(xl[-1], 16) - 1,
              f'(st {st} ct {ct} ep {ep} tb {tb} last {tb_last} xsdt {xs} last {xs_last} len {xl}; '
              f'boot {boot5}; {b.strip()[:300]!r})')
        mod = boot5.get('mod', 0)
        probes = [(mod, 'module'), (0x7E00, 'window 1'), (0x100000, 'window 2'),
                  (int(SHADOW, 16), 'window 1')]
        send(s, 'ONLY FORTH DEFINITIONS ALSO FWMEM HEX 0 FW-SAY !')
        res = []
        for a, owner in probes:
            b = send(s, f'{a:X} S" Probe" FW-FOLLOW? .')
            res.append(f'Probe at {a:08X}: ForthOS memory ({owner}), not followed' in b and last_num(b) == '0')
        b = send(s, f'{boot5.get("st", 0):X} S" Probe" FW-FOLLOW? .')
        passes = last_num(b) == '-1' and 'Probe at' not in b
        b8 = send(s, '80000 S" Probe" FW-FOLLOW? .')
        send(s, 'PREVIOUS DECIMAL')
        check('U15 FW-FOLLOW? refuses the module, windows 1-2 and the console buffer by name and '
              'owner (flag 0); the system table passes, silent', all(res) and passes and mod > 0,
              f'(refusals {res}, system table {passes}, module {mod:#x})')
        check('U15a FW-FOLLOW? refuses 0x80000 by window 1 (flag 0): window 1 runs to DICT-CEIL',
              'Probe at 00080000: ForthOS memory (window 1), not followed' in b8 and last_num(b8) == '0',
              repr(b8.strip()[-90:]))
        b = send(s, 'HEX DICT-CEIL . DECIMAL')
        check('U22 DICT-CEIL = A0000 (the end of the type-1 entry at 0, MMAP-FROM 1)',
              last_num(b) == 'A0000', repr(b.strip()[-80:]))

    def raw_send(s, text, settle=3.0):
        """Type TEXT (an app owns the keyboard: no prompt to wait for),
        then read for SETTLE seconds."""
        s.sendall(text.encode())
        t0, got = time.time(), b''
        while time.time() - t0 < settle:
            try:
                got += s.recv(65536)
            except socket.timeout:
                pass
        return got.decode('ascii', 'replace')

    def screen_mem(addr, name, size=4000):
        path = os.path.join(work, name)
        # quoted: HMP reads `4000 /tmp/...` as the expression 4000 / tmp...
        reply = mon_cmd(f'pmemsave 0x{addr} {size} "{path}"')
        t0 = time.time()
        while (not os.path.exists(path) or os.path.getsize(path) < size) and time.time() - t0 < 5:
            time.sleep(0.1)
        if not os.path.exists(path) or os.path.getsize(path) < size:
            die(3, f'INSTRUMENT FAIL: pmemsave wrote no screen memory; monitor said {reply[-300:]!r}')
        return open(path, 'rb').read()

    def text_of(mem):
        return ''.join(chr(mem[2 * i]) if 0x20 <= mem[2 * i] < 0x7F else ' ' for i in range(2000))

    def screens(fw, s, tag):
        """The forms and the editor draw on this firmware's screen."""
        want = SHADOW if fw == 'ovmf' else 'B8000'
        b = send(s, 'HEX ALSO HAL FB-BASE . PREVIOUS DECIMAL')
        check(f'{tag}5 the display contract: FB-BASE = {want}', last_num(b) == want, f'({b.strip()!r})')
        # the drawn cursor's cell (window step 2b): CURSOR-CELL's address,
        # read at the prompt; the cell itself with each dump (pmemsave)
        cur_addr = None
        if fw == 'ovmf':
            b = send(s, 'DECIMAL CURSOR-CELL .')
            n = last_num(b)
            cur_addr = int(n) if n and '?' not in b else None

        def cursor_at(name):
            if cur_addr is None:
                return None
            return int.from_bytes(screen_mem(f'{cur_addr:X}', name, 4), 'little', signed=True)
        # a form, in FORM-RUN's KEY loop
        send(s, 'ALSO HELLO-APP')
        raw_send(s, 'HELLO-RUN\r')
        mem = screen_mem(want, f'{fw}-hello.bin')
        check(f'{tag}6 HELLO-RUN draws its form in the screen memory', 'Hello Form Test' in text_of(mem),
              f'({text_of(mem)[:80].strip()!r})')
        inv = sum(1 for i in range(2000) if mem[2 * i + 1] == 0x70)
        check(f'{tag}6b the form uses inverse video (attribute 0x70 cells), so the colours are compared too',
              inv > 0, f'({inv} cells)')
        if fw == 'ovmf':
            dump = os.path.join(work, 'hello.ppm')
            mon_cmd(f'screendump {dump}')
            c = cursor_at('ovmf-hello-cursor.bin')
            ok, detail = screen_equals_memory(dump, mem, c) if c is not None else (False, '(no CURSOR-CELL)')
            cc = cursor_cells(dump, mem) if c is not None else None
            check('S1 the form on the framebuffer, all 2000 cells (KEY wait flush), '
                  'the cursor drawn at CURSOR-CELL and nowhere else',
                  ok and cc == [c], f'{detail} (CURSOR-CELL {c}, cursor cells {cc})')
        raw_send(s, '\x1b', 2)                   # ESC: FORM-RUN quits
        send(s, 'ONLY FORTH DEFINITIONS')
        # notepad's editor, in RAW-SCAN's wait (entered with the New button)
        send(s, 'S" NOTEPAD" LOAD-VOCAB', 90)
        send(s, 'ALSO NOTEPAD')
        raw_send(s, 'NOTEPAD-RUN\r')
        raw_send(s, '1')                          # button 1 = New: edit mode
        mem = screen_mem(want, f'{fw}-notepad.bin')
        txt = text_of(mem)
        check(f'{tag}7 notepad\'s editor draws (title, and the status line Ln1 Col1)',
              'ForthOS Notepad' in txt and 'Ln1 Col1' in txt, f'({txt[:80].strip()!r} ... {txt[-80:].strip()!r})')
        if fw == 'ovmf':
            dump = os.path.join(work, 'notepad.ppm')
            mon_cmd(f'screendump {dump}')
            c = cursor_at('ovmf-notepad-cursor.bin')
            ok, detail = screen_equals_memory(dump, mem, c) if c is not None else (False, '(no CURSOR-CELL)')
            cc = cursor_cells(dump, mem) if c is not None else None
            check('S2 the editor on the framebuffer, all 2000 cells (RAW-SCAN flush), '
                  'the cursor drawn at CURSOR-CELL and nowhere else',
                  ok and cc == [c], f'{detail} (CURSOR-CELL {c}, cursor cells {cc})')
        mon_cmd('sendkey esc')                    # leave edit mode (the keyboard ring)
        time.sleep(1)
        raw_send(s, '\x1b', 2)                   # ESC: the form quits
        b = send(s, 'ONLY FORTH DEFINITIONS DECIMAL DEPTH .')
        check(f'{tag}8 back at the prompt after both apps, DEPTH 0', last_num(b) == '0', f'({b.strip()!r})')

    # ---- UEFI: OVMF, no CSM ----
    s, plain, seen_ok, pf = boot('ovmf')
    if CONTROL not in plain:
        die(3, 'INSTRUMENT FAIL: GRUB\'s UEFI menu never reached serial -- '
               'the gate would say nothing about ForthOS; no score')
    mod = re.search(r'MB2: module ([0-9A-F]{8})-([0-9A-F]{8})', plain)
    moved = re.search(r'MB2: module moved to ([0-9A-F]{8})-([0-9A-F]{8})', plain)
    final = moved or mod                # where BLK_IMAGE_BASE must point
    wins = re.findall(r'MB2: window ([0-9A-F]{8})-([0-9A-F]{8}) available ([0-9A-F]{8}) of ([0-9A-F]{8})', plain)
    check('B2 report: module range, two windows (the console buffers inside window 1), no REFUSED',
          bool(mod) and len(wins) == 2 and 'REFUSED' not in plain
          and not any(w[0] == '00080000' for w in wins),
          f'(module {mod.groups() if mod else None}, windows {wins})')
    check('B3 banner + ok', seen_ok)
    m5 = re.search(r'MB2: ACPI RSDP bytes ([0-9A-F]{8}), SMBIOS entry point bytes ([0-9A-F]{8}), '
                   r'EFI system table ([0-9A-F]{8}) type ([0-9A-F]{8})(.*?), ACPI root ([0-9A-F]{8}) '
                   r'type ([0-9A-F]{8})(.*?), memory map ([0-9A-F]{8}) kept ([0-9A-F]{8}) dropped', plain)
    boot5 = {}
    if m5:
        g = [int(m5.group(i), 16) if i not in (5, 8) else m5.group(i) for i in range(1, 11)]
        boot5 = {'st': g[2], 'st_t': g[3], 'root': g[5], 'root_t': g[6], 'kept': g[8], 'drop': g[9],
                 'mod': int(final.group(1), 16) if final else 0}
    # GRUB 2.12 under OVMF passes no SMBIOS tag (measured 2026-10-12): SMBIOS
    # then comes from the EFI system table's configuration table
    check('B5 report: GRUB passed the ACPI RSDP (kept) and an SMBIOS tag or the EFI system table; '
          'both addresses typed from the map (2-4), not ForthOS memory; map kept, none dropped',
          bool(m5) and g[0] > 0 and (g[1] > 0 or g[2] > 0) and 2 <= g[3] <= 4 and 2 <= g[6] <= 4
          and 'ForthOS' not in g[4] + g[7] and g[8] > 0 and g[9] == 0,
          f'({m5.group(0) if m5 else [l for l in plain.splitlines() if "RSDP" in l]})')
    check('B4 framebuffer console on', 'MB2: framebuffer console on' in plain,
          f'({[l for l in plain.splitlines() if "framebuffer" in l or "font" in l]})')
    if seen_ok and mod:
        b = send(s, 'HEX 28098 @ . DECIMAL')
        check('I1 BLK_IMAGE_BASE = the module start (after any move)',
              last_num(b) == (final.group(1).lstrip('0') or '0'),
              f'(cell {last_num(b)}, module {final.group(1)}{" moved" if moved else ""})')
        # U21a: the product's overlapping move to its usual slot
        size = len(data)
        got = module_sum(s, size)
        want = '%X' % image_sum(data)
        check('U21a the product image moves to its usual slot 00400000 (overlapping its source, '
              'copied backward); the module\'s sum in the machine equals the image file\'s',
              bool(mod) and mod.group(1) == '00100000' and bool(moved)
              and moved.groups() == ('00400000', '%08X' % (0x400000 + size)) and got == want,
              f'(module {mod.groups() if mod else None}, moved {moved.groups() if moved else None}, '
              f'sum {got} want {want})')
        common('ovmf', s, 'U')
        # F1: the framebuffer shows what print_char writes
        send(s, 'PAGE')
        # split, so only the output spells UEFI4 (the echoed command line
        # reads `.( UEF) .( I4)`): F1 sees what the words print
        send(s, 'DECIMAL .( UEF) .( I4) 130 EMIT 156 EMIT 7 EMIT 234 EMIT')
        F1_text = 'UEFI4\x82\x9c\x07\xea'     # and e-acute, pound, bullet, Omega
        dump = os.path.join(work, 'screen.ppm')
        mon_cmd(f'screendump {dump}')
        check('F1 the framebuffer shows the text, glyph for glyph', *screen_matches(dump, F1_text))

        # C1-C4: the drawn cursor (window step 2b): typed characters, then
        # Ctrl+W into a KEY-based window (TH, as test_window_focus) and back
        def cursor_dump(tag):
            mem = screen_mem(SHADOW, f'cursor-{tag}.bin')
            dump = os.path.join(work, f'cursor-{tag}.ppm')
            mon_cmd(f'screendump {dump}')
            return text_of(mem), cursor_cells(dump, mem)
        send(s, 'PAGE')
        raw_send(s, 'Z', 2)
        txt, cc = cursor_dump('z')
        z = txt.rfind('Z')
        check('C1 typing Z: the one drawn cursor is on the cell after Z', z >= 0 and cc == [z + 1],
              f'(Z at {z}, cursor cells {cc})')
        raw_send(s, 'Y', 2)
        txt, cc = cursor_dump('y')
        y = txt.rfind('Y')
        check('C2 typing Y: the cursor moved to the cell after Y; Y drawn plain',
              y == z + 1 and cc == [y + 1], f'(Y at {y}, cursor cells {cc})')
        raw_send(s, '\x08\x08', 1)
        bad = []
        for cmd in ('ONLY FORTH DEFINITIONS DECIMAL ALSO HAL', 'S" WINDOW" LOAD-VOCAB',
                    'ALSO UI-CORE ALSO WINDOW', 'VARIABLE TN VARIABLE TACT VARIABLE TFS',
                    ': TH 0 TN ! WIN-ACTIVE TACT ! FOCUS-SWITCH TFS ! 40 5 CURSOR-AT'
                    ' BEGIN KEY DUP 23 = IF DROP EXIT THEN TN @ 0 1 WIN-AT C! 1 TN +! AGAIN ;',
                    '0 0 80 17 WIN-NEW .', "' TH 1 WIN-KEYS!", 'PAGE'):
            b = send(s, cmd, 90)
            if '?' in b:
                bad.append((cmd[:40], b.strip()[-60:]))
        raw_send(s, 'Q', 2)
        txt, _ = cursor_dump('q')
        q = txt.rfind('Q')
        raw_send(s, '\x17', 2)
        txt, cc = cursor_dump('in')
        check('C3 Ctrl+W into the window: the one drawn cursor is at TH\'s 40 5 CURSOR-AT (cell 440)',
              not bad and cc == [440], f'(setup {bad}; cursor cells {cc})')
        raw_send(s, '\x17', 2)
        txt, cc = cursor_dump('back')
        check('C4 Ctrl+W back: the one drawn cursor is on the console line, the cell after Q',
              q >= 0 and cc == [q + 1], f'(Q at {q}, cursor cells {cc})')
        raw_send(s, '\x08', 1)
        send(s, '')
    s.close()
    qemu_pid.kill_pidfile(pf[0])
    pf[1].wait(timeout=10)              # reaped: its ports and image lock are free

    # ---- legacy: SeaBIOS, the same image ----
    s, plain, seen_ok, pf = boot('seabios')
    check('L0 SeaBIOS: banner + ok from the same image', seen_ok)
    if seen_ok:
        common('seabios', s, 'L')
    s.close()
    qemu_pid.kill_pidfile(pf[0])
    pf[1].wait(timeout=10)

    # ---- U21, U21b: the stand-in, OVMF (private TASK_X64_FIRST_LEAF 70) ----
    BIG = 5050880                       # the card image's size (69f)
    fill = b''.join(hashlib.sha256(i.to_bytes(4, 'little')).digest()
                    for i in range((BIG - len(data)) // 32 + 1))[:BIG - len(data)]
    big = data + fill
    bigf = os.path.join(work, 'forth-big.img')
    open(bigf, 'wb').write(big)
    OUT2 = OUT.replace('.img', '-big.img')
    shutil.copy(OUT, OUT2)
    run(['mcopy', '-o', '-i', f'{OUT2}@@{first * 512}', bigf, '::/forth.img'], env=env)
    print(f'stand-in {BIG} bytes, sha256 {hashlib.sha256(big).hexdigest()[:16]}, sum {image_sum(big):08X}; '
          f'replica {OUT2}')
    s, plain, seen_ok, pf = boot('ovmf', OUT2, 'ovmf-big')
    mod = re.search(r'MB2: module ([0-9A-F]{8})-([0-9A-F]{8})', plain)
    moved = re.search(r'MB2: module moved to ([0-9A-F]{8})-([0-9A-F]{8})', plain)
    u21 = {'module': mod.groups() if mod else None, 'moved': moved.groups() if moved else None,
           'ok': seen_ok, 'refused': [l for l in plain.splitlines() if 'REFUSED' in l]}
    ok21 = (bool(mod) and mod.groups() == ('00100000', '%08X' % (0x100000 + BIG)) and bool(moved)
            and moved.groups() == ('00900000', '%08X' % (0x900000 + BIG)) and seen_ok and not u21['refused'])
    ok21b, d21b = False, '(no boot)'
    if seen_ok:
        b = send(s, 'ONLY FORTH DEFINITIONS HEX 28098 @ U. DECIMAL')
        u21['base'] = last_num(b)
        u21['sum'], u21['want'] = module_sum(s, BIG), '%X' % image_sum(big)
        b = send(s, 'ONLY FORTH DEFINITIONS HEX MMAP-FROM . RAM-USABLE . DECIMAL', 30)
        u21['ram'] = b.strip()[-80:]
        ok21 = (ok21 and u21['base'] == '900000' and u21['sum'] == u21['want']
                and 'RAM too small' not in b and re.search(r'\b1 [0-9A-F]+ ok', b) is not None)
        # U21b: MB2-FIT against the host's reading of the same map
        send(s, 'HEX : MDUMP MB2-MMAP 0 DO DUP @ U. DUP 4 + @ U. DUP 8 + @ U. CR C + LOOP DROP ;')
        b = send(s, 'MDUMP DECIMAL', 30)
        ents = [(int(a, 16), int(c, 16), int(t, 16)) for a, c, t in
                re.findall(r'^([0-9A-F]+) ([0-9A-F]+) ([0-9A-F]+) *\r?$', b, re.M)]
        keep, read = fit_keepouts(plain, 0x900000, 0x900000 + BIG)
        wcb = last_num(send(s, 'ONLY FORTH DEFINITIONS HEX WC-BASE @ U. DECIMAL', 30))
        if wcb and wcb != '0':
            keep.append((int(wcb, 16), int(wcb, 16) + 0x4000))  # WE7: FB-WC's tables
        start, size = largest_run(ents, keep)
        b1 = send(s, f'HEX {size:X} MB2-FIT U. DECIMAL', 30)
        b2 = send(s, f'HEX {size + 0x10000:X} MB2-FIT U. DECIMAL', 30)
        line = f'MB2: REFUSED: no type-1 run holds the module (size {size + 0x10000:08X})'
        ok21b = (bool(ents) and read and size > 0 and last_num(b1) == '%X' % start
                 and last_num(b2) == '0' and line in b2)
        d21b = (f'(map {len(ents)} entries, keep-outs read {read}, WC-BASE {wcb}, largest run {start:08X}+{size:X}; '
                f'{b1.strip()[-60:]!r}; {b2.strip()[-120:]!r})')
        # AG3: REGION keeps off the module; MAP-BASE at its usual slot
        b = send(s, 'ONLY FORTH DEFINITIONS HEX 900000 10000 S" PROBE" REGION U. '
                    '1000000 1400000 S" MAP-BASE" REGION U. DECIMAL', 30)
        u21['regions'] = re.findall(r'([0-9A-F]+) ([0-9A-F]+) +ok', b)
        b2 = send(s, 'DEPTH .')
        ok21 = ok21 and u21['regions'][-1:] == [('DE0000', '1000000')] and last_num(b2) == '0'
    check('U21 the stand-in (5,050,880 bytes) moves to the first fit 00900000-00DD1200 under OVMF, '
          'banner + ok, BLK_IMAGE_BASE 900000, its sum equal to the file\'s, RAM-USABLE without '
          '"RAM too small"; REGION places a probe off the module (DE0000) and MAP-BASE at 1000000; DEPTH 0',
          ok21, f'({u21})')
    check('U21b MB2-FIT answers the largest free run\'s start for its size, and 0 with the named '
          'refusal for one granule more', ok21b, d21b)
    s.close()
    qemu_pid.kill_pidfile(pf[0])
    pf[1].wait(timeout=10)
finally:
    shutil.rmtree(work, ignore_errors=True)

print(f'Passed: {passed}/{EXPECTED}')
print(f'FAILED: {failures}' if failures else
      'All UEFI-3/4 gates pass' if passed == EXPECTED else
      f'NOT ALL RUN: {EXPECTED - passed} of {EXPECTED} checks did not run')
sys.exit(1 if failures or passed != EXPECTED else 0)
