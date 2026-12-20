\ fb-wc-nofb.fth - FB-WC on a boot with no framebuffer (a
\ PRELOAD: FBWC
\ BIOS text boot: FB-ADDR is 0). F1: it refuses. F2:
\ nothing changed: paging off, the PAT as a reset leaves
\ it, no tables placed. F3: FB-WC-OFF refuses too. All
\ values hex.
ONLY FORTH DEFINITIONS ALSO FBWC HEX
SUITE FB-WC-NOFB
T{ F1 FB-ADDR FB-WC -> 0 0 }T
T{ F2 WC-CR0@ WC-PG? 277 WC-MSR@ WC-BASE @ FB-WC?
  -> 0 70406 70406 0 0 }T
T{ F3 FB-WC-OFF -> 0 }T
END-SUITE
ONLY FORTH DEFINITIONS
DECIMAL
