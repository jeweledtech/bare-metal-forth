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

\ The names only: nothing is computed or
\ drawn yet.
: SGN ( n -- -1|0|1 ) DROP 0 ;

VARIABLE DRAW-COLOR
: COLOR! ( color -- ) DROP ;
: PLOT ( x y -- ) 2DROP ;
: LINE ( x0 y0 x1 y1 -- ) 2DROP 2DROP ;
: HLINE ( x y n -- ) DROP 2DROP ;
: VLINE ( x y n -- ) DROP 2DROP ;
: RECT ( x y w h -- ) 2DROP 2DROP ;
: FILL-RECT ( x y w h -- ) 2DROP 2DROP ;
: CIRCLE ( cx cy r -- ) DROP 2DROP ;

VARIABLE CUR-X
VARIABLE CUR-Y
: MOVE-TO ( x y -- ) 2DROP ;
: LINE-TO ( x y -- ) 2DROP ;
: PT@ ( addr -- x y ) DROP 0 0 ;
: PT-NEXT ( addr -- addr' ) ;
: POLYLINE ( addr count -- ) 2DROP ;

PREVIOUS FORTH DEFINITIONS
DECIMAL
