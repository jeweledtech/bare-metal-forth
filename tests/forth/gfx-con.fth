\ gfx-con.fth - the console's panel shown again after the
\ graphics suites of a UEFI boot (hal-gfx-uefi.fth hid it
\ at its case K3, and the suites after it drew where it
\ was). S1: it is still hidden, FB-CON 0 0 0 0. S2: a
\ mark is put on the framebuffer at 0 0; -1 FB-CON-SHOW
\ draws every cell again, so the mark is gone, and FB-CON
\ is 0 0 280 190. All values hex.
ONLY FORTH DEFINITIONS HEX
SUITE GFX-CON
T{ S1 FB-CON -> 0 0 0 0 }T
T{ S2 A5A5A5 FB-ADDR ! -1 FB-CON-SHOW
  FB-ADDR @ A5A5A5 = FB-CON -> 0 0 0 280 190 }T
END-SUITE
ONLY FORTH DEFINITIONS
DECIMAL
