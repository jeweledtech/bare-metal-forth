\ e820.fth - the machine's memory map on a BIOS boot (private
\ TASK_X64_FIRST_LEAF 67, owner 2026-12-10, rulings D1-D4, D1a).
\ vbe_stub reads E820; kernel_start keeps it as the multiboot2
\ path keeps GRUB's (MB2-MMAP: [base, end, type] each).
\ The boot's start line defines E820-WANT, figure (b): the
\ length of the type-1 entry at 100000h, and E820-ALL, figure
\ (a): every type-1 byte below 4 GiB, as SeaBIOS gives them at
\ this -m (QEMU 8.2.2, measured 2026-12-10): (b) FEE0000 (a)
\ FF7FC00 at 256; 3EE0000 3F7FC00 at 64; 2EE0000 2F7FC00 at
\ 48; 2E0000 37FC00 at 4. E0 prints the whole kept map and
\ both figures (D1a).
\ RAM-USABLE answers (a) once every fixed row from 1 MB up
\ lies in type-1 memory (ruling U1, U2). The rows above 8 MB
\ are placed, not fixed (private FUTURE-TODO 59, rulings P1,
\ R5), so 48 passes. The UEFI boot module is placed, not
\ fixed (private TASK_X64_FIRST_LEAF 70), so 8 and 5 pass.
\ At 4 the overlay area's row (300000h-3FFFFFh, fixed) runs
\ past 3E0000, so E7 faults "RAM too small for memory map"
\ naming it and the entry it hits, and the suite ends there
\ (ruling R5a).
\ E8, E9 (private TASK_DICT_CEILING, FUTURE-TODO 105, rulings
\ FC1, FC4a, FC12, FC13): the dictionary's ceiling is the end of
\ the type-1 entry holding 30000h, at most A0000h and base
\ memory (413h, KB), on 4 KB: 9FC00 here, so 9F000 at every -m
\ (measured 2026-12-20). Window 1 runs to it, so 80000h is
\ ForthOS memory (window 1) and FW-FOLLOW? refuses it. Both run
\ before E7, which ends the suite at -m 4.
\ E10 (private TASK_DICT_HOLE, FUTURE-TODO 107, ruling DH1): the
\ type-1 entry holding 30000h runs past the floor (80000h), so
\ the dictionary has no hole to step over. Also before E7.
\ All values hex.
\ PRELOAD: FWMEM
ONLY FORTH DEFINITIONS ALSO FWMEM HEX
SUITE E820
\ T-ENT: entry n of the kept map, base end type.
: T-ENT ( n -- base end type ) 0C * MB2-MMAP DROP +
  DUP @ OVER 4 + @ ROT 8 + @ ;
: T-END ( -- a ) 100000 E820-WANT + ;
T{ E0 .MMAP -> }T
T{ E1 MMAP-FROM -> 2 }T
T{ E2 MB2-MMAP NIP -> 6 }T
T{ E3 0 T-ENT -> 0 9FC00 1 }T
T{ E4 3 T-ENT -> 100000 T-END 1 }T
T{ E5 100000 MB2-MEMTYPE T-END 1- MB2-MEMTYPE T-END MB2-MEMTYPE
  -> 1 1 2 }T
T{ E6 RAM-TYPE1 -> E820-ALL }T
T{ E8 DICT-CEIL -> 9F000 }T
T{ E9 80000 S" E9" FW-FOLLOW? 80000 1 MB2-OWNED-IN -> 0 1 }T
T{ E10 DICT-HOLE -> 0 0 }T
T{ E7 RAM-USABLE -> E820-ALL }T
END-SUITE
ONLY FORTH DEFINITIONS DECIMAL
