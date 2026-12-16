\ ============================================
\ CATALOG: SHA256
\ CATEGORY: system
\ PLATFORM: x86
\ SOURCE: hand-written
\ CONFIDENCE: high
\ ============================================
\
\ SHA-256 (FIPS 180-4) over bytes in memory.
\ Tested in the machine against the
\ standard's own vectors (tests/forth/
\ sha256.fth).
\
\   SHA256      ( a u -- h ) the digest of u
\               bytes at a
\   SHA256-INIT ( -- )       or in parts:
\   SHA256+     ( a u -- )   more bytes
\   SHA256-END  ( -- h )     the digest
\   SHA256=     ( h1 h2 -- f ) two digests
\               equal
\
\ h is the address of 8 cells, each one
\ big-endian word of the digest, kept until
\ the next SHA256-INIT. One message at a
\ time. A message under 512 MB.
\
\ ============================================

VOCABULARY SHA256
SHA256 DEFINITIONS
HEX

CREATE SH-K
428A2F98 , 71374491 , 0B5C0FBCF , 0E9B5DBA5 ,
3956C25B , 59F111F1 , 923F82A4 , 0AB1C5ED5 ,
0D807AA98 , 12835B01 , 243185BE , 550C7DC3 ,
72BE5D74 , 80DEB1FE , 9BDC06A7 , 0C19BF174 ,
0E49B69C1 , 0EFBE4786 , 0FC19DC6 , 240CA1CC ,
2DE92C6F , 4A7484AA , 5CB0A9DC , 76F988DA ,
983E5152 , 0A831C66D , 0B00327C8 , 0BF597FC7 ,
0C6E00BF3 , 0D5A79147 , 6CA6351 , 14292967 ,
27B70A85 , 2E1B2138 , 4D2C6DFC , 53380D13 ,
650A7354 , 766A0ABB , 81C2C92E , 92722C85 ,
0A2BFE8A1 , 0A81A664B , 0C24B8B70 , 0C76C51A3 ,
0D192E819 , 0D6990624 , 0F40E3585 , 106AA070 ,
19A4C116 , 1E376C08 , 2748774C , 34B0BCB5 ,
391C0CB3 , 4ED8AA4A , 5B9CCA4F , 682E6FF3 ,
748F82EE , 78A5636F , 84C87814 , 8CC70208 ,
90BEFFFA , 0A4506CEB , 0BEF9A3F7 , 0C67178F2 ,
CREATE SH-H0
6A09E667 , 0BB67AE85 , 3C6EF372 , 0A54FF53A ,
510E527F , 9B05688C , 1F83D9AB , 5BE0CD19 ,
CREATE SH-H 8 CELLS ALLOT
CREATE SH-V 8 CELLS ALLOT
CREATE SH-W 40 CELLS ALLOT
CREATE SH-B 40 ALLOT
VARIABLE SH-N
VARIABLE SH-LEN

: SH-ROR ( x n -- x' )
    2DUP RSHIFT >R 20 SWAP - LSHIFT R> OR ;
: SH-BE@ ( a -- x )
    DUP C@ 18 LSHIFT OVER 1+ C@ 10 LSHIFT OR
    OVER 2 + C@ 8 LSHIFT OR SWAP 3 + C@ OR ;
: SH-W@ ( i -- x ) CELLS SH-W + @ ;
: SH-V@ ( i -- x ) CELLS SH-V + @ ;
: SH-S0 ( x -- y )
    DUP 7 SH-ROR OVER 12 SH-ROR XOR SWAP 3 RSHIFT XOR ;
: SH-S1 ( x -- y )
    DUP 11 SH-ROR OVER 13 SH-ROR XOR SWAP 0A RSHIFT XOR ;
: SH-E0 ( x -- y )
    DUP 2 SH-ROR OVER 0D SH-ROR XOR SWAP 16 SH-ROR XOR ;
: SH-E1 ( x -- y )
    DUP 6 SH-ROR OVER 0B SH-ROR XOR SWAP 19 SH-ROR XOR ;
: SH-SCHED ( -- )
    10 0 DO SH-B I 4 * + SH-BE@ SH-W I CELLS + ! LOOP
    40 10 DO
        I 2 - SH-W@ SH-S1 I 7 - SH-W@ +
        I 0F - SH-W@ SH-S0 + I 10 - SH-W@ +
        SH-W I CELLS + !
    LOOP ;
: SH-CH ( -- x )
    4 SH-V@ 5 SH-V@ AND 4 SH-V@ INVERT 6 SH-V@ AND XOR ;
: SH-MAJ ( -- x )
    0 SH-V@ 1 SH-V@ AND 0 SH-V@ 2 SH-V@ AND XOR
    1 SH-V@ 2 SH-V@ AND XOR ;
\ One round: T1 and T2, the eight words moved up one
\ place, then e = d + T1 and a = T1 + T2.
: SH-ROUND ( i -- )
    DUP SH-W@ SWAP CELLS SH-K + @ + 7 SH-V@ +
    4 SH-V@ SH-E1 + SH-CH +
    0 SH-V@ SH-E0 SH-MAJ +
    SH-V DUP CELL+ 7 CELLS CMOVE>
    OVER SH-V 4 CELLS + +!
    + SH-V ! ;
: SH-BLOCK ( -- )
    SH-SCHED SH-H SH-V 8 CELLS CMOVE
    40 0 DO I SH-ROUND LOOP
    8 0 DO I SH-V@ SH-H I CELLS + +! LOOP ;
: SH-C+ ( c -- )
    SH-B SH-N @ + C! 1 SH-N +!
    SH-N @ 40 = IF SH-BLOCK 0 SH-N ! THEN ;

: SHA256-INIT ( -- )
    SH-H0 SH-H 8 CELLS CMOVE 0 SH-N ! 0 SH-LEN ! ;
: SHA256+ ( a u -- )
    DUP SH-LEN +!
    ?DUP IF 0 DO DUP I + C@ SH-C+ LOOP THEN DROP ;
\ The padding: 80h, zeros to 56 bytes of a block, then
\ the length in bits, 64 bits, high byte first.
: SHA256-END ( -- h )
    SH-LEN @ 80 SH-C+
    BEGIN SH-N @ 38 <> WHILE 0 SH-C+ REPEAT
    0 SH-C+ 0 SH-C+ 0 SH-C+ DUP 1D RSHIFT SH-C+
    3 LSHIFT DUP 18 RSHIFT SH-C+ DUP 10 RSHIFT SH-C+
    DUP 8 RSHIFT SH-C+ SH-C+ SH-H ;
: SHA256 ( a u -- h ) SHA256-INIT SHA256+ SHA256-END ;
: SHA256= ( h1 h2 -- f )
    8 0 DO
        OVER I CELLS + @ OVER I CELLS + @ <> IF
            2DROP 0 UNLOOP EXIT
        THEN
    LOOP 2DROP -1 ;

ONLY FORTH DEFINITIONS
DECIMAL
