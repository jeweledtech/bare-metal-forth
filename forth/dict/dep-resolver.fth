\ ============================================
\ CATALOG: DEP-RESOLVER
\ CATEGORY: system
\ PLATFORM: x86
\ SOURCE: hand-written
\ REQUIRES: PCI-ENUM PCI-IDS CATALOG-RESOLVER
\ CONFIDENCE: medium
\ ============================================
\
\ The drivers this machine's cards need, with
\ each driver's whole list of vocabularies
\ checked before anything is compiled.
\
\ Usage:
\   S" DEP-RESOLVER" LOAD-VOCAB
\   USING DEP-RESOLVER
\   CARDS-PLAN            dry run, every card
\   CARDS-LOAD            the same, and loads
\   S" XHCI" DEP-PLAN .   plan one, its code
\   .DEP-PLAN             the names, in order
\   S" XHCI" DEPS-LOAD .  plan, then load
\
\ The plan walks the names each file says it
\ needs, from the driver down, by the rule of
\ RESOLVE-DEPS (first block, every name up to
\ a paren), in load order, needed first. A
\ name already in the dictionary, or kept in
\ memory by CATALOG-REGISTER, is satisfied and
\ is not read. Any other name must be in this
\ image's block catalog. Planning compiles
\ nothing. Loading is LOAD-VOCAB on each
\ planned name in turn: what a name needs is
\ there by then, so no load nests deep.
\
\ Codes, returned and printed as
\   NAME refused (code): reason
\   0 ready, or loaded
\   1 X not in the catalog, needed by Y
\   2 a cycle: A > B > A
\   3 chain too deep at X     (16 levels)
\   4 too many at X           (32 names)
\   5 needs N, free M
\   6 X did not load
\ Codes 1 to 5 compile nothing. Room is a
\ safe stand-in, as the compiled size is not
\ known before: 1024 bytes for each block of
\ planned source, and 8192 kept free.
\
\ A driver is loaded, never started: its start
\ word is printed. Loaded from blocks only,
\ never embedded.
\ ============================================

VOCABULARY DEP-RESOLVER
DEP-RESOLVER DEFINITIONS
ALSO CATALOG-RESOLVER
ALSO PCI-ENUM
ALSO PCI-IDS
DECIMAL

16 CONSTANT DX-DEEP
32 CONSTANT DX-MANY
\ A name: its length, then up to 31 bytes,
\ the longest a vocabulary word can have.
32 CONSTANT DX-NSZ
1024 CONSTANT DX-PERBLK
8192 CONSTANT DX-FLOOR

\ ---- The plan: names in load order ----
\ and each one's count of source blocks
CREATE DX-PN DX-MANY DX-NSZ * ALLOT
CREATE DX-PB DX-MANY CELLS ALLOT
VARIABLE DX-P#

\ ---- The path from the driver down ----
\ name, first block, block count, and where
\ the scan of the first block stands
CREATE DX-SN DX-DEEP DX-NSZ * ALLOT
CREATE DX-SB DX-DEEP CELLS ALLOT
CREATE DX-SC DX-DEEP CELLS ALLOT
CREATE DX-SP DX-DEEP CELLS ALLOT
VARIABLE DX-D

\ the driver asked for, and the name in hand
CREATE DX-ROOT DX-NSZ ALLOT
CREATE DX-NM DX-NSZ ALLOT
VARIABLE DX-CODE
VARIABLE DX-I

: DX-S ( ca -- a l ) DUP 1+ SWAP C@ ;
: DX-S! ( a l ca -- )
    2DUP C! 1+ SWAP CMOVE ;
: DX-PNAME ( i -- ca ) DX-NSZ * DX-PN + ;
: DX-SNAME ( i -- ca ) DX-NSZ * DX-SN + ;
: DX-NM$ ( -- a l ) DX-NM DX-S ;

\ Decimal, with no space after it
: DX-N. ( u -- )
    10 /MOD ?DUP IF RECURSE THEN
    48 + EMIT ;

\ Start a refusal's line and keep its code
: DX-REFUSE ( code -- )
    DUP DX-CODE !
    DX-ROOT DX-S TYPE ."  refused ("
    DX-N. ." ): " ;

\ Is the name in hand on the plan?
: DX-PLANNED? ( -- f )
    0 DX-I !
    BEGIN DX-I @ DX-P# @ < WHILE
        DX-I @ DX-PNAME DX-S DX-NM$ STR= IF
            TRUE EXIT
        THEN
        1 DX-I +!
    REPEAT FALSE ;

\ Its level on the path, or -1
: DX-ONPATH ( -- i | -1 )
    0 DX-I !
    BEGIN DX-I @ DX-D @ < WHILE
        DX-I @ DX-SNAME DX-S DX-NM$ STR= IF
            DX-I @ EXIT
        THEN
        1 DX-I +!
    REPEAT -1 ;

\ The loop, from level i back to the name
: DX-.CYCLE ( i -- )
    BEGIN DUP DX-D @ < WHILE
        DUP DX-SNAME DX-S TYPE ."  > " 1+
    REPEAT DROP DX-NM$ TYPE ;

\ Take the name in hand. On the path: a
\ cycle. Planned, in the dictionary or kept
\ in memory: nothing to do. Otherwise it must
\ be in the catalog, and becomes the path's
\ next level.
: DX-VISIT ( -- )
    DX-ONPATH DUP 0< 0= IF
        2 DX-REFUSE DX-.CYCLE CR EXIT
    THEN DROP
    DX-PLANNED? IF EXIT THEN
    DX-NM$ VOCAB-PRESENT? IF EXIT THEN
    DX-NM$ CATALOG-FIND 0= IF
        1 DX-REFUSE DX-NM$ TYPE
        ."  not in the catalog"
        DX-D @ IF
            ." , needed by "
            DX-D @ 1- DX-SNAME DX-S TYPE
        THEN CR EXIT
    THEN
    CATALOG-MEM @ IF 2DROP EXIT THEN
    DX-D @ DX-DEEP < 0= IF
        2DROP 3 DX-REFUSE
        ." chain too deep at "
        DX-NM$ TYPE CR EXIT
    THEN
    DX-P# @ DX-D @ + DX-MANY < 0= IF
        2DROP 4 DX-REFUSE
        ." too many at "
        DX-NM$ TYPE CR EXIT
    THEN
    OVER - 1+ DX-D @ CELLS DX-SC + !
    DX-D @ CELLS DX-SB + !
    0 DX-D @ CELLS DX-SP + !
    DX-NM$ DX-D @ DX-SNAME DX-S!
    1 DX-D +! ;

\ ---- The next needed name of the top level
\ The block is fetched again on every call:
\ a lookup between two calls may have taken
\ its buffer. A position on a line's first
\ column means "look for REQUIRES: here"; any
\ other is inside that line's list of names.
VARIABLE DX-BUF
VARIABLE DX-POS
VARIABLE DX-LE
VARIABLE DX-ST

: DX-C ( -- c ) DX-BUF @ DX-POS @ + C@ ;

: DX-REQ? ( -- f )
    DX-BUF @ DX-POS @ + 9
    S" REQUIRES:" STR= ;

\ Leave the position after this line's
\ REQUIRES:, or at the next line.
: DX-LINE ( -- )
    DX-POS @ 64 + DX-LE !
    BEGIN DX-POS @ 9 + DX-LE @ > 0= WHILE
        DX-REQ? IF 9 DX-POS +! EXIT THEN
        1 DX-POS +!
    REPEAT DX-LE @ DX-POS ! ;

\ Spaces skipped, then a name: up to a space,
\ a paren, a control byte or the line's end.
: DX-WORD ( -- len )
    DX-POS @ 63 OR 1+ DX-LE !
    BEGIN
        DX-POS @ DX-LE @ < IF
            DX-C 32 =
        ELSE FALSE THEN
    WHILE 1 DX-POS +! REPEAT
    DX-POS @ DX-ST !
    BEGIN
        DX-POS @ DX-LE @ < IF
            DX-C DUP 32 > SWAP 40 <> AND
        ELSE FALSE THEN
    WHILE 1 DX-POS +! REPEAT
    DX-POS @ DX-ST @ - ;

\ True with the name in hand, or false when
\ the first block names no more.
: DX-NEXT ( -- f )
    DX-D @ 1- CELLS DUP DX-SP + @ DX-POS !
    DX-SB + @ BLOCK DX-BUF !
    BEGIN DX-POS @ 1024 < WHILE
        DX-POS @ 63 AND 0= IF DX-LINE THEN
        DX-POS @ 63 AND IF
            DX-WORD ?DUP IF
                31 MIN DX-BUF @ DX-ST @ +
                SWAP DX-NM DX-S!
                DX-POS @
                DX-D @ 1- CELLS DX-SP + !
                TRUE EXIT
            THEN
            DX-LE @ DX-POS !
        THEN
    REPEAT
    1024 DX-D @ 1- CELLS DX-SP + !
    FALSE ;

\ ---- The walk, from the name in hand ----
\ A level with no more needs goes on the
\ plan, so needed names come first.
: DX-WALK ( -- )
    0 DX-D ! 0 DX-P# ! 0 DX-CODE !
    DX-VISIT
    BEGIN
        DX-CODE @ 0= DX-D @ 0> AND
    WHILE
        DX-NEXT IF DX-VISIT ELSE
            DX-D @ 1- DUP DX-SNAME DX-S
            DX-P# @ DX-PNAME DX-S!
            CELLS DX-SC + @
            DX-P# @ CELLS DX-PB + !
            1 DX-P# +! -1 DX-D +!
        THEN
    REPEAT ;

\ ---- Room ----
\ Free dictionary, less the hole it steps
\ over when HERE is still below it.
: DX-FREE ( -- n )
    DICT-CEIL HERE @ -
    HERE @ DICT-HOLE NIP < IF
        DICT-HOLE SWAP - -
    THEN ;

\ What the plan is taken to need; 0 for an
\ empty plan.
: DX-NEED ( -- n )
    DX-P# @ 0= IF 0 EXIT THEN
    0 0 DX-I !
    BEGIN DX-I @ DX-P# @ < WHILE
        DX-I @ CELLS DX-PB + @ +
        1 DX-I +!
    REPEAT DX-PERBLK * DX-FLOOR + ;

\ ---- The words ----
: DEP-PLAN ( a l -- code )
    DUP 0= IF 2DROP 1 EXIT THEN
    31 MIN 2DUP DX-ROOT DX-S! DX-NM DX-S!
    DX-WALK
    DX-CODE @ 0= IF
        DX-NEED DUP DX-FREE > IF
            5 DX-REFUSE ." needs " DX-N.
            ." , free " DX-FREE DX-N. CR
        ELSE DROP THEN
    THEN
    DX-CODE @ DUP IF 0 DX-P# ! THEN ;

: .DEP-PLAN ( -- )
    0 DX-I !
    BEGIN DX-I @ DX-P# @ < WHILE
        DX-I @ DX-PNAME DX-S TYPE SPACE
        1 DX-I +!
    REPEAT ;

\ LOAD-VOCAB on each planned name, and a
\ look that it is there afterwards.
VARIABLE DX-K
: DX-LOADS ( -- code )
    0 DX-K !
    BEGIN DX-K @ DX-P# @ < WHILE
        DX-K @ DX-PNAME DX-S
        2DUP LOAD-VOCAB
        VOCAB-PRESENT? 0= IF
            6 DX-REFUSE
            DX-K @ DX-PNAME DX-S TYPE
            ."  did not load" CR 6 EXIT
        THEN
        1 DX-K +!
    REPEAT 0 ;

: DEPS-LOAD ( a l -- code )
    DEP-PLAN ?DUP IF EXIT THEN
    DX-LOADS ;

\ ---- Every card found ----
\ A card with no row in PCI-IDS, or a row
\ with no vocabulary, is left alone.
VARIABLE DX-C#
VARIABLE DX-ROW
VARIABLE DX-LOAD

: DX-.START ( -- )
    DX-ROW @ ID-INIT DUP IF
        ." , start word " TYPE
    ELSE 2DROP THEN ;

: DX-CARD ( row -- )
    DUP DX-ROW ! ID-NAME TYPE ." : "
    DX-ROW @ ID-VOCAB DEP-PLAN IF EXIT THEN
    DX-P# @ 0= IF
        DX-ROW @ ID-VOCAB TYPE ."  present"
        DX-.START CR EXIT
    THEN
    DX-LOAD @ 0= IF
        ." to load: " .DEP-PLAN CR EXIT
    THEN
    ." loading " .DEP-PLAN CR
    DX-LOADS IF EXIT THEN
    DX-ROW @ ID-VOCAB TYPE ."  loaded"
    DX-.START CR ;

: DX-CARDS ( load? -- )
    DX-LOAD ! 0 DX-C# !
    BEGIN DX-C# @ PCI-COUNT @ < WHILE
        DX-C# @ PCI-ENTRY
        DUP 4 + W@ SWAP 6 + W@ ID-FIND
        ?DUP IF
            DUP ID-VOCAB NIP IF
                DX-CARD
            ELSE DROP THEN
        THEN
        1 DX-C# +!
    REPEAT ;

: CARDS-PLAN ( -- ) 0 DX-CARDS ;
: CARDS-LOAD ( -- ) 1 DX-CARDS ;

ONLY FORTH DEFINITIONS
DECIMAL
