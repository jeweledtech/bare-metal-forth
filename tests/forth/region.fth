\ region.fth - REGION, the placed-region allocator (private
\ FUTURE-TODO 59, owner rulings P3, R4a, A1, A2, A4).
\ REGION ( usual size c-addr u -- base ): a) the same name
\ again gives the same base and no new entry; b) else the
\ usual slot when it lies wholly in type-1 memory and overlaps
\ no fixed row and no placed region; c) else first fit from
\ 800000h up in type-1 memory, on a 64 KB boundary; d) else
\ "RAM too small for <name>" with the size and the largest
\ gap. REGION-FIXED: the usual slot or "<name> region taken",
\ never first fit. REGION? ( c-addr u -- base -1 | 0 ).
\ REGIONS ( -- a ): the count, then the table.
\ Booted at -m 256 (type-1 to FFE0000), nothing placed: no
\ vocabulary that places a region is loaded. The last case
\ faults on purpose (REGION ABORT R10). All values hex.
ONLY FORTH DEFINITIONS HEX
SUITE REGION
: T-N ( -- n ) REGIONS @ ;
\ R1 b: the usual slot, free. R2 a: same name, same base,
\ no new entry.
T{ R1 6000000 10000 S" T1" REGION -> 6000000 }T
T{ R2 T-N 6000000 10000 S" T1" REGION T-N ROT - -> 6000000 0 }T
\ R3 c: the usual slot overlaps T1: first fit from 800000h.
T{ R3 6008000 10000 S" T2" REGION -> 800000 }T
\ R4 c: next 64 KB boundary past T2.
T{ R4 800000 8000 S" T3" REGION -> 810000 }T
\ R5 the twin, fixed, at its usual slot.
T{ R5 2500000 20C000 S" TW" REGION-FIXED -> 2500000 }T
\ R6 b: a usual slot that ends where the twin starts.
T{ R6 820000 1CE0000 S" T4" REGION -> 820000 }T
\ R7 c (R4a): the usual slot is taken and everything below
\ the twin is: first fit lands clear of the twin, 270C000h
\ rounded up to 64 KB.
T{ R7 800000 10000 S" T5" REGION -> 2710000 }T
\ R8 c: a usual slot that runs past type-1 memory (FFE0000h).
T{ R8 F000000 2000000 S" T6" REGION -> 2720000 }T
\ R9 REGION? finds a placed name and not an unplaced one.
T{ R9 S" T5" REGION? S" NONE" REGION? T-N -> 2710000 -1 0 7 }T
\ R10 REGION-FIXED: the usual slot overlaps the twin: "TV
\ region taken", an abort. The suite ends here.
T{ R10 2500000 10000 S" TV" REGION-FIXED -> 0 }T
END-SUITE
ONLY FORTH DEFINITIONS DECIMAL
