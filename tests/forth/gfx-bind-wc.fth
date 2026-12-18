\ gfx-bind-wc.fth - what GFX-FB-BIND does to write-combining
\ PRELOAD: GFX
\ (private TASK_FB_WC, owner ruling WE8). Read last, after
\ the suites that bind GFX-FB, on a boot with a 32-bpp
\ framebuffer: with nowc or without. W1: FB-WC-OFF, so
\ write-combining is off. W2: GFX-FB-BIND turns it on unless
\ the boot said nowc, and then leaves it off: FB-WC? after
\ the bind is the inverse of BOOT-NOWC. W3: FB-WC typed by
\ hand turns it on either way.
ONLY FORTH DEFINITIONS ALSO GFX HEX
SUITE GFX-BIND-WC
T{ W1 FB-WC-OFF DROP FB-WC? -> 0 }T
T{ W2 GFX-FB-BIND FB-WC? BOOT-NOWC INVERT = -> -1 }T
T{ W3 FB-WC DROP FB-WC? -> -1 }T
END-SUITE
ONLY FORTH DEFINITIONS
DECIMAL
