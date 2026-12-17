\ ============================================
\ CATALOG: VECTOR
\ CATEGORY: video
\ PLATFORM: x86
\ SOURCE: hand-written
\ CONFIDENCE: medium
\ REQUIRES: GFX ( GFX-PIXEL )
\ ============================================
\
\ Drawing words on the pixel contract
\ (GFX): points, lines, rectangles,
\ circles, point lists and a pen.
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
\ A line far off the surface still walks
\ every pixel of its length.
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

: LN-DONE? ( -- flag )
    LN-X0 @ LN-X1 @ =
    LN-Y0 @ LN-Y1 @ = AND ;

: LINE ( x0 y0 x1 y1 -- )
    LN-Y1 ! LN-X1 ! LN-Y0 ! LN-X0 !
    LN-X1 @ LN-X0 @ -
    DUP ABS LN-DX ! SGN LN-SX !
    LN-Y1 @ LN-Y0 @ -
    DUP ABS LN-DY ! SGN LN-SY !
    LN-DX @ LN-DY @ - LN-ERR !
    BEGIN
        LN-X0 @ LN-Y0 @ PLOT
        LN-DONE? 0=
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
\ leaves the pen there.
VARIABLE CUR-X
VARIABLE CUR-Y
0 CUR-X !  0 CUR-Y !
: MOVE-TO ( x y -- ) CUR-Y ! CUR-X ! ;
: LINE-TO ( x y -- )
    CUR-X @ CUR-Y @ 2OVER LINE MOVE-TO ;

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

\ ---- Names only: nothing is drawn ----
: CLOSE-PATH ( -- ) ;
: DRAW-SHAPE ( addr -- ) DROP ;
: DRAW-CLOSED ( addr -- ) DROP ;
32 CONSTANT SH-MAX
VARIABLE SH-N
0 SH-N !
CREATE SH-LIST SH-MAX CELLS ALLOT
: SH-ADD ( xt -- ) DROP ;
: SHAPE: ( "name" -- ) : ;
: ;SHAPE ( -- ) POSTPONE ; ; IMMEDIATE
: REDRAW ( -- ) ;
: CLEAR-SHAPES ( -- ) ;
: FRAME ( xt -- ) DROP ;
: FRAMES-N ( xt n -- ) 2DROP ;
: FRAMES ( xt -- ) DROP ;

PREVIOUS FORTH DEFINITIONS
DECIMAL
