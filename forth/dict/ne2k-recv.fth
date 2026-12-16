\ ============================================
\ CATALOG: NE2K-RX
\ CATEGORY: network
\ PLATFORM: x86
\ SOURCE: hand-written
\ CONFIDENCE: high
\ REQUIRES: NE2000 ( NE2K-RECV NE-BASE RX-HDR )
\ REQUIRES: HAL ( NET-RECV HAL-SET )
\ ============================================
\
\ The NE2000's side of the binding layer's
\ receive contract, NET-RECV ( buf maxlen
\ -- len ): one frame without its FCS, or
\ 0 when none waits.
\
\ Usage:
\   USING NE2000  NE2K-INIT
\   S" NE2K-RX" LOAD-VOCAB
\ Loaded with the card up, it binds
\ NET-RECV itself. Loaded before
\ NE2K-INIT, it binds nothing: then
\   USING NE2K-RX  NE2K-NET-BIND
\ after NE2K-INIT.
\
\ ============================================

VOCABULARY NE2K-RX
NE2K-RX DEFINITIONS
ALSO NE2000
ALSO HAL
HEX

\ Frames cut to the caller's maxlen.
VARIABLE NE2K-RX-CUT
0 NE2K-RX-CUT !

\ The card's count has the 4-byte FCS in
\ it and NE2K-RECV copies it: the length
\ here is the frame's, without it. A
\ frame longer than maxlen is cut to
\ maxlen, its rest dropped, and counted.
: NE2K-NET-RECV ( buf maxlen -- len )
    NE2K-RECV DUP 0= IF EXIT THEN
    RX-HDR @ 10 RSHIFT 8 -
    2DUP < IF 1 NE2K-RX-CUT +! THEN
    MIN ;

\ Bind NET-RECV; the card must be up.
: NE2K-NET-BIND ( -- )
    NE-BASE @ 0= IF
        ." NE2K-NET-BIND: NE2000 not up" CR
        EXIT
    THEN
    ['] NE2K-NET-RECV ['] NET-RECV HAL-SET
    ." NET-RECV -> NE2K-NET-RECV" CR ;

\ At load: bind when the card is up.
: NE2K-RX-LOADED ( -- )
    NE-BASE @ IF NE2K-NET-BIND THEN ;
NE2K-RX-LOADED

PREVIOUS PREVIOUS FORTH DEFINITIONS
DECIMAL
