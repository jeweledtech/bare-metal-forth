\ ============================================
\ CATALOG: GFX
\ CATEGORY: video
\ PLATFORM: x86
\ SOURCE: hand-written
\ CONFIDENCE: medium
\ REQUIRES: HAL ( HAL-SET )
\ ============================================
\
\ The pixel contract of the binding layer,
\ and its public backend, GFX-FB: a 32-bpp
\ back-buffer in RAM, copied out to the
\ framebuffer FB-ADDR names.
\
\ Usage:
\   S" GFX" LOAD-VOCAB
\   USING GFX  GFX-FB-BIND
\   HEX FF0000 64 64 GFX-PIXEL  GFX-PRESENT
\
\ Loading binds nothing. GFX-FB-BIND binds
\ the seven vectors, or says why not: it
\ needs a 32-bpp framebuffer in FB-ADDR (a
\ BIOS `vbe` boot, or UEFI: hide its panel,
\ 0 FB-CON-SHOW) and a mode of at most 8 MB.
\
\ ============================================

VOCABULARY GFX
GFX DEFINITIONS
ALSO HAL
HEX

\ ---- Pixel contract ----
\ GFX-W ( -- n )  GFX-H ( -- n ) the
\   drawing surface, in pixels
\ GFX-PIXEL ( color x y -- ) one pixel,
\   color 00RRGGBB; off the surface, it
\   writes nothing
\ GFX-CLEAR ( color -- ) every pixel
\ GFX-FILL ( color x y w h -- ) a filled
\   rectangle, cut to the surface
\ GFX-PRESENT ( -- ) make the screen show
\   what was drawn since the last one
\ GFX-PRESENT-RECT ( x y w h -- ) the
\   same for one rectangle, cut to the
\   surface
\ Unbound until a backend's bind word
\ runs (GFX-FB-BIND).
HAL-VECTOR GFX-W
HAL-VECTOR GFX-H
HAL-VECTOR GFX-PIXEL
HAL-VECTOR GFX-CLEAR
HAL-VECTOR GFX-FILL
HAL-VECTOR GFX-PRESENT
HAL-VECTOR GFX-PRESENT-RECT

\ ---- GFX-FB: the back-buffer ----
\ 8 MB of its own, placed by REGION when
\ GFX-FB-BIND runs: 3400000 where the
\ memory map gives that, else the first
\ fit. GFB-W and GFB-H are 0 until then,
\ so nothing here writes before a bind.
3400000 CONSTANT GFB-USUAL
800000 CONSTANT GFB-MAX
VARIABLE GFB-BUF
VARIABLE GFB-W
VARIABLE GFB-H
0 GFB-BUF !  0 GFB-W !  0 GFB-H !

: GFB-W@ ( -- n ) GFB-W @ ;
: GFB-H@ ( -- n ) GFB-H @ ;

\ A mode fits when its pixels, 4 bytes
\ each, are at most GFB-MAX.
: GFB-FITS? ( w h -- flag )
    * GFB-MAX 4 / > 0= ;

\ The buffer cell of a pixel (not clipped).
: GFB-A ( x y -- addr )
    GFB-W @ * + 4 * GFB-BUF @ + ;

\ 0 <= n < limit (the kernel has no U<).
: GFB-IN? ( n limit -- flag )
    OVER > SWAP 0< 0= AND ;

\ ---- GFX-FB: the dirty box ----
\ The smallest rectangle that holds
\ every pixel written since the last
\ GFX-PRESENT: left and top edge, and
\ right and bottom one past it. Empty
\ when the right edge is 0. Only
\ GFX-PRESENT empties it.
VARIABLE GD-L
VARIABLE GD-T
VARIABLE GD-R
VARIABLE GD-B
: GFB-CLEAN ( -- )
    7FFFFFFF GD-L !  7FFFFFFF GD-T !
    0 GD-R !  0 GD-B ! ;
GFB-CLEAN

: GFB-GROW ( x y -- )
    DUP GD-T @ MIN GD-T !
    1+ GD-B @ MAX GD-B !
    DUP GD-L @ MIN GD-L !
    1+ GD-R @ MAX GD-R ! ;

\ The box; 0 0 0 0 when it is empty.
: GFB-DIRTY ( -- x y w h )
    GD-R @ 0= IF 0 0 0 0 EXIT THEN
    GD-L @ GD-T @
    GD-R @ GD-L @ -  GD-B @ GD-T @ - ;

: GFB-PIXEL ( color x y -- )
    OVER GFB-W @ GFB-IN?
    OVER GFB-H @ GFB-IN? AND IF
        2DUP GFB-GROW GFB-A !
    ELSE DROP DROP DROP THEN ;

\ The first cell, then CMOVE carries it up
\ the buffer: it copies from the low
\ address, so each cell reads the one just
\ written. The box becomes the whole
\ surface.
: GFB-CLEAR ( color -- )
    GFB-W @ GFB-H @ * DUP 0= IF
        DROP DROP EXIT
    THEN
    0 GD-L !  0 GD-T !
    GFB-W @ GD-R !  GFB-H @ GD-B !
    SWAP GFB-BUF @ !
    1- 4 * GFB-BUF @ DUP 4 + ROT CMOVE ;

\ A rectangle, cut to the surface: its
\ first row by cells, the rest by CMOVE.
VARIABLE GF-X0  VARIABLE GF-Y0
VARIABLE GF-X1  VARIABLE GF-Y1
: GFB-FILL ( color x y w h -- )
    2 PICK + GFB-H @ MIN GF-Y1 !
    2 PICK + GFB-W @ MIN GF-X1 !
    0 MAX GF-Y0 !  0 MAX GF-X0 !
    GF-X1 @ GF-X0 @ > GF-Y1 @ GF-Y0 @ > AND
    0= IF DROP EXIT THEN
    GF-X0 @ GF-Y0 @ GFB-GROW
    GF-X1 @ 1- GF-Y1 @ 1- GFB-GROW
    GF-X0 @ GF-Y0 @ GFB-A SWAP
    GF-X1 @ GF-X0 @ - 0 DO
        2DUP SWAP I 4 * + !
    LOOP DROP
    GF-Y1 @ GF-Y0 @ - DUP 1 > IF
        1 DO DUP DUP GFB-W @ 4 * I * +
        GF-X1 @ GF-X0 @ - 4 * CMOVE LOOP
    ELSE DROP THEN DROP ;

\ ---- GFX-FB: present ----
\ Rows are copied to FB-ADDR at FB-PITCH.
\ The framebuffer is written, never read.
\ The console's rectangle (FB-CON) is the
\ kernel's: a row that crosses it is
\ copied in two parts, left and right of
\ it. Left, top, right and bottom edge,
\ the last two one past it:
VARIABLE GP-CX
VARIABLE GP-CY
VARIABLE GP-CR
VARIABLE GP-CB
: GFB-CON! ( -- )
    FB-CON >R >R
    2DUP GP-CY ! GP-CX !
    R> ROT + GP-CR !
    R> + GP-CB ! ;

\ Pixels x0 to x1 - 1 of row y; none when
\ x1 is not above x0.
: GFB-SPAN ( x0 x1 y -- )
    >R OVER - DUP 0> IF
        4 * SWAP DUP R@ GFB-A
        SWAP 4 * R@ FB-PITCH * + FB-ADDR +
        ROT CMOVE
    ELSE DROP DROP THEN
    R> DROP ;

: GFB-ROW ( x0 x1 y -- )
    DUP GP-CY @ < OVER GP-CB @ < 0= OR IF
        GFB-SPAN EXIT
    THEN
    >R
    2DUP GP-CX @ MIN R@ GFB-SPAN
    SWAP GP-CR @ MAX SWAP R> GFB-SPAN ;

: GFB-PRESENT-RECT ( x y w h -- )
    GFB-CON! >R >R
    SWAP DUP R> + GFB-W @ MIN
    SWAP 0 MAX SWAP
    ROT DUP R> + GFB-H @ MIN
    SWAP 0 MAX
    2DUP > IF
        DO 2DUP I GFB-ROW LOOP
    ELSE DROP DROP THEN
    DROP DROP ;

\ Only the dirty box is copied, and the
\ box is then empty; an empty box
\ copies nothing. GFB-PRESENT-RECT
\ leaves the box as it is.
: GFB-PRESENT ( -- )
    GD-R @ 0= IF EXIT THEN
    GFB-DIRTY GFB-PRESENT-RECT GFB-CLEAN ;

\ ---- GFX-FB: bind ----
\ REGION answers from the memory map; with
\ too little RAM it says so and aborts,
\ and nothing is bound.
\ Then write-combining (the kernel's FB-WC)
\ is turned on if it is off, unless the
\ boot said nowc: then it is left off,
\ silently. FB-WC typed by hand still
\ turns it on (private TASK_FB_WC, WE8).
: GFX-FB-BIND ( -- )
    FB-ADDR 0= FB-BPP 20 <> OR IF
        ." GFX-FB-BIND: no 32-bpp framebuffer"
        CR EXIT
    THEN
    FB-W FB-H GFB-FITS? 0= IF
        ." GFX-FB-BIND: mode over 8 MB"
        CR EXIT
    THEN
    GFB-USUAL GFB-MAX S" GFX-FB" REGION
    GFB-BUF !
    FB-W GFB-W !  FB-H GFB-H !
    GFB-CLEAN
    ['] GFB-W@ ['] GFX-W HAL-SET
    ['] GFB-H@ ['] GFX-H HAL-SET
    ['] GFB-PIXEL ['] GFX-PIXEL HAL-SET
    ['] GFB-CLEAR ['] GFX-CLEAR HAL-SET
    ['] GFB-FILL ['] GFX-FILL HAL-SET
    ['] GFB-PRESENT ['] GFX-PRESENT HAL-SET
    ['] GFB-PRESENT-RECT
    ['] GFX-PRESENT-RECT HAL-SET
    FB-WC? 0= BOOT-NOWC 0= AND IF
        FB-WC DROP
    THEN
    ." GFX -> GFX-FB" CR ;

PREVIOUS FORTH DEFINITIONS
DECIMAL
