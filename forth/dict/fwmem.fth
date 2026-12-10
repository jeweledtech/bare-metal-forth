\ ============================================
\ CATALOG: FWMEM
\ CATEGORY: system
\ PLATFORM: x86
\ SOURCE: hand-written
\ REQUIRES: PCI-ENUM ( .H8 )
\ CONFIDENCE: medium
\ ============================================
\
\ Read-only. A firmware address is looked
\ up before it is followed: in the
\ multiboot2 memory map the kernel kept
\ (MB2-MEMTYPE), and against what ForthOS
\ owns (MB2-OWNED-IN: its windows, the
\ module). A range that touches ForthOS
\ memory is refused, by name, and not
\ followed. docs/TASK_HAL_FWMEM.md.
\
\   FW-SPAN?   ( addr len c-addr u -- flag )
\   FW-FOLLOW? ( addr c-addr u -- flag )
\              the address alone (len 0)
\   FW-SAY     on: a followed address is
\              printed with its map type
\   MMAP-AT    ( addr -- base end type )
\              its kept entry, 0 0 0 none
\   RAM-TYPE1  ( -- u ) every type-1 byte
\              below 4 GiB (figure a)
\   .MMAP      the kept map, entry by
\              entry, and figures (a) and
\              (b), the type-1 entry at
\              1 MB (private TASK_X64_
\              FIRST_LEAF 67, ruling D1a);
\              a key every 16 entries, so
\              a 25-line screen shows each
\              page whole (HP1)
\ ============================================

VOCABULARY FWMEM
FWMEM DEFINITIONS
ALSO PCI-ENUM
HEX

VARIABLE FW-SAY

: .FW-OWNER ( n -- )
    DUP 3 = IF DROP ." module" EXIT THEN
    ." window " 30 + EMIT ;

: .FW-TYPE ( type -- )
    DUP . DUP 1 = IF ." (available)" THEN
    DUP 2 = IF ." (reserved)" THEN
    DUP 3 = IF ." (ACPI reclaimable)" THEN
    DUP 4 = IF ." (ACPI NVS)" THEN
    DUP 5 = IF ." (bad)" THEN
    0= IF ." (not in the map)" THEN ;

VARIABLE FW-A
VARIABLE FW-L
\ Where it starts, and with a length the
\ last byte checked: start-last.
: .FW-AT ( c-addr u -- )
    TYPE ."  at " FW-A @ .H8 FW-L @ IF
        ." -" FW-A @ FW-L @ + 1- .H8
    THEN ;
: FW-SPAN? ( addr len c-addr u -- flag )
    2SWAP FW-L ! FW-A !
    FW-A @ FW-L @ MB2-OWNED-IN ?DUP IF
        >R .FW-AT ." : ForthOS memory ("
        R> .FW-OWNER ." ), not followed" CR
        0 EXIT
    THEN
    FW-SAY @ MB2-MMAP NIP 0<> AND IF
        .FW-AT ."  type "
        FW-A @ MB2-MEMTYPE .FW-TYPE CR
    ELSE 2DROP THEN -1 ;
: FW-FOLLOW? ( addr c-addr u -- flag )
    ROT 0 2SWAP FW-SPAN? ;

\ Unsigned compares (the kernel has none):
\ the sign bit flipped on both sides.
: FW-U< ( a b -- f ) SWAP 80000000 XOR
    SWAP 80000000 XOR < ;
VARIABLE FW-X
: MMAP-AT ( addr -- base end type )
    FW-X ! MB2-MMAP ?DUP IF 0 DO
        FW-X @ OVER @ FW-U< 0=
        FW-X @ 2 PICK 4 + @ FW-U< AND IF
            DUP @ OVER 4 + @ ROT 8 + @
            UNLOOP EXIT
        THEN 0C +
    LOOP THEN DROP 0 0 0 ;
: RAM-TYPE1 ( -- u )
    0 MB2-MMAP ?DUP IF 0 DO
        DUP 8 + @ 1 = IF
            DUP 4 + @ OVER @ - ROT + SWAP
        THEN 0C +
    LOOP THEN DROP ;
: .MMAP ( -- )
    CR ." memory map from " MMAP-FROM .
    MB2-MMAP DUP . ." entries" CR
    ?DUP IF 0 DO
        DUP @ .H8 SPACE
        DUP 4 + @ OVER @ - .H8 SPACE
        DUP 8 + @ .FW-TYPE CR 0C +
        I 1+ DUP 10 MOD 0= SWAP MB2-MMAP NIP
        < AND IF ." -- more: any key --"
            KEY DROP CR THEN
    LOOP THEN DROP
    ." (a) type-1 below 4 GiB "
    RAM-TYPE1 .H8 CR
    ." (b) type-1 at 1 MB " 100000 MMAP-AT
    1 = IF DUP >R SWAP - .H8 ."  ends "
        R> .H8
    ELSE 2DROP 0 .H8 THEN CR ;

ONLY FORTH DEFINITIONS
DECIMAL
