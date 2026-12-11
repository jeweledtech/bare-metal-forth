#!/usr/bin/env python3
"""The mouse in forms: PS2-MOUSE's MOUSE-INIT, the kernel's click latch
and MOUSE-KEY, and MOUSE-UI's pointer, hit-testing, clicks, the right button and the
wheel. Twenty checks, M0-M19.

  python3 tests/test_mouse_ui.py <serial-port> <monitor-port>   (cwd: tree root)

Mouse input reaches the guest only as PS/2 packets from the monitor's
mouse_move and mouse_button, so every click below is a real IRQ12 packet
through the kernel's ISR. QEMU's mouse_move dy grows down the screen (a
PS/2 packet's y grows up). Keys go over serial.

MOUSE-UI maps the mouse's 640x480 units to the 80x25 text screen: a cell
is 8 units wide and 19.2 high. move_to() works out the units between the
middle of the pointer's cell and the middle of the target's, from where
the test last put it (PTR-SET), so a drift of one cell fails a check
instead of passing by luck.

The form for the dialog checks (CFORM): 0 a checkbox at 2 3, 1-2 radios
of group 1 at 2 5 and 2 6, 3 an OK button (control ID 1) at 2 11. DFORM:
0 a drop-down box at 2 3, 12 wide, items One Two Three, its list on rows
4-6. Blocks come from a copy of the image attached as an IDE disk.
"""
import hashlib, os, shutil, socket, subprocess, sys, time

ROOT = os.getcwd()
sys.path.insert(0, os.path.join(ROOT, 'tests'))
import qemu_pid
import serial as ser

PORT = int(sys.argv[1])
MON = int(sys.argv[2])
COMBINED = os.path.join(ROOT, 'build', 'combined.img')
OUT = os.path.join(ROOT, 'build', 'mouse-ui.d')
os.makedirs(OUT, exist_ok=True)
PF = os.path.join(OUT, 'qemu.pid')
IDE = os.path.join(OUT, 'combined-ide.img')
VGA = 0xB8000

SETUP = [
    'S" DIALOG" LOAD-VOCAB',
    'S" MOUSE-UI" LOAD-VOCAB',
    'ONLY FORTH DEFINITIONS ALSO UI-CORE ALSO UI-PARSER ALSO UI-EVENTS'
    ' ALSO DIALOG ALSO PS2-MOUSE ALSO MOUSE-UI DECIMAL',
    'CREATE QL-BUF 64 ALLOT',
    # ' stands for the quote, as tests/forth/ui-check.fth
    ': QL ( a n -- ) DUP >R QL-BUF SWAP CMOVE R@ 0 DO QL-BUF I + C@ 39 ='
    ' IF 34 QL-BUF I + C! THEN LOOP QL-BUF R> PROCESS-LINE ;',
    ": CFORM WT-RESET S\" CHECK: 2 3 'Opt' 7\" QL S\" RADIO: 2 5 'A' 21 1\" QL"
    " S\" RADIO: 2 6 'B' 22 1\" QL S\" BUTTON: 2 11 6 'OK' 1\" QL ;",
    ": DFORM WT-RESET S\" DROPBOX: 2 3 12 'Pick'\" QL S\" ITEM: 'One'\" QL"
    " S\" ITEM: 'Two'\" QL S\" ITEM: 'Three'\" QL ;",
    ': ON@ ( i -- n ) DL-WA DCW-ON + C@ ;',
    'VARIABLE RES',
    ': CGO CFORM DIALOG-RUN RES ! ;',
    ': DGO DFORM DIALOG-RUN RES ! ;',
    # IRQ1 masked meanwhile, as MOUSE-INIT does: the controller's reply
    # would raise it, and the keyboard ISR would take the byte
    'HEX : CFG@ ( -- cfg ) 21 INB DUP 2 OR 21 OUTB 20 64 OUTB'
    ' BEGIN 64 INB 1 AND UNTIL 60 INB SWAP 21 OUTB ; DECIMAL',
]

PASS = FAIL = 0


def check(name, ok, detail=''):
    global PASS, FAIL
    if ok:
        PASS += 1
        print(f'  PASS: {name}', flush=True)
    else:
        FAIL += 1
        print(f'  FAIL: {name}' + (f' -- {detail}' if detail else ''), flush=True)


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
    time.sleep(0.3)          # the packet through the ISR, and the form's redraw
    return buf.decode('ascii', 'replace')


def vga_attr(col, row):
    """The attribute byte of a text cell, read by the monitor (the guest may
    be inside a dialog's KEY and not answering the serial console)."""
    out = mon_cmd(f'xp /1xb {VGA + (row * 80 + col) * 2 + 1:#x}')
    for ln in out.split('\n'):
        if ':' in ln and '0x' in ln.split(':', 1)[1]:
            return int(ln.split(':', 1)[1].split()[0], 16)
    return None


# The pointer: where the test last put it, in cells.
CUR = [40, 12]


def unit(col, row):
    return (2 * col + 1) * 640 // 160, (2 * row + 1) * 480 // 50


def move_to(col, row):
    x0, y0 = unit(*CUR)
    x1, y1 = unit(col, row)
    mon_cmd(f'mouse_move {x1 - x0} {y1 - y0}')
    CUR[:] = [col, row]


def click():
    mon_cmd('mouse_button 1')
    mon_cmd('mouse_button 0')


def nums(reply):
    """The integers the guest printed before its `ok`."""
    out = []
    for w in reply.replace('\r', ' ').replace('\n', ' ').split():
        if w == 'ok':
            break
        try:
            out.append(int(w))
        except ValueError:
            out = []          # the echoed command line; keep what follows it
    return out


for p in (COMBINED, os.path.join(ROOT, 'src', 'kernel', 'forth.asm'),
          os.path.join(ROOT, 'forth', 'dict', 'ps2-mouse.fth'),
          os.path.join(ROOT, 'forth', 'dict', 'mouse-ui.fth'), os.path.abspath(__file__)):
    h = hashlib.sha256(open(p, 'rb').read()).hexdigest() if os.path.exists(p) else 'ABSENT'
    print(f'input sha256 {h}  {p}', flush=True)

qemu_pid.kill_pidfile(PF)
shutil.copyfile(COMBINED, IDE)
q = subprocess.run(['qemu-system-i386', '-drive', f'file={COMBINED},format=raw,if=floppy', '-m', '256',
                    '-drive', f'file={IDE},format=raw,if=ide,index=1', '-display', 'none', '-snapshot',
                    '-serial', f'tcp:127.0.0.1:{PORT},server=on,wait=off',
                    '-monitor', f'tcp:127.0.0.1:{MON},server=on,wait=off',
                    '-daemonize', '-pidfile', PF], capture_output=True)
qemu_pid.check_launch(q, PF, PORT, 'mouse-ui')
try:
    s = ser.connect_and_sync(PORT, budget=60)

    def send(cmd, budget=30):
        reply, how = ser.send_until_prompt(s, cmd, budget=budget)
        if how != 'prompt':
            print(f'    (read of {cmd[:40]!r} ended by {how})', flush=True)
        print(f'    > {cmd[:70]}\n      {reply.strip()[-160:]!r}', flush=True)
        return reply

    def start(cmd):
        """A word that runs a dialog: sent with no wait for a prompt."""
        s.sendall((cmd + '\r').encode())
        time.sleep(1.0)

    def finish(budget=20):
        """Read to the prompt a dialog's word gives when it returns."""
        reply, how = ser.send_until_prompt(s, '', budget=budget)
        return how == 'prompt', reply

    errs = [c for c in SETUP if '?' in send(c).split(c[-20:])[-1]]
    r = send('1 2 + .')
    check('M0 setup: DIALOG and MOUSE-UI load, the console answers',
          not errs and nums(r) == [3], f'errors in {errs} / {r!r}')

    # ---- PS2-MOUSE ----
    r = send('MOUSE-INIT KB-RING-COUNT @ . MOUSE-OK @ . CFG@ 2 AND . MOUSE-XY . .')
    check('M1 MOUSE-INIT: no ACK left in the keyboard ring, both commands ACKed,'
          ' IRQ12 on in the controller, 0 0',
          nums(r) == [0, -1, 2, 0, 0], r)

    mon_cmd('mouse_move 10 5')
    r = send('MOUSE-PKT? . MOUSE-XY . . MOUSE-BUTTONS .')
    check('M2 a move: a packet, x +10, y -5 (PS/2 y grows up), no buttons',
          nums(r) == [-1, -5, 10, 0], r)

    click()
    r = send('MOUSE-BUTTONS . MOUSE-CLICKS . MOUSE-CLICKS .')
    check('M3 press and release before a read: buttons 0, the latch 1, then 0',
          nums(r) == [0, 1, 0], r)

    mon_cmd('mouse_move 30 30')
    click()
    r = send('MOUSE-KEY @ . 6 7 * .')
    check('M4 the console never sees the mouse (MOUSE-KEY 0, 42 typed and read)',
          nums(r) == [0, 42], r)

    # ---- MOUSE-UI: hit-testing, the pointer ----
    r = send('CFORM 3 3 WIDGET-AT . 2 6 WIDGET-AT . 8 6 WIDGET-AT .'
             ' 3 11 WIDGET-AT . 7 11 WIDGET-AT . 8 11 WIDGET-AT . 40 20 WIDGET-AT .')
    check('M5 WIDGET-AT: checkbox 0, radio 2, past its text -1, OK 3 to its'
          ' width (6), past it -1, empty -1',
          nums(r) == [0, 2, -1, 3, 3, -1, -1], r)

    r = send('MOUSE-ON UI-KEY-XT @ 0<> . PTR-COL @ . PTR-ROW @ .'
             ' 70 20 VGA-AT 1+ C@ 70 20 PTR-SET PTR-FRESH 70 20 VGA-AT 1+ C@'
             ' PTR-HIDE 70 20 VGA-AT 1+ C@ . . .')
    v = nums(r)
    check('M6 MOUSE-ON: UI-KEY set, pointer at 40 12; drawn as the cell with'
          ' colours swapped, and put back',
          len(v) == 6 and v[:3] == [-1, 40, 12] and v[4] == v[5] ^ 0x77 and v[3] == v[5],
          r)

    # One mouse_move reaches the guest as at most a few packets of 127
    # (4 of them once packets are 4 bytes, with the wheel) and QEMU keeps
    # the rest for the next move, so a single far move leaves a remainder
    # that spoils the move back. Steps of 120 send all of each move.
    for _ in range(7):
        mon_cmd('mouse_move -120 -120')
    r = send('PTR-CELL PTR-COL @ . PTR-ROW @ .')
    for _ in range(7):
        mon_cmd('mouse_move 120 120')
    r2 = send('PTR-CELL PTR-COL @ . PTR-ROW @ .')
    check('M7 the pointer stays on the screen: 0 0 and 79 24',
          nums(r) == [0, 0] and nums(r2) == [79, 24], f'{r!r} {r2!r}')

    # ---- A dialog driven by the mouse alone ----
    send('40 12 PTR-SET')
    CUR[:] = [40, 12]
    start('CGO')
    move_to(30, 20)
    a = vga_attr(30, 20)
    check('M8 inside the dialog the pointer is drawn where the mouse went'
          ' (an empty cell: 07 shown as 70)', a == 0x70, f'attr {a}')
    move_to(3, 3)
    click()                       # the checkbox
    move_to(4, 6)
    click()                       # radio B
    move_to(30, 20)
    click()                       # nothing there
    move_to(4, 11)
    click()                       # OK
    done, r = finish()
    r = send('RES @ . 0 ON@ . 1 ON@ . 2 ON@ .')
    check('M9 clicks: checkbox on, radio B picked, a click on nothing ignored,'
          ' OK ends the dialog with its ID 1',
          done and nums(r) == [1, 1, 0, 1], r)

    # Keys and the mouse in one dialog
    send('40 12 PTR-SET')
    CUR[:] = [40, 12]
    start('CGO')
    move_to(3, 5)
    click()                       # radio A, by the mouse
    s.sendall(b' ')               # Space on radio A again: still A
    time.sleep(0.5)
    s.sendall(b'\x1b')            # Esc, by the keyboard
    done, r = finish()
    r = send('RES @ . 1 ON@ . 2 ON@ .')
    check('M10 a click then keys in the same dialog: radio A, Esc gives IDCANCEL 2',
          done and nums(r) == [2, 1, 0], r)

    # ---- A drop-down list ----
    send('40 12 PTR-SET')
    CUR[:] = [40, 12]
    start('DGO')
    move_to(5, 3)
    click()                       # the box: its list opens on rows 4-6
    a = vga_attr(3, 4)            # the list's first row, highlighted
    move_to(6, 5)
    click()                       # row 2, Two
    time.sleep(0.3)
    s.sendall(b'\x1b')
    done, r = finish()
    r = send('RES @ . 0 DL-WA DLW-SEL + C@ .')
    check('M11 drop-down: a click opens the list, a click on its second row'
          ' chooses Two', done and nums(r) == [2, 2] and a == 0x70, f'{r!r} list attr {a}')

    send('40 12 PTR-SET')
    CUR[:] = [40, 12]
    start('DGO')
    move_to(5, 3)
    click()                       # open
    move_to(40, 20)
    click()                       # off the list: closes it
    s.sendall(b'\x1b')            # with the list closed, Esc ends the dialog
    done, r = finish()
    r = send('RES @ . DL-OPEN @ . 0 DL-WA DLW-SEL + C@ .')
    check('M12 a click off an open list closes it without choosing',
          done and nums(r) == [2, -1, 0], r)

    # ---- The wheel and the right button ----
    r = send('MOUSE-ID @ . MOUSE-WHEEL? . MOUSE-PKT-LEN @ .')
    check('M13 the IntelliMouse knock: QEMU\'s mouse answers ID 3, 4-byte packets',
          nums(r) == [3, -1, 4], r)

    send('MOUSE-WHEEL DROP')
    mon_cmd('mouse_move 0 0 1')
    r = send('MOUSE-WHEEL . MOUSE-WHEEL .')
    mon_cmd('mouse_move 0 0 -1')
    mon_cmd('mouse_move 0 0 -1')
    r2 = send('MOUSE-WHEEL . MOUSE-XY . .')
    check('M14 the wheel: one notch away is -1, then cleared to 0; two toward'
          ' are +2; the position does not move',
          nums(r) == [-1, 0] and len(nums(r2)) == 3 and nums(r2)[0] == 2,
          f'{r!r} {r2!r}')

    send('40 12 PTR-SET')
    CUR[:] = [40, 12]
    start('CGO')
    move_to(3, 3)
    mon_cmd('mouse_button 2')     # right, on the checkbox
    mon_cmd('mouse_button 0')
    done, r = finish()
    r = send('RES @ . 0 ON@ .')
    check('M15 a right click is Esc: the dialog ends IDCANCEL 2, the checkbox'
          ' under it untouched', done and nums(r) == [2, 0], r)

    send('40 12 PTR-SET')
    CUR[:] = [40, 12]
    start('DGO')
    move_to(5, 3)
    click()                       # open the list
    mon_cmd('mouse_move 0 0 -1')  # a notch toward the user: next
    mon_cmd('mouse_move 0 0 -1')  # and again
    mon_cmd('mouse_move 0 0 1')   # a notch away: previous
    a = vga_attr(3, 5)            # Two highlighted
    s.sendall(b'\r')             # Enter chooses it
    time.sleep(0.5)
    mon_cmd('mouse_button 2')     # list closed: a right click ends the dialog
    mon_cmd('mouse_button 0')
    done, r = finish()
    r = send('RES @ . 0 DL-WA DLW-SEL + C@ .')
    check('M16 the wheel in an open list: down, down, up highlights Two,'
          ' Enter chooses it; a right click then cancels the dialog',
          done and nums(r) == [2, 2] and a == 0x70, f'{r!r} attr {a}')

    send('40 12 PTR-SET')
    CUR[:] = [40, 12]
    start('CGO')
    mon_cmd('mouse_move 0 0 -1')  # no list open: ignored
    s.sendall(b'\x1b')
    done, r = finish()
    r = send('RES @ . 0 ON@ . 1 ON@ . PTR-WHEEL @ .')
    check('M17 the wheel with no list open does nothing (no key, no notch kept)',
          done and nums(r) == [2, 0, 0, 0], r)

    r = send('MOUSE-OFF UI-KEY-XT @ . MOUSE-KEY @ .')
    check('M18 MOUSE-OFF: UI-KEY is KEY again, MOUSE-KEY 0', nums(r) == [0, 0], r)

    r = send('.S')
    check('M19 the stack is empty', '<>' in r, r)
finally:
    qemu_pid.kill_pidfile(PF)

print(f'\nPassed: {PASS}/{PASS + FAIL}')
sys.exit(0 if FAIL == 0 else 1)
