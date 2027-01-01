\ ============================================
\ CATALOG: POINTER
\ CATEGORY: input
\ PLATFORM: x86
\ SOURCE: hand-written
\ CONFIDENCE: medium
\ REQUIRES: PS2-MOUSE ( MOUSE-CLICKS MOUSE-BUTTONS )
\ REQUIRES: PS2-WHEEL ( WHEEL-INIT MOUSE-WHEEL )
\ ============================================
\ A mouse pointer for a page that draws its own screen.
\   PT-ON  ( w h xt -- )  start; w h the screen, xt the
\     caller's word ( x y w h -- ) that shows that piece of
\     its picture again. The pointer is drawn on the screen
\     alone, never into the picture.
\   PT-KEY ( -- key )  KEY with the pointer shown. A move
\     only moves it; a press, a button held or the wheel
\     gives PT-EV, and then PT-X PT-Y is where, PT-CL the
\     buttons pressed since (1 left, 2 right), PT-BT those
\     down now, PT-WH the notches, up above 0.
\   PT-OFF ( -- )  stop
\ Without a mouse PT-KEY is KEY.
VOCABULARY POINTER
POINTER DEFINITIONS
ALSO PS2-MOUSE ALSO PS2-WHEEL
DECIMAL
240 CONSTANT PT-EV
VARIABLE PT-W   VARIABLE PT-H   VARIABLE PT-XT
VARIABLE PT-X   VARIABLE PT-Y
VARIABLE PT-CL  VARIABLE PT-BT  VARIABLE PT-WH
\ where it is drawn; x -1 when it is not
VARIABLE PT-DX  -1 PT-DX !  VARIABLE PT-DY
\ the arrow: how wide each of its rows is
CREATE PT-N 1 C, 2 C, 3 C, 4 C, 5 C, 6 C, 7 C, 8 C, 9 C,
  10 C, 11 C, 12 C, 8 C, 6 C, 4 C, 2 C, 1 C,
17 CONSTANT PT-R
: PT-DOT ( c x y -- ) OVER PT-W @ < OVER PT-H @ < AND IF
    FB-PITCH * SWAP 4 * + FB-ADDR + ! ELSE 2DROP DROP THEN ;
\ black at both ends of a row, white between
: PT-LINE ( r -- ) DUP PT-N + C@ DUP 0 DO
    I 0= OVER 1- I = OR IF 0 ELSE 16777215 THEN
    PT-DX @ I + 3 PICK PT-DY @ + PT-DOT LOOP 2DROP ;
: PT-HIDE ( -- ) PT-DX @ 0< IF EXIT THEN
  PT-DX @ PT-DY @ 12 PT-R PT-XT @ EXECUTE -1 PT-DX ! ;
\ PT-DOT writes four bytes a dot: only on such a screen
: PT-SHOW ( -- ) PT-HIDE FB-ADDR 0= FB-BPP 32 <> OR
  MOUSE-OK @ 0= OR IF EXIT THEN
  PT-X @ PT-DX ! PT-Y @ PT-DY ! PT-R 0 DO I PT-LINE LOOP ;
\ the kernel's y grows up the screen: kept in -(h-1) to 0
: PT-AT ( -- ) MOUSE-X-VAR @ 0 MAX PT-W @ 1- MIN
  DUP MOUSE-X-VAR ! PT-X !
  MOUSE-Y-VAR @ 0 MIN PT-H @ 1- NEGATE MAX
  DUP MOUSE-Y-VAR ! NEGATE PT-Y ! ;
: PT-EVENT? ( -- f ) PT-AT MOUSE-WHEEL PT-WH !
  MOUSE-CLICKS PT-CL ! MOUSE-BUTTONS PT-BT !
  PT-WH @ PT-CL @ OR PT-BT @ 1 AND OR ;
: PT-KEY ( -- key ) PT-SHOW BEGIN
    MOUSE-KEY @ PT-EV MOUSE-KEY ! KEY SWAP MOUSE-KEY !
    DUP PT-EV = WHILE
    MOUSE-ACK PT-EVENT? IF PT-HIDE EXIT THEN DROP PT-SHOW
  REPEAT PT-HIDE ;
: PT-ON ( w h xt -- ) PT-XT ! PT-H ! PT-W ! WHEEL-INIT
  PT-W @ 2/ MOUSE-X-VAR ! PT-H @ 2/ NEGATE MOUSE-Y-VAR !
  PT-AT 0 MOUSE-CLICK-VAR ! MOUSE-ACK -1 PT-DX ! ;
: PT-OFF ( -- ) PT-HIDE 0 MOUSE-KEY ! ;
ONLY FORTH DEFINITIONS
