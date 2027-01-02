\ clipboard.fth - CLIPBOARD: one text, left and taken
\ PRELOAD: CLIPBOARD
\ N: none yet, and no memory asked for; a letter put in before
\ any CLIP0 is written nowhere. R: REGION's eight taken (its
\ count is set to 8 for the case): no stop, no text, and it
\ says so. A: a text and a letter more. I: each new text has
\ its own number. F: full to the last byte it is whole; one
\ more and there is none, and the byte after the end is not
\ written. G: and a new one is fine.
DECIMAL
ALSO CLIPBOARD
SUITE CLIPBOARD
T{ N 0 C@ 33 OVER XOR CLIP-C 0 C@ = CLIP$ CLIP-A @
  -> -1 0 0 0 }T
: TAKEN ( -- n ) REGIONS @ 8 REGIONS ! CLIP0 S" ab" CLIP-S
  REGIONS ! CLIP-OVER? CLIP$ NIP CLIP-A @ ;
T{ R TAKEN -> -1 0 0 }T
: SAY ( a n -- n c c ) DUP >R OVER C@ >R + 1- C@ R> SWAP
  R> -ROT ;
T{ A CLIP0 S" ab" CLIP-S 33 CLIP-C CLIP$ SAY -> 3 97 33 }T
T{ I CLIP-ID CLIP0 CLIP-ID SWAP - CLIP$ NIP CLIP-OVER?
  -> 1 0 0 }T
: FILLED ( -- ) CLIP0 CLIP-MAX 0 DO 120 CLIP-C LOOP ;
T{ F FILLED CLIP$ NIP CLIP-MAX = CLIP-A @ CLIP-MAX + 7 OVER C!
  33 CLIP-C C@ CLIP$ NIP -> -1 7 0 }T
T{ G CLIP0 S" new" CLIP-S CLIP$ SAY -> 3 110 119 }T
END-SUITE
ONLY FORTH DEFINITIONS
