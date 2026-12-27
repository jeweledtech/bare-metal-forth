#!/usr/bin/env python3
"""forth_launch.py - boot the in-machine test image and read its verdict
(TASK_FORTH_TEST_RUNNER step 6, `make test-forth`).

The checking happens inside the machine (tests/forth/). This script only
boots a copy of the test image, checks the banner, types the start line(s)
the build wrote to TEST_IMG.start, waits, kills its own QEMU by PID, and
compares RESULT lines with EXPECTED. It knows nothing about the tests.

It reads until every suite in EXPECTED has printed its RESULT line, or a
RESULT FAIL or ABORT line appears that EXPECTED does not hold, or TIMEOUT.
A RESULT line passes when it reads `RESULT <NAME> PASS n/n` and EXPECTED
holds `<NAME> PASS n`. A missing suite, an unlisted suite, a wrong or
missing banner each fail.

A suite that fails on purpose (the runner's own check, RUNNER-SKIP; private
FUTURE-TODO entry 27) is listed as `<NAME> FAIL n LABEL k m`: its RESULT
line must read `RESULT <NAME> FAIL case LABEL k/n`, and the run must print
exactly m `FAIL <NAME> case ...` lines for it (one: the first failure; a
case skipped after it must print none).

A suite that aborts on purpose (private TASK_X64_FIRST_LEAF 59: a refusal
that stops the image's reading, so the image's last suite) is listed as
`<NAME> ABORT LABEL`: its RESULT line must read
`RESULT <NAME> ABORT case LABEL`, LABEL the last case before the abort.

Usage: forth_launch.py TEST_IMG PRODUCT EXPECTED PORT [TIMEOUT] [--sata IMG]
                       [--mem MB] [--start FILE] [--raw BEGIN END FILE]
                       [--keys MS] [--net] [--vbe] [--uefi] [--cpu NAME]
                       [--nowc] [--untouched ADDR LEN BYTE]

--sata IMG attaches a copy of IMG as a SATA disk on an ich9-ahci
controller (a suite that reads a disk; a .iso is a CD drive). Given more
than once, the nth disk goes on port n-1 of the one controller (the
overlay's spill disk, private TASK_X64_FIRST_LEAF 68). Each test
image gets its own work folder: forth.d for test.img, <name>.d otherwise.

--mem MB boots with -m MB (default 256). --start FILE types FILE's start
lines in place of TEST_IMG.start: one image booted at several memory
sizes, each boot's start line saying what it expects (suite E820,
private TASK_X64_FIRST_LEAF 67). Flags come after the positional ones.

--raw BEGIN END FILE (private TASK_X64_FIRST_LEAF 69e: a translated
program's own output, seen from outside the machine): the bytes the serial
line carries after the one line BEGIN (its CR LF taken) and before the
text END must be FILE's bytes exactly, CR and LF included; nothing is
stripped or decoded. One BEGIN line, no more. The bytes are those read
after the last start line is typed. A mismatch fails the run and shows
both byte strings in hex.

--net gives the machine one NE2000 card (ne2k_pci) on QEMU's own
network, shut off from the host's (restrict=on): its gateway, 10.0.2.2,
still answers ARP, so a suite receives a real frame with no tool on the
host and no listening port (suite HAL-NET).

--vbe boots the image the way a BIOS `vbe` boot does (suite HAL-GFX,
private TASK_VECTOR_GRAPHICS): pxelinux and memdisk from QEMU's own TFTP
server, the test image as memdisk's hard disk, `vbe` on its command
line, so the kernel's vbe_stub sets a 32-bpp framebuffer mode and
FB-ADDR names it. No floppy and no IDE disk: blocks are read from the
image in RAM. memdisk, pxelinux.0 and ldlinux.c32 default to the Ubuntu
package paths (syslinux-common, pxelinux), as in tests/test_vbe_boot.py;
FORTHOS_MEMDISK, FORTHOS_PXELINUX and FORTHOS_LDLINUX override them.
Absent, the run fails, naming the package.

--uefi boots the image the way the UEFI stick does (suites HAL-GFX-UEFI
and VECTOR-FB, private TASK_VECTOR_GRAPHICS slice 1b): OVMF with no CSM,
GRUB x86_64-efi from a QEMU vvfat ESP, multiboot2 /forth.img and module2
/forth.img, the config embedded in BOOTX64.EFI (no menu), as
tests/test_vbe_nostub.py's M leg. GRUB hands over the firmware's 32-bpp
framebuffer and the kernel reports it in FB-ADDR. Blocks are read from
the module in RAM. qemu-system-x86_64, machine q35, 512 MB unless --mem
says otherwise. OVMF at /usr/share/OVMF (FORTHOS_OVMF_CODE,
FORTHOS_OVMF_VARS), grub-mkimage on PATH (FORTHOS_GRUB_MKIMAGE), GRUB's
modules at /usr/lib/grub/x86_64-efi (FORTHOS_GRUB_EFI). Absent, the run
fails, naming the packages.

--cpu NAME gives QEMU `-cpu NAME` (suite HAL-FB-WC, private TASK_FB_WC).
With no --cpu QEMU picks the processor, as it always did: qemu-system-i386's
own has no MTRRs (CPUID leaf 1 EDX bit 12 clear), so a BIOS boot of a suite
that reads them names one that has, e.g. qemu64.

--nowc puts the word nowc on the boot's command line: after `multiboot2
/forth.img` on --uefi, after `harddisk vbe` on --vbe (private TASK_FB_WC,
owner ruling WE3). A kernel that maps the framebuffer write-combining at
boot does not when it reads it; a suite that wants paging off at its start
(HAL-FB-WC) boots with it. Other boots have no command line to carry it.

--untouched ADDR LEN BYTE (hex; private TASK_DICT_HOLE, ruling DH8): once
the read has ended, before QEMU is stopped, the LEN bytes of physical memory
at ADDR are saved through QEMU's control socket (QMP pmemsave, a file in the
image's work folder, no port) and every one must be BYTE: memory the machine
must not have written, e.g. the reserved gap the dictionary steps over, which
a test-only kernel build fills with AAh at boot. Any other byte fails the
run, naming the first one and the count.

--keys MS types the last start line on the machine's own keyboard, not the
serial line, as a person at the machine does (a hardware card's line): each
character a key pressed and released, then Enter pressed and released MS
milliseconds later. Held longer than half a second, Enter repeats every
100 ms until it is released, as a keyboard's own repeat does. The keys go
through QEMU's control socket (a file in the image's work folder, no port).
The serial line is only read. (A key's release reaches the machine after
the line has started to run; found on hardware 2026-12-12.)
"""
import hashlib
import json
import os
import re
import shutil
import socket
import subprocess
import sys
import threading
import time

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import qemu_pid                      # noqa: E402
import serial as ser                 # noqa: E402

RESULT = re.compile(r'^RESULT (\S+) (PASS|FAIL|ABORT)\b(.*)$')
FAIL_LINE = re.compile(r'^FAIL (\S+) case ')


def raw_check(raw, begin, end, want):
    """--raw: None when the bytes of raw after the one line BEGIN and
    before the text END are exactly want; else what is wrong."""
    b = b'\n' + begin.encode('ascii') + b'\r\n'
    if raw.count(b) != 1:
        return f'{raw.count(b)} {begin} line(s), want 1'
    rest = raw.split(b, 1)[1]
    k = rest.find(end.encode('ascii'))
    if k < 0:
        return f'no {end} after {begin}'
    if rest[:k] != want:
        return f'want {want.hex(" ")}, got {rest[:k].hex(" ")}'
    return None


def key_events(sock, events):
    """One input-send-event over QEMU's control socket; the reply is read."""
    sock.sendall(json.dumps({'execute': 'input-send-event',
                             'arguments': {'events': events}}).encode() + b'\n')
    sock.recv(4096)


def key(q, down):
    return {'type': 'key', 'data': {'down': down, 'key': {'type': 'qcode', 'data': q}}}


def type_line(sock, line, hold_ms):
    """Type line and press Enter; a thread releases Enter after hold_ms."""
    for ch in line:
        q = 'spc' if ch == ' ' else 'minus' if ch == '-' else ch.lower()
        if not (ch == ' ' or ch == '-' or ch.isdigit() or (ch.isalpha() and ch.isupper())):
            sys.exit(f'forth_launch: --keys cannot type {ch!r}')
        ev = [key(q, True)]
        key_events(sock, ([key('shift', True)] if ch.isalpha() else []) + ev)
        time.sleep(0.03)
        key_events(sock, [key(q, False)] + ([key('shift', False)] if ch.isalpha() else []))
        time.sleep(0.03)
    t0 = time.time()
    key_events(sock, [key('ret', True)])

    def hold():
        while time.time() - t0 < hold_ms / 1000.0:
            time.sleep(0.02 if hold_ms <= 500 or time.time() - t0 < 0.5 else 0.1)
            if hold_ms > 500 and 0.5 <= time.time() - t0 < hold_ms / 1000.0:
                key_events(sock, [key('ret', True)])
        key_events(sock, [key('ret', False)])
    th = threading.Thread(target=hold, daemon=True)
    th.start()
    return th


def stamp(what):
    print(f'{what} {time.strftime("%Y-%m-%d %H:%M:%S")}', flush=True)


def qmp_pmemsave(sock, addr, size, path):
    """The bytes at physical addr, saved by QEMU to path through the QMP
    socket sock; None when QEMU does not answer."""
    if os.path.exists(path):
        os.remove(path)
    try:
        c = socket.socket(socket.AF_UNIX)
        c.settimeout(10)
        c.connect(sock)
        buf = b''

        def reply():
            nonlocal buf
            while b'"return"' not in buf and b'"error"' not in buf:
                d = c.recv(4096)
                if not d:
                    raise OSError('QMP closed')
                buf += d
            r, buf = buf, b''
            return r
        c.recv(4096)
        c.sendall(b'{"execute": "qmp_capabilities"}\n')
        reply()
        c.sendall(json.dumps({'execute': 'pmemsave', 'arguments':
                              {'val': addr, 'size': size, 'filename': path}}).encode() + b'\n')
        r = reply()
        c.close()
        if b'"error"' in r:
            return None
        return open(path, 'rb').read()
    except (OSError, ValueError):
        return None


def main(argv):
    satas = []
    while '--sata' in argv:
        k = argv.index('--sata')
        satas.append(argv[k + 1])
        argv = argv[:k] + argv[k + 2:]
    uefi = '--uefi' in argv
    if uefi:
        argv = [x for x in argv if x != '--uefi']
    mem, start_path = '512' if uefi else '256', None
    if '--mem' in argv:
        k = argv.index('--mem')
        mem, argv = str(int(argv[k + 1])), argv[:k] + argv[k + 2:]
    if '--start' in argv:
        k = argv.index('--start')
        start_path, argv = argv[k + 1], argv[:k] + argv[k + 2:]
    raw = None
    if '--raw' in argv:
        k = argv.index('--raw')
        raw, argv = (argv[k + 1], argv[k + 2], open(argv[k + 3], 'rb').read()), argv[:k] + argv[k + 4:]
    untouched = None
    if '--untouched' in argv:
        k = argv.index('--untouched')
        untouched = tuple(int(x, 16) for x in argv[k + 1:k + 4])
        argv = argv[:k] + argv[k + 4:]
    keys = None
    if '--keys' in argv:
        k = argv.index('--keys')
        keys, argv = int(argv[k + 1]), argv[:k] + argv[k + 2:]
    cpu = []
    if '--cpu' in argv:
        k = argv.index('--cpu')
        cpu, argv = ['-cpu', argv[k + 1]], argv[:k] + argv[k + 2:]
    net = '--net' in argv
    if net:
        argv = [x for x in argv if x != '--net']
    nowc = ' nowc' if '--nowc' in argv else ''
    argv = [x for x in argv if x != '--nowc']
    vbe = '--vbe' in argv
    if vbe:
        argv = [x for x in argv if x != '--vbe']
    if len(argv) not in (4, 5):
        sys.exit(__doc__)
    img, product, expected_path = argv[0], argv[1], argv[2]
    port = int(sys.argv[4])    # from sys.argv: port_inventory traces it
    timeout = float(argv[4]) if len(argv) == 5 else 120.0
    starts = [ln for ln in open(start_path or img + '.start').read().splitlines() if ln.strip()]
    tag = hashlib.sha256(open(product, 'rb').read()).hexdigest()[:8]
    want = {}
    for ln in open(expected_path).read().splitlines():
        if ln.strip():
            t = ln.split()
            if len(t) == 3 and t[1] == 'ABORT':     # NAME ABORT LABEL
                want[name := t[0]] = (t[1], t[2], None)
            elif len(t) == 3:
                want[name := t[0]] = (t[1], int(t[2]), None)
            else:            # NAME FAIL n LABEL k m
                want[name := t[0]] = (t[1], int(t[2]), (t[3], int(t[4]), int(t[5])))
    stem = os.path.splitext(os.path.basename(img))[0]
    work = os.path.join(os.path.dirname(os.path.abspath(img)), 'forth.d' if stem == 'test' else stem + '.d')
    os.makedirs(work, exist_ok=True)
    pf = os.path.join(work, 'qemu.pid')
    fl, ide = os.path.join(work, 'floppy.img'), os.path.join(work, 'ide.img')
    qemu_pid.kill_pidfile(pf)
    shutil.copyfile(img, fl)          # run from copies (R6): the
    shutil.copyfile(img, ide)         # built image is never written
    disk = ['-device', 'ich9-ahci,id=ahci0'] if satas else []
    for n, sata in enumerate(satas):
        sd = os.path.join(work, 'sata.img' if n == 0 else f'sata{n}.img')
        shutil.copyfile(sata, sd)
        disk += ['-drive', f'file={sd},format=raw,if=none,id=sata{n}',
                 '-device', f'ide-{"cd" if sata.endswith(".iso") else "hd"},drive=sata{n},bus=ahci0.{n}']
    qmp = os.path.relpath(os.path.join(work, 'qmp.sock'))
    if keys is not None or untouched is not None:
        if os.path.exists(qmp):
            os.remove(qmp)
        disk += ['-qmp', f'unix:{qmp},server=on,wait=off']
    if net:
        disk += ['-netdev', 'user,id=n0,ipv6=off,restrict=on',
                 '-device', 'ne2k_pci,netdev=n0']
    boot = ['-drive', f'file={fl},format=raw,if=floppy',
            '-drive', f'file={ide},format=raw,if=ide,index=1']
    if vbe:
        tftp = os.path.join(work, 'tftp')
        os.makedirs(os.path.join(tftp, 'pxelinux.cfg'), exist_ok=True)
        for var, path, pkg in (
                ('FORTHOS_PXELINUX', '/usr/lib/PXELINUX/pxelinux.0', 'pxelinux'),
                ('FORTHOS_LDLINUX', '/usr/lib/syslinux/modules/bios/ldlinux.c32', 'syslinux-common'),
                ('FORTHOS_MEMDISK', '/usr/lib/syslinux/memdisk', 'syslinux-common')):
            src = os.environ.get(var, path)
            if not os.path.exists(src):
                sys.exit(f'forth_launch: --vbe: {src} absent (apt install {pkg}, or set {var})')
            shutil.copy(src, tftp)
        shutil.copyfile(img, os.path.join(tftp, 'forth.img'))
        with open(os.path.join(tftp, 'pxelinux.cfg', 'default'), 'w') as f:
            f.write('DEFAULT f\nPROMPT 0\nTIMEOUT 1\nLABEL f\n  KERNEL memdisk\n'
                    f'  APPEND initrd=forth.img harddisk vbe{nowc}\n')
        boot = ['-netdev', f'user,id=b0,tftp={tftp},bootfile=pxelinux.0',
                '-device', 'e1000,netdev=b0', '-boot', 'n']
    machine = 'qemu-system-i386'
    if uefi:
        code = os.environ.get('FORTHOS_OVMF_CODE', '/usr/share/OVMF/OVMF_CODE_4M.fd')
        vars_ = os.environ.get('FORTHOS_OVMF_VARS', '/usr/share/OVMF/OVMF_VARS_4M.fd')
        mods = os.environ.get('FORTHOS_GRUB_EFI', '/usr/lib/grub/x86_64-efi')
        mk = os.environ.get('FORTHOS_GRUB_MKIMAGE', 'grub-mkimage')
        missing = [x for x in (code, vars_, mods) if not os.path.exists(x)]
        if shutil.which(mk) is None:
            missing.append(mk)
        if missing:
            sys.exit(f'forth_launch: --uefi: {missing} absent (apt install ovmf '
                     'grub-efi-amd64-bin grub-common, or set FORTHOS_*)')
        esp = os.path.join(work, 'esp')
        shutil.rmtree(esp, ignore_errors=True)
        os.makedirs(os.path.join(esp, 'EFI', 'BOOT'))
        shutil.copyfile(img, os.path.join(esp, 'forth.img'))
        cfg = os.path.join(work, 'early.cfg')
        with open(cfg, 'w') as f:
            f.write('search --no-floppy --file --set=root /forth.img\n'
                    f'multiboot2 /forth.img{nowc}\nmodule2 /forth.img\nboot\n')
        r = subprocess.run([mk, '-O', 'x86_64-efi', '-d', mods, '-c', cfg,
                            '-p', '/EFI/BOOT', '-o', f'{esp}/EFI/BOOT/BOOTX64.EFI',
                            'part_msdos', 'part_gpt', 'fat', 'search', 'search_fs_file',
                            'multiboot2', 'efi_gop', 'boot'],
                           capture_output=True, text=True)
        if r.returncode != 0:
            sys.exit(f'forth_launch: --uefi: grub-mkimage rc {r.returncode}: '
                     f'{r.stderr.strip()[-300:]}')
        vars_copy = os.path.join(work, 'vars.fd')
        shutil.copyfile(vars_, vars_copy)
        machine = 'qemu-system-x86_64'
        boot = ['-M', 'q35', '-net', 'none',
                '-drive', f'if=pflash,format=raw,readonly=on,file={code}',
                '-drive', f'if=pflash,format=raw,file={vars_copy}',
                '-drive', f'file=fat:{esp},format=raw,if=virtio,readonly=on']
    print(f'image {img}  banner wanted TEST-IMAGE {tag}', flush=True)
    for ln in starts:
        print(f'start line: {ln}', flush=True)
    stamp('start')
    t0 = time.time()
    q = subprocess.run([machine] + boot + ['-m', mem, '-display', 'none',
                        '-serial', f'tcp:127.0.0.1:{port},server=on,wait=off',
                        '-daemonize', '-pidfile', pf] + cpu + disk, capture_output=True)
    qemu_pid.check_launch(q, pf, port, 'test-forth')
    seen, banner, why = {}, None, 'timeout'
    fails = {}                       # suite -> its FAIL ... case lines
    rawbuf = b''                     # --raw: every byte the main read got
    seen_mem = None                  # --untouched: the bytes QEMU saved
    try:
        s = ser.connect_and_sync(port, budget=60)
        deadline = t0 + timeout
        # More than one start line (make-test-image.py: the one line
        # would be over the prompt's 255): each but the last waits for
        # the guest's ok before the next is typed.
        for k, ln in enumerate(starts[:-1]):
            was = s.gettimeout()
            reply, how = ser.send_until_prompt(s, ln, budget=max(1.0, deadline - time.time()))
            s.settimeout(was)
            for x in reply.split('\n'):
                if x.strip('\r '):
                    print(f'  | {x.strip(chr(13) + " ")}', flush=True)
            if how != 'prompt':
                why = f'start line {k + 1} of {len(starts)}: no ok ({how})'
                break
        else:
            if keys is None:
                s.sendall(starts[-1].encode('ascii') + b'\r')
            else:
                c = socket.socket(socket.AF_UNIX)
                c.connect(qmp)
                c.recv(4096)
                c.sendall(b'{"execute": "qmp_capabilities"}\n')
                c.recv(4096)
                print(f'typed on the keyboard, Enter held {keys} ms', flush=True)
                type_line(c, starts[-1], keys)
        buf = ''
        while why == 'timeout' and time.time() < deadline:
            try:
                d = s.recv(4096)
            except socket.timeout:
                continue
            if not d:
                why = 'serial closed'
                break
            rawbuf += d
            buf += d.decode('ascii', errors='replace')
            *lines, buf = buf.split('\n')
            done = False
            for ln in (x.strip('\r ') for x in lines):
                print(f'  | {ln}', flush=True)
                if ln.startswith('TEST-IMAGE ') and banner is None:
                    banner = ln.split()[1]
                fm = FAIL_LINE.match(ln)
                if fm:
                    fails[fm.group(1)] = fails.get(fm.group(1), 0) + 1
                m = RESULT.match(ln)
                if m:
                    seen.setdefault(m.group(1), []).append((m.group(2), m.group(3).strip()))
                    meant = want.get(m.group(1), ('PASS',))[0] in ('FAIL', 'ABORT')
                    if m.group(2) != 'PASS' and not meant:
                        done, why = True, f'RESULT {m.group(2)}'
                    elif set(want) <= set(seen):
                        done, why = True, 'every suite reported'
            if done:
                break
            if banner is not None and banner != tag:
                why = 'wrong banner'
                break
        if untouched is not None:
            seen_mem = qmp_pmemsave(qmp, untouched[0], untouched[1],
                                    os.path.abspath(os.path.join(work, 'untouched.bin')))
    finally:
        qemu_pid.kill_pidfile(pf)
    stamp('end')
    print(f'elapsed {time.time() - t0:.1f} s, read ended by: {why}', flush=True)

    bad, matched = [], 0
    if banner != tag:
        bad.append(f'banner: want TEST-IMAGE {tag}, got {banner}')
    for name, (verdict, n, f) in want.items():
        got = seen.get(name)
        if not got:
            bad.append(f'{name}: no RESULT line')
            continue
        v, rest = got[-1]
        if verdict == 'ABORT':
            tail = f'case {n}'
        else:
            tail = f'{n}/{n}' if f is None else f'case {f[0]} {f[1]}/{n}'
        nf = fails.get(name, 0)
        if len(got) > 1 or v != verdict or rest != tail:
            bad.append(f'{name}: want {verdict} {tail}, got {v} {rest}')
        elif f is not None and nf != f[2]:
            bad.append(f'{name}: want {f[2]} FAIL line(s), got {nf}')
        else:
            print(f'  match: {name} {verdict} {tail}'
                  + (f', {nf} FAIL line(s)' if f is not None else ''), flush=True)
            matched += 1
    for name in seen:
        if name not in want:
            bad.append(f'{name}: not listed in {expected_path}')
    if untouched is not None:
        a, n, v = untouched
        if seen_mem is None or len(seen_mem) != n:
            bad.append(f'untouched {a:X}-{a + n:X}: not read ({"no reply" if seen_mem is None else len(seen_mem)})')
        else:
            off = [i for i, x in enumerate(seen_mem) if x != v]
            if off:
                bad.append(f'untouched {a:X}-{a + n:X}: {len(off)} byte(s) not {v:02X}, '
                           f'first at {a + off[0]:X} ({seen_mem[off[0]]:02X})')
            else:
                print(f'  match: untouched {a:X}-{a + n:X}, every byte {v:02X}', flush=True)
    if raw is not None:
        r = raw_check(rawbuf, *raw)
        if r is None:
            print(f'  match: raw bytes {raw[0]} to {raw[1]}: {raw[2].hex(" ")}', flush=True)
        else:
            bad.append(f'raw bytes {raw[0]} to {raw[1]}: {r}')
    for b in bad:
        print(f'  FAIL: {b}', flush=True)
    print(f'test-forth: {"PASS" if not bad else "FAIL"} '
          f'({matched}/{len(want)} suites as expected)', flush=True)
    return 0 if not bad else 1


if __name__ == '__main__':
    sys.exit(main(sys.argv[1:]))
