\ machine.fth - the machine's name, the vocabulary MACHINE
\ PRELOAD: MACHINE
\ (private TASK_X64_FIRST_LEAF 69d, owner rulings C6, R4,
\ 2026-12-11; pre-registered before the first run).
\ MACHINE-NAME ( -- c-addr u ) is the name, FORTHOS until
\ set; MACHINE-NAME! ( c-addr u -- ior ) sets it: letters,
\ digits and hyphen, 1 to 15 characters, no hyphen first or
\ last. ior 0 set; 1 the length; 2 a character; 3 a hyphen
\ at an end; a refused name leaves the old one. In memory
\ only. M1 the default. M2 a name set and read back. M3 15
\ characters. M4 16 refused. M5 empty refused. M6 a space
\ refused. M7 M8 a hyphen first, last. M9 after the
\ refusals the name is M3's. M10 the default put back. All
\ values decimal.
ONLY FORTH DEFINITIONS ALSO MACHINE DECIMAL
SUITE MACHINE
CREATE T-S 16 ALLOT
\ T-MK: n characters, A B C ..., c in place k (-1: none).
: T-MK ( c k n -- a n ) DUP >R 0 DO 65 I + T-S I + C! LOOP
  DUP 0< IF 2DROP ELSE T-S + C! THEN T-S R> ;
\ T-SUM: the name's length and the sum of its characters.
: T-SUM ( -- n sum ) MACHINE-NAME DUP >R 0 SWAP ?DUP IF 0
  DO OVER I + C@ + LOOP THEN NIP R> SWAP ;
: T-DEF ( -- ior ) 70 T-S C! 79 T-S 1+ C! 82 T-S 2 + C! 84
  T-S 3 + C! 72 T-S 4 + C! 79 T-S 5 + C! 83 T-S 6 + C! T-S
  7 MACHINE-NAME! ;
T{ M1 T-SUM -> 7 549 }T
T{ M2 45 2 5 T-MK MACHINE-NAME! T-SUM -> 0 5 313 }T
T{ M3 57 14 15 T-MK MACHINE-NAME! T-SUM -> 0 15 1058 }T
T{ M4 0 -1 16 T-MK MACHINE-NAME! -> 1 }T
T{ M5 T-S 0 MACHINE-NAME! -> 1 }T
T{ M6 32 2 5 T-MK MACHINE-NAME! -> 2 }T
T{ M7 45 0 5 T-MK MACHINE-NAME! -> 3 }T
T{ M8 45 4 5 T-MK MACHINE-NAME! -> 3 }T
T{ M9 T-SUM -> 15 1058 }T
T{ M10 T-DEF T-SUM -> 0 7 549 }T
END-SUITE
ONLY FORTH DEFINITIONS DECIMAL
