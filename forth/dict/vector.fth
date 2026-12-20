\ ============================================
\ CATALOG: VECTOR
\ CATEGORY: video
\ PLATFORM: x86
\ SOURCE: hand-written
\ CONFIDENCE: medium
\ REQUIRES: GFX ( GFX-PIXEL )
\ REQUIRES: HAL ( TICKS )
\ ============================================
\
\ Drawing words on the pixel contract
\ (GFX): points, lines, rectangles,
\ circles, point lists, a pen,
\ stored shapes, a display list and
\ a frame loop.
\
\ Usage:
\   S" GFX" LOAD-VOCAB
\   S" VECTOR" LOAD-VOCAB
\   USING GFX  GFX-FB-BIND
\   USING VECTOR  HEX FF00 COLOR!
\   DECIMAL 10 10 200 120 LINE
\   GFX-PRESENT
\
\ The words take no colour: COLOR! sets
\ it. Nothing here writes memory itself;
\ every pixel goes through GFX-PIXEL,
\ which clips it to the surface.
\
\ ============================================

VOCABULARY VECTOR
VECTOR DEFINITIONS
ALSO GFX
ALSO HAL
DECIMAL

\ ---- Colour and one pixel ----
: SGN ( n -- -1|0|1 )
    DUP 0> IF DROP 1 EXIT THEN
    0< IF -1 ELSE 0 THEN ;

\ White until COLOR! says otherwise.
VARIABLE DRAW-COLOR
16777215 DRAW-COLOR !
: COLOR! ( color -- ) DRAW-COLOR ! ;
: PLOT ( x y -- )
    DRAW-COLOR @ -ROT GFX-PIXEL ;

\ ---- LINE ----
\ Bresenham, every octant, both endpoints
\ drawn: max(|dx|,|dy|)+1 pixels, each
\ step at most one pixel in x and in y.
\ Only the steps on the surface are
\ walked (the clip, below).
VARIABLE LN-X0
VARIABLE LN-Y0
VARIABLE LN-X1
VARIABLE LN-Y1
VARIABLE LN-DX
VARIABLE LN-DY
VARIABLE LN-SX
VARIABLE LN-SY
VARIABLE LN-ERR
VARIABLE LN-E2
\ Pixels the walk may still draw.
VARIABLE LN-N

: LN-DONE? ( -- flag )
    LN-X0 @ LN-X1 @ =
    LN-Y0 @ LN-Y1 @ = AND ;

: LN-SET ( -- )
    LN-X1 @ LN-X0 @ -
    DUP ABS LN-DX ! SGN LN-SX !
    LN-Y1 @ LN-Y0 @ -
    DUP ABS LN-DY ! SGN LN-SY !
    LN-DX @ LN-DY @ - LN-ERR ! ;

\ The walk ends on its end pixel, and
\ after LN-N pixels wherever it stands.
: LN-WALK ( -- )
    BEGIN
        LN-X0 @ LN-Y0 @ PLOT
        -1 LN-N +!
        LN-DONE? 0= LN-N @ 0> AND
    WHILE
        LN-ERR @ DUP + LN-E2 !
        LN-E2 @ LN-DY @ NEGATE > IF
            LN-DY @ NEGATE LN-ERR +!
            LN-SX @ LN-X0 +!
        THEN
        LN-E2 @ LN-DX @ < IF
            LN-DX @ LN-ERR +!
            LN-SY @ LN-Y0 +!
        THEN
    REPEAT ;

\ ---- The clip ----
\ Outcodes, as Cohen and Sutherland: 1
\ left of the surface, 2 right, 4 above,
\ 8 below. Both ends 0: the whole line
\ is walked. A bit in both: nothing is.
\ Otherwise the line is not cut and
\ drawn anew, which would move pixels:
\ the first and the last step on the
\ surface are found, and the same walk
\ runs between them. Step i is i along
\ the longer axis and J(i) = i * dmin /
\ dmaj along the other, a half rounded
\ down. That holds for coordinates
\ within 2^29 of 0; with one past it
\ LINE draws nothing.
: LN-FAR? ( n -- flag )
    DUP 536870912 >
    SWAP -536870912 < OR ;
: LN-CODE ( x y -- code )
    0 SWAP
    DUP 0< IF SWAP 4 OR SWAP THEN
    GFX-H < 0= IF 8 OR THEN
    SWAP
    DUP 0< IF SWAP 1 OR SWAP THEN
    GFX-W < 0= IF 2 OR THEN ;

VARIABLE LN-MAJ
VARIABLE LN-MIN
VARIABLE LN-LO
VARIABLE LN-HI

: LN-XMAJ? ( -- flag )
    LN-DX @ LN-DY @ < 0= ;

\ J(i). UM* and UM/MOD: i * dmin does
\ not fit a cell.
: LN-J ( i -- j )
    LN-MIN @ UM* LN-MAJ @ UM/MOD
    SWAP DUP + LN-MAJ @ > IF 1+ THEN ;

\ The first step i with J(i) = k, for
\ k from 1 to dmin.
: LN-F ( k -- i )
    DUP + 1- LN-MAJ @ UM*
    LN-MIN @ DUP + UM/MOD NIP 1+ ;

\ An axis that starts at c0 and goes s
\ is on the surface from its step a to
\ its step b.
: LN-T ( c0 s size -- a b )
    >R 0< IF R@ 1- - ELSE NEGATE THEN
    DUP R> + 1- ;

: LN-TMAJ ( -- a b )
    LN-XMAJ? IF
        LN-X0 @ LN-SX @ GFX-W
    ELSE
        LN-Y0 @ LN-SY @ GFX-H
    THEN LN-T ;

: LN-TMIN ( -- a b )
    LN-XMAJ? IF
        LN-Y0 @ LN-SY @ GFX-H
    ELSE
        LN-X0 @ LN-SX @ GFX-W
    THEN LN-T ;

\ LN-LO and LN-HI: the first and last
\ step on the surface; false if none.
: LN-RANGE ( -- flag )
    LN-DX @ LN-DY @ 2DUP
    MAX LN-MAJ ! MIN LN-MIN !
    LN-TMAJ LN-MAJ @ MIN LN-HI !
    0 MAX LN-LO !
    LN-TMIN
    DUP 0< IF 2DROP 0 EXIT THEN
    DUP LN-MIN @ < IF
        1+ LN-F 1- LN-HI @ MIN LN-HI !
    ELSE DROP THEN
    DUP LN-MIN @ > IF DROP 0 EXIT THEN
    DUP 0> IF
        LN-F LN-LO @ MAX LN-LO !
    ELSE DROP THEN
    LN-LO @ LN-HI @ > 0= ;

\ Steps in x and in y at step i.
: LN-IJ ( i -- ix iy )
    DUP LN-J LN-XMAJ? 0= IF SWAP THEN ;

\ The walk's ends moved to the steps
\ LN-LO and LN-HI. The error at a step
\ is dx - dy - ix * dy + iy * dx; the
\ products wrap, their difference is
\ right.
: LN-CUT ( -- )
    LN-HI @ LN-IJ
    LN-SY @ * LN-Y0 @ + LN-Y1 !
    LN-SX @ * LN-X0 @ + LN-X1 !
    LN-LO @ LN-IJ 2DUP
    LN-DX @ * SWAP LN-DY @ * -
    LN-ERR +!
    LN-SY @ * LN-Y0 +!
    LN-SX @ * LN-X0 +! ;

: LINE ( x0 y0 x1 y1 -- )
    LN-Y1 ! LN-X1 ! LN-Y0 ! LN-X0 !
    LN-X0 @ LN-FAR? LN-Y0 @ LN-FAR? OR
    LN-X1 @ LN-FAR? OR
    LN-Y1 @ LN-FAR? OR IF EXIT THEN
    LN-X0 @ LN-Y0 @ LN-CODE
    LN-X1 @ LN-Y1 @ LN-CODE
    2DUP AND IF 2DROP EXIT THEN
    LN-SET
    LN-DX @ LN-DY @ MAX 1+ LN-N !
    OR IF
        LN-RANGE 0= IF EXIT THEN
        LN-CUT
        LN-HI @ LN-LO @ - 1+ LN-N !
    THEN
    LN-WALK ;

\ ---- Straight runs ----
\ n pixels from x y, to the right or
\ down; n under 1 draws nothing (DO would
\ run its body once).
: HLINE ( x y n -- )
    DUP 1 < IF DROP 2DROP EXIT THEN
    0 DO OVER I + OVER PLOT LOOP 2DROP ;

: VLINE ( x y n -- )
    DUP 1 < IF DROP 2DROP EXIT THEN
    0 DO 2DUP I + PLOT LOOP 2DROP ;

\ ---- Rectangles ----
\ w by h pixels, x y the top left one:
\ the right edge is x+w-1, the bottom
\ y+h-1. w or h under 1 draws nothing.
VARIABLE RC-X
VARIABLE RC-Y
VARIABLE RC-W
VARIABLE RC-H

: RC-SET ( x y w h -- flag )
    2DUP 1 < SWAP 1 < OR IF
        2DROP 2DROP 0 EXIT
    THEN
    RC-H ! RC-W ! RC-Y ! RC-X ! -1 ;

: RECT ( x y w h -- )
    RC-SET 0= IF EXIT THEN
    RC-X @ RC-Y @ RC-W @ HLINE
    RC-X @ RC-Y @ RC-H @ + 1-
    RC-W @ HLINE
    RC-X @ RC-Y @ RC-H @ VLINE
    RC-X @ RC-W @ + 1- RC-Y @
    RC-H @ VLINE ;

: FILL-RECT ( x y w h -- )
    RC-SET 0= IF EXIT THEN
    RC-H @ 0 DO
        RC-X @ RC-Y @ I + RC-W @ HLINE
    LOOP ;

\ ---- CIRCLE ----
\ Midpoint circle. CI-4 plots a point's
\ four mirrors about the centre; with
\ (x, y) and (y, x) that is all eight
\ octants. Radius 0 is the centre pixel;
\ a radius under 0 draws nothing.
VARIABLE CI-CX
VARIABLE CI-CY
VARIABLE CI-X
VARIABLE CI-Y
VARIABLE CI-D

: CI-4 ( a b -- )
    2DUP CI-CY @ + SWAP CI-CX @ +
    SWAP PLOT
    2DUP CI-CY @ + SWAP NEGATE CI-CX @ +
    SWAP PLOT
    2DUP NEGATE CI-CY @ + SWAP CI-CX @ +
    SWAP PLOT
    NEGATE CI-CY @ + SWAP NEGATE CI-CX @ +
    SWAP PLOT ;

: CIRCLE ( cx cy r -- )
    >R CI-CY ! CI-CX !
    0 CI-X !  R@ CI-Y !
    3 R> DUP + - CI-D !
    BEGIN CI-X @ CI-Y @ > 0= WHILE
        CI-X @ CI-Y @ CI-4
        CI-Y @ CI-X @ CI-4
        CI-D @ 0< IF
            CI-X @ 4 * 6 + CI-D +!
        ELSE
            CI-X @ CI-Y @ - 4 * 10 +
            CI-D +!  -1 CI-Y +!
        THEN
        1 CI-X +!
    REPEAT ;

\ ---- The pen ----
\ LINE-TO draws from the pen to x y and
\ leaves the pen there. MOVE-TO puts
\ the pen down and starts a path there.
VARIABLE CUR-X
VARIABLE CUR-Y
VARIABLE PATH-X
VARIABLE PATH-Y
0 CUR-X !  0 CUR-Y !
0 PATH-X !  0 PATH-Y !
: PEN! ( x y -- ) CUR-Y ! CUR-X ! ;
: MOVE-TO ( x y -- )
    2DUP PATH-Y ! PATH-X ! PEN! ;
: LINE-TO ( x y -- )
    CUR-X @ CUR-Y @ 2OVER LINE PEN! ;

\ ---- Point lists ----
\ A point is two cells, x then y; a list
\ is points one after another. POLYLINE
\ joins count points with count-1 lines:
\ under 1 it does nothing, 1 plots its
\ point. The pen ends on the last point.
: PT@ ( addr -- x y ) DUP @ SWAP CELL+ @ ;
: PT-NEXT ( addr -- addr' ) CELL+ CELL+ ;
: POLYLINE ( addr count -- )
    DUP 1 < IF 2DROP EXIT THEN
    OVER PT@ 2DUP MOVE-TO PLOT  1-
    BEGIN DUP WHILE
        >R PT-NEXT DUP PT@ LINE-TO R> 1-
    REPEAT 2DROP ;

\ ---- CLOSE-PATH ----
\ A line from the pen back to the point
\ of the last MOVE-TO (POLYLINE's first
\ point is one); the pen ends there.
: CLOSE-PATH ( -- )
    PATH-X @ PATH-Y @ LINE-TO ;

\ ---- Stored shapes ----
\ A shape is a count, then that many
\ points:
\   CREATE TRI 3 , 10 , 10 , 50 , 10 ,
\     30 , 40 ,
\ DRAW-SHAPE joins them as POLYLINE
\ does; DRAW-CLOSED also closes the
\ path. A count under 1 draws nothing.
: DRAW-SHAPE ( addr -- )
    DUP CELL+ SWAP @ POLYLINE ;
: DRAW-CLOSED ( addr -- )
    DUP @ 1 < IF DROP EXIT THEN
    DRAW-SHAPE CLOSE-PATH ;

\ ---- The display list ----
\ SHAPE: name ... ;SHAPE defines a word
\ as : and ; do and lists it; REDRAW
\ runs the listed words, first listed
\ first. A name that is defined again
\ takes its old place in the list: the
\ old word is no longer run, the order
\ and the count stay. The list holds
\ SH-MAX words; on a full list the word
\ is still defined, a line says it is
\ not listed. CLEAR-SHAPES empties the
\ list; do so before a marker forgets
\ a listed word, or its check refuses.
\ SH-ADD lists any word.
DECIMAL
32 CONSTANT SH-MAX
VARIABLE SH-N
0 SH-N !
CREATE SH-LIST SH-MAX CELLS ALLOT
VARIABLE SH-OLD
VARIABLE SH-NEW
0 SH-NEW !

\ The cells are erased too: an address
\ left in one would make a marker's
\ check refuse to forget its word.
: CLEAR-SHAPES ( -- )
    SH-LIST SH-MAX CELLS ERASE
    0 SH-N ! ;

: SH-ADD ( xt -- )
    SH-N @ SH-MAX < IF
        SH-LIST SH-N @ CELLS + !
        1 SH-N +!
    ELSE
        DROP ." display list full" CR
    THEN ;

\ The list cell that holds xt, or 0.
: SH-FIND ( xt -- addr | 0 )
    SH-N @ 1 < IF DROP 0 EXIT THEN
    SH-N @ 0 DO
        DUP SH-LIST I CELLS + @ = IF
            DROP SH-LIST I CELLS +
            UNLOOP EXIT
        THEN
    LOOP DROP 0 ;

\ After : the new word is hidden, so
\ FIND gives the word that had the name
\ before, or 0. The new word's xt is
\ the cell : has just laid down.
\ ;SHAPE leaves 0 in both cells.
: SHAPE: ( "name" -- )
    : FIND SH-OLD !
    HERE @ 4 - SH-NEW ! ;

: ;SHAPE ( -- )
    POSTPONE ;
    SH-NEW @ 0= IF EXIT THEN
    SH-OLD @ DUP IF SH-FIND THEN
    ?DUP IF
        SH-NEW @ SWAP !
    ELSE
        SH-NEW @ SH-ADD
    THEN
    0 SH-NEW !  0 SH-OLD ! ; IMMEDIATE

: REDRAW ( -- )
    SH-N @ 1 < IF EXIT THEN
    SH-N @ 0 DO
        SH-LIST I CELLS + @ EXECUTE
    LOOP ;

\ ---- Frames ----
\ A frame: the surface cleared to black,
\ the word run, the surface presented.
\ FRAMES runs frames until a key is
\ waiting and leaves the key for KEY;
\ with a key already waiting it runs
\ none. FRAMES-N stops after n frames
\ too. Try: ' REDRAW FRAMES
: FRAME ( xt -- )
    0 GFX-CLEAR EXECUTE GFX-PRESENT ;
: FRAMES-N ( xt n -- )
    BEGIN DUP 0> KEY? 0= AND WHILE
        OVER FRAME 1-
    REPEAT 2DROP ;
: FRAMES ( xt -- )
    BEGIN KEY? 0= WHILE
        DUP FRAME
    REPEAT DROP ;

\ ---- PRESENT-TIMES ----
\ What a present costs, in ticks: n
\ frames of one short line that moves,
\ first with the whole surface copied
\ each frame, then with GFX-PRESENT,
\ which copies what was drawn. A frame
\ draws the line, shows it, and draws
\ it again in black. The surface is
\ not cleared; the colour is put back.
\ n under 1 gives 0 0.
VARIABLE PT-FULL
: PT-SEG ( i -- x0 y0 x1 y1 )
    200 MOD DUP 2DUP
    SWAP 40 + SWAP 10 + ;
: PT-SHOW ( -- )
    PT-FULL @ IF
        0 0 GFX-W GFX-H GFX-PRESENT-RECT
    ELSE GFX-PRESENT THEN ;
: PT-RUN ( n -- ticks )
    DUP 1 < IF DROP 0 EXIT THEN
    DRAW-COLOR @ SWAP
    TICKS SWAP 0 DO
        OVER COLOR! I PT-SEG LINE PT-SHOW
        0 COLOR! I PT-SEG LINE
    LOOP
    TICKS SWAP - SWAP COLOR! ;
: PRESENT-TIMES ( n -- full dirty )
    GFX-PRESENT
    -1 PT-FULL ! DUP PT-RUN
    GFX-PRESENT
    SWAP 0 PT-FULL ! PT-RUN
    GFX-PRESENT ;

\ ---- TEST-PATTERN ----
\ A picture to check a screen by: a
\ line into each of the eight octants
\ from 100 100, a rectangle, a circle,
\ and a triangle by MOVE-TO, LINE-TO
\ and CLOSE-PATH, in the pixels from
\ 20 20 to 580 180. It only draws:
\   0 GFX-CLEAR TEST-PATTERN GFX-PRESENT
: TP-RAY ( dx dy -- )
    100 100 2SWAP
    100 + SWAP 100 + SWAP LINE ;
: TEST-PATTERN ( -- )
    80 30 TP-RAY  30 80 TP-RAY
    -30 80 TP-RAY  -80 30 TP-RAY
    -80 -30 TP-RAY  -30 -80 TP-RAY
    30 -80 TP-RAY  80 -30 TP-RAY
    220 20 160 160 RECT
    300 100 60 CIRCLE
    420 180 MOVE-TO  500 20 LINE-TO
    580 180 LINE-TO  CLOSE-PATH ;

PREVIOUS PREVIOUS FORTH DEFINITIONS
DECIMAL
