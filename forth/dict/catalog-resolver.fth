\ ============================================
\ CATALOG: CATALOG-RESOLVER
\ CATEGORY: system
\ SOURCE: hand-written
\ SOURCE-BINARY: none
\ VENDOR-ID: none
\ DEVICE-ID: none
\ PORTS: none
\ MMIO: none
\ CONFIDENCE: high
\ ============================================
\
\ Vocabulary dependency resolver.
\ Reads the catalog block (block 1) to map
\ vocabulary names to block numbers, then
\ auto-loads dependencies (REQUIRES: lines).
\
\ Usage:
\   S" SERIAL-16550" LOAD-VOCAB
\
\ This will:
\   1. Look up SERIAL-16550 in the catalog
\   2. Scan its first block for REQUIRES:
\   3. Recursively load each dependency first
\   4. LOAD the vocabulary itself
\
\ Circular dependency detection: a small
\ stack of "currently loading" names
\ prevents infinite loops.
\
\ ============================================

VOCABULARY CATALOG-RESOLVER
CATALOG-RESOLVER DEFINITIONS
HEX

\ ---- Constants ----
1 CONSTANT CATALOG-BLK
\ NOT the scan width -- a fail-closed CEILING.
\ The width is derived per-run in CATALOG-FIND
\ by walking while the header line matches.
\ 20 hex = 32 blocks = 480 entries.
\ WHY DERIVED: write-catalog.py emits
\ ceil(entries/15) catalog blocks, so any
\ constant width silently hides every entry
\ past it, and hides it as "not found" rather
\ than as an error. MEASURED 2026-08-13 with
\ the old `4 CONSTANT CAT-NBLKS` against a
\ 5-block catalog: SHUTDOWN (block 4) resolved
\ to 1019 1030, while X86-ASM, VIDEO,
\ VGA-GRAPHICS and ZIP-READER (block 5) all
\ returned FALSE. Four vocabs were unloadable
\ and nothing reported it.
20 CONSTANT CAT-MAXBLKS
8 CONSTANT MAX-LOADING
40 CONSTANT MAX-NAME

\ ---- Loading stack (circ. detect) ----
\ Each entry: 1 byte len + MAX-NAME bytes
VARIABLE LOADING-DEPTH
CREATE LOADING-NAMES
  MAX-LOADING MAX-NAME 1+ * ALLOT

\ ---- Forward ref for mutual recursion ----
VARIABLE 'RESOLVE-DEPS

\ ---- Helper: compare two strings ----
\ ( addr1 len1 addr2 len2 -- flag )
: STR=  ( a1 n1 a2 n2 -- flag )
    ROT OVER <> IF
        DROP DROP DROP FALSE EXIT
    THEN
    0 DO
        OVER I + C@  OVER I + C@
        <> IF
            DROP DROP FALSE
            UNLOOP EXIT
        THEN
    LOOP
    DROP DROP TRUE
;

\ ---- Push name onto loading stack ----
\ ( addr len -- flag )
\ TRUE if added, FALSE if circular/full
VARIABLE LP-EA
: LOADING-PUSH  ( addr len -- flag )
    LOADING-DEPTH @
    MAX-LOADING >= IF
        DROP DROP FALSE EXIT
    THEN
    LOADING-DEPTH @ DUP 0> IF
        0 DO
            LOADING-NAMES
            I MAX-NAME 1+ * +
            DUP 1+ SWAP C@
            3 PICK 3 PICK
            STR= IF
                DROP DROP FALSE
                UNLOOP EXIT
            THEN
        LOOP
    ELSE
        DROP
    THEN
    LOADING-NAMES
    LOADING-DEPTH @ MAX-NAME 1+ * +
    LP-EA !
    DUP LP-EA @ C!
    LP-EA @ 1+ SWAP CMOVE
    1 LOADING-DEPTH +!
    TRUE
;

\ ---- Pop name from loading stack ----
: LOADING-POP  ( -- )
    LOADING-DEPTH @ 0> IF
        -1 LOADING-DEPTH +!
    THEN
;

\ ---- Reset loading stack ----
: LOADING-RESET  ( -- )
    0 LOADING-DEPTH !
;
LOADING-RESET

\ ---- Rollback points (abort hook) ----
\ Per loading level: HERE and LATEST at
\ the start of its own block load, after
\ its REQUIRES: dependencies finished;
\ -1 = not started (still resolving).
CREATE AB-PTH MAX-LOADING 4 * ALLOT
CREATE AB-PTL MAX-LOADING 4 * ALLOT
\ search order, depth, CURRENT at the
\ start of the top-level load
CREATE AB-SO 28 ALLOT
\ and the number base
VARIABLE AB-BS

: AB-CELL ( lvl base -- addr )
    SWAP 4 * + ;
: AB-TOP ( -- lvl ) LOADING-DEPTH @ 1- ;

\ ---- In-memory catalog registry ------
\ Lets embedded vocabs register form data
\ so CATALOG-FIND works without block disk.
10 CONSTANT CR-MAX
E CONSTANT CR-NLEN
VARIABLE CR-COUNT
0 CR-COUNT !
CREATE CR-NAMES  CR-MAX CR-NLEN * ALLOT
CREATE CR-LENS   CR-MAX ALLOT
CREATE CR-ADDRS  CR-MAX 4 * ALLOT
CREATE CR-NBLKS  CR-MAX 4 * ALLOT
VARIABLE CATALOG-MEM
0 CATALOG-MEM !

VARIABLE CR-CA
VARIABLE CR-LN

: CATALOG-REGISTER ( addr nblks c-a len -- )
  CR-COUNT @ CR-MAX >= IF
    2DROP 2DROP EXIT THEN
  CR-LN ! CR-CA !
  CR-CA @
  CR-COUNT @ CR-NLEN * CR-NAMES +
  CR-LN @ CMOVE
  CR-LN @
  CR-COUNT @ CR-LENS + C!
  CR-COUNT @ 4 * CR-NBLKS + !
  CR-COUNT @ 4 * CR-ADDRS + !
  1 CR-COUNT +! ;

: CR-SEARCH ( a l -- addr nblks T | F )
  CR-COUNT @ 0= IF 2DROP FALSE EXIT THEN
  CR-COUNT @ 0 DO
    2DUP
    I CR-NLEN * CR-NAMES +
    I CR-LENS + C@
    STR= IF
      I 4 * CR-ADDRS + @
      I 4 * CR-NBLKS + @
      2SWAP 2DROP
      TRUE UNLOOP EXIT
    THEN
  LOOP 2DROP FALSE ;

\ ---- Catalog lookup ----
\ Variable-based: no complex stack juggling.
VARIABLE CF-NA
VARIABLE CF-NL
VARIABLE CF-BUF
VARIABLE CF-LS
VARIABLE CF-LE
VARIABLE CF-WS
VARIABLE CF-WL
VARIABLE CF-NUM
VARIABLE CF-BLK

\ Is this block a catalog block? Line 0 of
\ every catalog block write-catalog.py emits
\ is exactly this header; the first block
\ past the catalog is vocab source, whose
\ line 0 is its \ CATALOG: line. So the header
\ IS the end marker -- no count to keep in
\ sync with the writer.
: CAT-HDR? ( addr -- flag )
  F S" \ VOCAB-CATALOG" STR= ;

\ Parse decimal number at address.
: CF-PARSE-NUM ( addr -- addr' n )
  0 CF-NUM !
  BEGIN
    DUP C@ DUP
    30 >= SWAP 39 <= AND
  WHILE
    CF-NUM @ A *
    OVER C@ 30 - + CF-NUM !
    1+
  REPEAT
  CF-NUM @ ;

\ Match one catalog line against name.
\ Line at CF-LS, end at CF-LE.
\ Catalog format: NAME START END
\ Returns start end TRUE or FALSE.
: CF-MATCH-LINE ( -- s e T | F )
  CF-LS @
  BEGIN
    DUP C@ 20 =
    OVER CF-LE @ < AND
  WHILE 1+ REPEAT
  DUP C@ 20 <= IF DROP FALSE EXIT THEN
  DUP CF-WS !
  BEGIN
    DUP C@ 20 <>
    OVER CF-LE @ < AND
  WHILE 1+ REPEAT
  CF-WS @ - CF-WL !
  CF-WL @ CF-NL @ <> IF
    FALSE EXIT
  THEN
  CF-WS @ CF-WL @
  CF-NA @ CF-NL @ STR= IF
    CF-WS @ CF-WL @ +
    BEGIN DUP C@ 20 = WHILE
      1+
    REPEAT
    CF-PARSE-NUM SWAP
    BEGIN DUP C@ 20 = WHILE
      1+
    REPEAT
    CF-PARSE-NUM
    SWAP DROP TRUE
  ELSE
    FALSE
  THEN ;

\ Search registry first, then catalog blocks.
\ Returns v1 v2 TRUE or FALSE.
\ Registry hit: addr nblks, CATALOG-MEM=1
\ Block hit: start end, CATALOG-MEM=0
: CATALOG-FIND ( a l -- v1 v2 T | F )
  2DUP CR-SEARCH IF
    2SWAP 2DROP
    1 CATALOG-MEM ! TRUE EXIT
  THEN
  0 CATALOG-MEM !
  CF-NL ! CF-NA !
  CATALOG-BLK CF-BLK !
  BEGIN
    CF-BLK @ CATALOG-BLK - CAT-MAXBLKS <
    IF CF-BLK @ BLOCK DUP CF-BUF ! CAT-HDR?
    ELSE FALSE THEN
  WHILE
    10 1 DO
      CF-BUF @ I 40 * + CF-LS !
      CF-LS @ 40 + CF-LE !
      CF-MATCH-LINE IF
        TRUE UNLOOP EXIT
      THEN
    LOOP
    1 CF-BLK +!
  REPEAT
  FALSE ;

\ ---- Already in the dictionary? ----
\ Its header (nonzero) if the FORTH chain
\ holds a vocabulary word of this name: an
\ embedded or loaded vocab is not
\ compiled again. Walked directly: kernel
\ FIND reads the word buffer, not its
\ argument. Vocabulary word = code field
\ is DOVOC's (any vocab's code field).
28048 CONSTANT FORTH-LATEST
' CATALOG-RESOLVER @ CONSTANT DOVOC-CODE
VARIABLE VP-A
VARIABLE VP-L

: HDR-CFA ( hdr -- cfa )
    DUP 4 + C@ 3F AND SWAP 5 + +
    3 + -4 AND ;

: VOCAB-PRESENT? ( addr len -- hdr|0 )
    VP-L ! VP-A !
    FORTH-LATEST @
    BEGIN DUP WHILE
        DUP 4 + C@ DUP 40 AND 0=
        SWAP 3F AND VP-L @ = AND IF
            DUP 5 + VP-L @ VP-A @ VP-L @
            STR= IF
                DUP HDR-CFA @ DOVOC-CODE = IF
                    EXIT
                THEN
            THEN
        THEN
        @
    REPEAT ;

\ ---- Core vocab loading (recursive) ----
\ Defined BEFORE RESOLVE-DEPS so it can
\ be referenced. Uses 'RESOLVE-DEPS
\ variable for the mutual callback.
: LOAD-VOCAB-INNER  ( addr len -- )
    2DUP LOADING-PUSH 0= IF
        DROP DROP EXIT
    THEN
    -1 AB-TOP AB-PTH AB-CELL !
    2DUP VOCAB-PRESENT? IF
        2DUP TYPE SPACE ." present, skipped" CR
        DROP DROP LOADING-POP EXIT
    THEN
    2DUP CATALOG-FIND IF
        CATALOG-MEM @ IF
            DROP DROP
        ELSE
            OVER
            'RESOLVE-DEPS @ EXECUTE
            HERE @ AB-TOP AB-PTH AB-CELL !
            LATEST @ AB-TOP AB-PTL AB-CELL !
            THRU
        THEN
    ELSE
        \ Not in the catalog: say so, as the
        \ present path does.
        2DUP TYPE SPACE ." not found" CR
    THEN
    DROP DROP
    LOADING-POP
;

\ ---- Parse REQUIRES from a block ----
\ Scan block for "REQUIRES:" lines
\ and load each dependency.
\ ( blk# -- )
VARIABLE RD-BLK
VARIABLE RD-BUFP
CREATE RD-BUF 42 ALLOT

\ Next name at offset o, before line end
\ eo: spaces skipped, then up to a space,
\ a ( or a control byte. n = 0: none.
: RD-NAME ( eo o -- eo o' n )
    BEGIN
        2DUP > IF
            DUP RD-BUFP @ + C@ 20 =
        ELSE FALSE THEN
    WHILE 1+ REPEAT
    DUP
    BEGIN
        2 PICK OVER > IF
            DUP RD-BUFP @ + C@
            DUP 20 > SWAP 28 <> AND
        ELSE FALSE THEN
    WHILE 1+ REPEAT
    OVER - ;

: RESOLVE-DEPS  ( blk# -- )
    DUP RD-BLK !
    BLOCK RD-BUFP !
    10 0 DO
        RD-BUFP @ I 40 * +
        DUP 40 + SWAP
        FALSE
        \ This line only: end + 40 also
        \ scanned the next line, so each
        \ REQUIRES was found twice.
        2 PICK 2 PICK DO
            I     C@ 52 = IF
            I 1 + C@ 45 = IF
            I 2 + C@ 51 = IF
            I 3 + C@ 55 = IF
            I 4 + C@ 49 = IF
            I 5 + C@ 52 = IF
            I 6 + C@ 45 = IF
            I 7 + C@ 53 = IF
            I 8 + C@ 3A = IF
                DROP I 9 +
                TRUE LEAVE
            THEN THEN THEN
            THEN THEN THEN
            THEN THEN THEN
        LOOP
        IF
            \ Every name on the line: offsets
            \ into the block, as a nested load
            \ can move it (RD-BUFP refetched).
            RD-BUFP @ -
            OVER RD-BUFP @ - 40 + SWAP
            BEGIN RD-NAME DUP 0> WHILE
                OVER RD-BUFP @ + RD-BUF
                2 PICK CMOVE
                DUP ROT + SWAP
                RD-BLK @ SWAP
                RD-BUF SWAP
                LOAD-VOCAB-INNER
                RD-BLK !
                RD-BLK @ BLOCK
                RD-BUFP !
            REPEAT
            DROP DROP DROP
        THEN
        DROP DROP
    LOOP
;

\ Patch the forward reference
' RESOLVE-DEPS 'RESOLVE-DEPS !

\ ---- RELOAD-VOCAB support ----
\ Region to free: [RL-LO, RL-HI) =
\ [NAME's header, HERE). Refused when
\ anything but NAME's own words follows
\ it, or a known vector points into it
\ (docs/TASK_RELOAD_VOCAB.md 6.1).
VARIABLE RL-LO
VARIABLE RL-HI
VARIABLE RL-WA
VARIABLE RL-WL
VARIABLE RL-WN
VARIABLE RL-KIND
VARIABLE RL-NA
VARIABLE RL-NL
VARIABLE RL-STEP

: RL-IN? ( v -- flag )
    DUP RL-LO @ < 0= SWAP RL-HI @ < AND ;

\ First blocker wins: name a l, index n
\ (-1 none), kind 1 after, 2 points in
: RL-BLOCK ( a l n kind -- )
    RL-WA @ IF DROP DROP DROP DROP EXIT THEN
    RL-KIND ! RL-WN ! RL-WL ! RL-WA ! ;

: RL-CHK ( v a l -- )
    ROT RL-IN? IF -1 2 RL-BLOCK
    ELSE DROP DROP THEN ;

: RL-NAMEOF ( hdr -- a l )
    DUP 5 + SWAP 4 + C@ 3F AND ;

\ Header of name a l in a chain, or 0
: HDR-FIND ( a l head -- hdr|0 )
    >R VP-L ! VP-A ! R>
    BEGIN DUP WHILE
        DUP 4 + C@ DUP 40 AND 0=
        SWAP 3F AND VP-L @ = AND IF
            DUP 5 + VP-L @ VP-A @ VP-L @
            STR= IF EXIT THEN
        THEN
        @
    REPEAT ;

\ Word wa wl of vocabulary va vl: its
\ code field, 0 if either is absent
: VOC-WORD ( wa wl va vl -- cfa|0 )
    VOCAB-PRESENT? ?DUP 0= IF
        DROP DROP 0 EXIT
    THEN
    HDR-CFA 4 + @ HDR-FIND
    DUP IF HDR-CFA THEN ;

: VOC-CONST ( wa wl va vl -- n|0 )
    VOC-WORD DUP IF 4 + @ THEN ;

\ A VARIABLE holding an xt
: RL-VAR ( wa wl va vl -- )
    2OVER RL-NL ! RL-NA !
    VOC-WORD ?DUP IF
        4 + @ RL-NA @ RL-NL @ RL-CHK
    THEN ;

\ n cells at base, base+step, ...
: RL-TABLE ( base n step a l -- )
    RL-NL ! RL-NA ! RL-STEP !
    DUP 200 > IF DROP 200 THEN
    DUP 0> IF
        0 DO
            DUP I RL-STEP @ * + @
            RL-IN? IF
                RL-NA @ RL-NL @ I 2 RL-BLOCK
            THEN
        LOOP
    ELSE DROP THEN
    DROP ;

: RL-W@ ( a -- u )
    DUP C@ SWAP 1 + C@ 8 LSHIFT OR ;

\ IDT 29400: handler = bytes 0-1 | 6-7
: RL-IDT ( -- )
    100 0 DO
        29400 I 8 * + DUP RL-W@
        SWAP 6 + RL-W@ 10 LSHIFT OR
        RL-IN? IF
            S" IDT entry" I 2 RL-BLOCK
        THEN
    LOOP ;

: RL-WIDGETS ( -- )
    S" REG-XTS" S" GUI-HARVEST" VOC-CONST
    S" REG-COUNT" S" GUI-HARVEST" VOC-WORD
    DUP IF 4 + @ THEN
    4 S" widget registry" RL-TABLE
    S" WT-COUNT" S" UI-CORE" VOC-WORD
    ?DUP IF
        EXECUTE @
        S" WT-BASE" S" UI-CORE" VOC-CONST
        S" WTO-XT" S" UI-CORE" VOC-CONST +
        SWAP
        S" WT-ESIZE" S" UI-CORE" VOC-CONST
        S" widget table" RL-TABLE
    THEN ;

\ Every binding-layer vector (HAL-LIST's
\ chain), through HAL's accessors.
ALSO HAL
: RL-HAL ( -- )
    HAL-HEAD @
    BEGIN ?DUP WHILE
        DUP HAL-GET OVER HAL-NAME RL-CHK
        HAL-NEXT
    REPEAT ;
PREVIOUS

: RL-VECTORS ( -- )
    LOADING-DEPTH @ IF
        S" a load in progress" -1 3 RL-BLOCK
    THEN
    \ the block writer and reader: RL-HAL
    \ (BLK-WRITE, BLK-READ)
    ABORT-HOOK @ S" ABORT-HOOK" RL-CHK
    29C00 10 4 S" IRQ hook" RL-TABLE
    RL-IDT
    CR-ADDRS CR-COUNT @ 4
    S" catalog registry" RL-TABLE
    'RESOLVE-DEPS @ S" 'RESOLVE-DEPS" RL-CHK
    S" 'FILE-SINK" S" FILE-STREAM" RL-VAR
    S" FE-SAVE-XT" S" FILE-EDITOR" RL-VAR
    S" FE-OPEN-XT" S" FILE-EDITOR" RL-VAR
    S" SEC-WRITE-VEC" S" INSTALL" RL-VAR
    S" SEC-READ-VEC" S" INSTALL" RL-VAR
    S" LIC-HOOK" S" INSTALL" RL-VAR
    S" WZ-SPACE-XT" S" FIRSTBOOT" RL-VAR
    RL-HAL
    RL-WIDGETS ;

\ P1: FORTH's newest word is NAME, and
\ every other vocabulary's head is below
: RL-NEWEST ( -- )
    FORTH-LATEST @ DUP RL-LO @ <> IF
        RL-NAMEOF -1 1 RL-BLOCK EXIT
    THEN
    BEGIN DUP WHILE
        DUP HDR-CFA @ DOVOC-CODE =
        OVER RL-LO @ <> AND IF
            DUP HDR-CFA 4 + @
            DUP RL-LO @ < 0= IF
                RL-NAMEOF -1 1 RL-BLOCK
            ELSE DROP THEN
        THEN
        @
    REPEAT DROP ;

\ ---- Abort hook (ABORT-HOOK) ----
\ An undefined word aborts a load. The
\ kernel has emptied the stacks and the
\ input; this rolls the dictionary back
\ to the outermost started block load
\ (dependencies loaded before it stay),
\ unless a vector points into the region:
\ then it keeps it and says so. Then it
\ restores the order saved when the
\ top-level load began. At the prompt
\ (no load) it does nothing.
VARIABLE AB-LVL
VARIABLE AB-D
VARIABLE AB-PT

: AB-NAME ( lvl -- a l )
    MAX-NAME 1+ * LOADING-NAMES +
    DUP 1+ SWAP C@ ;

\ walk a LATEST cell back below AB-PT
: AB-FIX ( cell -- )
    BEGIN DUP @ AB-PT @ < 0= WHILE
        DUP @ @ OVER !
    REPEAT DROP ;

\ free [AB-PT, HERE): every chain head
\ (FORTH's, each vocabulary's) back
\ below it; LATEST and HERE back
: AB-FREE ( -- )
    FORTH-LATEST AB-FIX
    FORTH-LATEST @
    BEGIN DUP WHILE
        DUP HDR-CFA @ DOVOC-CODE = IF
            DUP HDR-CFA 4 + AB-FIX
        THEN
        @
    REPEAT DROP
    AB-LVL @ AB-PTL AB-CELL @ 28008 !
    AB-PT @ HERE ! ;

\ each started level from AB-LVL on
: AB-SAY ( a l -- )
    AB-D @ AB-LVL @ DO
        I AB-PTH AB-CELL @ -1 <> IF
            I AB-NAME TYPE SPACE 2DUP TYPE CR
        THEN
    LOOP 2DROP ;

: CR-ABORT ( -- )
    LOADING-DEPTH @ 0= IF EXIT THEN
    LOADING-DEPTH @ AB-D !
    -1 AB-LVL !
    AB-D @ 0 DO
        I AB-PTH AB-CELL @ -1 <> IF
            I AB-LVL ! LEAVE
        THEN
    LOOP
    AB-LVL @ 0< IF
        AB-D @ 1- AB-NAME TYPE
        SPACE ." not loaded" CR
    ELSE
        AB-LVL @ 0> IF
            AB-LVL @ 0 DO
                I AB-NAME TYPE
                SPACE ." not loaded: "
                AB-LVL @ AB-NAME TYPE
                SPACE ." failed" CR
            LOOP
        THEN
        AB-LVL @ AB-PTH AB-CELL @
        DUP AB-PT ! RL-LO !
        HERE @ RL-HI !
        0 RL-WA !
        0 LOADING-DEPTH !
        RL-VECTORS
        RL-WA @ IF
            AB-LVL @ AB-NAME TYPE
            SPACE ." partial: "
            RL-WA @ RL-WL @ TYPE
            SPACE ." points into it" CR
        ELSE
            AB-FREE
            S" rolled back" AB-SAY
        THEN
    THEN
    AB-SO 28020 28 CMOVE
    AB-BS @ BASE !
    LOADING-RESET ;

' CR-ABORT ABORT-HOOK !

CREATE RL-NAME 40 ALLOT
VARIABLE RL-NLEN
VARIABLE RL-CELL
\ copy of 28020-28047: search order,
\ its depth, CURRENT
CREATE RL-SO 28 ALLOT

: RL-SAY ( -- )
    RL-NAME RL-NLEN @ TYPE
    ." : RELOAD-VOCAB refused," SPACE
    RL-WA @ RL-WL @ TYPE
    RL-WN @ DUP 0< IF DROP ELSE SPACE . THEN
    RL-KIND @ 1 = IF SPACE ." compiled after it" THEN
    RL-KIND @ 2 = IF SPACE ." points into it" THEN
    CR ;

\ Save the order; FORTH for NAME's cell
: RL-UNPLUG ( -- )
    28020 RL-SO 28 CMOVE
    28040 @ 0 DO
        28020 I 4 * + DUP @ RL-CELL @ = IF
            28048 SWAP !
        ELSE DROP THEN
    LOOP
    28044 @ RL-CELL @ = IF 28048 28044 ! THEN ;

\ The new vocab word lands at the same
\ header, so its cell has the same
\ address: put the saved order back
: RL-REPLUG ( -- )
    RL-NAME RL-NLEN @ VOCAB-PRESENT? ?DUP IF
        HDR-CFA 4 + RL-CELL @ = IF
            RL-SO 28020 28 CMOVE EXIT
        THEN
    THEN
    RL-NAME RL-NLEN @ TYPE
    ." : search order left at FORTH" CR ;

\ Switch compilation to FORTH but keep
\ CATALOG-RESOLVER searchable so the
\ compiler resolves LOADING-RESET and
\ LOAD-VOCAB-INNER by XT at compile time.
FORTH DEFINITIONS
ALSO CATALOG-RESOLVER

: LOAD-VOCAB  ( addr len -- )
    \ Top level only (typed: BLK 0). Inside a
    \ block load the loading stack must stay:
    \ an abort rolls the outer load back too.
    BLK @ 0= IF LOADING-RESET THEN
    \ A top-level load gives the caller back
    \ its search order, depth and CURRENT:
    \ the file's own vocabulary word replaced
    \ the top. The flag rides the return
    \ stack, so a nested load cannot clear it.
    LOADING-DEPTH @ 0= DUP >R IF
        28020 AB-SO 28 CMOVE
        BASE @ AB-BS !
        \ and the file starts at a fresh order
        ONLY FORTH DEFINITIONS
    THEN
    LOAD-VOCAB-INNER
    R> IF AB-SO 28020 28 CMOVE THEN
;

\ Recompile an edited vocabulary in place
\ (docs/TASK_RELOAD_VOCAB.md). Not loaded:
\ as LOAD-VOCAB. Refusals change nothing.
: RELOAD-VOCAB  ( addr len -- )
    DUP 40 > IF
        ." RELOAD-VOCAB: name too long" CR
        DROP DROP EXIT
    THEN
    DUP RL-NLEN ! RL-NAME SWAP CMOVE
    RL-NAME RL-NLEN @ VOCAB-PRESENT?
    ?DUP 0= IF
        RL-NAME RL-NLEN @ LOAD-VOCAB EXIT
    THEN
    DUP RL-LO ! HERE @ RL-HI !
    HDR-CFA 4 + RL-CELL !
    0 RL-WA !
    RL-NEWEST RL-VECTORS
    RL-WA @ IF RL-SAY EXIT THEN
    RL-UNPLUG
    RL-LO @ @ DUP FORTH-LATEST ! 28008 !
    RL-LO @ HERE !
    RL-NAME RL-NLEN @ LOAD-VOCAB
    RL-REPLUG ;

PREVIOUS
DECIMAL
