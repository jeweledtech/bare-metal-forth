\ ui-look-text.fth - the graphics look on a boot with no
\ PRELOAD: UI-LOOK
\ framebuffer (a BIOS text boot: FB-ADDR is 0). N1:
\ LOOK-ON is false and UI-CORE's LOOK-XT stays 0, so the
\ shared parts draw text cells as before. All values hex.
ONLY FORTH DEFINITIONS ALSO UI-CORE ALSO UI-LOOK HEX
SUITE UI-LOOK-TEXT
T{ N1 LOOK-ON LOOK-XT @ -> 0 0 }T
END-SUITE
ONLY FORTH DEFINITIONS
DECIMAL
