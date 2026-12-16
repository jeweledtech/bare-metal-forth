\ region-24.fth - REGION's refusal (private FUTURE-TODO 59,
\ owner rulings P3d, P5, A3, A4). Booted at -m 24: type-1
\ memory from 100000h ends at 17E0000h, so from 800000h up
\ the largest gap is FE0000h. The boot's first start line
\ loads FILE-BROWSER, whose NTFS maps (MAP-BASE, 1400000h)
\ do not fit: "RAM too small for MAP-BASE", size 01400000,
\ largest gap 00FE0000, and an abort. REGIONS keeps the
\ refusal: cell 1 the size, cell 2 the gap, then the name
\ (a counted string). The table is left as it was. Then the
\ table is filled (8 entries); a ninth is "region table
\ full", an abort (REGION-24 ABORT F9). All values hex.
ONLY FORTH DEFINITIONS HEX
SUITE REGION-24
\ T-CNT: a counted string's text (no COUNT in the kernel).
\ T-S=: two strings, same bytes.
: T-CNT ( a -- a+1 u ) DUP 1+ SWAP C@ ;
: T-S= ( a1 u1 a2 u2 -- f ) ROT OVER <> IF DROP 2DROP 0 EXIT
  THEN DUP 0= IF DROP 2DROP -1 EXIT THEN 0 DO OVER I + C@
  OVER I + C@ <> IF 2DROP UNLOOP 0 EXIT THEN LOOP 2DROP -1 ;
T{ G1 S" MAP-BASE" REGION? -> 0 }T
T{ G2 REGIONS 4 + @ REGIONS 8 + @ -> 1400000 FE0000 }T
T{ G3 REGIONS 0C + T-CNT S" MAP-BASE" T-S= -> -1 }T
T{ G4 REGIONS @ -> 0 }T
\ F1-F8 fill the table, each at its usual slot.
T{ F1 800000 10000 S" F1" REGION -> 800000 }T
T{ F2 810000 10000 S" F2" REGION -> 810000 }T
T{ F3 820000 10000 S" F3" REGION -> 820000 }T
T{ F4 830000 10000 S" F4" REGION -> 830000 }T
T{ F5 840000 10000 S" F5" REGION -> 840000 }T
T{ F6 850000 10000 S" F6" REGION -> 850000 }T
T{ F7 860000 10000 S" F7" REGION -> 860000 }T
T{ F8 870000 10000 S" F8" REGION REGIONS @ -> 870000 8 }T
\ F9 a ninth name: "region table full", an abort.
T{ F9 880000 10000 S" F9" REGION -> 0 }T
END-SUITE
ONLY FORTH DEFINITIONS DECIMAL
