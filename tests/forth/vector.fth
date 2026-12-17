\ vector.fth - the drawing words, vocabulary VECTOR, on
\ PRELOAD: GFX
\ PRELOAD: VECTOR
\ the pixel contract: SGN COLOR! PLOT LINE HLINE VLINE
\ RECT FILL-RECT CIRCLE MOVE-TO LINE-TO PT@ PT-NEXT
\ POLYLINE. A BIOS `vbe` boot (the launcher's --vbe), the
\ contract bound to GFX-FB; every pixel is read back from
\ the back-buffer, nothing is presented. Cases draw in the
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
\ All values hex.
ONLY FORTH DEFINITIONS ALSO GFX ALSO VECTOR HEX
SUITE VECTOR
: T-A ( x y -- addr ) FB-W * + 4 * GFB-BUF @ + ;
: T-ON? ( x y -- f ) T-A @ FF8040 = ;
: T-WIPE ( -- ) 80 0 DO 0 I T-A 0 OVER !
  DUP 4 + 1FC CMOVE LOOP ;
: T-ROW ( y -- n ) 0 80 0 DO OVER I SWAP T-A @
  IF 1+ THEN LOOP SWAP DROP ;
: T-N ( -- n ) 0 80 0 DO I T-ROW + LOOP ;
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
: T-WALK ( x0 y0 x1 y1 -- f ) W-Y1 ! W-X1 ! W-Y ! W-X !
  W-X @ W-X0 ! W-Y @ W-Y0 !
  W-X1 @ W-X @ - W-DX ! W-Y1 @ W-Y @ - W-DY !
  W-X @ W-Y @ T-ON? 0= IF 0 EXIT THEN
  W-DX @ ABS W-DY @ ABS MAX
  BEGIN DUP WHILE W-GO 0= IF DROP 0 EXIT THEN 1- REPEAT
  DROP W-X @ W-X1 @ = W-Y @ W-Y1 @ = AND ;
: T-LN ( x0 y0 x1 y1 -- n f ) T-WIPE 2OVER 2OVER LINE
  T-WALK T-N SWAP ;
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
END-SUITE
ONLY FORTH DEFINITIONS
DECIMAL
