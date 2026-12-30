\ ============================================
\ CATALOG: CPUINFO
\ CATEGORY: system
\ PLATFORM: x86
\ SOURCE: hand-written
\ CONFIDENCE: medium
\ ============================================
\
\ Read-only: what the processor says about
\ itself, through the kernel's CPUID
\ ( leaf subleaf -- eax ebx ecx edx ).
\ HAL phase 0: docs/TASK_HAL_DISCOVERY.md.
\ (Named CPUINFO: a vocabulary CPUID would
\ shadow the kernel word.)
\
\   CPU-VENDOR.    leaf 0
\   CPU-FEATURES.  leaf 1: named bits, 1/0
\   CPU-BRAND.     80000002-80000004
\
\ The feature table (private TASK_CPU_FEATURES,
\ slice 1): 67 named bits from leaves 1, 7
\ and 80000001h, each 0 when its leaf is past
\ the highest the processor answers.
\   HAS? AVX2      ( "name" -- flag )
\   CPU-HAS        ( c-addr u -- flag ior )
\   CPU-ALL.       every name, 1/0
\   CPU-N          ( -- n ) how many are set
\   CPU-ROWS       ( -- n ) the table's rows
\   CPU-ROW        ( i -- leaf reg bit c-a u )
\   CPU-ASK        the xt asked, CPUID's shape
\   CPU-ASK-HOST   CPU-ASK back to CPUID
\ 1 says the processor has it, not that it is
\ switched on: that is up to the firmware.
\ QEMU's BIOS leaves SSE off, so it faults
\ there; its UEFI and the HP turn it on.
\ ============================================

VOCABULARY CPUINFO
CPUINFO DEFINITIONS
HEX

CREATE CV-BUF 30 ALLOT

: CPU-VENDOR. ( -- )
    0 0 CPUID
    SWAP CV-BUF 8 + ! CV-BUF 4 + !
    CV-BUF ! DROP
    ." Vendor: " CV-BUF 0C TYPE CR ;

: .BIT ( reg bit -- reg )
    OVER SWAP RSHIFT 1 AND . ;

\ EDX: FPU 0, TSC 4, MSR 5, PAE 6, APIC 9,
\ SSE 25, SSE2 26. ECX: SSE3 0, X2APIC 21,
\ AVX 28, HYPERVISOR 31 (decimal bits).
: CPU-FEATURES. ( -- )
    1 0 CPUID >R >R 2DROP R> R>
    ." FPU " 0 .BIT ." TSC " 4 .BIT
    ." MSR " 5 .BIT ." PAE " 6 .BIT
    ." APIC " 9 .BIT ." SSE " 19 .BIT
    ." SSE2 " 1A .BIT DROP
    ." SSE3 " 0 .BIT ." X2APIC " 15 .BIT
    ." AVX " 1C .BIT
    ." HYPERVISOR " 1F .BIT DROP CR ;

: CB! ( a b c d off -- )
    CV-BUF + >R R@ 0C + ! R@ 8 + !
    R@ 4 + ! R> ! ;

: CPU-BRAND. ( -- )
    80000000 0 CPUID 2DROP DROP
    DUP 80000000 AND 0= IF
        DROP ." Brand: none" CR EXIT
    THEN
    80000004 - 0< IF
        ." Brand: none" CR EXIT
    THEN
    80000002 0 CPUID 0 CB!
    80000003 0 CPUID 10 CB!
    80000004 0 CPUID 20 CB!
    ." Brand: " CV-BUF 30 TYPE CR ;

\ ---- The feature table ----
\ CPU-ASK: the xt the table asks, shaped
\ ( leaf sub -- eax ebx ecx edx ); CPUID
\ unless rebound (a planted answer, or a
\ named profile's table).
VARIABLE CPU-ASK  ' CPUID CPU-ASK !
: CPU-ASK-HOST ( -- ) ['] CPUID CPU-ASK ! ;
: CF-ASK ( leaf sub -- a b c d ) CPU-ASK @ EXECUTE ;

\ CF-OK? ( leaf -- f ): leaf is at or below
\ the highest of its range (leaf 0's eax,
\ or 80000000h's eax, bit 31 set).
: CF-OK? ( leaf -- f )
    DUP 80000000 AND IF
        80000000 0 CF-ASK 2DROP DROP
        DUP 80000000 AND 0= IF
            2DROP 0 EXIT
        THEN
        7FFFFFFF AND SWAP 7FFFFFFF AND < 0=
    ELSE
        0 0 CF-ASK 2DROP DROP SWAP < 0=
    THEN ;

\ CPU-BIT ( leaf reg bit -- flag ): reg 0
\ eax, 1 ebx, 2 ecx, 3 edx; subleaf 0.
: CPU-BIT ( leaf reg bit -- flag )
    >R >R DUP CF-OK? 0= IF
        DROP R> R> 2DROP 0 EXIT
    THEN
    0 CF-ASK 3 R> - PICK >R 2DROP 2DROP
    R> R> RSHIFT 1 AND 0<> ;

\ A row: leaf (cell), reg, bit, name
\ length, name. CF, lays one at HERE.
VARIABLE CF-N  0 CF-N !
: CF, ( leaf reg bit "name" -- )
    ROT , SWAP C, C,
    WORD DUP BEGIN DUP C@ WHILE 1+ REPEAT
    OVER - DUP C, HERE@ SWAP DUP ALLOT
    CMOVE 1 CF-N +! ;

CREATE CF-TAB
\ Leaf 1 edx (Intel SDM vol 2A, CPUID).
1 3 0 CF, FPU      1 3 1 CF, VME
1 3 2 CF, DE       1 3 3 CF, PSE
1 3 4 CF, TSC      1 3 5 CF, MSR
1 3 6 CF, PAE      1 3 7 CF, MCE
1 3 8 CF, CX8      1 3 9 CF, APIC
1 3 B CF, SEP      1 3 C CF, MTRR
1 3 D CF, PGE      1 3 E CF, MCA
1 3 F CF, CMOV     1 3 10 CF, PAT
1 3 11 CF, PSE36   1 3 13 CF, CLFSH
1 3 17 CF, MMX     1 3 18 CF, FXSR
1 3 19 CF, SSE     1 3 1A CF, SSE2
1 3 1C CF, HTT
\ Leaf 1 ecx.
1 2 0 CF, SSE3     1 2 1 CF, PCLMULQDQ
1 2 3 CF, MONITOR  1 2 5 CF, VMX
1 2 9 CF, SSSE3    1 2 C CF, FMA
1 2 D CF, CX16     1 2 13 CF, SSE4.1
1 2 14 CF, SSE4.2  1 2 15 CF, X2APIC
1 2 16 CF, MOVBE   1 2 17 CF, POPCNT
1 2 18 CF, TSC-DEADLINE
1 2 19 CF, AES     1 2 1A CF, XSAVE
1 2 1B CF, OSXSAVE 1 2 1C CF, AVX
1 2 1D CF, F16C    1 2 1E CF, RDRAND
1 2 1F CF, HYPERVISOR
\ Leaf 7 subleaf 0, ebx then ecx.
7 1 0 CF, FSGSBASE 7 1 3 CF, BMI1
7 1 4 CF, HLE      7 1 5 CF, AVX2
7 1 7 CF, SMEP     7 1 8 CF, BMI2
7 1 9 CF, ERMS     7 1 A CF, INVPCID
7 1 B CF, RTM      7 1 10 CF, AVX512F
7 1 12 CF, RDSEED  7 1 13 CF, ADX
7 1 14 CF, SMAP    7 1 17 CF, CLFLUSHOPT
7 1 1D CF, SHA     7 2 2 CF, UMIP
\ Leaf 80000001h, ecx then edx.
80000001 2 0 CF, LAHF
80000001 2 5 CF, LZCNT
80000001 2 8 CF, PREFETCHW
80000001 3 B CF, SYSCALL
80000001 3 14 CF, NX
80000001 3 1A CF, PDPE1GB
80000001 3 1B CF, RDTSCP
80000001 3 1D CF, LM

: CPU-ROWS ( -- n ) CF-N @ ;
: CF-ROW ( i -- a ) CF-TAB SWAP
    BEGIN DUP WHILE
        >R DUP 6 + C@ 7 + + R> 1-
    REPEAT DROP ;
: CPU-ROW ( i -- leaf reg bit c-addr u )
    CF-ROW >R R@ @ R@ 4 + C@ R@ 5 + C@
    R@ 7 + R> 6 + C@ ;

\ Names match without case: CF-NM holds
\ the asked name upper-cased.
CREATE CF-NM 20 ALLOT
: CF-UP ( c -- c )
    DUP 60 > OVER 7B < AND IF 20 - THEN ;
: CF-SAME? ( a b u -- f ) 0 DO
        OVER I + C@ OVER I + C@ <> IF
            2DROP 0 UNLOOP EXIT
        THEN
    LOOP 2DROP -1 ;
: CF-FIND ( c-addr u -- i | -1 )
    DUP 0= OVER 1F > OR IF 2DROP -1 EXIT THEN
    DUP >R 0 DO
        DUP I + C@ CF-UP CF-NM I + C!
    LOOP DROP R>
    CF-N @ 0 DO
        I CF-ROW 6 + C@ OVER = IF
            I CF-ROW 7 + CF-NM 2 PICK
            CF-SAME? IF DROP I UNLOOP EXIT THEN
        THEN
    LOOP DROP -1 ;

\ CPU-HAS: ior 0 a known name; 1 not one
\ (flag 0).
: CPU-HAS ( c-addr u -- flag ior )
    CF-FIND DUP 0< IF DROP 0 1 EXIT THEN
    CF-ROW DUP @ OVER 4 + C@ ROT 5 + C@
    CPU-BIT 0 ;

: CF-WORD ( "name" -- c-addr u )
    WORD DUP IF
        DUP BEGIN DUP C@ WHILE 1+ REPEAT
        OVER -
    ELSE 0 THEN ;

\ HAS? stops on a name not in the table,
\ the name printed.
: HAS? ( "name" -- flag )
    CF-WORD 2DUP CPU-HAS IF
        DROP CR ." HAS?: unknown feature "
        TYPE CR ABORT
    THEN NIP NIP ;

: CPU-N ( -- n ) 0 CF-N @ 0 DO
        I CPU-ROW 2DROP CPU-BIT IF 1+ THEN
    LOOP ;

: CPU-ALL. ( -- ) CF-N @ 0 DO
        I CPU-ROW TYPE SPACE CPU-BIT 1 AND .
        I 7 AND 7 = IF CR THEN
    LOOP CR ;

ONLY FORTH DEFINITIONS
DECIMAL
