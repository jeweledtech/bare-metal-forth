\ dict-ceil.fth - the dictionary's ceiling on a pxelinux +
\ memdisk boot (private TASK_DICT_CEILING, FUTURE-TODO 105,
\ rulings FC1, FC4a, FC12, FC13). The ceiling is the end of
\ the type-1 entry holding 30000h, at most A0000h and base
\ memory (413h, KB), on 4 KB. memdisk takes its share of base
\ memory: 27Bh KB under QEMU's pxelinux, so 9E000 (measured
\ 2026-12-20). The boot's start line defines CEIL-WANT, the
\ figure for this boot (FC12).
\ C2: window 1 runs from 500h to the ceiling, every boot path
\ (FC4a): 80000h and the ceiling's last byte are window 1's,
\ the ceiling itself is not ForthOS's.
\ C3: so FW-FOLLOW? refuses 80000h (FC13, the memdisk leg).
\ C4: at the prompt the dictionary's limit is the ceiling.
\ C5 (private TASK_DICT_HOLE, FUTURE-TODO 107, ruling DH1): the
\ entry holding 30000h runs past the floor: no hole.
\ All values hex.
\ PRELOAD: FWMEM
ONLY FORTH DEFINITIONS ALSO FWMEM HEX
SUITE DICT-CEIL
T{ C1 DICT-CEIL -> CEIL-WANT }T
T{ C2 80000 1 MB2-OWNED-IN DICT-CEIL 1- 1 MB2-OWNED-IN
  DICT-CEIL 1 MB2-OWNED-IN -> 1 1 0 }T
T{ C3 80000 S" C3" FW-FOLLOW? -> 0 }T
T{ C4 DICT-HOME 4 + @ -> DICT-CEIL }T
T{ C5 DICT-HOLE -> 0 0 }T
END-SUITE
ONLY FORTH DEFINITIONS DECIMAL
