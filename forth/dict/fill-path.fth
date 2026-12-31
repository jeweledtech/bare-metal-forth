\ ============================================
\ CATALOG: FILL-PATH
\ CATEGORY: video
\ PLATFORM: x86
\ SOURCE: hand-written
\ CONFIDENCE: medium
\ ============================================
\ Shapes with smooth edges: a path of lines and curves,
\ filled, or drawn as a line of any width, into a picture in
\ memory. Letters are such shapes too.
\   FP-MEM ( a n -- )  memory to work in, 200000 bytes or
\     more
\   FP-ON ( a w h -- )  the picture to draw in: h rows of w
\     cells, 00RRGGBB. Nothing is cut away yet
\   P0  P-MOVE ( x y -- )  P-LINE ( x y -- )  P-CLOSE
\   P-CURVE ( x1 y1 x2 y2 x3 y3 -- )  P-QUAD ( x1 y1 x2 y2 -- )
\     make the path. x y are in 256ths of a dot, y goes down
\   P-FILL ( f -- )  fills it with FP-C; f true: what is
\     inside twice is outside (even-odd)
\   P-STROKE ( w -- )  draws along it, w wide in 256ths
\ Also: FP-O how solid, 0 to 256; FP-X0 to FP-Y1 the box that
\ may be drawn in; FP-M a map of a byte a dot, FF where it
\ may be; FP-TX what gives the colours where it is not one.
VOCABULARY FILL-PATH
FILL-PATH DEFINITIONS
DECIMAL
\ ---- The picture ----
VARIABLE FP-A  VARIABLE FP-W  VARIABLE FP-H
VARIABLE FP-X0  VARIABLE FP-Y0  VARIABLE FP-X1  VARIABLE FP-Y1
VARIABLE FP-C  VARIABLE FP-O  VARIABLE FP-M  VARIABLE FP-TX
\ FP-TX ( x y -- ) true: it is run at a row's first dot, then
\ FP-TN ( -- rgb ) for each dot; FP-TA how solid that dot is
VARIABLE FP-TN  VARIABLE FP-TA
\ ---- Numbers ----
\ */: the product may be longer than a cell, not the answer
: */ ( a b c -- a*b/c ) 2DUP XOR 3 PICK XOR >R
  ABS >R ABS SWAP ABS UM* R>
  2DUP < 0= IF 2DROP DROP 1073741824 ELSE UM/MOD NIP THEN
  R> 0< IF NEGATE THEN ;
\ x times y, where y is held times 16384
: 14* ( x y -- z ) 2DUP XOR >R ABS SWAP ABS UM*
  18 LSHIFT SWAP 14 RSHIFT OR R> 0< IF NEGATE THEN ;
\ n / 64, down
: 64/ ( n -- n ) 1073741824 + 6 RSHIFT 16777216 - ;
: BETWEEN ( n lo hi -- n ) ROT MIN MAX ;
: ISQRT ( n -- r ) DUP 2 < IF EXIT THEN
  DUP 1 BEGIN 2DUP > WHILE 2* SWAP 2/ SWAP REPEAT NIP
  6 0 DO 2DUP / + 2/ LOOP NIP ;
\ ---- Memory ----
\ HD: for each quarter row its edges; RW: the row being made;
\ AL: the edges that cross it now; PT: the path; ED: edges
4096 CONSTANT H-MAX  4096 CONSTANT AL-MAX
VARIABLE HD  VARIABLE RW  VARIABLE AL  VARIABLE PT  VARIABLE ED
VARIABLE PT-MAX  VARIABLE ED-MAX  VARIABLE PT-N  VARIABLE ED-N
VARIABLE FP-BAD
: P0 ( -- ) 0 PT-N ! ;
: FP-MEM ( a n -- ) OVER HD !
  SWAP H-MAX 16 * + DUP RW ! H-MAX 2+ CELLS + DUP AL !
  AL-MAX CELLS + DUP PT !  HD @ - - 3 /
  DUP 12 / PT-MAX !  DUP 2* 20 / ED-MAX !  PT @ + ED !
  HD @ H-MAX 16 * ERASE RW @ H-MAX 2+ CELLS ERASE
  P0 0 ED-N ! 0 FP-BAD ! ;
: FP-ON ( a w h -- ) H-MAX MIN DUP FP-H ! FP-Y1 !
  H-MAX MIN DUP FP-W ! FP-X1 ! FP-A !
  0 FP-X0 ! 0 FP-Y0 ! 0 FP-C ! 256 FP-O ! 0 FP-M ! 0 FP-TX !
  256 FP-TA ! ;
\ ---- The path ----
\ Each point is x, y and what it is: 1 begins a part, 2
\ begins one that closes, 0 goes on.
VARIABLE PX  VARIABLE PY  VARIABLE PS  0 PS !
\ far outside the picture one place is as good as another
2097151 CONSTANT FAR
: PT+ ( x y k -- ) PT-N @ PT-MAX @ < 0= IF 1 FP-BAD ! 2DROP
    DROP
    EXIT THEN PT-N @ 12 * PT @ + >R R@ 8 + !
  DUP PY ! FAR NEGATE FAR BETWEEN R@ 4+ !
  DUP PX ! FAR NEGATE FAR BETWEEN R> ! 1 PT-N +! ;
: P-MOVE ( x y -- ) PT-N @ PS ! 1 PT+ ;
: P-LINE ( x y -- ) PT-N @ 0= IF P-MOVE EXIT THEN 0 PT+ ;
: P-CLOSE ( -- ) PT-N @ IF PS @ 12 * PT @ + DUP 8 + 2 SWAP !
  DUP @ PX ! 4+ @ PY ! THEN ;
\ A curve is cut into lines: more of them the more it bends.
CREATE CV 32 ALLOT  VARIABLE CU-I  VARIABLE CU-N
: LERP ( a b -- c ) OVER - CU-I @ * CU-N @ / + ;
: CU-AX ( a -- p ) >R R@ @ R@ 8 + @ LERP
  R@ 8 + @ R@ 16 + @ LERP  R@ 16 + @ R> 24 + @ LERP
  OVER SWAP LERP >R LERP R> LERP ;
: BEND ( a -- n ) >R R@ @ R@ 8 + @ 2* - R@ 16 + @ + ABS
  R@ 8 + @ R@ 16 + @ 2* - R> 24 + @ + ABS MAX ;
: P-CURVE ( x1 y1 x2 y2 x3 y3 -- )
  CV 28 + ! CV 24 + ! CV 20 + ! CV 16 + ! CV 12 + ! CV 8 + !
  PX @ CV ! PY @ CV 4+ !
  CV BEND CV 4+ BEND MAX 48 / ISQRT 1+ 64 MIN DUP CU-N !
  DUP 1 > IF 1 DO I CU-I ! CV CU-AX CV 4+ CU-AX P-LINE LOOP
  ELSE DROP THEN CV 24 + @ CV 28 + @ P-LINE ;
VARIABLE QX  VARIABLE QY
\ a bend with one handle is one with two, each 2/3 of the way
: 2/3> ( p q -- r ) OVER - 2* 3 / + ;
: P-QUAD ( x1 y1 x2 y2 -- ) 2SWAP QY ! QX !
  PX @ QX @ 2/3>  PY @ QY @ 2/3>  2SWAP
  OVER QX @ 2/3>  OVER QY @ 2/3>  2SWAP P-CURVE ;
\ ---- Edges ----
\ Each row is looked at four times, at 32, 96, 160 and 224
\ 256ths. An edge: the next of its row, how many looks, x
\ (in 65536ths) at the first, what x changes by, up or down.
VARIABLE E-X0  VARIABLE E-Y0  VARIABLE E-X1  VARIABLE E-Y1
VARIABLE E-D  VARIABLE E-K  VARIABLE K-LO  VARIABLE K-HI
: E-XAT ( k -- x ) 64 * 32 + E-Y0 @ -
  E-X1 @ E-X0 @ - 128 * SWAP E-Y1 @ E-Y0 @ - */ 2*
  E-X0 @ 256 * + ;
: EDGE ( x0 y0 x1 y1 -- ) 1 E-D ! 2 PICK OVER > IF 2SWAP
    -1 E-D ! THEN E-Y1 ! E-X1 ! E-Y0 ! E-X0 !
  E-Y0 @ 31 + 64/ FP-Y0 @ 4 * MAX DUP E-K !
  E-Y1 @ 31 + 64/ FP-Y1 @ 4 * MIN ( k0 k1 )
  2DUP < 0= IF 2DROP EXIT THEN
  ED-N @ ED-MAX @ < 0= IF 1 FP-BAD ! 2DROP EXIT THEN
  DUP K-HI @ MAX K-HI !  OVER K-LO @ MIN K-LO !
  OVER - ED-N @ 20 * ED @ + >R 1 ED-N +!
  R@ 4+ !  E-XAT DUP R@ 8 + !
  R@ 4+ @ 1 > IF E-K @ 1+ E-XAT SWAP - ELSE DROP 0 THEN
  R@ 12 + ! E-D @ R@ 16 + !
  E-K @ CELLS HD @ + DUP @ R@ ! R> SWAP ! ;
\ ---- A row ----
\ RW holds at each dot how much the cover changes there: 256
\ from none to full. So a wide shape costs no more to note
\ than a narrow one.
VARIABLE R-LO  VARIABLE R-HI
: X-CUT ( x -- x ) FP-X0 @ 16 LSHIFT FP-X1 @ 16 LSHIFT
  BETWEEN ;
: COVER ( x s -- ) SWAP X-CUT 10 RSHIFT
  DUP 6 RSHIFT DUP R-LO @ MIN R-LO ! DUP R-HI @ MAX R-HI !
  CELLS RW @ + SWAP 63 AND 2 PICK * ( s a s*f )
  ROT 64 * OVER - ROT TUCK +! 4+ +! ;
\ -- the colours laid on
: MIX ( new old c -- rgb ) >R
  2DUP 16711935 AND 256 R@ - * SWAP 16711935 AND R@ * +
  8 RSHIFT 16711935 AND -ROT
  65280 AND 256 R@ - * SWAP 65280 AND R> * +
  8 RSHIFT 65280 AND OR ;
\ n cells of c: each copy is twice as long as the last
: CELLS! ( c a n -- ) >R TUCK ! 1 BEGIN DUP R@ < WHILE
    2DUP CELLS OVER +
    R@ 3 PICK - 3 PICK MIN CELLS CMOVE 2*
  REPEAT 2DROP R> DROP ;
VARIABLE M-A  VARIABLE D-A  VARIABLE R-Y
\ MAPPED: cover c at dot x, less where the map says so
: MAPPED ( x c -- c ) M-A @ IF SWAP M-A @ + C@ DUP 7 RSHIFT +
  * 8 RSHIFT ELSE NIP THEN ;
\ PLAIN: how many dots from x on have the same cover
: PLAIN ( x -- n ) 1+ DUP BEGIN DUP R-HI @ < IF
    DUP CELLS RW @ + @ 0= ELSE 0 THEN WHILE 1+ REPEAT
  SWAP - 1+ ;
\ INK: the row's dots from R-LO up to R-HI, cover c in all
VARIABLE R-C
: INK1 ( x -- ) DUP R-C @ MAPPED FP-O @ * 8 RSHIFT
  FP-TX @ IF FP-TN @ EXECUTE SWAP FP-TA @ * 8 RSHIFT ELSE
    FP-C @ SWAP THEN ( x rgb c )
  DUP 0= IF 2DROP DROP EXIT THEN
  ROT CELLS D-A @ + >R
  DUP 255 > IF DROP ELSE R@ @ SWAP MIX THEN R> ! ;
: SOLID? ( -- f ) M-A @ FP-TX @ OR 0= FP-O @ 256
    = AND ;
: INK ( -- ) R-Y @ FP-W @ * CELLS FP-A @ + D-A !
  FP-TX @ IF R-LO @ R-Y @ FP-TX @ EXECUTE THEN
  R-LO @ BEGIN DUP R-HI @ < WHILE
    DUP CELLS RW @ + DUP @ R-C +! 0 SWAP !
    R-C @ 255 > SOLID? AND IF DUP PLAIN
      FP-C @ 2 PICK CELLS D-A @ + 2 PICK CELLS! + ELSE
    R-C @ FP-TX @ OR IF DUP INK1 1+ ELSE DUP PLAIN + THEN THEN
  REPEAT DROP ;
\ MASK: the row of a new map, less where the old one said so
VARIABLE N-M
: MASK ( -- ) R-LO @ BEGIN DUP R-HI @ < WHILE
    DUP CELLS RW @ + DUP @ R-C +! 0 SWAP !
    DUP R-C @ MAPPED 255 MIN OVER R-Y @ FP-W @ * + N-M @ + C!
    1+ REPEAT DROP ;
VARIABLE ROW-XT  ' INK ROW-XT !
: ROW ( y -- ) DUP R-Y ! FP-W @ * FP-M @ ?DUP IF + ELSE
    DROP 0 THEN M-A !  0 R-C !
  R-HI @ 1+ FP-X1 @ MIN R-HI !
  R-LO @ R-HI @ < IF ROW-XT @ EXECUTE THEN
  \ what the last edge left at or past the box
  0 RW @ R-HI @ CELLS + ! 0 RW @ FP-X1 @ CELLS + 2DUP ! 4+ !
  2147483647 R-LO ! 0 R-HI ! ;
\ ---- Filling ----
VARIABLE AL-N  VARIABLE RULE  VARIABLE WN
: E@ ( i -- e ) CELLS AL @ + @ ;
: AL+ ( e -- ) AL-N @ AL-MAX < IF AL-N @ CELLS AL @ + !
  1 AL-N +! ELSE DROP 1 FP-BAD ! THEN ;
\ the edges that begin at look k join; the others stay in
\ order, or nearly, so sorting them is quick
: JOIN ( k -- ) CELLS HD @ + DUP @ 0 ROT ! BEGIN DUP WHILE
    DUP AL+ @ REPEAT DROP ;
: SINK ( i -- ) DUP E@ SWAP BEGIN DUP IF DUP 1- E@ 8 + @
    2 PICK 8 + @ > ELSE 0 THEN WHILE
    DUP 1- E@ OVER CELLS AL @ + ! 1- REPEAT
  CELLS AL @ + ! ;
: IN? ( w -- f ) RULE @ IF 1 AND THEN 0<> ;
\ LOOK: the shape is between where it is entered and left
: LOOK ( -- ) 0 WN ! AL-N @ 0 DO I E@ >R
    WN @ IN? WN @ R@ 16 + @ + DUP WN ! IN? ( old new )
    2DUP = IF 2DROP ELSE NIP IF 1 ELSE -1 THEN
      R@ 8 + @ SWAP COVER THEN R> DROP LOOP ;
\ STEP: each edge to the next look; those at their end go
: STEP ( -- ) 0 AL-N @ 0 DO I E@ DUP 4+ DUP @ 1- DUP ROT ! IF
    DUP 12 + @ OVER 8 + +! OVER CELLS AL @ + ! 1+ ELSE
    DROP THEN LOOP AL-N ! ;
: K0 ( -- ) 1073741824 K-LO ! 0 K-HI ! 0 ED-N ! ;
: EDGES> ( f -- ) RULE ! 0 AL-N ! 2147483647 R-LO ! 0 R-HI !
  K-LO @ K-HI @ < IF K-HI @ K-LO @ DO I JOIN
      AL-N @ IF AL-N @ 1 > IF AL-N @ 1 DO I SINK LOOP THEN
        LOOK STEP THEN
      I 3 AND 3 = I 1+ K-HI @ = OR IF I 2 RSHIFT ROW THEN
    LOOP THEN K0 ;
: PT@ ( i -- x y ) 12 * PT @ + DUP @ SWAP 4+ @ ;
: PTK ( i -- k ) 12 * PT @ + 8 + @ ;
\ PART: the part that begins at i ends before j
: PART ( i -- j ) 1+ BEGIN DUP PT-N @ < IF DUP PTK 0= ELSE 0
    THEN WHILE 1+ REPEAT ;
: P-FILL ( f -- ) K0 0 BEGIN DUP PT-N @ < WHILE
    DUP PART 2DUP 1- PT@ ROT PT@ EDGE
    2DUP 1- < IF 2DUP 1- SWAP DO I PT@ I 1+ PT@ EDGE LOOP THEN
    NIP REPEAT DROP EDGES> ;
\ P-MAP: the path as a map at a, a byte a dot, of all that is
\ inside it and inside the box and the map there were
: P-MAP ( f a -- ) N-M ! ['] MASK ROW-XT ! P-FILL
  ['] INK ROW-XT ! ;
\ ---- Lines with a width ----
\ Each piece of the path becomes a box, all turned the same
\ way round; a corner gets its wedge.
VARIABLE HW  VARIABLE NX  VARIABLE NY  VARIABLE OX  VARIABLE OY
\ FP-MI: a corner's point may be so many widths long, times
\ itself; 0 none. FP-CAP: ends go on for half a width
VARIABLE FP-MI  100 FP-MI !  VARIABLE FP-CAP  0 FP-CAP !
VARIABLE SX0  VARIABLE SY0  VARIABLE SX1  VARIABLE SY1
\ NORM: across the piece, half a width long
: NORM ( -- f ) SX1 @ SX0 @ - SY1 @ SY0 @ -
  2DUP OR 0= IF 2DROP 0 EXIT THEN
  BEGIN 2DUP ABS SWAP ABS MAX 32767 > WHILE 2/ SWAP 2/ SWAP
    REPEAT
  BEGIN 2DUP ABS SWAP ABS MAX 8192 < WHILE 2* SWAP 2* SWAP
    REPEAT
  2DUP DUP * SWAP DUP * + ISQRT >R
  HW @ R@ */ NEGATE NX ! HW @ R> */ NY ! -1 ;
: BOX ( -- ) SX0 @ NX @ + SY0 @ NY @ + SX1 @ NX @ + SY1 @
    NY @ +
  2SWAP 2OVER EDGE
  SX1 @ NX @ - SY1 @ NY @ - 2SWAP 2OVER EDGE
  SX0 @ NX @ - SY0 @ NY @ - 2SWAP 2OVER EDGE
  SX0 @ NX @ + SY0 @ NY @ + EDGE ;
\ WEDGE: at the corner SX0 SY0, from OX OY to NX NY, on the
\ outer side
VARIABLE WX  VARIABLE WY  VARIABLE WZ
: W-TO ( x y -- ) WX @ WY @ 3 PICK 3 PICK EDGE WY ! WX ! ;
: OUT ( x y -- x y ) WZ @ * SY0 @ + SWAP WZ @ * SX0 @ + SWAP ;
: WEDGE ( -- ) HW @ 128 < IF EXIT THEN
  OX @ NY @ * OY @ NX @ * - DUP 0= IF DROP EXIT THEN
  0> IF -1 ELSE 1 THEN WZ !
  SX0 @ WX ! SY0 @ WY !
  WZ @ 0> IF OX @ OY @ ELSE NX @ NY @ THEN OUT W-TO
  \ how far the point is: 16384 times 1 + the turn's cosine
  HW @ DUP * DUP OX @ NX @ * OY @ NY @ * + + 16384 ROT */
  DUP FP-MI @ * 32768 < OVER 1 < OR IF DROP ELSE
    >R OX @ NX @ + 16384 R@ */ OY @ NY @ + 16384 R> */
    OUT W-TO THEN
  WZ @ 0> IF NX @ NY @ ELSE OX @ OY @ THEN OUT W-TO
  SX0 @ SY0 @ W-TO ;
VARIABLE CAP0  VARIABLE CAP1  VARIABLE FRESH
: LONGER ( -- ) CAP0 @ IF NY @ NEGATE SX0 +! NX @ SY0 +! THEN
  CAP1 @ IF NY @ SX1 +! NX @ NEGATE SY1 +! THEN ;
\ PIECE: one straight piece, with the corner before it
: PIECE ( x0 y0 x1 y1 -- ) SY1 ! SX1 ! SY0 ! SX0 !
  NX @ OX ! NY @ OY ! NORM IF
    FRESH @ 0= IF WEDGE THEN 0 FRESH ! LONGER BOX THEN ;
\ -- broken lines: FP-DN lengths at FP-D, FP-DP into them
CREATE FP-D 64 ALLOT  VARIABLE FP-DN  0 FP-DN !
VARIABLE FP-DP  0 FP-DP !
VARIABLE DH-I  VARIABLE DH-L
: DH@ ( -- n ) DH-I @ FP-DN @ MOD CELLS FP-D + @ 16 MAX ;
: DH0 ( -- ) 0 DH-I ! FP-DP @ 0 MAX 1048575 AND BEGIN
    DUP DH@ < 0= WHILE DH@ - 1 DH-I +! REPEAT
  DH@ SWAP - DH-L ! ;
VARIABLE DX0  VARIABLE DY0  VARIABLE DX1  VARIABLE DY1
VARIABLE DLEN  VARIABLE DAT
: D-AT ( n -- x y ) DUP DX1 @ DX0 @ - DLEN @ */ DX0 @ +
  SWAP DY1 @ DY0 @ - DLEN @ */ DY0 @ + ;
: D-8 ( n -- n ) 2/ 2/ 2/ -32000 32000 BETWEEN ;
: D-LEN ( -- n ) DX1 @ DX0 @ - D-8 DUP * DY1 @ DY0 @ - D-8
    DUP *
  + ISQRT 8 * ;
: BROKEN ( x0 y0 x1 y1 -- ) DY1 ! DX1 ! DY0 ! DX0 !
  D-LEN DUP DLEN ! 1 < IF EXIT THEN 0 DAT !
  BEGIN DAT @ DLEN @ < WHILE
    DAT @ DH-L @ + DLEN @ MIN ( to )
    DH-I @ 1 AND 0= IF DAT @ D-AT 2 PICK D-AT 1 FRESH !
      PIECE THEN
    DUP DAT @ - NEGATE DH-L +! DAT !
    DH-L @ 1 < IF 1 DH-I +! DH@ DH-L ! THEN
  REPEAT ;
: PC ( x0 y0 x1 y1 -- ) FP-DN @ IF BROKEN ELSE PIECE THEN ;
\ S-PART: the part from i up to j
VARIABLE SP-O
: S-PART ( i j -- ) OVER PTK 2 = 0= FP-CAP @ AND SP-O !
  1 FRESH ! 0 CAP0 ! 0 CAP1 !
  FP-DN @ IF DH0 FP-CAP @ DUP CAP0 ! CAP1 ! THEN
  2DUP 1- < IF 2DUP 1- SWAP DO
      FP-DN @ 0= IF OVER I = SP-O @ AND CAP0 !
        DUP 2 - I = SP-O @ AND CAP1 ! THEN
      I PT@ I 1+ PT@ PC LOOP THEN
  OVER PTK 2 = IF 2DUP 1- PT@ ROT PT@ PC
    FP-DN @ 0= IF OVER 1+ OVER < IF
      OVER PT@ 3 PICK 1+ PT@ PIECE THEN THEN
  THEN 2DROP ;
\ one dot wide at least, or it would be hard to see
: P-STROKE ( w -- ) 256 80000 BETWEEN 2/ HW ! K0 0 NX ! 0 NY !
  0 BEGIN DUP PT-N @ < WHILE DUP PART 2DUP S-PART NIP REPEAT
  DROP 0 EDGES> ;
ONLY FORTH DEFINITIONS
