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

\ The compression is the kernel's SHA256-BLOCK ( h blk -- ).
\ SH-H is the state, SH-B a block being filled (SH-N bytes
\ of it), SH-LEN the message's length so far.
CREATE SH-H0
6A09E667 , 0BB67AE85 , 3C6EF372 , 0A54FF53A ,
510E527F , 9B05688C , 1F83D9AB , 5BE0CD19 ,
CREATE SH-H 8 CELLS ALLOT
CREATE SH-B 40 ALLOT
VARIABLE SH-N
VARIABLE SH-LEN

: SH-BLK ( a -- ) SH-H SWAP SHA256-BLOCK ;
: SH-BE! ( x a -- )
    4 0 DO OVER 18 I 8 * - RSHIFT OVER I + C! LOOP 2DROP ;

: SHA256-INIT ( -- )
    SH-H0 SH-H 8 CELLS CMOVE 0 SH-N ! 0 SH-LEN ! ;
\ A block begun earlier is filled first; then whole blocks
\ are hashed where they lie; what is left over is kept.
: SHA256+ ( a u -- )
    DUP SH-LEN +!
    SH-N @ IF
        2DUP 40 SH-N @ - MIN >R
        SH-B SH-N @ + R@ CMOVE R@ SH-N +!
        R@ - SWAP R> + SWAP
        SH-N @ 40 = IF SH-B SH-BLK 0 SH-N ! THEN
    THEN
    BEGIN DUP 40 < 0= WHILE
        OVER SH-BLK 40 - SWAP 40 + SWAP
    REPEAT
    ?DUP IF DUP SH-N ! SH-B SWAP CMOVE ELSE DROP THEN ;
\ The padding: 80h, zeros to 56 bytes of a block, then
\ the length in bits, 64 bits, high byte first.
: SHA256-END ( -- h )
    80 SH-B SH-N @ + C! 1 SH-N +!
    SH-N @ 38 > IF
        SH-B SH-N @ + 40 SH-N @ - ERASE
        SH-B SH-BLK 0 SH-N !
    THEN
    SH-B SH-N @ + 38 SH-N @ - ERASE
    SH-LEN @ 1D RSHIFT SH-B 38 + SH-BE!
    SH-LEN @ 3 LSHIFT SH-B 3C + SH-BE!
    SH-B SH-BLK 0 SH-N ! SH-H ;
: SHA256 ( a u -- h ) SHA256-INIT SHA256+ SHA256-END ;
: SHA256= ( h1 h2 -- f )
    8 0 DO
        OVER I CELLS + @ OVER I CELLS + @ <> IF
            2DROP 0 UNLOOP EXIT
        THEN
    LOOP 2DROP -1 ;

ONLY FORTH DEFINITIONS
DECIMAL
