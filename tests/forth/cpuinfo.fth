\ cpuinfo.fth - the CPU feature table, the vocabulary CPUINFO
\ PRELOAD: CPUINFO
\ (private TASK_CPU_FEATURES, slice 1; pre-registered before
\ the first run). The table has 43h (67) rows. F1 F2 the
\ machine's own answer: FPU set (every processor QEMU or the
\ HP gives), the name matched without case. F3 F4 names not
\ in the table: ior 1. F5 the row count. F6 each row reads
\ its own bit: CPU-ASK planted with one bit set in one
\ register of one leaf, every row in turn, CPU-N is 1 each
\ time (43h rows). F7 every bit set, leaves to 7 and
\ 80000001h: all 43h. F8 F9 highest basic leaf 6: AVX2
\ (leaf 7) 0, SSE4.2 (leaf 1) still set. F10 highest
\ extended 80000000h: LM 0. F11 no extended range (eax bit
\ 31 clear): NX 0. F12 highest leaf 1, no extended: the 2Bh
\ (43) leaf-1 rows. F13 highest leaf 0: none. F14 CPU-ASK
\ back to CPUID. All values hex.
ONLY FORTH DEFINITIONS ALSO CPUINFO HEX
SUITE CPUINFO
VARIABLE T-MAX  VARIABLE T-XMAX
VARIABLE T-L  VARIABLE T-RG  VARIABLE T-BT
\ T-ALL: every bit set; leaf 0 eax T-MAX, 80000000h T-XMAX.
: T-ALL ( leaf sub -- a b c d ) DROP DUP 0= IF DROP T-MAX @
  -1 -1 -1 EXIT THEN DUP 80000000 = IF DROP T-XMAX @ -1 -1
  -1 EXIT THEN DROP -1 -1 -1 -1 ;
\ T-ONE: leaves to 7 and 80000001h; leaf T-L answers bit T-BT
\ in register T-RG alone, every other leaf 0.
: T-ONE ( leaf sub -- a b c d ) DROP DUP 0= IF DROP 7 0 0 0
  EXIT THEN DUP 80000000 = IF DROP 80000001 0 0 0 EXIT THEN
  T-L @ <> IF 0 0 0 0 EXIT THEN 4 0 DO I T-RG @ = IF 1 T-BT @
  LSHIFT ELSE 0 THEN LOOP ;
: T-EACH ( -- n ) ['] T-ONE CPU-ASK ! 0 CPU-ROWS 0 DO I
  CPU-ROW 2DROP T-BT ! T-RG ! T-L ! CPU-N 1 = IF 1+ THEN LOOP
  CPU-ASK-HOST ;
: T-W ( "name" -- c-addr u ) WORD DUP BEGIN DUP C@ WHILE 1+
  REPEAT OVER - ;
: T-PL ( max xmax -- ) T-XMAX ! T-MAX ! ['] T-ALL CPU-ASK ! ;
T{ F1 HAS? FPU -> -1 }T
T{ F2 HAS? fpu -> -1 }T
T{ F3 T-W XYZ CPU-HAS -> 0 1 }T
T{ F4 T-W SSE4 CPU-HAS -> 0 1 }T
T{ F5 CPU-ROWS -> 43 }T
T{ F6 T-EACH -> 43 }T
T{ F7 7 80000001 T-PL CPU-N -> 43 }T
T{ F8 6 80000001 T-PL HAS? AVX2 -> 0 }T
T{ F9 HAS? SSE4.2 -> -1 }T
T{ F10 7 80000000 T-PL HAS? LM -> 0 }T
T{ F11 7 0 T-PL HAS? NX -> 0 }T
T{ F12 1 0 T-PL CPU-N -> 2B }T
T{ F13 0 0 T-PL CPU-N -> 0 }T
T{ F14 CPU-ASK-HOST CPU-ASK @ ' CPUID = -> -1 }T
END-SUITE
ONLY FORTH DEFINITIONS DECIMAL
