\ vector.fth - the drawing words, vocabulary VECTOR, on
\ PRELOAD: GFX
\ PRELOAD: VECTOR
\ PRELOAD: MARKER-CHECK
\ the pixel contract: SGN COLOR! PLOT LINE HLINE VLINE
\ RECT FILL-RECT CIRCLE MOVE-TO LINE-TO PT@ PT-NEXT
\ POLYLINE. A BIOS `vbe` boot (the launcher's --vbe), the
\ contract bound to GFX-FB; every pixel is read back from
\ the back-buffer; only E5 presents. Cases draw in the
\ window x, y 0 to 7F: T-WIPE zeroes it, T-N counts its
\ set cells, T-ALL those of the whole buffer.
\ T-WALK ( x0 y0 x1 y1 -- f ) goes from x0 y0 to the next
\ set pixel along the longer axis, straight on or one
\ aside, max(|dx|,|dy|) times, and must end on x1 y1. With
\ T-N = max(|dx|,|dy|)+1 that is: the line ends on its
\ endpoint, steps at most one pixel, and draws that many.
\ W-NEAR? holds each pixel it stands on within half a
\ pixel of the true line: twice |(x-x0)dy - (y-y0)dx| is
\ at most max(|dx|,|dy|). So the line is straight too.
\ B1: bound, the buffer black. S1: SGN. P1: PLOT draws in
\ COLOR!'s colour. L1 to L8: a line in each octant. LD: a
\ diagonal. LP: a point. LH, LV: horizontal and vertical,
\ LB: both drawn backwards. H1, V1: HLINE and VLINE draw n
\ pixels from x y; H2, V2: n under 1 draws nothing. R1:
\ RECT's four corners, w by h, the inside empty. R2: 1 by
\ 1 and 2 by 2. R3: w or h under 1 is refused. F1, F2: the
\ same for FILL-RECT, the inside full. C1: CIRCLE radius 0
\ is one pixel, radius -1 none. C2: radius 10: T-SYM, each
\ pixel has its mirrors left-right, up-down and across
\ the diagonal, and is within one pixel of the radius.
\ N1: PT@ and PT-NEXT. Y0, Y1, Y2, Y5: POLYLINE with 0 and
\ -1 points (nothing), 1 (its point; the pen moves), 2, 5. M1:
\ MOVE-TO and LINE-TO, one segment. G1: a triangle. A1: no
\ case drew outside the window. O1: a line from -64 -64 to
\ 1388 1388 draws the surface's diagonal and leaves the
\ cells before and after the buffer (T-FAR marks them and
\ puts them back). O2: lines off each edge draw nothing.
\ The clip. T-CNT counts LINE's calls of GFX-PIXEL, and
\ those off the surface, with the vector bound to T-PX.
\ K1: the far line of O1 plots the diagonal's pixels and
\ none off the surface. K2: a line wholly off it, and one
\ that passes a corner, plot nothing. K3: a line inside,
\ and a level and an upright line across the surface.
\ T-CLN ( x0 y0 x1 y1 xa ya xb yb -- n f ) draws the line
\ and walks its visible part from xa ya to xb yb, each
\ pixel held to the true line x0 y0 x1 y1 as in T-WALK.
\ K4: the true line misses the corner, its pixel 0 0 does
\ not. K5: lines over an edge plot their visible pixels
\ and none off the surface (KL's, KT's, KB's second).
\ KL, KT, KC, KF: in over the left edge, the top, the
\ corner, from far. KO: out over them. KB: both ends off.
\ KM: past the corner, nothing. KH: ends about 2^27 off,
\ so that step times dmin does not fit a cell: through
\ 30 20, 3 along and 2 up each way, and the same line
\ with x and y changed over; the pixels 0 40 to 60 0.
\ KR, KD, KE: the same as KL to KB at
\ the right and bottom edges, the window moved there
\ (T-BR; T-R adds its origin). T-REF is the walk without
\ a clip, every pixel through PLOT. T-SAME draws it, then
\ LINE in black over it, then LINE, then it in black:
\ nothing may be left either time. KS: T-FAN, 10 lines in
\ over the left and top edges, and the same 10 backwards.
\ W1: the walk is bound. T-BAD draws a line with the
\ vector bound to T-PB, which at the first pixel moves
\ the walk's end pixel one down, where the walk never
\ comes, and after 100 pixels puts it under the walk, so
\ that a walk with no bound ends too. A line inside stops
\ after max(|dx|,|dy|)+1 pixels, KL's line after its 51.
\ U1: a coordinate of 2^29, or -2^29, is drawn from. U2,
\ U3: with one of the four past that, -2^29-1 or 2^29+1,
\ LINE draws nothing.
\ X1: CLOSE-PATH draws back to the MOVE-TO point. X2: a
\ second one goes to the same point. X3: POLYLINE's first
\ point is that point. T1, T2: a shape, its count first,
\ open and closed. T3: counts 0 and -1 draw nothing. T4:
\ one point. D1: SHAPE: lists a word, REDRAW runs the
\ list in order. D2: a shape defined again takes its old
\ place. D3: REDRAW draws. D4: CLEAR-SHAPES. D5: the list
\ holds SH-MAX; one more is refused. D6: SHAPE: on a full
\ list defines its word and does not list it (DEFINES is
\ on a line of its own: a case starts at T{). D7:
\ CLEAR-SHAPES leaves no address in the list's cells. M2:
\ so a marker (its check is read in first) set before a
\ shape rolls back once the list is cleared; made and run
\ between cases, a cell laid before it, as suite MARKER
\ does. T-SG and the marker are gone. D8: ;SHAPE leaves
\ no address in SH-OLD, where SHAPE: keeps the word that
\ had the name before (T-SA here). E1: FRAME
\ and FRAMES-N run clear, the word, present, in that
\ order (the vectors bound to words that keep a record).
\ E2: 0 and -1 frames. E3: a key that comes in the second
\ frame ends FRAMES-N and FRAMES, and is still waiting.
\ E4: with a key waiting no frame runs. Z1: no case drew
\ outside its window. E5: one frame on the real surface:
\ cleared, drawn, and on the framebuffer.
\ G2: the backend's dirty box after a LINE is the line's
\ bounding box, and of a clipped line that of its
\ visible part; a present empties it.
\ P2: PRESENT-TIMES runs: N frames take more ticks with
\ the whole surface copied than with the dirty box, N
\ from 8 doubling until the whole surface takes 2 ticks or
\ more, or N is 1024, where not fewer is enough (a machine
\ too fast to tell: write-combining on; private TASK_FB_WC,
\ owner ruling WE9); no count is negative, n under 1 gives
\ 0 0, the box is left empty and the colour as it was.
\ TP: TEST-PATTERN draws in the pixels from 14 14 to 244
\ B4 (the dirty box says so): the middle of the rays and
\ two of their ends, the rectangle's corners, the circle
\ at the right and the top, the triangle's corners and
\ the middle of its closing side are set, the circle's
\ centre is not.
\ The console's panel: T-CON notes at the start whether it
\ is shown (FB-CON's w not 0), the suite hides it, and its
\ last line before END-SUITE puts it back as it was. So
\ the cases draw and present where the panel is too (on a
\ UEFI boot it lies at 0 0, over the window), on either
\ boot and whatever ran before.
\ All values hex.
ONLY FORTH DEFINITIONS ALSO HAL ALSO GFX ALSO VECTOR HEX
SUITE VECTOR
VARIABLE T-CON  FB-CON DROP 0= 0= T-CON ! DROP DROP
0 FB-CON-SHOW
: T-A ( x y -- addr ) FB-W * + 4 * GFB-BUF @ + ;
: T-ON? ( x y -- f ) T-A @ FF8040 = ;
VARIABLE T-OX  VARIABLE T-OY  0 T-OX !  0 T-OY !
: T-WIPE ( -- ) 80 0 DO T-OX @ T-OY @ I + T-A 0 OVER !
  DUP 4 + 1FC CMOVE LOOP ;
: T-ROW ( y -- n ) T-OY @ + 0 80 0 DO OVER I T-OX @ + SWAP
  T-A @ IF 1+ THEN LOOP SWAP DROP ;
: T-N ( -- n ) 0 80 0 DO I T-ROW + LOOP ;
\ T-PT2 ( -- f neg ): P2's runs; f is full more than
\ dirty, or not fewer at N = 1024; neg, a count under 0.
: T-PT2 ( -- f neg ) 8 BEGIN DUP PRESENT-TIMES OVER 2 <
  3 PICK 400 < AND WHILE 2DROP 2* REPEAT
  2DUP 0< SWAP 0< OR >R ROT 400 = IF < 0= ELSE > THEN R> ;
: T-ALL ( -- n ) 0 FB-W FB-H * 0 DO
  GFB-BUF @ I 4 * + @ IF 1+ THEN LOOP ;
VARIABLE W-X  VARIABLE W-Y  VARIABLE W-X1  VARIABLE W-Y1
VARIABLE W-DX  VARIABLE W-DY  VARIABLE W-X0  VARIABLE W-Y0
: W-NEAR? ( -- f ) W-X @ W-X0 @ - W-DY @ *
  W-Y @ W-Y0 @ - W-DX @ * - ABS DUP +
  W-DX @ ABS W-DY @ ABS MAX > 0= ;
: W-B ( -- x y ) W-X @ W-DX @ SGN + W-Y @ W-DY @ SGN + ;
: W-A ( -- x y ) W-DX @ ABS W-DY @ ABS < IF
  W-X @ W-B SWAP DROP ELSE W-B DROP W-Y @ THEN ;
: W-GO ( -- f ) W-A T-ON? IF W-A ELSE W-B T-ON? IF W-B
  ELSE 0 EXIT THEN THEN W-Y ! W-X ! W-NEAR? ;
: W-RUN ( n -- f ) W-X @ W-Y @ T-ON? W-NEAR? AND 0= IF
  DROP 0 EXIT THEN
  BEGIN DUP WHILE W-GO 0= IF DROP 0 EXIT THEN 1- REPEAT
  DROP W-X @ W-X1 @ = W-Y @ W-Y1 @ = AND ;
: T-WALK ( x0 y0 x1 y1 -- f ) W-Y1 ! W-X1 ! W-Y ! W-X !
  W-X @ W-X0 ! W-Y @ W-Y0 !
  W-X1 @ W-X @ - W-DX ! W-Y1 @ W-Y @ - W-DY !
  W-DX @ ABS W-DY @ ABS MAX W-RUN ;
: T-LN ( x0 y0 x1 y1 -- n f ) T-WIPE 2OVER 2OVER LINE
  T-WALK T-N SWAP ;
: T-CLN ( x0 y0 x1 y1 xa ya xb yb -- n f )
  W-Y1 ! W-X1 ! W-Y ! W-X ! 2OVER W-Y0 ! W-X0 !
  T-WIPE 2OVER 2OVER LINE ROT - W-DY ! SWAP - W-DX !
  W-X1 @ W-X @ - ABS W-Y1 @ W-Y @ - ABS MAX W-RUN
  T-N SWAP ;
: T-R ( x y -- x' y' ) T-OY @ + SWAP T-OX @ + SWAP ;
: T-BR ( -- ) FB-W 80 - T-OX !  FB-H 80 - T-OY ! ;
: T-TL ( -- ) 0 T-OX !  0 T-OY ! ;
VARIABLE T-K  VARIABLE T-KO
: T-OFF? ( x y -- f ) DUP 0< SWAP FB-H < 0= OR
  SWAP DUP 0< SWAP FB-W < 0= OR OR ;
: T-PX ( color x y -- ) 1 T-K +! T-OFF? IF 1 T-KO +! THEN
  DROP ;
: T-CNT ( x0 y0 x1 y1 -- n off ) 0 T-K ! 0 T-KO !
  ['] T-PX ['] GFX-PIXEL HAL-SET LINE
  ['] GFB-PIXEL ['] GFX-PIXEL HAL-SET T-K @ T-KO @ ;
: T-PB ( color x y -- ) DROP 2DROP 1 T-K +!
  T-K @ 1 = IF 1 LN-Y1 +! THEN
  T-K @ 100 > IF LN-X0 @ LN-X1 ! LN-Y0 @ LN-Y1 ! THEN ;
: T-BAD ( x0 y0 x1 y1 -- n ) 0 T-K !
  ['] T-PB ['] GFX-PIXEL HAL-SET LINE
  ['] GFB-PIXEL ['] GFX-PIXEL HAL-SET T-K @ ;
VARIABLE Q-X  VARIABLE Q-Y  VARIABLE Q-X1  VARIABLE Q-Y1
VARIABLE Q-DX  VARIABLE Q-DY  VARIABLE Q-E  VARIABLE Q-E2
: Q-GO ( -- ) Q-E @ DUP + Q-E2 !
  Q-E2 @ Q-DY @ NEGATE > IF Q-DY @ NEGATE Q-E +!
  Q-X1 @ Q-X @ - SGN Q-X +! THEN
  Q-E2 @ Q-DX @ < IF Q-DX @ Q-E +!
  Q-Y1 @ Q-Y @ - SGN Q-Y +! THEN ;
: T-REF ( x0 y0 x1 y1 -- ) Q-Y1 ! Q-X1 ! Q-Y ! Q-X !
  Q-X1 @ Q-X @ - ABS Q-DX ! Q-Y1 @ Q-Y @ - ABS Q-DY !
  Q-DX @ Q-DY @ - Q-E !
  BEGIN Q-X @ Q-Y @ PLOT
  Q-X @ Q-X1 @ = Q-Y @ Q-Y1 @ = AND 0= WHILE Q-GO REPEAT ;
: T-SAME ( x0 y0 x1 y1 -- n f ) T-WIPE 2OVER 2OVER T-REF
  T-N >R 0 COLOR! 2OVER 2OVER LINE T-N 0= >R
  FF8040 COLOR! 2OVER 2OVER LINE 0 COLOR! T-REF
  T-N 0= R> AND R> SWAP FF8040 COLOR! ;
VARIABLE F-N  VARIABLE F-OK  VARIABLE F-REV
: F-PT ( i -- x0 y0 x1 y1 ) >R -53 R@ 5 * 29 - 7F R@ -
  R> 3 * ;
: T-FAN ( rev -- n f ) F-REV ! 0 F-N ! -1 F-OK ! 20 0 DO
  I F-PT F-REV @ IF 2SWAP THEN T-SAME F-OK @ AND F-OK !
  F-N +! 2 +LOOP F-N @ F-OK @ ;
VARIABLE S-CX  VARIABLE S-CY  VARIABLE S-R  VARIABLE S-OK
: S-P ( dx dy -- f ) S-CY @ + SWAP S-CX @ + SWAP T-ON? ;
: S-RAD? ( dx dy -- f ) DUP * SWAP DUP * +
  DUP S-R @ 1- DUP * < 0=
  SWAP S-R @ 1+ DUP * > 0= AND ;
: S-NO ( f1 f2 -- ) <> IF 0 S-OK ! THEN ;
: S-1 ( dx dy -- ) 2DUP S-P >R
  2DUP SWAP NEGATE SWAP S-P R@ S-NO
  2DUP NEGATE S-P R@ S-NO
  2DUP SWAP S-P R@ S-NO
  R> IF S-RAD? 0= IF 0 S-OK ! THEN ELSE 2DROP THEN ;
: S-SPAN ( -- n ) S-R @ 2 + ;
: T-SYM ( cx cy r -- f ) S-R ! S-CY ! S-CX ! -1 S-OK !
  S-SPAN DUP + 1+ 0 DO S-SPAN DUP + 1+ 0 DO
  I S-SPAN - J S-SPAN - S-1 LOOP LOOP S-OK @ ;
CREATE T-PTS 10 , 10 , 30 , 10 , 30 , 20 , 10 , 20 ,
  10 , 10 ,
: T-PEN ( -- x y ) CUR-X @ CUR-Y @ ;
VARIABLE K-LO  VARIABLE K-HI
: T-FAR ( -- f f ) -1 -1 T-A @ K-LO !
  FB-H FB-H T-A @ K-HI !
  A5A5A5A5 -1 -1 T-A ! A5A5A5A5 FB-H FB-H T-A !
  -64 -64 1388 1388 LINE
  -1 -1 T-A @ A5A5A5A5 = FB-H FB-H T-A @ A5A5A5A5 =
  K-LO @ -1 -1 T-A ! K-HI @ FB-H FB-H T-A ! ;
CREATE T-SH 4 , 10 , 10 , 30 , 10 , 30 , 20 , 10 , 20 ,
CREATE T-S1 1 , 22 , 33 ,
CREATE T-S0 0 ,
CREATE T-SM -1 ,
VARIABLE T-LOG
: T-L+ ( n -- ) T-LOG @ 10 * + T-LOG ! ;
: T-RD ( -- log ) 0 T-LOG ! REDRAW T-LOG @ ;
: T-NOP ( -- ) ;
: T-FILL ( n -- ) 0 DO ['] T-NOP SH-ADD LOOP ;
: T-END ( -- a ) SH-LIST SH-MAX CELLS + ;
: T-CELLS ( -- n ) 0 SH-MAX 0 DO SH-LIST I CELLS + @
  IF 1+ THEN LOOP ;
: T-HAS ( "name" -- f ) WORD DROP FIND 0= 0= ;
: T-CL ( color -- ) DROP 1 T-L+ ;
: T-FR ( -- ) 2 T-L+ ;
: T-PR ( -- ) 3 T-L+ ;
: T-FK ( -- ) 2 T-L+ T-LOG @ 1000 > IF
  1 KB-RING-COUNT ! THEN ;
: T-BND ( -- ) 0 T-LOG ! ['] T-CL ['] GFX-CLEAR HAL-SET
  ['] T-PR ['] GFX-PRESENT HAL-SET ;
: T-UNB ( -- log ) ['] GFB-CLEAR ['] GFX-CLEAR HAL-SET
  ['] GFB-PRESENT ['] GFX-PRESENT HAL-SET
  0 KB-RING-COUNT ! T-LOG @ ;
: T-FB@ ( x y -- color ) FB-PITCH * SWAP 4 * + FB-ADDR + @ ;
: T-DOT ( -- ) 5 3 PLOT ;
T{ B1 GFX-FB-BIND 0 GFX-CLEAR FF8040 COLOR! GFX-W 0>
  T-ALL -> -1 0 }T
T{ S1 -5 SGN 0 SGN 7 SGN -> -1 0 1 }T
T{ P1 T-WIPE 12 34 PLOT 12 34 T-A @ 123456 COLOR!
  13 34 PLOT 13 34 T-A @ FF8040 COLOR! T-N
  -> FF8040 123456 2 }T
T{ L1 40 40 60 49 T-LN -> 21 -1 }T
T{ L2 40 40 49 60 T-LN -> 21 -1 }T
T{ L3 40 40 37 60 T-LN -> 21 -1 }T
T{ L4 40 40 20 49 T-LN -> 21 -1 }T
T{ L5 40 40 20 37 T-LN -> 21 -1 }T
T{ L6 40 40 37 20 T-LN -> 21 -1 }T
T{ L7 40 40 49 20 T-LN -> 21 -1 }T
T{ L8 40 40 60 37 T-LN -> 21 -1 }T
T{ LD 10 10 50 50 T-LN -> 41 -1 }T
T{ LP 40 40 40 40 T-LN -> 1 -1 }T
T{ LH 10 40 70 40 T-LN -> 61 -1 }T
T{ LV 40 10 40 70 T-LN -> 61 -1 }T
T{ LB 70 40 10 40 T-LN 40 70 40 10 T-LN -> 61 -1 61 -1 }T
T{ H1 T-WIPE 10 20 5 HLINE 10 20 T-ON? 14 20 T-ON?
  15 20 T-ON? F 20 T-ON? T-N -> -1 -1 0 0 5 }T
T{ H2 T-WIPE 10 20 0 HLINE 10 20 -1 HLINE T-N
  10 20 1 HLINE T-N -> 0 1 }T
T{ V1 T-WIPE 10 20 5 VLINE 10 20 T-ON? 10 24 T-ON?
  10 25 T-ON? 10 1F T-ON? T-N -> -1 -1 0 0 5 }T
T{ V2 T-WIPE 10 20 0 VLINE 10 20 -1 VLINE T-N
  10 20 1 VLINE T-N -> 0 1 }T
T{ R1 T-WIPE 10 20 5 3 RECT 10 20 T-ON? 14 20 T-ON? AND
  10 22 T-ON? AND 14 22 T-ON? AND 11 21 T-ON? T-N
  -> -1 0 C }T
T{ R2 T-WIPE 10 20 1 1 RECT T-N 10 20 2 2 RECT T-N
  -> 1 4 }T
T{ R3 T-WIPE 10 20 0 3 RECT 10 20 5 0 RECT
  10 20 -1 3 RECT 10 20 5 -1 RECT T-N -> 0 }T
T{ F1 T-WIPE 10 20 5 3 FILL-RECT 10 20 T-ON?
  14 20 T-ON? AND 10 22 T-ON? AND 14 22 T-ON? AND
  11 21 T-ON? 15 20 T-ON? T-N -> -1 -1 0 F }T
T{ F2 T-WIPE 10 20 0 3 FILL-RECT 10 20 5 0 FILL-RECT
  10 20 -1 3 FILL-RECT 10 20 5 -1 FILL-RECT T-N -> 0 }T
T{ C1 T-WIPE 40 40 -1 CIRCLE T-N 40 40 0 CIRCLE
  40 40 T-ON? T-N -> 0 -1 1 }T
T{ C2 T-WIPE 40 40 10 CIRCLE 50 40 T-ON? 30 40 T-ON? AND
  40 50 T-ON? AND 40 30 T-ON? AND 40 40 T-ON?
  40 40 10 T-SYM T-N -> -1 0 -1 5C }T
T{ N1 T-PTS PT-NEXT PT@ T-PTS PT-NEXT PT-NEXT T-PTS -
  -> 30 10 10 }T
T{ Y0 T-WIPE 7 8 MOVE-TO T-PTS 0 POLYLINE
  T-PTS -1 POLYLINE T-N T-PEN -> 0 7 8 }T
T{ Y1 T-WIPE T-PTS 1 POLYLINE 10 10 T-ON? T-N T-PEN
  -> -1 1 10 10 }T
T{ Y2 T-WIPE 7 8 MOVE-TO T-PTS 2 POLYLINE
  10 10 30 10 T-WALK T-N T-PEN -> -1 21 30 10 }T
T{ Y5 T-WIPE T-PTS 5 POLYLINE 10 10 T-ON? 30 10 T-ON? AND
  30 20 T-ON? AND 10 20 T-ON? AND 11 11 T-ON? T-N T-PEN
  -> -1 0 60 10 10 }T
T{ M1 T-WIPE 10 10 MOVE-TO 30 28 LINE-TO
  10 10 30 28 T-WALK T-N T-PEN -> -1 21 30 28 }T
T{ G1 T-WIPE 10 10 MOVE-TO 30 10 LINE-TO 20 28 LINE-TO
  10 10 LINE-TO 10 10 T-ON? 30 10 T-ON? AND
  20 28 T-ON? AND 20 10 T-ON? AND 20 18 T-ON? T-N T-PEN
  -> -1 0 50 10 10 }T
T{ A1 T-WIPE T-ALL -> 0 }T
T{ O1 T-FAR T-ALL FB-W FB-H MIN = 0 0 T-ON?
  -> -1 -1 -1 -1 }T
T{ O2 0 GFX-CLEAR -10 5 -1 5 LINE
  FB-W 5 FB-W 10 + 5 LINE 5 -10 5 -1 LINE
  5 FB-H 5 FB-H 10 + LINE T-ALL -> 0 }T
T{ K1 -64 -64 1388 1388 T-CNT SWAP FB-W FB-H MIN =
  -> 0 -1 }T
T{ K2 1388 -64 1770 1388 T-CNT -100 10 10 -100 T-CNT
  -> 0 0 0 0 }T
T{ K3 10 10 30 18 T-CNT -1000 5 1000 5 T-CNT DROP FB-W =
  7 1000 7 -1000 T-CNT DROP FB-H = -> 21 0 -1 -1 }T
T{ K4 -9 1 3 -1 0 0 0 0 T-CLN -> 1 -1 }T
T{ K5 -30 20 50 47 T-CNT 30 -40 47 60 T-CNT
  -33 41 52 -17 T-CNT -> 51 0 61 0 30 0 }T
T{ KL -30 20 50 47 0 2F 50 47 T-CLN -> 51 -1 }T
T{ KT 30 -40 47 60 39 0 47 60 T-CLN -> 61 -1 }T
T{ KC -25 -13 60 33 0 0 60 33 T-CLN -> 61 -1 }T
T{ KF -1000 -7F3 60 30 0 0 60 30 T-CLN -> 61 -1 }T
T{ KO 50 47 -30 20 50 47 0 2F T-CLN
  47 60 30 -40 47 60 39 0 T-CLN -> 51 -1 61 -1 }T
T{ KB -20 30 30 -20 0 10 10 0 T-CLN
  -33 41 52 -17 0 1F 2F 0 T-CLN -> 11 -1 30 -1 }T
T{ KM T-WIPE -100 10 10 -100 LINE T-N -> 0 }T
T{ KH T-WIPE -BFFFFD0 8000020 C000030 -7FFFFE0 LINE
  0 40 T-ON? 60 0 T-ON? AND 31 1F T-ON? AND 31 20 T-ON?
  T-N -BFFFFD0 8000020 C000030 -7FFFFE0 T-CNT T-WIPE
  8000020 -BFFFFD0 -7FFFFE0 C000030 LINE
  40 0 T-ON? 0 60 T-ON? AND 1F 31 T-ON? AND 20 31 T-ON?
  T-N -> -1 0 61 61 0 -1 0 61 }T
T{ KR T-BR B0 20 T-R 30 47 T-R 7F 2F T-R 30 47 T-R T-CLN
  30 47 T-R B0 20 T-R 30 47 T-R 7F 2F T-R T-CLN
  -> 50 -1 50 -1 }T
T{ KD 30 C0 T-R 47 20 T-R 39 7F T-R 47 20 T-R T-CLN
  47 20 T-R 30 C0 T-R 47 20 T-R 39 7F T-R T-CLN
  -> 60 -1 60 -1 }T
T{ KE 50 A0 T-R A0 50 T-R 71 7F T-R 7F 71 T-R T-CLN
  T-WIPE 60 180 T-R 180 60 T-R LINE T-N T-WIPE T-TL
  -> F -1 0 }T
T{ KS 0 T-FAN -1 T-FAN -> 60D -1 60D -1 }T
T{ W1 10 10 30 18 T-BAD -30 20 50 47 T-BAD -> 21 51 }T
T{ U1 -20000000 20 30 20 T-CNT 20 30 20 -20000000 T-CNT
  30 20 20000000 20 T-CNT DROP FB-W 30 - =
  -> 31 0 31 0 -1 }T
T{ U2 -20000001 20 30 20 T-CNT 30 20 -20000001 20 T-CNT
  20 -20000001 20 30 T-CNT 20 30 20 -20000001 T-CNT
  -> 0 0 0 0 0 0 0 0 }T
T{ U3 20000001 20 30 20 T-CNT 30 20 20000001 20 T-CNT
  20 20000001 20 30 T-CNT 20 30 20 20000001 T-CNT
  -> 0 0 0 0 0 0 0 0 }T
T{ X1 T-WIPE 10 10 MOVE-TO 30 28 LINE-TO 50 10 LINE-TO
  CLOSE-PATH 50 10 10 10 T-WALK T-N T-PEN
  -> -1 80 10 10 }T
T{ X2 T-WIPE 10 10 MOVE-TO 30 10 LINE-TO CLOSE-PATH
  40 40 LINE-TO CLOSE-PATH 40 40 10 10 T-WALK T-PEN
  -> -1 10 10 }T
T{ X3 T-WIPE T-PTS 4 POLYLINE CLOSE-PATH 10 18 T-ON?
  T-N T-PEN -> -1 60 10 10 }T
T{ T1 T-WIPE T-SH DRAW-SHAPE 10 18 T-ON? T-N T-PEN
  -> 0 51 10 20 }T
T{ T2 T-WIPE T-SH DRAW-CLOSED 10 18 T-ON? T-N T-PEN
  -> -1 60 10 10 }T
T{ T3 T-WIPE 7 8 MOVE-TO T-S0 DRAW-SHAPE T-SM DRAW-SHAPE
  T-S0 DRAW-CLOSED T-SM DRAW-CLOSED T-N T-PEN
  -> 0 7 8 }T
T{ T4 T-WIPE T-S1 DRAW-CLOSED 22 33 T-ON? T-N
  T-S1 DRAW-SHAPE T-N T-PEN -> -1 1 1 22 33 }T
DEFINES
T{ D1 CLEAR-SHAPES SHAPE: T-SA 1 T-L+ ;SHAPE SH-N @
  SHAPE: T-SB 2 T-L+ ;SHAPE SH-N @ T-RD T-RD
  -> 1 2 12 12 }T
DEFINES
T{ D2 SHAPE: T-SA 3 T-L+ ;SHAPE SH-N @ T-RD
  -> 2 32 }T
DEFINES
T{ D3 SHAPE: T-SD 10 10 PLOT 12 10 PLOT ;SHAPE
  T-WIPE REDRAW T-N 10 10 T-ON? SH-N @ -> 2 -1 3 }T
T{ D4 CLEAR-SHAPES SH-N @ T-WIPE T-RD T-N -> 0 0 0 }T
T{ D5 SH-MAX T-FILL SH-N @ SH-MAX = T-END @ 1 T-FILL
  T-END @ = SH-N @ SH-MAX = -> -1 -1 -1 }T
DEFINES
T{ D6 SHAPE: T-SE 4 T-L+ ;SHAPE SH-N @ SH-MAX =
  T-RD T-SE T-LOG @ CLEAR-SHAPES SH-N @ -> -1 0 4 0 }T
T{ D7 SH-MAX T-FILL CLEAR-SHAPES T-CELLS -> 0 }T
0 ,
MARKER T-MK
SHAPE: T-SG 1 T-L+ ;SHAPE
CLEAR-SHAPES
T-MK
T{ M2 T-HAS T-SG T-HAS T-MK SH-N @ -> 0 0 0 }T
DEFINES
T{ D8 SHAPE: T-SA 5 T-L+ ;SHAPE SH-OLD @ SH-N @
  CLEAR-SHAPES -> 0 1 }T
T{ E1 T-BND ' T-FR 2 FRAMES-N T-UNB
  T-BND ' T-FR FRAME T-UNB -> 123123 123 }T
T{ E2 T-BND ' T-FR 0 FRAMES-N ' T-FR -1 FRAMES-N T-UNB
  -> 0 }T
T{ E3 T-BND ' T-FK 5 FRAMES-N KB-RING-COUNT @ T-UNB
  T-BND ' T-FK FRAMES KB-RING-COUNT @ T-UNB
  -> 1 123123 1 123123 }T
T{ E4 T-BND 1 KB-RING-COUNT ! ' T-FR FRAMES
  ' T-FR 3 FRAMES-N KB-RING-COUNT @ T-UNB -> 1 0 }T
T{ Z1 T-WIPE T-ALL -> 0 }T
T{ E5 9 9 PLOT ' T-DOT 1 FRAMES-N 9 9 T-ON? 5 3 T-ON?
  5 3 T-FB@ 0 GFX-CLEAR GFX-PRESENT 5 3 T-FB@
  -> 0 -1 FF8040 0 }T
T{ G2 10 20 50 37 LINE GFB-DIRTY GFX-PRESENT
  -30 20 50 47 LINE GFB-DIRTY 0 GFX-CLEAR GFX-PRESENT
  GFB-DIRTY -> 10 20 41 18 0 2F 51 19 0 0 0 0 }T
T{ P2 T-PT2
  0 PRESENT-TIMES -1 PRESENT-TIMES GFB-DIRTY DRAW-COLOR @
  -> -1 0 0 0 0 0 0 0 0 0 FF8040 }T
T{ TP 0 GFX-CLEAR GFX-PRESENT TEST-PATTERN GFB-DIRTY
  64 64 T-ON? B4 82 T-ON? AND 14 46 T-ON? AND
  DC 14 T-ON? AND 17B B3 T-ON? AND 168 64 T-ON? AND
  12C 28 T-ON? AND 1A4 B4 T-ON? AND 1F4 14 T-ON? AND
  1F4 B4 T-ON? AND 12C 64 T-ON? 0 GFX-CLEAR GFX-PRESENT
  -> 14 14 231 A1 -1 0 }T
T-CON @ FB-CON-SHOW
END-SUITE
ONLY FORTH DEFINITIONS
DECIMAL
