\ fb-wc-end.fth - write-combining turned off again, after
\ PRELOAD: FBWC
\ the pixel suites have run with it on (hal-fb-wc.fth left
\ it on at its case NB). E1: it is still on: paging, PAT
\ entry 1 write-combining, CR3 the tables. E2: FB-WC-OFF.
\ E3: paging off, the PAT as a reset leaves it, CR3 and CR4
\ as FB-WC found them. All values hex.
ONLY FORTH DEFINITIONS ALSO FBWC HEX
SUITE FB-WC-END
T{ E1 FB-WC? WC-CR0@ WC-PG? WC-CR3@ 277 WC-MSR@
  -> -1 1 27F0000 70106 70406 }T
T{ E2 FB-WC-OFF -> -1 }T
T{ E3 WC-CR0@ WC-PG? WC-CR3@ WC-C3 @ = 277 WC-MSR@
  WC-CR4@ WC-C4 @ = FB-WC? -> 0 -1 70406 70406 -1 0 }T
END-SUITE
ONLY FORTH DEFINITIONS
DECIMAL
