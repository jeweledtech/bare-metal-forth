\ fb-wc-boot.fth - the write-combining a boot leaves (private
\ TASK_FB_WC, owner rulings WE2, WE3 and WE6). The image is
\ booted with a 32-bpp framebuffer, no nowc on its command
\ line, on a processor with the PAT and 4 MB pages: the
\ kernel's FB-WC-BOOT, the boot stream's last word, has
\ turned it on. K1: on, paging on, the tables at 27F0000,
\ nowc not read. K2: PAT entry 1 is 01, write-combining.
\ Nothing is turned off: the suites after it run with it on.
\ All values hex.
ONLY FORTH DEFINITIONS HEX
SUITE FB-WC-BOOT
T{ K1 FB-WC? WC-CR0@ WC-PG? WC-BASE @ BOOT-NOWC
  -> -1 1 27F0000 0 }T
T{ K2 277 WC-MSR@ -> 70106 70406 }T
END-SUITE
ONLY FORTH DEFINITIONS
DECIMAL
