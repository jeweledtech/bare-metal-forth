\ runner.fth - in-machine test runner (TASK_FORTH_TEST_RUNNER)
\ SUITE name / T{ label code -> expected }T / END-SUITE
\ One case per block line. Leftovers fail: data and return
\ stack depth, STATE, HERE, LATEST, dirty block buffers,
\ keyboard ring, search-order depth, CURRENT and BASE.
\ DEFINES / DIRTIES / BASES before T{ excuse one case (not
\ the search order). Expected values after -> are read in
\ the BASE the case started in; it is BASE again after }T.
\ END-SUITE reclaims what the suite defined: HERE, LATEST and
\ FORTH's LATEST go back to where SUITE found them. It first
\ checks CURRENT is FORTH and no search-order entry is at or
\ above SUITE's HERE; if not, the suite fails (case RECLAIM)
\ and nothing is reclaimed. A word a later file uses goes
\ above its file's SUITE line. Before that it fails the suite
\ (case DICT) if fewer than T-MARGIN bytes are free (owner
\ 2026-12-03: 8,192 B, above the kernel's own 2,048 B compile
\ limit, DICT_BACKSTOP). HERE at END-SUITE is the suite's peak:
\ a case may not leave HERE moved.
DECIMAL
\ RP@ ( -- a ) push ebp ; NEXT = 55 AD FF 20, no assembler
CREATE RP@ HERE @ HERE @ 4 - ! 85 C, 173 C, 255 C, 32 C,
VARIABLE T#    VARIABLE T-FAIL  VARIABLE T-SKIP
VARIABLE T-D0  VARIABLE T-D1    VARIABLE T-NE
VARIABLE T-RP  VARIABLE T-RP2   VARIABLE T-BAD
VARIABLE T-H   VARIABLE T-L     VARIABLE T-OLDHK
VARIABLE T-DEF VARIABLE T-DRT
VARIABLE T-SO  VARIABLE T-CUR
VARIABLE T-B0  VARIABLE T-B1  VARIABLE T-BSE
VARIABLE T-WIDE \ results past T-ACT's 16, or 0
CREATE T-ACT 16 CELLS ALLOT
CREATE T-LBL 12 ALLOT  CREATE T-SNM 16 ALLOT
CREATE T-FLBL 12 ALLOT \ label of the first failing case
163936 CONSTANT T-BHDR  \ 0x28060: 4 headers x 12 B
163904 CONSTANT T-SDEP  \ 0x28040 VAR_SEARCH_DEPTH
163908 CONSTANT T-SCUR  \ 0x28044 VAR_CURRENT
163912 CONSTANT T-SFL   \ 0x28048 VAR_FORTH_LATEST
163872 CONSTANT T-SORD  \ 0x28020 VAR_SEARCH_ORDER
VARIABLE T-MH  VARIABLE T-ML  VARIABLE T-MF
: T-TYPEZ ( a -- ) BEGIN DUP C@ DUP WHILE EMIT 1+ REPEAT
  DROP DROP ;
: T-D. ( u -- ) 48 + EMIT ;
: T-N. ( u -- ) DUP 99 > IF DUP 100 / T-D. THEN
  DUP 9 > IF DUP 100 MOD 10 / T-D. THEN 10 MOD T-D. ;
: T-DIRTY ( -- mask ) 0 4 0 DO T-BHDR I 12 * + 4 + @
  2 AND IF 1 I LSHIFT OR THEN LOOP ;
\ T-PAST}T: a case skipped after a failure is read up to its
\ }T, on as many lines as it takes (private FUTURE-TODO 27; it
\ was the end of the line). At the block's end it stops with
\ >IN there, so the next block is read as before;
\ make-test-image.py keeps every case inside one block.
: T-PAST}T ( -- ) BEGIN WORD DUP 0= IF DROP 1024 ADDR-TOIN !
  EXIT THEN DUP C@ 125 = OVER 1+ C@ 84 = AND SWAP 2 + C@ 0=
  AND UNTIL ;
\ T-INSUITE: -1 from SUITE to END-SUITE (or its abort). T-ENDXT
\ ( mark -- ), when not 0: run by END-SUITE before it gives
\ back what lies at or above mark (private TASK_X64_FIRST_LEAF
\ 59: xl-block64.fth's hook put back).
VARIABLE T-INSUITE  0 T-INSUITE !
VARIABLE T-ENDXT  0 T-ENDXT !
\ T-HI: the highest HERE seen since the last suite ended.
\ T-PK samples it: at SUITE, T{, }T and END-SUITE, and from
\ any word that gives dictionary back, before it does (the
\ overlay's OV-ENTER). PEAK, printed under ROOM: T-HI's
\ T-FREE, the lowest free dictionary of the suite and of
\ the files read before it.
VARIABLE T-HI  HERE @ T-HI !
: T-PK ( -- ) HERE @ T-HI @ MAX T-HI ! ;
: T-ABORTED ( -- ) 0 T-INSUITE !
  T-OLDHK @ ABORT-HOOK ! CR ." RESULT "
  T-SNM T-TYPEZ ."  ABORT case " T-LBL T-TYPEZ CR ;
: SUITE ( "name" -- ) WORD T-SNM 15 CMOVE 0 T-SNM 15 + C!
  0 T# ! 0 T-FAIL ! 0 T-SKIP ! 0 T-DEF ! 0 T-DRT ! 0 T-LBL C!
  0 T-BSE ! ABORT-HOOK @ T-OLDHK ! ['] T-ABORTED ABORT-HOOK !
  HERE @ T-MH !  LATEST @ T-ML !  T-SFL @ T-MF !
  -1 T-INSUITE ! T-PK ;
: DEFINES ( -- ) 1 T-DEF ! ;
: DIRTIES ( -- ) 1 T-DRT ! ;
: BASES ( -- ) 1 T-BSE ! ;
: T{ ( "label" -- ) WORD T-LBL 11 CMOVE 0 T-LBL 11 + C!
  1 T# +! T-SKIP @ IF T-PAST}T EXIT THEN T-LBL T-TYPEZ SPACE
  DEPTH T-D0 ! RP@ T-RP ! HERE @ T-H ! LATEST @ T-L !
  T-SDEP @ T-SO ! T-SCUR @ T-CUR ! BASE @ T-B0 ! 0 T-WIDE !
  T-PK ;
: T-DROP ( -- ) BEGIN DEPTH T-D0 @ > WHILE DROP REPEAT ;
: -> ( i*x -- ) BASE @ T-B1 ! T-B0 @ BASE !
  DEPTH T-D0 @ - DUP T-D1 ! DUP 0 > IF
  DUP 16 > IF T-WIDE ! T-DROP ELSE 0 DO T-ACT I CELLS + !
  LOOP THEN ELSE DROP THEN ; IMMEDIATE
: T-HDR ( -- ) T-BAD @ 0= IF CR ." FAIL " T-SNM T-TYPEZ
  ."  case " T-LBL T-TYPEZ CR T-FAIL @ 0= IF T# @ T-FAIL !
  T-LBL T-FLBL 12 CMOVE THEN THEN 1 T-BAD ! ;
\ T-CMP: more than 16 results (T-WIDE) fails the case by
\ name; they were never kept, so nothing is compared.
: T-CMP ( j*x -- ) T-WIDE @ IF T-HDR ."   results: "
  T-WIDE @ T-N. ." , more than 16" CR T-DROP EXIT THEN
  DEPTH T-D0 @ - DUP T-NE ! T-D1 @ <> IF
  T-HDR ."   results: want " T-NE @ . ." got " T-D1 @ . CR
  ELSE T-NE @ 0 > IF T-NE @ 0 DO T-ACT I CELLS + @ OVER <>
  IF T-HDR ."   item " I . ." want " DUP . ." got "
  T-ACT I CELLS + @ . CR THEN DROP LOOP THEN THEN T-DROP ;
: T-STATE ( -- ) T-RP2 @ T-RP @ <> IF T-HDR ."   RSTACK "
  T-RP @ T-RP2 @ - 4 / . CR THEN STATE @ IF T-HDR
  ."   STATE " STATE @ . CR 0 STATE ! THEN T-DEF @ 0= IF
  HERE @ T-H @ <> IF T-HDR ."   HERE " HERE @ T-H @ - . CR
  THEN LATEST @ T-L @ <> IF T-HDR ."   LATEST moved" CR
  THEN THEN T-DRT @ 0= IF T-DIRTY DUP IF T-HDR
  ."   BLK DIRTY mask " . CR ELSE DROP THEN THEN
  KB-RING-COUNT @ IF T-HDR ."   KB " KB-RING-COUNT @ . CR
  THEN T-SDEP @ T-SO @ <> IF T-HDR ."   ORDER "
  T-SDEP @ T-SO @ - . CR THEN T-SCUR @ T-CUR @ <> IF T-HDR
  ."   CURRENT moved" CR THEN T-BSE @ 0= T-B1 @ T-B0 @ <>
  AND IF T-HDR ."   BASE " T-B1 @ T-N. CR THEN ;
: }T ( j*x -- ) T-PK RP@ T-RP2 ! 0 T-BAD ! T-CMP T-STATE
  0 T-DEF ! 0 T-DRT ! 0 T-BSE ! T-BAD @ IF 1 T-SKIP ! THEN
  ; IMMEDIATE
\ T-KEEP? true: CURRENT is not FORTH, or an order entry is
\ at or above the mark; reclaiming would leave it dangling.
: T-KEEP? ( -- f ) T-SCUR @ T-SFL <>  T-SDEP @ 0 DO
  T-SORD I CELLS + @ T-MH @ < 0= OR LOOP ;
: T-RECLAIM ( -- ) T-KEEP? IF CR ." FAIL " T-SNM T-TYPEZ
  ."  case RECLAIM: CURRENT or order above SUITE" CR
  T-FAIL @ 0= IF T# @ 1+ T-FAIL ! S" RECLAIM" T-FLBL SWAP
  CMOVE 0 T-FLBL 7 + C! THEN EXIT THEN
  T-MH @ HERE !  T-ML @ LATEST !  T-MF @ T-SFL ! ;
\ T-ROOM: the free dictionary (HERE's T-FREE) at the
\ suite's end, before anything is reclaimed and before
\ T-ENDXT's word runs. Printed for every suite, in decimal
\ (owner 2026-12-11: "ROOM <suite> <bytes>", one line).
\ The floor (T-MARGIN) is on PEAK, the suite's lowest free
\ dictionary, which is never above ROOM: case DICT.
\ T-DLIM: the boot's ceiling, DICT-CEIL (80000h-A0000h, from
\ the memory map; private TASK_DICT_CEILING, ruling FC3).
8192 CONSTANT T-MARGIN  DICT-CEIL CONSTANT T-DLIM
\ T-FREE: free from a to T-DLIM, less the hole the dictionary
\ steps over (DICT-HOLE) when a is below it (FUTURE-TODO 107).
: T-FREE ( a -- n ) DUP T-DLIM SWAP - SWAP DICT-HOLE NIP <
  IF DICT-HOLE SWAP - - THEN ;
: T-DEC. ( n -- ) BASE @ >R DECIMAL . R> BASE ! ;
: T-ROOM ( -- ) T-PK HERE @ T-FREE
  CR ." ROOM " T-SNM T-TYPEZ SPACE T-DEC. CR
  ." PEAK " T-SNM T-TYPEZ SPACE T-HI @ T-FREE DUP T-DEC. CR
  DUP T-MARGIN < IF
  CR ." FAIL " T-SNM T-TYPEZ ."  case DICT: " T-DEC.
  ." bytes free, under " T-MARGIN T-DEC. CR
  T-FAIL @ 0= IF T# @ 1+ T-FAIL !
  S" DICT" T-FLBL SWAP CMOVE 0 T-FLBL 4 + C! THEN
  ELSE DROP THEN ;
: END-SUITE ( -- ) T-OLDHK @ ABORT-HOOK ! T-ROOM
  T-ENDXT @ ?DUP IF T-MH @ SWAP EXECUTE THEN T-RECLAIM
  HERE @ T-HI ! 0 T-INSUITE !
  CR ." RESULT "
  T-SNM T-TYPEZ T-FAIL @ IF ."  FAIL case " T-FLBL T-TYPEZ
  SPACE T-FAIL @ T-N. ELSE ."  PASS " T# @ T-N. THEN ." /"
  T# @ T-N. CR ;
ONLY FORTH DEFINITIONS
