\ ============================================
\ CATALOG: PS2-MOUSE
\ CATEGORY: input
\ PLATFORM: x86
\ SOURCE: hand-written
\ PORTS: 0x60, 0x64
\ IRQ: 12
\ CONFIDENCE: high
\ ============================================
\
\ PS/2 mouse driver using i8042 aux port.
\ Kernel ISR (IRQ12) assembles 3-byte packets
\ (4 with a wheel) and updates mouse_x,
\ mouse_y, mouse_btn, mouse_wheel.
\ This vocabulary provides init and read API.
\
\ Usage:
\   USING PS2-MOUSE
\   MOUSE-INIT
\   MOUSE-XY ( -- x y )
\   MOUSE-BUTTONS ( -- mask )
\   MOUSE-CLICKS ( -- mask ) since last
\   MOUSE-WHEEL ( -- n ) notches since last
\     (+ toward the user, - away)
\   MOUSE-WHEEL? ( -- flag ) 4-byte packets
\   MOUSE-OK @ ( -- flag ) device ACKed
\   MOUSE-ID @ ( -- id ) 0, 3 wheel, -1 none
\
\ ============================================

VOCABULARY PS2-MOUSE
PS2-MOUSE DEFINITIONS
HEX

\ ---- i8042 Port Constants ----
60 CONSTANT M-DATA
64 CONSTANT M-STATUS
64 CONSTANT M-CMD

\ ---- Status Bits ----
02 CONSTANT M-IBF
01 CONSTANT M-OBF

\ ---- Mouse Commands ----
D4 CONSTANT AUX-WRITE
A8 CONSTANT AUX-ENABLE
FF CONSTANT M-RESET
F4 CONSTANT M-ENABLE-DATA
F3 CONSTANT M-SET-RATE
F2 CONSTANT M-GET-ID

\ ---- Bounds ----
VARIABLE MOUSE-XMAX
VARIABLE MOUSE-YMAX

\ Default bounds (hex: 280=640d, 1E0=480d)
280 CONSTANT DEFAULT-XMAX
1E0 CONSTANT DEFAULT-YMAX
C CONSTANT MOUSE-IRQ

\ ---- Controller command byte ----
20 CONSTANT CFG-READ
60 CONSTANT CFG-WRITE
02 CONSTANT CFG-IRQ12
20 CONSTANT CFG-AUXOFF
FA CONSTANT M-ACK
F6 CONSTANT M-DEFAULTS

\ ---- PIC masks: IRQ1 is master bit 1,
\ IRQ12 slave bit 4 ----
21 CONSTANT PIC1-MASK
A1 CONSTANT PIC2-MASK
02 CONSTANT IRQ1-BIT
10 CONSTANT IRQ12-BIT

DECIMAL
\ Polls of the status port before a wait
\ gives up: a machine with no aux device
\ must not hang MOUSE-INIT.
100000 CONSTANT M-TRIES
HEX

\ True when the last MOUSE-INIT had both
\ of its commands acknowledged.
VARIABLE MOUSE-OK

\ The ID the device gave after the wheel
\ knock: 0 a plain mouse, 3 a wheel mouse
\ (IntelliMouse), 4 five buttons, -1 no
\ answer.
VARIABLE MOUSE-ID

\ ---- i8042 Helpers ----
: M-WAIT-IN ( -- )
    M-TRIES BEGIN
      1- DUP 0=
      M-STATUS INB M-IBF AND 0= OR
    UNTIL DROP
;

: M-WAIT-OUT ( -- flag )
    M-TRIES BEGIN
      M-STATUS INB M-OBF AND IF
        DROP TRUE EXIT THEN
      1- DUP 0=
    UNTIL DROP FALSE
;

: M-CMD! ( cmd -- ) M-WAIT-IN M-CMD OUTB ;
: M-DAT! ( b -- ) M-WAIT-IN M-DATA OUTB ;

\ A reply byte, or -1 when none came.
: M-READ ( -- b )
    M-WAIT-OUT IF M-DATA INB ELSE -1 THEN
;

: M-FLUSH ( -- )
    BEGIN M-STATUS INB M-OBF AND WHILE
      M-DATA INB DROP
    REPEAT
;

\ Send byte to mouse via aux channel;
\ its reply (FA is ACK), -1 on none.
: M-SEND ( byte -- reply )
    AUX-WRITE M-CMD!  M-DAT!  M-READ
;

: M-CFG@ ( -- cfg ) CFG-READ M-CMD! M-READ ;
: M-CFG! ( cfg -- ) CFG-WRITE M-CMD! M-DAT! ;

\ ---- Public API ----
\ Read from kernel ISR variables
: MOUSE-XY ( -- x y )
    MOUSE-X-VAR @ MOUSE-Y-VAR @
;

: MOUSE-BUTTONS ( -- mask )
    MOUSE-BTN-VAR @
;

: MOUSE-PKT? ( -- flag )
    MOUSE-PKT-READY @ 0<>
;

: MOUSE-ACK ( -- )
    0 MOUSE-PKT-READY !
;

\ Buttons pressed since the last call,
\ cleared by reading.
: MOUSE-CLICKS ( -- mask )
    MOUSE-CLICK-VAR @  0 MOUSE-CLICK-VAR !
;

\ Wheel notches since the last call,
\ cleared by reading: + toward the user
\ (scroll down), - away.
: MOUSE-WHEEL ( -- n )
    MOUSE-WHEEL-VAR @  0 MOUSE-WHEEL-VAR !
;

\ True when the device sends 4-byte
\ packets, the 4th the wheel.
: MOUSE-WHEEL? ( -- flag )
    MOUSE-PKT-LEN @ 4 =
;

: MOUSE-BOUNDS! ( xmax ymax -- )
    MOUSE-YMAX ! MOUSE-XMAX !
;

\ A reply polled with IRQ1 masked leaves
\ IRQ1 pending at the PIC: when it is
\ unmasked the keyboard ISR reads port 60
\ again and rings the controller's last
\ byte, an ACK (FA), as a key byte (seen
\ in QEMU: KB-RING-COUNT 1 after
\ MOUSE-INIT). Those are dropped from the
\ ring's read end, IRQ1 masked meanwhile.
: M-DROP-ACKS ( -- )
    PIC1-MASK INB DUP IRQ1-BIT OR PIC1-MASK OUTB
    BEGIN
        KB-RING-COUNT @ IF
            KB-RING-BUF KB-RING-TAIL @ + C@ M-ACK =
        ELSE 0 THEN
    WHILE
        KB-RING-TAIL @ 1+ 0F AND KB-RING-TAIL !
        -1 KB-RING-COUNT +!
    REPEAT
    PIC1-MASK OUTB
;

\ The IntelliMouse knock: sample rates
\ 200, 100, 80, then the ID. A wheel
\ mouse answers 3 (or 4) and from then
\ on sends 4-byte packets; a plain one
\ answers 0 and keeps 3. Sets the
\ kernel's packet length to match; run
\ only with IRQ12 off at the controller.
DECIMAL
: M-RATE ( n -- ) M-SET-RATE M-SEND DROP M-SEND DROP ;
: M-KNOCK ( -- )
    200 M-RATE  100 M-RATE  80 M-RATE
    M-GET-ID M-SEND M-ACK = IF M-READ ELSE -1 THEN
    DUP MOUSE-ID !
    DUP 3 = SWAP 4 = OR IF 4 ELSE 3 THEN
    MOUSE-PKT-LEN !
    100 M-RATE
;
HEX

\ ---- Initialize mouse ----
\ The controller's IRQ12 bit is set last:
\ until then the replies are polled here,
\ not taken by the ISR. IRQ1 is masked at
\ the PIC meanwhile, so the keyboard ISR
\ cannot take a reply either.
: MOUSE-INIT ( -- )
    DEFAULT-XMAX MOUSE-XMAX !
    DEFAULT-YMAX MOUSE-YMAX !
    PIC1-MASK INB DUP IRQ1-BIT OR PIC1-MASK OUTB
    PIC2-MASK INB IRQ12-BIT OR PIC2-MASK OUTB
    M-FLUSH
    AUX-ENABLE M-CMD!
    M-CFG@ DUP 0< IF DROP 0 THEN
    CFG-IRQ12 INVERT AND
    CFG-AUXOFF INVERT AND
    DUP M-CFG!
    M-FLUSH
    M-DEFAULTS M-SEND M-ACK =
    DUP IF M-KNOCK ELSE
        -1 MOUSE-ID !  3 MOUSE-PKT-LEN !
    THEN
    M-ENABLE-DATA M-SEND M-ACK = AND
    MOUSE-OK !
    M-FLUSH
    0 MOUSE-WHEEL-VAR !
    0 MOUSE-X-VAR !
    0 MOUSE-Y-VAR !
    0 MOUSE-BTN-VAR !
    0 MOUSE-CLICK-VAR !
    0 MOUSE-PKT-READY !
    CFG-IRQ12 OR M-CFG!
    PIC1-MASK OUTB
    MOUSE-IRQ IRQ-UNMASK
    M-DROP-ACKS
;

FORTH DEFINITIONS
DECIMAL
