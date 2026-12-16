\ hal-net.fth - the binding layer's receive contract (HAL):
\ PRELOAD: NE2K-RX
\ PRELOAD: NET-DICT
\ NET-RECV ( buf maxlen -- len ), bound by NE2K-NET-BIND to
\ NE2K-NET-RECV. The machine has one NE2000 on QEMU's own
\ network, whose gateway, 10.0.2.2, answers an ARP request:
\ a real frame from a real peer, no tool on the host.
\ U1: NE2K-RX loaded before the card's init bound nothing.
\ U2: NE2K-NET-BIND before the init says the card is not up
\ and binds nothing. B1: after NE2K-INIT it binds NET-RECV.
\ E1: nothing waiting: 0, at once. A1: the reply to an ARP
\ request for 10.0.2.2 is 60 bytes: 42 of ARP, padded to
\ the shortest frame, no FCS. A2: it is ARP (type 0806), a
\ reply (2), from 10.0.2.2, to this card's address. F1:
\ the card's own count for the same reply is 64, the 4
\ bytes of FCS in it, which NE2K-RECV gives; the
\ contract's length is without them. C1: maxlen 20: the
\ frame is cut to 20, the byte after them in the buffer is
\ not written, the rest of the frame is dropped (nothing
\ waits) and NE2K-RX-CUT goes up by 1. Z1: a frame taken
\ whole is gone, the next call gives 0, and NE2K-RX-CUT
\ stays. V1: a rebinding is seen on the next call. N1:
\ with NET-DICT above HAL in the search order, NET-RECV is
\ still the vector; NET-DICT's receiver of blocks is
\ NET-RECV-BLOCKS.
ONLY FORTH DEFINITIONS ALSO HAL ALSO NE2000 ALSO NE2K-RX
ALSO NET-DICT HEX
SUITE HAL-NET
CREATE T-RQ 2A ALLOT
CREATE T-RB 610 ALLOT
VARIABLE T-F  VARIABLE T-C
: T-7 ( buf maxlen -- 7 ) DROP DROP 7 ;
: T-B! ( b off -- ) T-RQ + C! ;
: T-ARP ( -- ) T-RQ 2A 0 FILL T-RQ 6 FF FILL
  NE-MAC T-RQ 6 + 6 CMOVE 8 0C T-B! 6 0D T-B! 1 0F T-B!
  8 10 T-B! 6 12 T-B! 4 13 T-B! 1 15 T-B!
  NE-MAC T-RQ 16 + 6 CMOVE
  0A 1C T-B! 2 1E T-B! 0F 1F T-B!
  0A 26 T-B! 2 28 T-B! 2 29 T-B! ;
: T-DRAIN ( -- ) BEGIN T-RB 600 NET-RECV 0= UNTIL ;
: T-SEND ( -- ) T-DRAIN T-ARP T-RQ 2A NET-SEND DROP ;
: T-GET ( maxlen -- len ) TICKS BEGIN
  OVER T-RB SWAP NET-RECV ?DUP IF
  SWAP DROP SWAP DROP EXIT THEN
  TICKS OVER - C8 > UNTIL DROP DROP 0 ;
: T-ASK ( maxlen -- len ) T-SEND T-GET ;
: T-RAW ( -- n ) T-SEND TICKS BEGIN NE2K-RECV? IF
  DROP T-RB 600 NE2K-RECV EXIT THEN
  TICKS OVER - C8 > UNTIL DROP 0 ;
: T-EQ6 ( a b -- f ) -1 T-F ! 6 0 DO
  OVER I + C@ OVER I + C@ <> IF 0 T-F ! THEN
  LOOP DROP DROP T-F @ ;
: T-C0 ( -- ) NE2K-RX-CUT @ T-C ! ;
: T-CUT ( -- n ) NE2K-RX-CUT @ T-C @ - ;
T{ U1 ' NET-RECV HAL-GET -> 0 }T
T{ U2 NE2K-NET-BIND ' NET-RECV HAL-GET -> 0 }T
T{ B1 NE2K-INIT NE2K-NET-BIND
  ' NET-RECV HAL-GET ' NE2K-NET-RECV = -> -1 }T
T{ E1 T-DRAIN T-RB 600 NET-RECV -> 0 }T
T{ A1 600 T-ASK -> 3C }T
T{ A2 T-RB 0C + C@ T-RB 0D + C@ T-RB 15 + C@
  T-RB 1C + @ T-RB NE-MAC T-EQ6 -> 8 6 2 202000A -1 }T
T{ F1 T-RAW -> 40 }T
T{ C1 A5 T-RB 14 + C! T-C0 14 T-ASK T-RB 14 + C@
  T-RB 600 NET-RECV T-CUT -> 14 A5 0 1 }T
T{ Z1 T-C0 600 T-ASK T-RB 600 NET-RECV T-CUT
  -> 3C 0 0 }T
T{ V1 ' T-7 ' NET-RECV HAL-SET T-RB 600 NET-RECV
  ' NE2K-NET-RECV ' NET-RECV HAL-SET
  ' NET-RECV HAL-GET ' NE2K-NET-RECV = -> 7 -1 }T
T{ N1 ' NET-RECV @ ' FB-BASE @ =
  ' NET-RECV-BLOCKS 0<> -> -1 -1 }T
END-SUITE
ONLY FORTH DEFINITIONS
DECIMAL
