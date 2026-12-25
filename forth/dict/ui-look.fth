\ ============================================
\ CATALOG: UI-LOOK
\ CATEGORY: gui
\ PLATFORM: x86
\ SOURCE: hand-written
\ CONFIDENCE: medium
\ REQUIRES: UI-CORE ( LOOK-XT )
\ REQUIRES: UI-EVENTS ( FOCUS-IDX )
\ REQUIRES: DIALOG ( DL-OPEN )
\ REQUIRES: PS2-MOUSE ( MOUSE-XMAX )
\ REQUIRES: MOUSE-UI ( PTR-COL )
\ REQUIRES: GFX ( GFX-FILL )
\ ============================================
\
\ The graphics look of the shared screen
\ parts: the same widget table, drawn in
\ pixels. LOOK-ON ( -- f ) binds it when
\ there is a 32-bpp screen that GFX-FB
\ can hold and the font UIF1 is in the
\ catalog and sums right; else 0, nothing
\ is said and the text look stays.
\ LOOK-OFF ( -- ) gives the text look back.
\ LOOK-ON reads the font's blocks the
\ first time: call it from a word, not
\ from block text, or LOOK-FONT first.
\ The font is a URF1 set of 12 faces,
\ named by number (forth/ui-font/).
VOCABULARY UI-LOOK
UI-LOOK DEFINITIONS
ALSO HARDWARE ALSO CATALOG-RESOLVER
DECIMAL
\ ---- The font: a URF1 set in RAM ----
\ Read once from the catalog's raw
\ payload. LF-OK?: its mark, a length
\ inside the blocks read, and the sum of
\ the bytes from 32 on.
VARIABLE LF-B  0 LF-B !
VARIABLE LF-M  VARIABLE LF-N
: LF-OK? ( -- f ) LF-M @ @ 826692181 <> IF 0 EXIT THEN
  LF-M @ 12 + @ DUP 288 < OVER LF-N @ > OR IF
    DROP 0 EXIT THEN
  0 SWAP 32 DO LF-M @ I + C@ + LOOP
  LF-M @ 16 + @ = ;
: LF-LOAD ( -- f )
  LF-B @ IF -1 EXIT THEN
  S" UIF1" CATALOG-FIND 0= IF 0 EXIT THEN
  OVER - 1+ DUP 1024 * DUP LF-N ! PHYS-ALLOC LF-M !
  0 DO DUP I + BLOCK LF-M @ I 1024 * + 1024 CMOVE
  LOOP DROP LF-OK? DUP IF LF-M @ LF-B ! THEN ;
\ LOOK-FONT: the font read ahead of
\ LOOK-ON, for a caller whose own text
\ comes from a block, which these reads
\ would push out of the block buffers.
: LOOK-FONT ( -- ) LF-LOAD DROP ;
PREVIOUS PREVIOUS
ALSO UI-CORE ALSO UI-EVENTS ALSO DIALOG
ALSO PS2-MOUSE ALSO MOUSE-UI ALSO GFX
HEX
\ ---- Colours ----
\ COLOUR, not CONSTANT: a colour is no
\ address, and the allocator's test reads
\ each hex CONSTANT here as a fixed region.
: COLOUR ( n -- ) CONSTANT ;
0A3D91 COLOUR CO-DESK
D8D5CC COLOUR CO-FACE
FFFFFF COLOUR CO-LITE
8A877E COLOUR CO-DARK
1C1C1C COLOUR CO-INK
1F4FA8 COLOUR CO-BLUE
CFE0FA COLOUR CO-SEL
1B1F27 COLOUR CO-TERM
F2A81D COLOUR CO-GOLD
DECIMAL
\ ---- The font: faces and glyphs ----
VARIABLE LF-F  VARIABLE LF-C  VARIABLE LF-G
VARIABLE LF-X  VARIABLE LF-Y  VARIABLE LF-K
VARIABLE LF-W  VARIABLE LF-P  VARIABLE LF-A
\ the largest face of a family and style
\ with px at most n, or 0
: LF-FACE ( fam sty n -- face )
  LF-P ! 8 LSHIFT + LF-K ! 0 LF-F ! 0 LF-W !
  LF-B @ 6 + W@ 0 DO
    LF-B @ 28 + @ LF-B @ + I 8 * +
    DUP W@ LF-K @ = OVER 2 + C@ DUP LF-P @ > 0=
    SWAP LF-W @ > AND AND IF
      DUP 2 + C@ LF-W ! 4 + @ LF-B @ + LF-F !
    ELSE DROP THEN
  LOOP LF-F @ ;
: LF-GL ( c -- g ) 255 AND LF-B @ 32 + + C@
  DUP 255 = IF DROP 0 THEN 8 * LF-F @ + 8 + ;
: LF-SB ( b -- n ) DUP 127 > IF 256 - THEN ;
: LF-TW ( a n -- px ) 0 SWAP DUP 0> IF 0 DO
    OVER I + C@ LF-GL C@ + LOOP ELSE DROP THEN NIP ;
: LF-ROW ( row -- ) DUP LF-Y @ + LF-P !
  LF-W @ 7 + 8 / * LF-A @ + LF-W @ 0 DO
    DUP I 8 / + C@ 128 I 7 AND RSHIFT AND IF
      LF-C @ LF-X @ I + LF-P @ GFX-PIXEL THEN
  LOOP DROP ;
\ one glyph, its pen at x and its line's top
\ at y; the pen moved on
: LF-CH ( c x y -- x' ) >R >R LF-GL LF-G !
  R@ LF-G @ 1+ C@ LF-SB + LF-X !
  R> LF-G @ C@ + R> LF-F @ C@ + LF-G @ 2 + C@
  LF-SB - LF-Y !
  LF-G @ 3 + C@ LF-W !
  LF-F @ DUP 6 + W@ + LF-G @ 6 + W@ + LF-A !
  LF-W @ 0= LF-G @ 4 + C@ 0= OR IF EXIT THEN
  LF-G @ 4 + C@ 0 DO I LF-ROW LOOP ;
VARIABLE LF-T
: LF-TYPE ( a n x y -- ) LF-T ! SWAP DUP 0> IF 0 DO
    OVER I + C@ SWAP LF-T @ LF-CH
  LOOP ELSE DROP THEN 2DROP ;
\ ---- Geometry: a cell's pixels ----
VARIABLE LK-CW  VARIABLE LK-CH  VARIABLE LK-X
VARIABLE LK-Y  VARIABLE LK-T0  VARIABLE LK-R
VARIABLE LK-B
VARIABLE LK-REG  VARIABLE LK-BLD  VARIABLE LK-MON
28 CONSTANT LK-BAR
: PX ( col -- x ) VIEW-X @ - LK-CW @ * LK-X @ + ;
: PY ( row -- y ) VIEW-Y @ - LK-T0 @ - LK-CH @ *
  LK-Y @ + ;
: LK-SIZE ( -- )
  GFX-W 40 - 80 / LK-CW !
  GFX-H LK-BAR 2 * - 24 - 25 / LK-CH !
  1 0 LK-CW @ 4 * 3 / LK-CH @ 6 - MIN LF-FACE LK-REG !
  1 1 LK-CW @ 4 * 3 / LK-CH @ 6 - MIN LF-FACE LK-BLD !
  2 0 LK-CW @ 5 * 3 / LK-CH @ 2 - MIN LF-FACE LK-MON ! ;
\ the window, r cells by b rows, centred
: LK-PLACE ( r b -- ) LK-B ! LK-R !
  GFX-W LK-R @ LK-CW @ * - 2 / LK-X !
  GFX-H LK-BAR 2 * - LK-B @ LK-CH @ * - 2 /
  LK-BAR 2 * + LK-Y ! ;
\ ---- Boxes ----
VARIABLE BX  VARIABLE BY  VARIABLE BW  VARIABLE BH
: BOX! ( x y w h -- ) BH ! BW ! BY ! BX ! ;
: BOX-FILL ( c -- ) BX @ BY @ BW @ BH @ GFX-FILL ;
\ edges: c1 left and top, c2 right and bottom
: BOX-EDGE ( c1 c2 -- )
  DUP BX @ BY @ BH @ + 1- BW @ 1 GFX-FILL
  BX @ BW @ + 1- BY @ 1 BH @ GFX-FILL
  DUP BX @ BY @ BW @ 1 GFX-FILL
  BX @ BY @ 1 BH @ GFX-FILL ;
: BOX-IN ( n -- ) DUP BX +! DUP BY +!
  2 * NEGATE DUP BW +! BH +! ;
\ text in face f, colour c, at a cell's x,
\ centred on its row
: LK-TEXT ( a n x row f c -- ) LF-C ! LF-F !
  PY LK-CH @ LF-F @ 2 + C@ - 2 / + LF-TYPE ;
: LK-INK ( -- c ) W-DW@ DW-ENABLED AND IF CO-INK
  ELSE CO-DARK THEN ;
: LK-FOC? ( -- f ) RW-IDX @ WT-FOCUS @ = ;
: W-TX ( -- a n ) W-LOFF@ W-LLEN@ POOL-STR ;
: TRIM ( a n -- a n ) BEGIN DUP IF 2DUP + 1- C@ 32 =
  ELSE 0 THEN WHILE 1- REPEAT
  BEGIN DUP IF OVER C@ 32 = ELSE 0 THEN WHILE
  1- SWAP 1+ SWAP REPEAT ;
\ the widget's cells as a box, w cells wide
: LK-CELLS ( w -- ) >R W-X@ PX W-Y@ PY 2 +
  R> LK-CW @ * LK-CH @ 4 - BOX! ;
\ ---- Widgets ----
: LK-ONFR? ( -- f ) W-ADDR @ 0 WT-COUNT @ 0 DO
    I DL-WA W-ADDR ! W-TYPE@ WT-FRAME = IF
      OVER WTO-Y + C@ W-Y@ = IF DROP -1 THEN THEN
  LOOP SWAP W-ADDR ! ;
: LK-LABEL ( -- ) W-LLEN@ 0= IF EXIT THEN
  LK-ONFR? IF LK-BLD ELSE LK-REG THEN @ LF-F !
  CO-FACE W-X@ PX W-Y@ PY W-TX LF-TW LK-CH @ GFX-FILL
  W-TX W-X@ PX W-Y@ LF-F @ LK-INK LK-TEXT ;
: LK-FOCUSED ( -- ) LK-FOC? IF CO-BLUE CO-BLUE BOX-EDGE
  1 BOX-IN CO-BLUE CO-BLUE BOX-EDGE THEN ;
: LK-BUTTON ( -- ) W-W@ W-LLEN@ 2 + MAX LK-CELLS
  LK-FOC? IF CO-SEL ELSE CO-FACE THEN BOX-FILL
  CO-DARK CO-INK BOX-EDGE
  1 BOX-IN CO-LITE CO-DARK BOX-EDGE  -1 BOX-IN
  LK-REG @ LF-F !
  W-TX TRIM 2DUP LF-TW BW @ SWAP - 2 / BX @ +
  W-Y@ LK-REG @ LK-INK LK-TEXT  LK-FOCUSED ;
: LK-FIELD ( -- ) W-W@ LK-CELLS CO-LITE BOX-FILL
  CO-DARK CO-DARK BOX-EDGE ;
\ a triangle pointing down, its top at x y
: LK-TRI ( c x y -- ) 5 0 DO
    2 PICK 2 PICK I + 2 PICK I + 9 I 2 * - 1 GFX-FILL
  LOOP 2DROP DROP ;
: LK-DROP ( -- ) LK-FIELD
  W-TX W-X@ PX 7 + W-Y@ LK-REG @ LK-INK LK-TEXT
  BX @ BY @ BW @ BH @
  BX @ BW @ + BH @ - 1+ BY @ 1+ BH @ 2 - DUP BOX!
  CO-FACE BOX-FILL CO-LITE CO-DARK BOX-EDGE
  CO-INK BX @ BW @ 9 - 2 / + BY @ BH @ 5 - 2 / + LK-TRI
  BOX! LK-FOCUSED ;
: LK-INPUT ( -- ) LK-FIELD
  RW-IDX @ IV-GET DUP 0= IF 2DROP W-TX CO-DARK
  ELSE CO-INK THEN >R 2DUP W-X@ PX 7 + W-Y@ LK-REG @ R>
  LK-TEXT LK-FOC? IF RW-IDX @ IV-GET NIP 0= IF
      2DROP 0 0 THEN LF-TW BX @ + 8 +
    CO-INK SWAP BY @ 4 + 1 BH @ 8 - GFX-FILL
  ELSE 2DROP THEN LK-FOCUSED ;
\ a filled circle, radius r, centre in BX BY
: LK-DISC ( c r -- ) DUP DUP * OVER + SWAP
  DUP 1+ SWAP NEGATE DO DUP
    I DUP * - 0 BEGIN 2DUP DUP * < 0= WHILE 1+ REPEAT
    NIP 1- 2 PICK BX @ 2 PICK - BY @ I +
    3 PICK 2 * 1+ 1 GFX-FILL DROP
  LOOP 2DROP ;
: LK-CKTEXT ( -- ) LK-FOC? IF LK-REG @ LF-F !
    CO-SEL W-X@ 2 + PX 4 - W-Y@ PY 2 + W-TX LF-TW 8 +
    LK-CH @ 4 - GFX-FILL THEN
  W-TX W-X@ 2 + PX W-Y@ LK-REG @ LK-INK LK-TEXT ;
: LK-CHECK ( -- ) W-X@ PX 2 + W-Y@ PY LK-CH @ 17 - 2 / +
  17 17 BOX! CO-LITE BOX-FILL CO-DARK CO-DARK BOX-EDGE
  W-ADDR @ DCW-ON + C@ IF 9 0 DO
    CO-BLUE BX @ 4 + I + BY @ I 3 < IF 7 I + ELSE 11 I - THEN
    + 1 4 GFX-FILL LOOP THEN LK-CKTEXT ;
: LK-RADIO ( -- ) W-X@ PX 10 + W-Y@ PY LK-CH @ 2 / +
  0 0 BOX! CO-DARK 8 LK-DISC CO-LITE 7 LK-DISC
  W-ADDR @ DCW-ON + C@ IF CO-BLUE 4 LK-DISC THEN
  LK-CKTEXT ;
: LK-ETCH ( -- ) CO-DARK CO-DARK BOX-EDGE
  1 BX +! 1 BY +! CO-LITE CO-LITE BOX-EDGE
  -1 BX +! -1 BY +! CO-DARK CO-DARK BOX-EDGE ;
: LK-LINE ( x w -- ) >R >R CO-DARK R@ W-Y@ PY
  LK-CH @ 2 / + R> R@ SWAP >R 1 GFX-FILL
  CO-LITE R> W-Y@ PY LK-CH @ 2 / + 1+ R> 1 GFX-FILL ;
: LK-FRAME ( -- ) W-W@ 1 > W-H@ 1 > AND IF
    W-X@ PX LK-CW @ 2 / + W-Y@ PY LK-CH @ 2 / +
    W-W@ 1- LK-CW @ * W-H@ 1- LK-CH @ * BOX! LK-ETCH EXIT
  THEN W-H@ 1 > IF CO-DARK W-X@ PX LK-CW @ 2 / +
    W-Y@ PY 1 W-H@ LK-CH @ * GFX-FILL EXIT THEN
  W-X@ PX W-W@ LK-CW @ * LK-LINE ;
: LK-CARD ( -- ) W-X@ PX W-W@ LK-CW @ * LK-LINE
  W-TYPE@ WT-CARD-BEGIN = IF W-LLEN@ IF
    LK-BLD @ LF-F ! CO-FACE W-X@ 1+ PX W-Y@ PY
    W-TX LF-TW 12 + LK-CH @ GFX-FILL
    W-TX W-X@ 1+ PX 6 + W-Y@ LK-BLD @ LK-INK LK-TEXT
  THEN THEN ;
: LK-LIST ( -- ) W-X@ PX W-Y@ PY W-W@ LK-CW @ *
  W-H@ LK-CH @ * BOX! CO-LITE BOX-FILL
  CO-DARK CO-DARK BOX-EDGE ;
: LK-LINK ( -- ) W-TX W-X@ PX W-Y@ LK-REG @ CO-BLUE
  LK-TEXT CO-BLUE W-X@ PX W-Y@ 1+ PY 4 - W-TX LF-TW
  LK-FOC? IF 2 ELSE 1 THEN GFX-FILL ;
: LK-PROG ( -- ) W-W@ 1 MAX LK-CELLS CO-LITE BOX-FILL
  CO-DARK CO-DARK BOX-EDGE ;
: LK-SPIN ( -- ) 1 LK-CELLS CO-FACE BOX-FILL
  CO-DARK CO-DARK BOX-EDGE
  CO-INK BX @ BW @ 9 - 2 / + BY @ BH @ 5 - 2 / + LK-TRI ;
: LK-WID ( idx -- ) DUP RW-IDX ! DL-WA W-ADDR !
  W-DW@ DW-VISIBLE AND 0= IF EXIT THEN W-TYPE@
  DUP WT-LABEL = IF DROP LK-LABEL EXIT THEN
  DUP WT-BUTTON = IF DROP LK-BUTTON EXIT THEN
  DUP WT-DIVIDER = IF DROP LK-X @ 8 + LK-R @ LK-CW @ *
    16 - LK-LINE EXIT THEN
  DUP WT-DROPBOX = IF DROP LK-DROP EXIT THEN
  DUP WT-INPUT = IF DROP LK-INPUT EXIT THEN
  DUP WT-CHECK = IF DROP LK-CHECK EXIT THEN
  DUP WT-RADIO = IF DROP LK-RADIO EXIT THEN
  DUP WT-FRAME = IF DROP LK-FRAME EXIT THEN
  DUP WT-LIST = IF DROP LK-LIST EXIT THEN
  DUP WT-CARD-BEGIN = OVER WT-CARD-END = OR IF DROP
    LK-CARD EXIT THEN
  DUP WT-LINK = IF DROP LK-LINK EXIT THEN
  DUP WT-SPIN = IF DROP LK-SPIN EXIT THEN
  WT-PROGRESS = IF LK-PROG THEN ;
\ the open drop-down list
VARIABLE LK-I
: LK-LROW ( i -- ) DUP DL-VIS < 0= IF DROP EXIT THEN
  DLW-TOP DL-W@ + LK-I !
  LK-I @ DL-HL @ = IF CO-BLUE BX @ 1+
    LK-I @ DLW-TOP DL-W@ - LK-CH @ * BY @ + 1+
    BW @ 2 - LK-CH @ GFX-FILL THEN
  DL-OWA LK-I @ DL-IT BX @ 7 +
  LK-I @ DLW-TOP DL-W@ - WTO-Y DL-W@ + 1+
  LK-REG @ LK-I @ DL-HL @ = IF CO-LITE ELSE CO-INK THEN
  LK-TEXT ;
: LK-OPENED ( -- ) DL-OPEN @ 0< IF EXIT THEN
  WTO-X DL-W@ PX WTO-Y DL-W@ 1+ PY 1-
  WTO-W DL-W@ LK-CW @ * DL-VIS LK-CH @ * 2 + BOX!
  CO-DARK BX @ 4 + BY @ 4 + BW @ BH @ GFX-FILL
  CO-LITE BOX-FILL CO-INK CO-INK BOX-EDGE
  DL-VIS 1 MAX 0 DO I LK-LROW LOOP ;
\ ---- Desktop and window ----
: LK-AT ( a n x y f c -- ) LF-C ! LF-F ! LF-TYPE ;
: LK-DESK ( -- ) CO-DESK GFX-CLEAR
  CO-FACE 0 0 GFX-W LK-BAR GFX-FILL
  CO-DARK 0 LK-BAR 1- GFX-W 1 GFX-FILL
  CO-GOLD 10 7 4 14 GFX-FILL
  CO-BLUE 16 7 4 14 GFX-FILL
  S" ForthOS" 28 LK-BAR LK-BLD @ 2 + C@ - 2 /
  LK-BLD @ CO-INK LK-AT ;
\ the window's frame, face c, and its title
: LK-WIN ( a n c -- )
  LK-X @ 5 - LK-Y @ LK-BAR - 5 -
  LK-R @ LK-CW @ * 10 + LK-B @ LK-CH @ * LK-BAR + 10 +
  BOX! CO-FACE BOX-FILL CO-LITE CO-INK BOX-EDGE
  LK-X @ LK-Y @ LK-R @ LK-CW @ * LK-B @ LK-CH @ *
  GFX-FILL
  LK-X @ 2 - LK-Y @ LK-BAR - 2 - LK-R @ LK-CW @ * 4 +
  LK-BAR BOX! CO-BLUE BOX-FILL
  CO-GOLD BX @ 9 + BY @ 7 + 16 14 GFX-FILL
  CO-LITE BX @ 11 + BY @ 11 + 12 8 GFX-FILL
  BX @ 34 + BY @ LK-BAR LK-BLD @ 2 + C@ - 2 / +
  LK-BLD @ CO-LITE LK-AT ;
\ a label on row 0 over a line on row 1 is
\ the window's title
: LK-TITLE? ( -- f ) WT-COUNT @ 2 < IF 0 EXIT THEN
  1 DL-WA W-ADDR ! W-TYPE@ WT-DIVIDER = W-Y@ 1 = AND
  0 DL-WA W-ADDR ! W-TYPE@ WT-LABEL = AND W-Y@ 0= AND ;
: LK-EXT ( -- r b ) 0 DV-B ! 0 DV-R !
  WT-COUNT @ 0 DO I DL-WA W-ADDR !
    W-TYPE@ WT-DIVIDER = IF 0 ELSE
      W-X@ W-W@ W-LLEN@ 2 + MAX + THEN DV-R @ MAX DV-R !
    W-Y@ W-TYPE@ DUP WT-LIST = SWAP WT-FRAME = OR
    IF W-H@ ELSE 1 THEN + DV-B @ MAX DV-B !
  LOOP DV-R @ 1+ 80 MIN DV-B @ 25 MIN ;
\ the wanted panel state: hidden under a form
: LK-FORM ( -- ) 0 FB-CON-SHOW
  WT-COUNT @ 0= IF LK-DESK GFX-PRESENT EXIT THEN
  LK-EXT LK-TITLE? IF 2 ELSE 0 THEN DUP LK-T0 !
  - LK-PLACE LK-DESK
  LK-T0 @ IF 0 DL-WA W-ADDR ! W-TX ELSE S" ForthOS" THEN
  CO-FACE LK-WIN
  \ frames first, so their labels lie on them
  WT-COUNT @ LK-T0 @ DO I DL-WA C@ WT-FRAME = IF
    I LK-WID THEN LOOP
  WT-COUNT @ LK-T0 @ DO I DL-WA C@ WT-FRAME = 0= IF
    I LK-WID THEN LOOP
  LK-OPENED GFX-PRESENT ;
\ ---- A text page: SCREEN in a window ----
\ 81 cells wide: one cell of margin at
\ the left edge.
: LK-CELL ( col row -- ) 2DUP 80 * + 2 * SCREEN +
  DUP C@ DUP 33 <
  SWAP 126 > OR IF DROP 2DROP EXIT THEN
  C@ -ROT PY SWAP 1+ PX SWAP LF-CH DROP ;
: LK-PAGE ( -- ) 0 FB-CON-SHOW 0 LK-T0 !
  81 25 LK-PLACE LK-DESK
  S" Output" CO-TERM LK-WIN
  LK-MON @ LF-F ! 15132390 LF-C !
  VIEW-X @ VIEW-Y @ 0 VIEW-X ! 0 VIEW-Y !
  25 0 DO 80 0 DO I J LK-CELL LOOP LOOP
  VIEW-Y ! VIEW-X ! GFX-PRESENT ;
HEX
\ ---- A working page: SCREEN with its colours ----
\ 7 opens the window, 6 draws the cells that changed.
CREATE LS-F 1C1C1C , 1F4FA8 , 2E7D32 , 00838F , B3261E ,
  7B1FA2 , 8A5A00 , D8D5CC , 8A877E , 5C8DF6 , 7BD88F ,
  6FD3E3 , FF8A80 , E0A0FF , F2C14E , FFFFFF ,
CREATE LS-G 1B1F27 , 1F4FA8 , 2E7D32 , D8D5CC , B3261E ,
  7B1FA2 , F2C14E , FFFFFF ,
DECIMAL
CREATE LS-O 4000 ALLOT
: LS-CELL ( i -- ) DUP 80 /MOD PY SWAP 1+ PX SWAP
  2 PICK 2 * SCREEN + DUP 1+ C@ DUP 4 RSHIFT 7 AND CELLS
  LS-G + @ 4 PICK 4 PICK LK-CW @ LK-CH @ GFX-FILL
  15 AND CELLS LS-F + @ LF-C ! C@
  DUP 33 < OVER 126 > OR IF 2DROP DROP ELSE
    -ROT LK-CH @ LF-F @ 2 + C@ - 2 / + LF-CH DROP THEN DROP ;
: LS-DRAW ( -- ) LK-MON @ LF-F ! 2000 0 DO
    I 2 * DUP SCREEN + W@ OVER LS-O + W@ OVER <> IF
      SWAP LS-O + W! I LS-CELL ELSE 2DROP THEN LOOP
  GFX-PRESENT ;
: LS-OPEN ( -- ) 0 FB-CON-SHOW 0 LK-T0 ! 0 VIEW-X ! 0 VIEW-Y !
  82 25 LK-PLACE LK-DESK S" Forth IDE" CO-TERM LK-WIN
  LS-O 4000 255 FILL ;
\ back to the console: its panel on the desk
: LK-CONS ( -- ) CO-DESK GFX-CLEAR GFX-PRESENT
  -1 FB-CON-SHOW ;
\ ---- The pointer ----
\ Drawn on the framebuffer itself, over
\ what was presented; hiding it presents
\ its rectangle again.
VARIABLE LP-X -1 LP-X !  VARIABLE LP-Y
VARIABLE LP-PX  VARIABLE LP-PY
: LP-POS ( -- ) MOUSE-X-VAR @ GFX-W * MOUSE-XMAX @ /
  LP-PX !  MOUSE-Y-VAR @ NEGATE GFX-H * MOUSE-YMAX @ /
  LP-PY ! ;
: LP-CELL ( -- ) LP-POS
  LP-PX @ LK-X @ - DUP 0< IF DROP -1 ELSE LK-CW @ / THEN
  PTR-COL !
  LP-PY @ LK-Y @ - DUP 0< IF DROP -1 ELSE
  LK-CH @ / LK-T0 @ + THEN PTR-ROW ! ;
CREATE LP-N 1 C, 2 C, 3 C, 4 C, 5 C, 6 C, 7 C, 8 C, 9 C,
  10 C, 11 C, 12 C, 8 C, 6 C, 4 C, 2 C, 1 C,
17 CONSTANT LP-H
: LP-DOT ( c x y -- ) OVER GFX-W < OVER GFX-H < AND IF
  FB-PITCH * SWAP 4 * + FB-ADDR + ! ELSE 2DROP DROP THEN ;
: LP-LINE ( r -- ) DUP LP-N + C@ 0 DO
    I 0= OVER LP-N + C@ 1- I = OR IF 0 ELSE CO-LITE THEN
    LP-X @ I + 2 PICK LP-Y @ + LP-DOT LOOP DROP ;
: LP-HIDE ( -- ) LP-X @ 0< IF EXIT THEN
  LP-X @ LP-Y @ 12 LP-H GFX-PRESENT-RECT -1 LP-X ! ;
: LP-SHOW ( -- ) LP-HIDE LP-POS LP-PX @ LP-X !
  LP-PY @ LP-Y ! LP-H 0 DO I LP-LINE LOOP ;
\ ---- What the shared parts call ----
\ UI-CORE's LOOK-XT: 0 the form, 1 and 2
\ the pointer shown and hidden, 3 its
\ cell, 4 a text page, 5 the console back.
: LK-OP ( op -- )
  DUP 0= IF DROP LK-FORM EXIT THEN
  DUP 1 = IF DROP LP-SHOW EXIT THEN
  DUP 2 = IF DROP LP-HIDE EXIT THEN
  DUP 3 = IF DROP LP-CELL EXIT THEN
  DUP 4 = IF DROP LK-PAGE EXIT THEN
  DUP 6 = IF DROP LS-DRAW EXIT THEN
  DUP 7 = IF DROP LS-OPEN EXIT THEN
  5 = IF LK-CONS THEN ;
: LOOK-ON ( -- f ) 0 LOOK-XT !
  FB-ADDR 0= FB-BPP 32 <> OR IF 0 EXIT THEN
  FB-W FB-H GFB-FITS? 0= IF 0 EXIT THEN
  LF-LOAD 0= IF 0 EXIT THEN
  GFX-FB-BIND LK-SIZE
  LK-REG @ LK-BLD @ LK-MON @ AND AND 0= IF 0 EXIT THEN
  ['] LK-OP LOOK-XT ! -1 ;
: LOOK-OFF ( -- ) LOOK-XT @ IF LP-HIDE 0 GFX-CLEAR
  GFX-PRESENT -1 FB-CON-SHOW THEN 0 LOOK-XT ! ;
ONLY FORTH DEFINITIONS
DECIMAL
