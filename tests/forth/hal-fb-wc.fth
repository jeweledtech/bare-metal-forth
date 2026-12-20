\ hal-fb-wc.fth - the framebuffer mapped write-combining
\ PRELOAD: FBWC
\ (kernel words FB-WC, FB-WC-OFF; fbwc.fth names the tables'
\ entries). The machine is booted with nowc and
\ a 32-bpp framebuffer in FB-ADDR (a BIOS `vbe` boot or a
\ UEFI boot) and a processor that has MTRRs and the PAT.
\ U1: loading changed nothing. P0: the PAT as a reset
\ leaves it. C1 to C4: what FB-WC refuses, each asked with
\ a value this machine cannot show: no MSRs, no PAT, no
\ 4 MB pages; paging on; PAE; long mode. C4: a framebuffer
\ in the first 4 MB. M1: an MTRR pair
\ under 4 MB below 4 GiB is refused, one of 4 MB or 8 MB,
\ one not valid and one above 4 GiB are not. M2: this
\ machine has no such pair. B1: the tables' 16 KB are the
\ region FB-WC at 27F0000. B2 to B4: the tables built,
\ paging off, for a made-up framebuffer at A0000000 of 408
\ pages: one whole 4 MB page with the flag (8B), 8 pages of
\ the next in a 4 KB table (0B) and 3 after them, the pages
\ beside them plain; the first 4 MB a table of its own.
\ B5: a framebuffer that starts and ends inside a 4 MB
\ page: two tables, no whole page. B6: the same, longer: a
\ whole page between the two. B7: T-CNT, the 4 KB pages
\ that carry the flag, is the pages asked for each time,
\ and T-BAD, the entries of 1024 times 1024 that do not map
\ an address to itself, is 0. All values hex.
\ N0: paging and 4 MB pages are off. N1: FB-WC. N2: CR0
\ has PG and nothing else changed, CR4 has PSE and nothing
\ else changed, CR3 is the tables. N3: PAT entry 1 is 01,
\ write-combining. N4: the tables are this framebuffer's.
\ N5: a cell of the framebuffer and the timer's interrupt
\ still work. N6, N7: FB-WC again is refused, also when the
\ vocabulary has forgotten that it is on. N8: FB-WC-OFF.
\ W1: while it is on, CR4.TSD (bit 2; clear on both boots,
\ no effect at ring 0) set and PAT entries 3 and 7
\ (no page selects them) made 01. N8: FB-WC-OFF. W2: all are
\ still so after it, which clears only the PSE bit FB-WC set
\ and puts back only PAT entry 1 (owner ruling WE4); then
\ all are put back by hand.
\ N9: CR0, CR3, CR4 and the PAT are as they were found (a
\ UEFI boot leaves a value in CR3 with paging off).
\ NA: FB-WC-OFF again is refused. NB: on again, and left
\ on for the suites after this one.
ONLY FORTH DEFINITIONS ALSO FBWC HEX
VARIABLE T-C0  VARIABLE T-C4  VARIABLE T-C3  VARIABLE T-PH
\ T-CR4! ( x -- ) mov cr4,eax. T-MSR! ( lo hi msr -- ) wrmsr.
CREATE T-CR4! HERE @ HERE @ 4 - !
58 C, 0F C, 22 C, E0 C, AD C, FF C, 20 C, 0 C,
CREATE T-MSR! HERE @ HERE @ 4 - !
59 C, 5A C, 58 C, 0F C, 30 C, AD C, FF C, 20 C,
: T-PLACE ( -- ) WC-USUAL WC-SIZE S" FB-WC" REGION
  WC-BASE ! ;
\ T-CNT: the 4 KB pages carrying the flag (bit 3), a whole
\ 4 MB page counted as 400.
: T-CNT ( -- n ) 0 400 0 DO I WC-PD @ DUP 80 AND IF
  8 AND IF 400 + THEN ELSE -1000 AND 400 0 DO
  DUP I 4 * + @ 8 AND IF SWAP 1+ SWAP THEN LOOP DROP THEN
  LOOP ;
\ T-BAD: entries that are not present and writable or do
\ not map their own address.
: T-E? ( addr entry -- bad ) DUP 3 AND 3 <> >R
  -1000 AND <> R> OR 1 AND ;
: T-BAD ( -- n ) 0 400 0 DO I WC-PD @ DUP 80 AND IF
  I 16 LSHIFT SWAP DUP 3 AND 3 <> >R -400000 AND <> R> OR
  1 AND + ELSE DUP 3 AND 3 <> 1 AND ROT + SWAP -1000 AND
  400 0 DO J 0A LSHIFT I + 0C LSHIFT OVER I 4 * + @ T-E?
  ROT + SWAP LOOP DROP THEN LOOP ;
: T-TICK ( -- 1 ) TICK-COUNT @ BEGIN DUP TICK-COUNT @ <>
  UNTIL DROP 1 ;
SUITE HAL-FB-WC
T{ U1 WC-CR0@ WC-PG? FB-WC? WC-BASE @ -> 0 0 0 }T
T{ P0 277 WC-MSR@ -> 70406 70406 }T
T{ C1 10028 WC-CPU? 28 WC-CPU? 10020 WC-CPU?
  10008 WC-CPU? BFEBFBFF WC-CPU? -> -1 0 0 0 -1 }T
T{ C2 80000011 WC-PG? 11 WC-PG? 10033 WC-PG? -> 1 0 0 }T
T{ C3 20 WC-PAE? 648 WC-PAE? 100 WC-LME? 800 WC-LME?
  -> -1 0 -1 0 }T
T{ C4 B8000 WC-LOW? 3FF000 WC-LOW? 400000 WC-LOW?
  A0000000 WC-LOW? -> -1 -1 0 0 }T
T{ M1 0 FFE00800 7F WC-SMALL? 0 FFC00800 7F WC-SMALL?
  0 FF800800 7F WC-SMALL? 0 FFE00000 7F WC-SMALL?
  1 FFE00800 1 WC-SMALL? -> -1 0 0 0 0 }T
T{ M2 WC-MTRR? -> 0 }T
T{ B1 T-PLACE WC-BASE @ -> 27F0000 }T
T{ B2 A0000000 408 WC-BUILD 280 WC-PD @ 281 WC-PD @
  27F WC-PD @ 282 WC-PD @
  -> A000008B 27F2003 9FC00083 A0800083 }T
T{ B3 1 WC-PT @ 1 WC-PT 1C + @ 1 WC-PT 20 + @
  1 WC-PT FFC + @ -> A040000B A040700B A0408003 A07FF003 }T
T{ B4 0 WC-PD @ 0 WC-PT @ 0 WC-PT B8 4 * + @ 1 WC-PD @
  3FF WC-PD @ T-CNT T-BAD
  -> 27F1003 3 B8003 400083 FFC00083 408 0 }T
T{ B5 E0100000 500 WC-BUILD 380 WC-PD @ 381 WC-PD @
  1 WC-PT 3FC + @ 1 WC-PT 400 + @ 2 WC-PT 7FC + @
  2 WC-PT 800 + @ T-CNT T-BAD -> 27F2003 27F3003
  E00FF003 E010000B E05FF00B E0600003 500 0 }T
T{ B6 E0100000 900 WC-BUILD 380 WC-PD @ 381 WC-PD @
  382 WC-PD @ 383 WC-PD @ T-CNT T-BAD
  -> 27F2003 E040008B 27F3003 E0C00083 900 0 }T
T{ B7 A0000000 1 WC-BUILD T-CNT T-BAD 280 WC-PD @
  1 WC-PT @ 1 WC-PT 4 + @ -> 1 0 27F2003 A000000B A0001003 }T
T{ N0 WC-CR0@ DUP T-C0 ! WC-PG? WC-CR4@ DUP T-C4 !
  10 AND WC-CR3@ T-C3 ! -> 0 0 }T
T{ N1 FB-WC -> -1 }T
T{ N2 WC-CR0@ T-C0 @ 80000000 OR = WC-CR4@ T-C4 @ 10 OR =
  WC-CR3@ FB-WC? -> -1 -1 27F0000 -1 }T
T{ N3 277 WC-MSR@ -> 70106 70406 }T
T{ N4 T-CNT WC-PAGES = T-BAD
  FB-ADDR 0C RSHIFT FFFFF AND WC-P0 @ = -> -1 0 -1 }T
T{ N5 FB-ADDR @ A5A5A5 FB-ADDR ! FB-ADDR @ SWAP FB-ADDR !
  T-TICK -> A5A5A5 1 }T
T{ N6 FB-WC WC-CR3@ -> 0 27F0000 }T
T{ N7 0 WC-ON ! FB-WC -1 WC-ON ! 277 WC-MSR@
  -> 0 70106 70406 }T
T{ W1 WC-CR4@ 4 OR T-CR4! 277 WC-MSR@ DUP T-PH !
  FFFFFF AND 1000000 OR SWAP FFFFFF AND 1000000 OR SWAP
  277 T-MSR! WC-CR4@ 4 AND 277 WC-MSR@
  -> 4 1070106 1070406 }T
T{ N8 FB-WC-OFF -> -1 }T
T{ W2 WC-CR4@ 4 AND 277 WC-MSR@
  WC-CR4@ 4 INVERT AND T-CR4! 277 WC-MSR@ DROP FFFFFF AND
  T-PH @ 277 T-MSR! -> 4 1070406 1070406 }T
T{ N9 WC-CR0@ T-C0 @ = WC-CR4@ T-C4 @ = WC-CR3@ T-C3 @ =
  277 WC-MSR@ FB-WC? -> -1 -1 -1 70406 70406 0 }T
T{ NA FB-WC-OFF WC-CR0@ WC-PG? -> 0 0 }T
T{ NB FB-WC WC-CR0@ WC-PG? 277 WC-MSR@ -> -1 1 70106 70406 }T
END-SUITE
ONLY FORTH DEFINITIONS
DECIMAL
