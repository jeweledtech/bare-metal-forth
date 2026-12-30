\ ============================================
\ CATALOG: PS2-WHEEL
\ CATEGORY: input
\ PLATFORM: x86
\ SOURCE: hand-written
\ PORTS: 0x60, 0x64
\ IRQ: 12
\ CONFIDENCE: medium
\ REQUIRES: PS2-MOUSE ( MOUSE-INIT M-SEND )
\ ============================================
\
\ The wheel of a PS/2 mouse. A wheel mouse
\ sends 3-byte packets, as any other, until
\ it is knocked: sample rates 200, 100, 80.
\ Then its ID is 3 and its packets have a
\ 4th byte, the wheel, which the kernel's
\ IRQ12 handler adds up.
\ Apart from PS2-MOUSE, so that a program
\ that needs no wheel does not carry it.
\
\ Usage:
\   USING PS2-WHEEL
\   WHEEL-INIT  in place of MOUSE-INIT. A
\     mouse that does not answer the knock
\     is left as MOUSE-INIT leaves it.
\   MOUSE-WHEEL ( -- n ) notches since last
\     (+ toward the user, - away)
\   MOUSE-WHEEL? ( -- flag ) the wheel is on
\   MOUSE-ID @ ( -- id ) 0 plain, 3 wheel,
\     4 wheel and five buttons, -1 no answer
\
\ ============================================

VOCABULARY PS2-WHEEL
PS2-WHEEL DEFINITIONS
ALSO PS2-MOUSE
HEX

F5 CONSTANT M-STOP-DATA
F2 CONSTANT M-GET-ID
A7 CONSTANT AUX-DISABLE
VARIABLE MOUSE-ID  -1 MOUSE-ID !

\ The knock: 200, 100, 80 a second.
CREATE KNOCK C8 C, 64 C, 50 C,

\ Cleared by taking off what was read, so
\ a notch that comes in between is kept.
: MOUSE-WHEEL ( -- n )
    MOUSE-WHEEL-VAR @ DUP NEGATE MOUSE-WHEEL-VAR +!
;
: MOUSE-WHEEL? ( -- flag ) MOUSE-PKT-LEN @ 4 = ;

\ Stop the packets: true when ACKed. Bytes
\ of a packet under way may come first.
: M-STOP ( -- flag )
    AUX-WRITE M-CMD!  M-STOP-DATA M-DAT!
    8 BEGIN
      1- M-READ DUP M-ACK = IF 2DROP TRUE EXIT THEN
      0< OVER 0= OR
    UNTIL DROP FALSE
;
: M-RATE ( n -- flag )
    M-SET-RATE M-SEND M-ACK = IF
      M-SEND M-ACK =
    ELSE DROP FALSE THEN
;
\ The ID after the knock; -1 when the
\ mouse refused any part of it.
: M-KNOCK ( -- id )
    3 0 DO
      KNOCK I + C@ M-RATE 0= IF
        -1 UNLOOP EXIT THEN
    LOOP
    M-GET-ID M-SEND M-ACK = IF M-READ ELSE -1 THEN
;

\ The wheel is on: 100 packets a second, as
\ MOUSE-INIT leaves it, and start again. An
\ IRQ12 left waiting is let through while
\ nothing comes, then the count starts at 0.
: M-WHEEL-ON ( cfg -- )
    4 MOUSE-PKT-LEN !
    64 M-RATE DROP  M-FLUSH
    MOUSE-IRQ IRQ-UNMASK
    0 MOUSE-PKT-IDX !  0 MOUSE-PKT-READY !
    M-ENABLE-DATA M-SEND M-ACK = MOUSE-OK !
    CFG-IRQ12 OR M-CFG!
;

\ MOUSE-INIT, then the knock with the mouse
\ stopped and IRQ12 off, as MOUSE-INIT has
\ it. Without a wheel MOUSE-INIT is run
\ again, last, so nothing of the knock is
\ left. IRQ1 stays masked to the end.
: WHEEL-INIT ( -- )
    -1 MOUSE-ID !  MOUSE-INIT
    MOUSE-OK @ 0= IF EXIT THEN
    PIC1-MASK INB DUP IRQ1-BIT OR PIC1-MASK OUTB
    PIC2-MASK INB IRQ12-BIT OR PIC2-MASK OUTB
    AUX-DISABLE M-CMD!  M-FLUSH
    M-CFG@ DUP 0< 0= IF
      CFG-IRQ12 CFG-AUXOFF OR INVERT AND DUP M-CFG!
      M-STOP IF M-FLUSH M-KNOCK MOUSE-ID ! THEN
    THEN
    0 MOUSE-WHEEL-VAR !
    MOUSE-ID @ DUP 3 = SWAP 4 = OR IF
      M-WHEEL-ON
    ELSE
      DROP  3 MOUSE-PKT-LEN !  0 MOUSE-PKT-IDX !
      MOUSE-INIT
    THEN
    PIC1-MASK OUTB  M-DROP-ACKS
;

PREVIOUS
FORTH DEFINITIONS
DECIMAL
