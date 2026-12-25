\ ============================================
\ CATALOG: HAL
\ CATEGORY: system
\ PLATFORM: x86
\ SOURCE: hand-written
\ CONFIDENCE: medium
\ ============================================
\
\ The binding layer: one name per device
\ contract, and which driver answers it on
\ this machine is a cell you can change at
\ the ok prompt. Nothing is mediated: @ !
\ C@ C! INB OUTB still reach any address or
\ port directly. Kernel: HAL-VECTOR (DOVEC)
\ and HAL-HEAD. docs/TASK_HAL_DISPLAY.md.
\
\   ' NEW-WORD BIND FB-BASE   live rebind
\   HAL-LIST                  every vector
\ ============================================

VOCABULARY HAL
HAL DEFINITIONS
HEX

\ ---- Binding ----
\ Body: binding cell address, header, next
\ vector XT, own cell. The binding cell is
\ the vector's own, or an existing one
\ (HAL-VECTOR-AT).
: HAL-SET ( xt vxt -- ) >BODY @ ! ;
: HAL-GET ( vxt -- xt ) >BODY @ @ ;
: BIND ( xt "name" -- ) ' HAL-SET ;

: HAL-NAME ( vxt -- addr len )
    >BODY 4 + @ DUP 5 + SWAP 4 + C@ 3F AND ;
: HAL-NEXT ( vxt -- vxt' | 0 ) >BODY 8 + @ ;

: HAL-LIST ( -- )
    HAL-HEAD @
    BEGIN ?DUP WHILE
        DUP HAL-NAME TYPE SPACE ." ->" SPACE
        DUP HAL-GET ?DUP IF
            BASE @ SWAP HEX U. BASE !
        ELSE ." unbound" THEN CR
        HAL-NEXT
    REPEAT ;

\ ---- Display contract ----
\ FB-BASE  ( -- addr )  the text screen
\                       memory, 80x25 cells
\ FB-FLUSH ( -- )       make the screen
\                       show it
HAL-VECTOR FB-BASE
HAL-VECTOR FB-FLUSH

\ A BIOS text boot: VGA text mode.
: FB-BASE-VGA ( -- addr ) B8000 ;
: FB-FLUSH-VGA ( -- ) ;
\ UEFI and a BIOS `vbe` boot: the
\ kernel's text shadow, drawn on the
\ framebuffer.
: FB-BASE-SHADOW ( -- addr ) SCREEN ;
: FB-FLUSH-SHADOW ( -- ) SCREEN-FLUSH ;

\ Chosen from SCREEN: with the framebuffer
\ console on it is not B8000 and the
\ shadow is used; else VGA text.
: HAL-BIND-DISPLAY ( -- )
    SCREEN B8000 <> IF
        ['] FB-BASE-SHADOW ['] FB-FLUSH-SHADOW
    ELSE
        ['] FB-BASE-VGA ['] FB-FLUSH-VGA
    THEN
    ['] FB-FLUSH HAL-SET ['] FB-BASE HAL-SET ;
HAL-BIND-DISPLAY

\ ---- Block contract (slice 2) ----
\ BLK-WRITE ( buf-addr blk# -- ior )
\ BLK-READ  ( buf-addr blk# -- ior )
\ ior 0 = success. Over the kernel's own
\ cells: BLK-WRITER! / BLK-READER! and
\ BIND write the same cell. Bound at boot
\ by the kernel (ATA, or the fail-closed
\ NONE words on memdisk and UEFI); AHCI-RW
\ rebinds them on the HP.
BLK-WRITE-CELL HAL-VECTOR-AT BLK-WRITE
BLK-READ-CELL HAL-VECTOR-AT BLK-READ

\ ---- Network contract ----
\ NET-SEND ( addr len -- ior ) one
\ Ethernet frame: destination, source,
\ type, payload, no FCS; len 14 to 1514,
\ shorter than 60 goes out zero-padded.
\ ior 0 = handed to the card (and sent,
\ where the card says so), 1 = refused or
\ failed. Unbound until a NIC driver's
\ init finds its card (RTL8168, NE2000).
HAL-VECTOR NET-SEND
: NET-LEN-OK? ( len -- flag )
    DUP 0E < 0= SWAP 5EA > 0= AND ;
\ NET-RECV ( buf maxlen -- len ) the
\ next waiting Ethernet frame, copied to
\ buf: destination, source, type,
\ payload, no FCS. len is the frame's
\ length, at most maxlen: a longer frame
\ is cut to maxlen and its rest is
\ dropped. 0 = nothing is waiting; it
\ does not wait. Unbound until a card's
\ side of it is bound: the NE2000's is
\ NE2K-RX (ne2k-recv.fth), NE2K-NET-BIND.
HAL-VECTOR NET-RECV
\ NET-MAC ( -- addr ) the card's own
\ Ethernet address, 6 bytes at addr.
\ Bound at load to 6 zero bytes, so a
\ call before any card is up answers
\ and does not fault; a NIC driver's
\ init binds its own (NE2000: NE-MAC,
\ RTL8168: RTL-MAC).
HAL-VECTOR NET-MAC
CREATE NET-MAC-0 6 ALLOT
NET-MAC-0 6 0 FILL
: NET-MAC-NONE ( -- addr ) NET-MAC-0 ;
' NET-MAC-NONE ' NET-MAC HAL-SET

\ ---- Timer contract ----
\ TICKS   ( -- n )  ticks since boot;
\                   wraps at 2^32
\ TICK-HZ ( -- hz ) the tick rate, whole
\                   ticks a second;
\                   0 = unknown
\ MS      ( ms -- ) wait at least ms
\                   milliseconds
\ Bound at load: TICKS to the kernel's
\ count of IRQ0, TICK-HZ to the rate the
\ kernel set at boot (TICK-HZ-BOOT) when
\ TIMER-POLL finds ticks arriving, else
\ to 0, with no warning: the kernel's at
\ boot is the one. A timer driver rebinds
\ both
\ (PIT-TIMER's PIT-INIT rebinds TICK-HZ).
\ MS waits on TICKS less its start, so a
\ wrap does not matter: the ticks in ms,
\ rounded up, and one more, since the
\ first may come at once. At rate 0 it
\ waits for nothing and says so: it
\ prints "MS: tick rate unknown" and
\ returns at once.
HAL-VECTOR TICKS
HAL-VECTOR TICK-HZ
: TICKS-IRQ0 ( -- n ) TICK-COUNT @ ;
: TICK-HZ-NONE ( -- hz ) 0 ;
: HAL-BIND-TIMER ( -- )
    ['] TICKS-IRQ0 ['] TICKS HAL-SET
    TIMER-POLL IF ['] TICK-HZ-BOOT
    ELSE ['] TICK-HZ-NONE THEN
    ['] TICK-HZ HAL-SET ;
HAL-BIND-TIMER
: MS ( ms -- )
    TICK-HZ ?DUP 0= IF
        DROP ." MS: tick rate unknown" CR
        EXIT
    THEN
    OVER 0= IF DROP DROP EXIT THEN
    UM* 3E8 UM/MOD SWAP 0= 0= - 1+ >R
    TICKS
    BEGIN TICKS OVER - R@ < 0= UNTIL
    DROP R> DROP ;

\ ---- Input contract ----
\ IN-KEY? ( -- flag ) input is waiting;
\                     takes nothing
\ IN-KEY  ( -- char ) the next character;
\                     waits for one
\ Bound here to the kernel's KEY? and
\ KEY: serial first, then the PS/2 ring.
\ KEY? reads the serial line status only
\ where a port answered at boot: the
\ kernel's own byte, SERIAL-PRESENT
\ ( -- addr ), 0 where none did.
\ IN-KEY? means "input is waiting", not
\ "a character is waiting": it is true
\ when the ring holds any byte, a key's
\ release or a modifier alone among
\ them, and IN-KEY then waits for a
\ character.
HAL-VECTOR IN-KEY?
HAL-VECTOR IN-KEY
' KEY? ' IN-KEY? HAL-SET
' KEY ' IN-KEY HAL-SET

ONLY FORTH DEFINITIONS
DECIMAL
