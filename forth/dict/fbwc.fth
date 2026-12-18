\ ============================================
\ CATALOG: FBWC
\ CATEGORY: video
\ PLATFORM: x86
\ SOURCE: hand-written
\ CONFIDENCE: medium
\ ============================================
\
\ The framebuffer mapped write-combining.
\ The firmware's MTRRs may call its memory
\ uncached, and then every byte written to
\ it is a write of its own. FB-WC turns
\ paging on with a map in which every
\ address is itself, and gives the
\ framebuffer's pages the write-combining
\ type through the PAT. The MTRRs are read,
\ never written.
\
\ Usage:
\   S" FBWC" LOAD-VOCAB
\   USING FBWC
\   FB-WC .       ( -1: on; 0 and a line )
\   FB-WC-OFF .   ( as the machine was )
\
\ Loading changes nothing. Paging is on
\ only between FB-WC and FB-WC-OFF. No
\ word here leaves protected mode; one
\ that does must run FB-WC-OFF first.
\ If this vocabulary is loaded again
\ while paging is on, FB-WC-OFF no longer
\ knows what to restore: turn it off
\ first.
\
\ Intel's manual, volume 3A (253668):
\ 11.5.2.2 table 11-7 (MTRR type UC, PAT
\ entry WC: WC), 11.11.8 (the order of a
\ change), 11.11.9 (large pages), 11.12.3
\ and 11.12.4 (the PAT).
\
\ ============================================

VOCABULARY FBWC
FBWC DEFINITIONS
HEX

\ ---- Registers, read only ----
\ Code laid down as bytes; AD FF 20 is
\ NEXT (lodsd, jmp [eax]).
\ WC-CR0@ ( -- x ) mov eax,cr0; push eax
CREATE WC-CR0@ HERE @ HERE @ 4 - !
0F C, 20 C, C0 C, 50 C, AD C, FF C, 20 C,
0 C,
\ WC-CR3@ ( -- x ) mov eax,cr3; push eax
CREATE WC-CR3@ HERE @ HERE @ 4 - !
0F C, 20 C, D8 C, 50 C, AD C, FF C, 20 C,
0 C,
\ WC-CR4@ ( -- x ) mov eax,cr4; push eax
CREATE WC-CR4@ HERE @ HERE @ 4 - !
0F C, 20 C, E0 C, 50 C, AD C, FF C, 20 C,
0 C,
\ WC-MSR@ ( msr -- lo hi ) pop ecx; rdmsr;
\ push eax; push edx
CREATE WC-MSR@ HERE @ HERE @ 4 - !
59 C, 0F C, 32 C, 50 C, 52 C, AD C, FF C,
20 C,

\ ---- The change, one code word each ----
\ Interrupts are off from the first
\ instruction to the last: PUSHFD, CLI at
\ the start, POPFD at the end, which puts
\ the interrupt flag back as it was.
\
\ WC-ON, ( patlo pathi cr4 cr3 -- )
\   pop ebx; pop edi; pushfd; cli
\   cr0: CD 1, NW 0; wbinvd
\   wrmsr 277 from [esp+8], [esp+4]
\   mov cr4,edi; mov cr3,ebx
\   cr0: PG 1; jmp $+2
\   wbinvd; mov eax,cr3; mov cr3,eax
\   cr0: CD 0, NW 0; popfd; add esp,8
CREATE WC-ON, HERE @ HERE @ 4 - !
5B C, 5F C, 9C C, FA C,
0F C, 20 C, C0 C,
0D C, 00 C, 00 C, 00 C, 40 C,
25 C, FF C, FF C, FF C, DF C,
0F C, 22 C, C0 C,
0F C, 09 C,
B9 C, 77 C, 02 C, 00 C, 00 C,
8B C, 54 C, 24 C, 04 C,
8B C, 44 C, 24 C, 08 C,
0F C, 30 C,
0F C, 22 C, E7 C,
0F C, 22 C, DB C,
0F C, 20 C, C0 C,
0D C, 00 C, 00 C, 00 C, 80 C,
0F C, 22 C, C0 C,
EB C, 00 C,
0F C, 09 C,
0F C, 20 C, D8 C,
0F C, 22 C, D8 C,
0F C, 20 C, C0 C,
25 C, FF C, FF C, FF C, 9F C,
0F C, 22 C, C0 C,
9D C, 83 C, C4 C, 08 C,
AD C, FF C, 20 C, 0 C,

\ WC-OFF, ( patlo pathi cr3 cr4 -- )
\ WC-ON,'s steps undone in reverse order:
\   pop edi; pop ebx; pushfd; cli
\   cr0: CD 1, NW 0; wbinvd
\   cr0: PG 0; jmp $+2
\   mov cr3,ebx; mov cr4,edi
\   wrmsr 277 from [esp+8], [esp+4]
\   wbinvd
\   cr0: CD 0, NW 0; popfd; add esp,8
CREATE WC-OFF, HERE @ HERE @ 4 - !
5F C, 5B C, 9C C, FA C,
0F C, 20 C, C0 C,
0D C, 00 C, 00 C, 00 C, 40 C,
25 C, FF C, FF C, FF C, DF C,
0F C, 22 C, C0 C,
0F C, 09 C,
0F C, 20 C, C0 C,
25 C, FF C, FF C, FF C, 7F C,
0F C, 22 C, C0 C,
EB C, 00 C,
0F C, 22 C, DB C,
0F C, 22 C, E7 C,
B9 C, 77 C, 02 C, 00 C, 00 C,
8B C, 54 C, 24 C, 04 C,
8B C, 44 C, 24 C, 08 C,
0F C, 30 C,
0F C, 09 C,
0F C, 20 C, C0 C,
25 C, FF C, FF C, FF C, 9F C,
0F C, 22 C, C0 C,
9D C, 83 C, C4 C, 08 C,
AD C, FF C, 20 C,

\ ---- The tables ----
\ 16 KB placed by REGION, 27F0000 where
\ the memory map gives that: the
\ directory, the table of the first
\ 4 MB, and two tables for 4 MB pages
\ the framebuffer only partly fills.
27F0000 CONSTANT WC-USUAL
4000 CONSTANT WC-SIZE
VARIABLE WC-BASE    \ 0: not placed yet
VARIABLE WC-NT      \ tables handed out
VARIABLE WC-P0      \ first page number
VARIABLE WC-P1      \ one past the last
: WC-PD ( i -- a ) 4 * WC-BASE @ + ;
: WC-PT ( t -- a ) 1+ 1000 * WC-BASE @ + ;
\ a page number's bits: 3 present and
\ writable, 8 more (PWT, PAT entry 1) on a
\ page of the framebuffer
: WC-IN? ( page -- f )
    DUP WC-P0 @ < 0= SWAP WC-P1 @ < AND ;
: WC-BITS ( page -- bits )
    WC-IN? IF 0B ELSE 3 THEN ;
\ one 4 KB table for the 4 MB page d
: WC-TABLE ( d -- )
    WC-NT @ WC-PT OVER WC-PD
    OVER 3 OR SWAP !      ( d table )
    1 WC-NT +!
    400 0 DO
        OVER 0A LSHIFT I +   ( d table page )
        DUP 0C LSHIFT SWAP WC-BITS OR
        OVER I 4 * + !
    LOOP 2DROP ;
\ the 4 MB page d lies wholly in the
\ framebuffer
: WC-WHOLE? ( d -- f )
    DUP 0A LSHIFT WC-IN?
    SWAP 0A LSHIFT 3FF + WC-IN? AND ;
\ WC-BUILD ( fb pages -- ) the tables for
\ a framebuffer at fb, 4 MB or above, of
\ pages 4 KB pages (1 or more). Paging is
\ not touched.
: WC-BUILD ( fb pages -- )
    SWAP 0C RSHIFT FFFFF AND DUP WC-P0 !
    + WC-P1 !  1 WC-NT !
    400 1 DO
        I 16 LSHIFT 83 OR I WC-PD !
    LOOP
    0 WC-PT 3 OR 0 WC-PD !
    400 0 DO
        I 0C LSHIFT 3 OR 0 WC-PT I 4 * + !
    LOOP
    WC-P1 @ 1- 0A RSHIFT 1+
    WC-P0 @ 0A RSHIFT DO
        I WC-WHOLE? IF
            I WC-PD DUP @ 8 OR SWAP !
        ELSE
            I WC-TABLE
        THEN
    LOOP ;

\ ---- What FB-WC refuses ----
\ Each takes the value it judges, so a
\ machine that cannot show a refusal can
\ still be asked.
\ CPUID leaf 1 EDX: bit 5 MSRs, bit 16
\ the PAT, bit 3 4 MB pages
: WC-CPU? ( edx -- f ) 10028 AND 10028 = ;
: WC-PG? ( cr0 -- f ) 1F RSHIFT 1 AND ;
: WC-PAE? ( cr4 -- f ) 20 AND 0= 0= ;
: WC-LME? ( efer-lo -- f ) 100 AND 0= 0= ;
\ a framebuffer in the first 4 MB, which
\ has the one table of its own
: WC-LOW? ( fb -- f ) 16 RSHIFT 3FF AND 0= ;
\ a valid variable MTRR pair below 4 GiB
\ whose range is under 4 MB: a 4 MB page
\ could hold two memory types
: WC-SMALL? ( basehi masklo maskhi -- f )
    ROT AND IF DROP 0 EXIT THEN
    DUP 800 AND 0= IF DROP 0 EXIT THEN
    3FF000 AND 0= 0= ;
: WC-ID ( -- edx )
    1 0 CPUID >R 2DROP DROP R> ;
\ EFER's low half, or 0 where CPUID
\ 80000001 does not report it
: WC-EFER ( -- lo )
    1 1F LSHIFT 0 CPUID 2DROP DROP
    DUP 10 RSHIFT FFFF AND 8000 =
    SWAP FFFF AND 0= 0= AND 0= IF 0 EXIT THEN
    1 1F LSHIFT 1+ 0 CPUID >R 2DROP DROP R>
    20100800 AND 0= IF 0 EXIT THEN
    3 1E LSHIFT 80 + WC-MSR@ DROP ;
: WC-MTRR? ( -- f )   \ a small pair
    WC-ID 1000 AND 0= IF 0 EXIT THEN
    0 0FE WC-MSR@ DROP FF AND
    ?DUP 0= IF EXIT THEN 0 DO
        I 2 * 200 + WC-MSR@ NIP
        I 2 * 201 + WC-MSR@ WC-SMALL? OR
    LOOP ;
: WC-PAGES ( -- n )   \ the framebuffer's
    FB-ADDR FFF AND FB-PITCH FB-H * +
    FFF + 0C RSHIFT FFFFF AND ;

\ ---- FB-WC, FB-WC-OFF ----
\ FB-WC-OFF undoes only what FB-WC set: the
\ PSE bit and PAT entry 1. A CR4 bit or a
\ PAT entry set while it was on stays.
VARIABLE WC-ON      \ -1 between the two
VARIABLE WC-PL      \ the PAT as found
VARIABLE WC-PH
VARIABLE WC-C4      \ CR4 as found
VARIABLE WC-C3      \ CR3 as found
: FB-WC? ( -- f ) WC-ON @ ;
: WC-NO ( -- 0 ) CR 0 ;
: FB-WC ( -- f )
    WC-ON @ IF
        ." FB-WC: on already" WC-NO EXIT
    THEN
    FB-ADDR 0= FB-BPP 20 <> OR IF
        ." FB-WC: no 32-bpp framebuffer"
        WC-NO EXIT
    THEN
    FB-ADDR WC-LOW? IF
        ." FB-WC: framebuffer below 4 MB"
        WC-NO EXIT
    THEN
    WC-ID WC-CPU? 0= IF
        ." FB-WC: no PAT or no 4 MB pages"
        WC-NO EXIT
    THEN
    WC-CR0@ WC-PG? IF
        ." FB-WC: paging is on" WC-NO EXIT
    THEN
    WC-CR4@ WC-PAE? WC-EFER WC-LME? OR IF
        ." FB-WC: PAE or long mode is set"
        WC-NO EXIT
    THEN
    WC-MTRR? IF
        ." FB-WC: an MTRR range under 4 MB"
        WC-NO EXIT
    THEN
    WC-USUAL WC-SIZE S" FB-WC" REGION
    WC-BASE !
    FB-ADDR WC-PAGES WC-BUILD
    277 WC-MSR@ WC-PH ! WC-PL !
    WC-CR4@ WC-C4 !  WC-CR3@ WC-C3 !
    WC-PL @ FFFF00FF AND 100 OR WC-PH @
    WC-C4 @ 10 OR WC-BASE @ WC-ON,
    -1 WC-ON !  -1 ;
: FB-WC-OFF ( -- f )
    WC-ON @ 0= IF
        ." FB-WC-OFF: not on" WC-NO EXIT
    THEN
    \ PAT entry 1 as found, the rest as now;
    \ CR4 as now less PSE (owner ruling WE4)
    277 WC-MSR@ SWAP FFFF00FF AND
    WC-PL @ FF00 AND OR SWAP
    WC-C3 @ WC-CR4@ 10 INVERT AND
    WC-OFF,
    0 WC-ON !  -1 ;

FORTH DEFINITIONS
DECIMAL
