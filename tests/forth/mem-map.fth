\ mem-map.fth - fixed regions where docs/ARCHITECTURE.md puts
\ them. FE-BUF, NOTEPAD's file buffer (64 KB), is reserved at
\ 0x210000-0x21FFFF: outside the dictionary, 0x30000 up
\ to the boot's ceiling (T-DLIM, at most 0xA0000; private
\ TASK_DICT_CEILING, ruling FC11), and outside the DMA
\ pool 0x100000-0x200000 (owner
\ 2026-11-27). Each range check takes the buffer's first and
\ last byte. MM4: the data stack is empty at 0x7000, the top
\ of the page below the one that holds the boot sector and
\ the kernel's first bytes: SP@ and DEPTH give the address
\ whatever the runner holds on the stack. All values decimal.
ONLY FORTH DEFINITIONS ALSO FILE-EDITOR DECIMAL
SUITE MEM-MAP
\ T-IN?: lo <= a < hi.
: T-IN? ( a lo hi -- f ) >R OVER > 0= SWAP R> < AND ;
: T-FB ( lo hi -- f-first f-last ) 2DUP FE-BUF ROT ROT T-IN?
  >R FE-BUF MAX-FILE + 1- ROT ROT T-IN? R> SWAP ;
T{ MM1 196608 T-DLIM T-FB -> 0 0 }T
T{ MM2 1048576 2097152 T-FB -> 0 0 }T
T{ MM3 FE-BUF MAX-FILE -> 2162688 65536 }T
T{ MM4 SP@ DEPTH 1- 4 * + -> 28672 }T
END-SUITE
ONLY FORTH DEFINITIONS
