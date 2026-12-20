\ ============================================
\ CATALOG: MARKER-CHECK
\ CATEGORY: system
\ PLATFORM: x86
\ SOURCE: hand-written
\ REQUIRES: CATALOG-RESOLVER ( RL-IN? RL-VECTORS RL-CHK )
\ REQUIRES: HAL
\ CONFIDENCE: medium
\ ============================================
\
\ The check a marker runs before it rolls
\ the dictionary back. The kernel's MARKER
\ makes the checkpoint and UNMARK puts it
\ back; this decides whether it may.
\
\ This vocabulary must be loaded before
\ the first MARKER (owner ruling TM23).
\ It is read from blocks, not embedded in
\ the kernel; until it is loaded MARKER
\ prints "MARKER: load MARKER-CHECK
\ first" and makes nothing.
\
\ Usage:
\   S" MARKER-CHECK" LOAD-VOCAB
\   MARKER TRY   ... definitions ...   TRY
\
\ The rule: what a marker frees is its
\ region, [lo, hi): its own header up to
\ HERE. Before anything is put back, every
\ cell older than the mark and both stacks
\ are read for a value inside the region:
\ the kernel's variables at 28000 (the
\ live search order and CURRENT among
\ them; the record of a definition under
\ way only while one is, at 280A8), the
\ dictionary from 30000 to lo,
\ and the stacks as the caller left them.
\ The cells the marker itself puts back
\ (LATEST, the vector chain, every older
\ vocabulary's newest word) are not hits.
\ The known hooks are asked by name as
\ well (RL-VECTORS: the binding layer's
\ vectors, ABORT-HOOK, the IRQ table, the
\ IDT, a load in progress; FOCUS-HOOK;
\ this check's own cell; the block
\ reader's and writer's cells).
\
\ While a region is lent for compiling
\ (the kernel's DICT-HOME; 280DC holds
\ HERE as it was) a marker refuses and
\ changes nothing: HERE is not the
\ dictionary's. The cells the kernel
\ keeps of a region, 280DC to 280EF,
\ are not read: with none lent they
\ hold what the last one left.
\
\ On any hit the marker refuses and
\ changes nothing. Each hit is a line:
\ the cell's address, the word whose body
\ holds it (or "data stack", "return
\ stack", "unnamed"), the value, and the
\ region. The list is kept (16 at most),
\ above HERE: the next definition
\ overwrites it.
\
\ MARKER-FORCE name runs that marker once,
\ only when its hits are the kept list of
\ its last refusal, address for address
\ and value for value. A new or changed
\ hit refuses again. Never forced: a hit
\ on a stack or in the kernel's variables,
\ a named hook or vector, more than 16
\ hits. Nothing of the override stays.
\
\ Not rolled back: physical pages, placed
\ regions, block buffers, device state.
\ ============================================

VOCABULARY MARKER-CHECK
MARKER-CHECK DEFINITIONS
ALSO CATALOG-RESOLVER
HEX

\ The marker's body: lo, n, n pairs
VARIABLE MK-B
\ Hits found by this run
VARIABLE MK-N
\ -1: compare with the kept list, say
\ nothing (MARKER-FORCE)
VARIABLE MK-F
\ -1: a hit that is never forced
VARIABLE MK-H
\ Set by MARKER-FORCE for one run
VARIABLE MK-G
VARIABLE MK-O

\ The kept list: the marker's body, n,
\ then pairs of a cell and its value
: MK-K ( -- a ) HERE @ 100 + ;
: MK-SLOT ( -- a ) MK-N @ 8 * MK-K + 8 + ;

\ Is a one of the cells the marker
\ puts back, or one of the two this
\ check keeps the region in?
: MK-PAIR? ( a -- f )
    DUP MK-B = OVER RL-LO = OR IF
        DROP -1 EXIT
    THEN
    MK-B @ 4 + @ 0 DO
        DUP MK-B @ 8 + I 8 * + @ = IF
            DROP -1 UNLOOP EXIT
        THEN
    LOOP DROP 0 ;

\ The newest header at or below a, in
\ any vocabulary older than the mark
\ (pair 2 on: each a chain's head)
: MK-OWNER ( a -- hdr|0 )
    0 MK-O !
    MK-B @ 4 + @ 2 DO
        MK-B @ C + I 8 * + @
        BEGIN DUP WHILE
            2DUP < IF @ ELSE
                DUP MK-O @ > IF
                    DUP MK-O !
                THEN DROP 0
            THEN
        REPEAT DROP
    LOOP DROP MK-O @ ;

\ kind: 0 the dictionary, 1 the kernel's
\ variables, 2 data stack, 3 return stack
: MK-SAY ( a kind -- )
    OVER U.
    DUP 1 = IF ." unnamed" THEN
    DUP 2 = IF ." data stack" THEN
    DUP 3 = IF ." return stack" THEN
    0= IF
        DUP MK-OWNER ?DUP IF
            RL-NAMEOF TYPE
        ELSE ." unnamed" THEN
    THEN
    SPACE @ U. ." in [ " RL-LO @ U.
    RL-HI @ U. ." )" CR ;

: MK-HIT ( a kind -- )
    DUP MK-N @ F > OR IF -1 MK-H ! THEN
    MK-F @ IF
        DROP DUP MK-SLOT @ <>
        SWAP @ MK-SLOT 4 + @ <> OR
        IF -1 MK-H ! THEN
    ELSE
        MK-N @ 10 < MK-SLOT 7FFF0 < AND IF
            OVER DUP MK-SLOT !
            @ MK-SLOT 4 + !
        THEN MK-SAY
    THEN 1 MK-N +! ;

\ Every cell of [a, end) holding a value
\ of the region, the marker's own pairs
\ apart
: MK-SCAN ( a end kind -- )
    >R SWAP
    BEGIN 2DUP > WHILE
        DUP @ RL-IN? IF
            DUP MK-PAIR? 0= IF
                DUP R@ MK-HIT
            THEN
        THEN 4 +
    REPEAT 2DROP R> DROP ;

\ Bound at 'MARKER: the kernel enters
\ here with the marker's body and the
\ caller's two stack pointers
: MK-RUN ( body sp rp -- )
    280DC @ IF
        2DROP @ ." MARKER "
        RL-NAMEOF TYPE
        ."  refused, nothing changed:"
        ."  a region is lent" CR EXIT
    THEN
    BASE @ >R HEX
    MK-G @ MK-F ! 0 MK-G !
    ROT DUP MK-B ! @ RL-LO !
    HERE @ RL-HI !
    0 MK-N ! 0 MK-H ! 0 RL-WA !
    28000 3 MK-SCAN
    7000 2 MK-SCAN
    28000 28020 1 MK-SCAN
    28020 DUP 28040 @ 4 * + 1 MK-SCAN
    28040 280A8 1 MK-SCAN
    280A8 DUP @ IF 280B8 ELSE DUP THEN
    1 MK-SCAN
    280B8 280DC 1 MK-SCAN
    280F0 28100 1 MK-SCAN
    30000 RL-LO @ 0 MK-SCAN
    RL-VECTORS
    FOCUS-HOOK @ S" FOCUS-HOOK" RL-CHK
    'MARKER @ S" MARKER-CHECK" RL-CHK
    BLK-READ-CELL @ S" block reader" RL-CHK
    BLK-WRITE-CELL @ S" block writer" RL-CHK
    ." MARKER " RL-LO @ RL-NAMEOF TYPE
    MK-N @ RL-WA @ OR 0=
    MK-F @ IF
        MK-H @ RL-WA @ OR 0=
        MK-K @ MK-B @ = AND
        MK-K 4 + @ MK-N @ = AND OR
    THEN
    IF
        MK-B @ UNMARK 0 MK-K !
        ."  rolled back; pages, regions,"
        ."  buffers and devices left"
    ELSE
        ."  refused, nothing changed"
        RL-WA @ IF
            ." : " RL-WA @ RL-WL @ TYPE
            ."  points into it"
        THEN
        MK-F @ 0= IF
            MK-B @ MK-K !
            MK-N @ MK-K 4 + !
        THEN
    THEN CR R> BASE ! ;

' MK-RUN 'MARKER !

\ MARKER-FORCE goes to FORTH
28048 28044 !
: MARKER-FORCE ( "name" -- )
    ' DUP @ DOMARK = IF
        -1 MK-G ! EXECUTE
    ELSE
        DROP ." MARKER-FORCE: not a marker"
        CR
    THEN ;

ONLY FORTH DEFINITIONS
DECIMAL
