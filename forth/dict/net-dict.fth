\ ============================================
\ CATALOG: NET-DICT
\ CATEGORY: network
\ PLATFORM: x86
\ SOURCE: hand-written
\ CONFIDENCE: high
\ REQUIRES: HAL ( NET-SEND NET-RECV NET-MAC )
\ REQUIRES: HAL ( TICKS TICK-HZ )
\ ============================================
\
\ Dictionary sharing over raw Ethernet.
\ Sends/receives Forth blocks between two
\ machines over any card whose init binds
\ the binding layer's NET-SEND, NET-RECV
\ and NET-MAC (NE2000, RTL8168), with a
\ custom EtherType. The other end may be
\ a host: tools/net-send-blocks.py.
\
\ No TCP/IP stack needed. Raw Ethernet
\ frames with EtherType 0x88B5 (IEEE
\ local experimental).
\
\ Usage (after the card's init):
\   USING NET-DICT
\   5 BLOCK-SEND    \ send block 5
\   BLOCK-RECV      \ receive a block
\   2 8 BLOCKS-SEND \ send blocks 2-8
\   2 8 NET-SEND-BLOCKS \ same, then done
\   NET-RECV-BLOCKS \ take blocks to done
\
\ The done frame (CMD-BDONE) carries the
\ number of data frames sent in its
\ block# field; NET-RECV-BLOCKS prints
\ "Received N of M blocks", and MISSING
\ when N is not M.
\
\ Received blocks go to the kernel's
\ block buffers (BUFFER, UPDATE). On a
\ boot with the image in RAM (memdisk,
\ UEFI) and no writer bound, the receive
\ binds (BLK-WRITE-RAM) for its length:
\ blocks flushed from the 4 buffers go
\ into the RAM image, kept until reboot,
\ and LOAD reads them like any other.
\ The writer found and ABORT-HOOK are
\ put back on every way out, an abort
\ partway included. With a real writer
\ bound, the blocks are saved with it.
\
\ ============================================

VOCABULARY NET-DICT
NET-DICT DEFINITIONS
ALSO HAL
HEX

\ ---- Frame format constants ----
\ All defined OUTSIDE colon defs (bug #20)

\ EtherType: 88B5 (IEEE local experimental)
88 CONSTANT ET-HI
B5 CONSTANT ET-LO

\ Commands
1 CONSTANT CMD-BDATA
2 CONSTANT CMD-BREQ
3 CONSTANT CMD-BDONE

\ Frame header size (before payload)
DECIMAL 22 CONSTANT FRM-HDR HEX

\ Max payload
DECIMAL 1024 CONSTANT BLK-SZ HEX
\ Frame size = header + block
DECIMAL 1046 CONSTANT FRM-SZ HEX

\ Ethernet min frame = 60 bytes
DECIMAL 60 CONSTANT FRM-MIN HEX

\ ---- Buffers ----
\ TX frame buffer (1536 = 600h bytes)
CREATE TX-FRM 600 ALLOT

\ RX frame buffer
CREATE RX-FRM 600 ALLOT

\ ---- Frame field offsets ----
\ 0-5: dst MAC, 6-11: src MAC
\ 12-13: EtherType
\ 14-15: command
\ 16-17: block#
\ 18-19: offset
\ 20-21: payload length
\ 22+: payload data

\ ---- Receive state ----
VARIABLE RX-CMD
VARIABLE RX-BLK
VARIABLE RX-OFF
VARIABLE RX-PLEN
\ The last NET-SEND's ior, 0 = ok
VARIABLE TX-OK
\ The count the last done frame carried;
\ -1 = none seen
VARIABLE RECV-SENT
-1 RECV-SENT !

\ ---- Build TX frame header ----
: BUILD-HDR  ( blk# cmd -- )
    TX-FRM 600 0 FILL
    \ Dst MAC: broadcast
    FF TX-FRM     C!
    FF TX-FRM 1+  C!
    FF TX-FRM 2 + C!
    FF TX-FRM 3 + C!
    FF TX-FRM 4 + C!
    FF TX-FRM 5 + C!
    \ Src MAC: the bound card's
    NET-MAC TX-FRM 6 + 6 MOVE
    \ EtherType
    ET-HI TX-FRM C + C!
    ET-LO TX-FRM D + C!
    \ Command (big-endian)
    0     TX-FRM E + C!
    SWAP
    \ Block# (big-endian)
    DUP 8 RSHIFT TX-FRM 10 + C!
    FF AND       TX-FRM 11 + C!
    \ Command byte
          TX-FRM F + C!
    \ Offset: 0
    0 TX-FRM 12 + C!
    0 TX-FRM 13 + C!
;

\ ---- Set payload length in header ----
: SET-PLEN  ( len -- )
    DUP 8 RSHIFT TX-FRM 14 + C!
    FF AND       TX-FRM 15 + C!
;

\ ---- BLOCK-SEND ----
\ Read block, build frame, transmit.
: BLOCK-SEND  ( blk# -- )
    DUP CMD-BDATA BUILD-HDR
    BLK-SZ SET-PLEN
    \ Copy block data into frame payload
    BLOCK TX-FRM FRM-HDR + BLK-SZ MOVE
    \ Send frame
    TX-FRM FRM-SZ NET-SEND TX-OK !
;

\ ---- Parse received frame ----
\ Extract fields from RX-FRM buffer.
: PARSE-FRM  ( -- )
    \ Check EtherType
    RX-FRM C + C@ ET-HI <>
    RX-FRM D + C@ ET-LO <> OR IF
        0 RX-CMD ! EXIT
    THEN
    \ Command
    RX-FRM F + C@ RX-CMD !
    \ Block#
    RX-FRM 10 + C@ 8 LSHIFT
    RX-FRM 11 + C@ OR RX-BLK !
    \ Offset
    RX-FRM 12 + C@ 8 LSHIFT
    RX-FRM 13 + C@ OR RX-OFF !
    \ Payload length
    RX-FRM 14 + C@ 8 LSHIFT
    RX-FRM 15 + C@ OR RX-PLEN !
;

\ ---- BLOCK-RECV ----
\ Poll for a block data frame.
\ Returns block# or -1 if no data frame
\ (nothing waiting, shorter than the
\ header, another type, a payload length
\ not BLK-SZ, or a done frame, whose
\ count goes to RECV-SENT). The header's
\ payload length is checked, not the
\ frame length: cards differ on the 4
\ FCS bytes (QEMU's NE2000 has none, and
\ NE2K-NET-RECV takes 4 off anyway).
: BLOCK-RECV  ( -- blk# | -1 )
    RX-FRM 600 NET-RECV
    FRM-HDR < IF -1 EXIT THEN
    PARSE-FRM
    RX-CMD @ CMD-BDONE = IF
        RX-BLK @ RECV-SENT ! -1 EXIT
    THEN
    RX-CMD @ CMD-BDATA <>
    RX-PLEN @ BLK-SZ <> OR IF
        -1 EXIT
    THEN
    \ Write received data into block buf
    RX-BLK @ BUFFER
    RX-FRM FRM-HDR + SWAP BLK-SZ MOVE
    UPDATE
    RX-BLK @
;

\ ---- BLOCKS-SEND ----
\ Send a range of blocks.
: BLOCKS-SEND  ( first last -- )
    1+ SWAP DO
        I BLOCK-SEND
    LOOP
;

\ ---- BLOCKS-RECV ----
\ Receive blocks until the done frame,
\ or on the binding layer's timer: up to
\ FIRST-SECS for the first data frame,
\ then GAP-SECS after the last one.
\ Frames waiting from before are dropped
\ first. Returns count of data frames.
VARIABLE RECV-CNT
VARIABLE RECV-T0
VARIABLE RECV-WAIT
DECIMAL 30 CONSTANT FIRST-SECS
2 CONSTANT GAP-SECS HEX

: RECV-DRAIN  ( -- )
    BEGIN RX-FRM 600 NET-RECV 0= UNTIL ;
: RECV-QUIET?  ( -- flag )
    TICKS RECV-T0 @ - RECV-WAIT @ < 0= ;

: BLOCKS-RECV  ( -- count )
    0 RECV-CNT !
    TICK-HZ ?DUP 0= IF
        ." NET-DICT: tick rate unknown" CR
        0 EXIT
    THEN
    RECV-DRAIN
    -1 RECV-SENT !
    DUP FIRST-SECS * RECV-WAIT !
    TICKS RECV-T0 !
    BEGIN
        BLOCK-RECV -1 <> IF
            1 RECV-CNT +!
            DUP GAP-SECS * RECV-WAIT !
            TICKS RECV-T0 !
        THEN
        RECV-SENT @ -1 <>
        RECV-QUIET? OR
    UNTIL
    DROP RECV-CNT @
;

\ ---- SEND-DONE ----
\ Send a "transfer complete" frame that
\ carries n, the data frames sent.
: SEND-DONE  ( n -- )
    CMD-BDONE BUILD-HDR
    0 SET-PLEN
    TX-FRM FRM-MIN NET-SEND TX-OK !
;

\ ---- NET-SEND-BLOCKS ----
\ High-level: send blocks + done signal.
\ (Not the HAL's NET-SEND, which sends
\ one frame: ( addr len -- ior ).)
: NET-SEND-BLOCKS  ( first last -- )
    2DUP SWAP - 1+ >R
    BLOCKS-SEND
    R> SEND-DONE
    ." Sent" CR
;

\ ---- The receive's writer ----
\ RECV-ON: -1 while (BLK-WRITE-RAM) is
\ bound by the receive; RECV-WR and
\ RECV-HOOK: what it found, put back.
VARIABLE RECV-ON
0 RECV-ON !
VARIABLE RECV-WR
VARIABLE RECV-HOOK

: RECV-RESTORE  ( -- )
    RECV-ON @ IF
        RECV-WR @ BLK-WRITER!
        RECV-HOOK @ ABORT-HOOK !
        0 RECV-ON !
    THEN
;

\ Run by an abort partway (the kernel
\ has reset the stacks): put both back,
\ then run the hook that was there.
: RECV-ABORT  ( -- )
    RECV-RESTORE
    ABORT-HOOK @ ?DUP IF EXECUTE THEN
;

\ Bind the RAM writer on a boot with the
\ image in RAM (BOOT-MODE not 0) whose
\ writer is (BLK-WRITE-NONE).
: RECV-BIND  ( -- )
    RECV-RESTORE
    BOOT-MODE 0= IF EXIT THEN
    BLK-WRITER@ ['] (BLK-WRITE-NONE) <>
    IF EXIT THEN
    BLK-WRITER@ RECV-WR !
    ABORT-HOOK @ RECV-HOOK !
    -1 RECV-ON !
    ['] RECV-ABORT ABORT-HOOK !
    ['] (BLK-WRITE-RAM) BLK-WRITER!
;

\ ---- Keep what came ----
: RECV-SAVE  ( -- )
    RECV-ON @ IF
        SAVE-BUFFERS RECV-RESTORE
        ." In memory until reboot,"
        ."  not saved to the stick" CR
        EXIT
    THEN
    BLK-WRITER@ ['] (BLK-WRITE-NONE) = IF
        ." In block buffers, not saved" CR
        EXIT
    THEN
    SAVE-BUFFERS
;

\ ---- NET-RECV-BLOCKS ----
\ High-level: receive all blocks, report.
\ (Not the HAL's NET-RECV, which takes
\ one frame: ( buf maxlen -- len ).)
: NET-RECV-BLOCKS  ( -- )
    BASE @ >R DECIMAL
    RECV-BIND
    ." Waiting..." CR
    BLOCKS-RECV
    ." Received " DUP .
    ." of " RECV-SENT @ DUP -1 = IF
        DROP ." ? "
    ELSE . THEN
    ." blocks" CR
    RECV-SENT @ <> IF ." MISSING" CR THEN
    R> BASE !
    RECV-SAVE
;

." NET-DICT loaded" CR

PREVIOUS FORTH DEFINITIONS
DECIMAL
