\ hal-input.fth - the binding layer's input contract (HAL):
\ IN-KEY? ( -- flag ) and IN-KEY ( -- char ), bound at boot
\ to the kernel's KEY? and KEY. IN-KEY? means "input is
\ waiting", and consumes nothing. Each case plants scancodes
\ in the keyboard's ring and puts the ring back as it found
\ it. H1: both vectors bound to KEY? and KEY. E1: the ring
\ empty: false, the count and the read position unchanged.
\ B1: a byte planted (1E, A's press): true, both unchanged.
\ R1: a release alone (9E): true, the documented case; IN-KEY
\ would then wait for a character. C1: IN-KEY gives the
\ character planted (61, a) and the ring is empty. C2: a
\ release, then a press: IN-KEY passes the release. V1 V2:
\ a rebinding of each vector is seen on the next call. S1:
\ the serial port looped back on itself, one byte (5A) sent:
\ with the kernel's serial-present byte 0, KEY? is false
\ whatever the line status says (FF where no port answers);
\ where the byte was 1, KEY? is then true and KEY gives 5A.
\ Nothing is printed while the port is looped back.
ONLY FORTH DEFINITIONS ALSO HAL HEX
SUITE HAL-INPUT
VARIABLE T-TL
: T-DRAIN ( -- ) KB-RING-TAIL @ KB-RING-COUNT @ + F AND
  DUP KB-RING-TAIL ! T-TL ! 0 KB-RING-COUNT ! ;
: T-CLR ( -- ) T-TL @ KB-RING-TAIL ! 0 KB-RING-COUNT ! ;
: T> ( sc -- ) KB-RING-BUF KB-RING-TAIL @ KB-RING-COUNT @
  + F AND + C! 1 KB-RING-COUNT +! ;
: T-N ( -- count same ) KB-RING-COUNT @ KB-RING-TAIL @
  T-TL @ = ;
: T-X ( -- c ) 58 ;
: T-Z ( -- f ) 0 ;
: T-S1 ( -- f0 ok ) 3FC INB DUP 10 OR 3FC OUTB 5A 3F8 OUTB
  10000 0 DO 3FD INB 1 AND IF LEAVE THEN LOOP
  SERIAL-PRESENT C@ 0 SERIAL-PRESENT C! KEY? SWAP
  DUP SERIAL-PRESENT C! IF KEY? KEY 5A = AND ELSE -1 THEN
  ROT 3FC OUTB ;
T{ H1 ' IN-KEY? HAL-GET ' KEY? = ' IN-KEY HAL-GET ' KEY =
  -> -1 -1 }T
T{ E1 T-DRAIN IN-KEY? T-N -> 0 0 -1 }T
T{ B1 1E T> IN-KEY? T-N T-CLR -> -1 1 -1 }T
T{ R1 9E T> IN-KEY? T-N T-CLR -> -1 1 -1 }T
T{ C1 1E T> IN-KEY KB-RING-COUNT @ T-CLR -> 61 0 }T
T{ C2 9E T> 1E T> IN-KEY KB-RING-COUNT @ T-CLR -> 61 0 }T
T{ V1 ' T-X ' IN-KEY HAL-SET IN-KEY ' KEY ' IN-KEY HAL-SET
  1E T> IN-KEY T-CLR -> 58 61 }T
T{ V2 ' T-Z ' IN-KEY? HAL-SET 1E T> IN-KEY?
  ' KEY? ' IN-KEY? HAL-SET IN-KEY? T-CLR -> 0 -1 }T
T{ S1 T-S1 -> 0 -1 }T
END-SUITE
ONLY FORTH DEFINITIONS
DECIMAL
