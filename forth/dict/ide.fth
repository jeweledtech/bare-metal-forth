\ ============================================
\ CATALOG: IDE
\ CATEGORY: app
\ PLATFORM: x86
\ SOURCE: hand-written
\ CONFIDENCE: medium
\ REQUIRES: UI-CORE ( LOOK )
\ REQUIRES: UI-LOOK ( LOOK-ON )
\ ============================================
VOCABULARY IDE
IDE DEFINITIONS
ALSO UI-CORE ALSO HARDWARE
DECIMAL
\ ---- The text: one buffer, the cursor an offset ----
65536 CONSTANT ID-MAX
ID-MAX PHYS-ALLOC CONSTANT ID-B
PREVIOUS
VARIABLE ID-N  VARIABLE ID-P  VARIABLE ID-T
VARIABLE ID-CH  VARIABLE ID-UP  VARIABLE ID-F
0 ID-N ! 0 ID-P ! 0 ID-T ! 0 ID-CH ! 0 ID-UP ! 0 ID-F !
\ the kernel has no COUNT
: CNT ( a -- a n ) DUP 1+ SWAP C@ ;
CREATE ID-NM 64 ALLOT  0 ID-NM C!
CREATE ID-MS 64 ALLOT  0 ID-MS C!
: C$! ( a n dst -- ) >R 63 MIN DUP R@ C! R> 1+ SWAP CMOVE ;
\ ---- For a piece that opens files ----
\ ID-FX: its form's word ( -- f ), true to go to the text;
\ 0, there is none. ID-NEW names an empty text, ID-ADD puts
\ bytes at its end without their CRs; ID-OV: it was cut.
\ ID-SX: its word for F2, to save the text; 0, there is none
VARIABLE ID-FX  0 ID-FX !  VARIABLE ID-OV
VARIABLE ID-SX  0 ID-SX !
: ID-NEW ( a n -- ) ID-NM C$! 0 ID-N ! 0 ID-P ! 0 ID-T !
  0 ID-CH ! 0 ID-OV ! 0 ID-MS C! ;
: ID-ADD ( a n -- ) ?DUP IF 0 DO DUP I + C@ DUP 13 = IF DROP
    ELSE ID-N @ ID-MAX 2 - < IF ID-N @ ID-B + C! 1 ID-N +!
    ELSE DROP -1 ID-OV ! THEN THEN LOOP THEN DROP ;
: ID-C@ ( p -- c ) DUP ID-N @ < IF ID-B + C@ ELSE DROP 10
  THEN ;
: ID-BOL ( p -- p ) BEGIN DUP IF DUP 1- ID-C@ 10 <> ELSE 0
  THEN WHILE 1- REPEAT ;
: ID-EOL ( p -- p ) BEGIN DUP ID-C@ 10 <> WHILE 1+ REPEAT ;
: ID-NXT ( p -- p ) ID-EOL 1+ ;
: ID-COL ( -- n ) ID-P @ DUP ID-BOL - ;
: ID-LNO ( p -- n ) 1 SWAP ?DUP IF 0 DO ID-B I + C@ 10 = IF
  1+ THEN LOOP THEN ;
\ ID-CHG: the text is changed; the last message is not of it
: ID-CHG ( -- ) -1 ID-CH ! 0 ID-MS C! ;
: ID-INS ( c -- ) ID-N @ ID-MAX 1- < 0= IF DROP EXIT THEN
  ID-B ID-P @ + DUP 1+ ID-N @ ID-P @ - ?DUP IF CMOVE> ELSE
  2DROP THEN ID-B ID-P @ + C! 1 ID-N +! 1 ID-P +! ID-CHG ;
: ID-DEL ( -- ) ID-P @ ID-N @ < 0= IF EXIT THEN
  ID-B ID-P @ + DUP 1+ SWAP ID-N @ ID-P @ - 1- ?DUP IF CMOVE
  ELSE 2DROP THEN -1 ID-N +! ID-CHG ;
: ID-GO ( bol col -- ) OVER ID-EOL >R + R> MIN ID-P ! ;
: ID-UPL ( -- ) ID-COL ID-P @ ID-BOL DUP IF 1- ID-BOL THEN
  SWAP ID-GO ;
: ID-DNL ( -- ) ID-COL ID-P @ ID-NXT DUP ID-N @ > IF 2DROP
  ELSE SWAP ID-GO THEN ;
\ ---- Drawing: cells of the text screen ----
\ rows 0 and 16 bars, 1-15 the text and the stack,
\ 17-24 the console's band
15 CONSTANT ID-H  57 CONSTANT ID-W
VARIABLE DR-O  VARIABLE DR-R  VARIABLE DR-A  VARIABLE DR-X
: PC ( c a col row -- ) 80 * + 2 * SCREEN + SWAP OVER 1+ C!
  C! ;
: PS ( a n attr col row -- ) DR-R ! DR-X ! DR-A !
  ?DUP IF 0 DO DUP I + C@ DR-A @ DR-X @ I + DR-R @ PC LOOP
  THEN DROP ;
: PBAR ( attr col n row -- ) DR-R ! 0 DO 32 2 PICK 2 PICK
  I + DR-R @ PC LOOP 2DROP ;
CREATE NB 40 ALLOT  VARIABLE NB-P
: N>S ( n -- a n ) NB 40 + NB-P ! DUP 0< >R ABS
  BEGIN BASE @ /MOD SWAP DUP 9 > IF 55 ELSE 48 THEN +
  -1 NB-P +! NB-P @ C! DUP 0= UNTIL DROP
  R> IF -1 NB-P +! 45 NB-P @ C! THEN NB-P @ NB 40 + OVER - ;
: N>D ( n -- a n ) BASE @ >R DECIMAL N>S R> BASE ! ;
\ colours of one line: comments, a new word's name
VARIABLE CL-M  VARIABLE CL-P
: CL-CH ( c next -- attr ) >R
  CL-P @ 32 = IF
    DUP 92 = R@ 32 = R@ 10 = OR AND IF 1 CL-M ! THEN
    CL-M @ 3 = IF 4 CL-M ! THEN
    CL-M @ 0= IF
      DUP 40 = R@ 32 = AND IF 2 CL-M ! THEN
      DUP 58 = R@ 32 = AND IF 3 CL-M ! THEN THEN THEN
  R> DROP DUP CL-P !
  CL-M @ DUP 1 = OVER 2 = OR IF DROP 41 = CL-M @ 2 = AND IF
    0 CL-M ! THEN 114 EXIT THEN
  4 = IF 32 = IF 0 CL-M ! THEN 113 EXIT THEN DROP 112 ;
: ID-ROW ( r -- ) 1+ DR-R !
  112 0 ID-W 2 + DR-R @ PBAR
  DR-O @ ID-N @ > IF EXIT THEN
  0 CL-M ! 32 CL-P !  DR-O @ DUP ID-EOL OVER - ?DUP IF
    ID-W 4 - MIN 0 DO DUP I + DUP ID-C@ SWAP 1+ ID-C@
    OVER SWAP CL-CH I 5 + DR-R @ PC LOOP THEN DROP ;
: ID-LNUM ( n r -- ) >R N>D 120 OVER 4 SWAP - R> 1+ PS ;
: ID-SEE ( -- ) ID-P @ ID-BOL DUP ID-T @ < IF ID-T ! EXIT
  THEN BEGIN ID-T @ ID-H 1- 0 DO DUP ID-N @ < IF ID-NXT THEN
  LOOP OVER < WHILE ID-T @ ID-NXT ID-T ! REPEAT DROP ;
VARIABLE DR-L
: ID-TEXT ( -- ) ID-SEE ID-T @ DR-O ! ID-T @ ID-LNO DR-L !
  ID-H 0 DO I ID-ROW DR-O @ ID-N @ > 0= IF
    DR-L @ I ID-LNUM 1 DR-L +!
    ID-F @ 0= DR-O @ ID-P @ > 0= AND ID-P @ DR-O @ ID-EOL >
    0= AND IF ID-P @ DUP DR-O @ - ID-W 5 - MIN SWAP ID-C@
      DUP 10 = IF DROP 32 THEN 96 ROT 5 + I 1+ PC THEN
    DR-O @ ID-NXT DR-O ! THEN LOOP ;
: ID-STK ( -- ) ID-H 0 DO 48 59 21 I 1+ PBAR LOOP
  S" Stack" 49 61 1 PS
  DEPTH 0= IF S" empty" 56 61 3 PS EXIT THEN
  DEPTH 12 MIN 0 DO I PICK N>S 48 61 I 3 + PS LOOP
  S" top" 56 75 3 PS ;
: ID-BARS ( -- ) 31 0 80 0 PBAR 31 0 80 16 PBAR
  ID-NM CNT 31 2 0 PS ID-CH @ IF S" not saved" 30 30 0 PS
  THEN ID-SX @ IF S" F2 save" 31 41 0 PS THEN
  ID-P @ ID-LNO N>D S" line" 31 60 0 PS 31 65 0 PS
  ID-MS CNT 30 2 16 PS
  S" F5 word  F9 file  F6 prompt  Esc" 31 47 16 PS ;
VARIABLE CU-O  -1 CU-O !
: ID-DRAW ( -- ) ID-BARS ID-TEXT ID-STK 6 LOOK DROP ;
\ ---- Compile from memory ----
\ One line of text through the kernel's own INTERPRET, as
\ if typed: the input pointer is moved to a copy of it.
CREATE EV-B 260 ALLOT  VARIABLE EV-S
: EV-TIB ( -- a ) ADDR-TOIN 4 - ;
EV-TIB @ DROP
VARIABLE EV-0
: EV-SET ( a n -- ) 250 MIN 32 EV-B C! DUP >R EV-B 1+ SWAP
  CMOVE 0 EV-B 1+ R> + C! EV-B EV-TIB ! 1 ADDR-TOIN ! 0 BLK ! ;
: EV-END ( -- ) EV-0 @ EV-TIB ! 0 ADDR-TOIN ! ;
: EV-LINE ( a n -- ) EV-SET
  BEGIN INTERPRET ADDR-TOIN @ 0= UNTIL EV-END ;
\ the first word of the line at p is the character c
: ID-1ST ( p -- p ) BEGIN DUP ID-C@ 32 = WHILE 1+ REPEAT ;
: ID-IS? ( p c -- f ) SWAP ID-1ST DUP ID-C@ ROT = SWAP 1+
  ID-C@ DUP 32 = SWAP 10 = OR AND ;
\ a ; as a word of the line, not in a comment
: ID-SEMI? ( p -- f ) DUP ID-EOL SWAP 32 CL-P ! BEGIN
    2DUP > WHILE DUP ID-C@ CL-P @ 32 = IF
      DUP 92 = IF DROP 2DROP 0 EXIT THEN
      DUP 59 = 2 PICK 1+ ID-C@ DUP 32 = SWAP 10 = OR AND IF
        DROP 2DROP -1 EXIT THEN THEN CL-P ! 1+
  REPEAT 2DROP 0 ;
VARIABLE UN-S  VARIABLE UN-E  VARIABLE UN-D
\ the definition the cursor is in, else its one line
: ID-UNIT ( -- ) ID-P @ ID-BOL DUP UN-S ! UN-E ! 0 UN-D !
  UN-S @ BEGIN DUP 58 ID-IS? 0= OVER 0<> AND WHILE
    1- ID-BOL REPEAT
  DUP 58 ID-IS? 0= IF DROP EXIT THEN
  DUP BEGIN DUP ID-SEMI? 0= OVER ID-N @ < AND WHILE ID-NXT
  REPEAT DUP UN-S @ < IF 2DROP EXIT THEN
  UN-E ! UN-S ! -1 UN-D ! ;
VARIABLE UN-L  VARIABLE UN-G
: ID-LINES ( first last -- ) UN-E ! UN-L ! -1 UN-G !
  BEGIN UN-L @ UN-E @ > 0= UN-L @ ID-N @ < AND WHILE
    ID-B UN-L @ + UN-L @ ID-EOL UN-L @ - EV-LINE
    UN-L @ ID-NXT UN-L ! REPEAT 0 UN-G ! ;
\ the base the file is in at p: its last HEX or DECIMAL line
: ID-WD? ( p a n -- f ) ROT ID-1ST -ROT 0 DO 2DUP I + C@
    SWAP I + ID-C@ 223 AND <> IF 2DROP 0 UNLOOP EXIT THEN
  LOOP 2DROP -1 ;
: ID-BASE ( p -- ) BEGIN DUP WHILE 1- ID-BOL
    DUP S" HEX" ID-WD? IF DROP HEX EXIT THEN
    DUP S" DECIMAL" ID-WD? IF DROP DECIMAL EXIT THEN
  REPEAT DROP DECIMAL ;
\ ---- A new definition takes the old one's place ----
\ The old word's body becomes: run the new one, leave.
\ Not when the new one calls the old by name, nor for a
\ word made before the IDE, nor an empty one.
: _C ; ' _C @ CONSTANT DOCOL#  ' EXIT CONSTANT EXIT#
VARIABLE RP-O  VARIABLE RP-N  VARIABLE ID-MK
: RP-FIND ( -- xt|0 ) ID-B UN-S @ + UN-S @ ID-EOL UN-S @ -
  EV-SET WORD DROP WORD IF FIND ELSE 0 THEN EV-END ;
: RP-USES? ( -- f ) 0 HERE @ RP-N @ 4 + DO I @ RP-O @ = OR
  4 +LOOP ;
: RP-GO ( -- f ) RP-O @ ID-MK @ < IF 0 EXIT THEN
  RP-O @ @ DOCOL# = RP-N @ @ DOCOL# = AND 0= IF 0 EXIT THEN
  RP-O @ 4 + @ EXIT# = RP-USES? OR IF 0 EXIT THEN
  RP-N @ RP-O @ 4 + ! EXIT# RP-O @ 8 + ! -1 ;
: MS ( a n -- ) ID-MS C$! ;
\ The prompt's base is put back after F5 and F9.
VARIABLE ID-BS
: ID-F5 ( -- ) ID-UNIT S" " MS
  UN-D @ IF RP-FIND RP-O ! THEN
  BASE @ ID-BS ! UN-S @ ID-BASE
  UN-S @ UN-E @ ID-LINES ID-BS @ BASE !
  UN-D @ 0= IF S" Line done" MS EXIT THEN
  RP-FIND RP-N ! RP-O @ IF RP-GO ELSE 0 THEN IF
    S" Replaced; older words use it" ELSE S" Compiled" THEN
  MS ;
: ID-F9 ( -- ) BASE @ ID-BS ! DECIMAL 0 ID-N @ ID-LINES
  ID-BS @ BASE ! S" File compiled" MS ;
\ ---- The prompt ----
CREATE PB 80 ALLOT  VARIABLE PB-N  0 PB-N !
: ID-OK ( -- ) ." ok " ;
: ID-PK ( k -- ) DUP 13 = IF DROP CR PB PB-N @ 0 PB-N !
    EV-LINE ID-OK EXIT THEN
  DUP 8 = IF DROP PB-N @ IF -1 PB-N +! 8 EMIT SPACE 8 EMIT
    THEN EXIT THEN
  DUP 32 < OVER 126 > OR PB-N @ 75 > OR IF DROP EXIT THEN
  DUP EMIT PB PB-N @ + C! 1 PB-N +! ;
\ ---- Keys ----
VARIABLE ID-SV  0 ID-SV !
: ID-EK ( k -- )
  DUP 128 = IF DROP ID-UPL EXIT THEN
  DUP 129 = IF DROP ID-DNL EXIT THEN
  DUP 130 = IF DROP ID-P @ 1- 0 MAX ID-P ! EXIT THEN
  DUP 131 = IF DROP ID-P @ 1+ ID-N @ MIN ID-P ! EXIT THEN
  DUP 132 = IF DROP ID-P @ ID-BOL ID-P ! EXIT THEN
  DUP 133 = IF DROP ID-P @ ID-EOL ID-P ! EXIT THEN
  DUP 134 = IF DROP 14 0 DO ID-UPL LOOP EXIT THEN
  DUP 135 = IF DROP 14 0 DO ID-DNL LOOP EXIT THEN
  DUP 137 = IF DROP ID-DEL EXIT THEN
  DUP 8 = IF DROP ID-P @ IF -1 ID-P +! ID-DEL THEN EXIT THEN
  DUP 13 = IF DROP 10 ID-INS EXIT THEN
  DUP 9 = IF DROP 2 0 DO 32 ID-INS LOOP EXIT THEN
  DUP 32 < OVER 126 > OR IF DROP EXIT THEN ID-INS ;
: ID-KEY ( k -- )
  DUP 27 = IF DROP 0 ID-UP ! EXIT THEN
  DUP 145 = IF DROP ID-SX @ ?DUP IF EXECUTE THEN EXIT THEN
  DUP 148 = IF DROP ID-F5 EXIT THEN
  DUP 152 = IF DROP ID-F9 EXIT THEN
  DUP 149 = IF DROP ID-F @ 0= ID-F ! EXIT THEN
  ID-F @ IF ID-PK ELSE ID-EK THEN ;
\ An error in the user's word aborts to the prompt; the
\ hook types IDE-ON for it, so the screen comes back.
VARIABLE ID-OH  VARIABLE ID-RT  0 ID-RT !
CREATE ID-RE 32 C, 73 C, 68 C, 69 C, 45 C, 79 C, 78 C, 0 C,
: ID-HOOK ( -- ) ID-OH @ ?DUP IF EXECUTE THEN
  ID-UP @ ID-RT @ 0= AND IF -1 ID-RT ! ID-RE EV-TIB !
    1 ADDR-TOIN ! THEN ;
\ the keys, until Esc; then the whole screen is the console's
: ID-KEYS ( -- ) BEGIN ID-DRAW KEY ID-KEY ID-UP @ 0= UNTIL
  0 25 CON-REGION DROP PAGE 5 LOOK DROP MORE-ON ;
: ID-EDIT ( -- ) -1 ID-UP ! 0 ID-F ! 0 PB-N ! MORE-OFF
  PAGE 17 8 CON-REGION DROP PAGE 7 LOOK DROP ID-OK ID-KEYS ;
\ the form's own words may leave another base: put back
: ID-ASK ( -- f ) ID-FX @ ?DUP IF BASE @ >R EXECUTE R> BASE !
  ELSE 0 THEN ;
\ the text, then the form, until the form says the prompt
: ID-TOP ( f -- ) BEGIN WHILE ID-EDIT ID-ASK REPEAT
  ID-OH @ ABORT-HOOK ! ;
ALSO UI-LOOK ALSO FORTH DEFINITIONS
: IDE-ON ( -- ) EV-END 0 ID-RT ! 0 PB-N ! CR ID-OK
  UN-G @ IF 0 UN-G ! UN-L @ ID-P ! 0 ID-F ! ID-BS @ BASE !
    S" Stopped at this line" MS THEN ID-KEYS ID-ASK ID-TOP ;
: IDE-RUN ( -- ) ID-UP @ IF EXIT THEN
  EV-TIB @ EV-0 ! 0 ADDR-TOIN ! 0 UN-G !
  ABORT-HOOK @ ['] ID-HOOK <> IF ABORT-HOOK @ ID-OH !
    ['] ID-HOOK ABORT-HOOK ! THEN
  ID-MK @ 0= IF HERE @ ID-MK ! THEN
  LOOK-XT @ 0= IF LOOK-ON DROP THEN
  ID-FX @ IF ID-ASK ELSE -1 THEN ID-TOP ;
\ A word that waits for a key: what it printed is drawn
\ first. The page is drawn between keys, so without this
\ its text would show only when it ended.
: KEY ( -- c ) ID-UP @ IF 6 LOOK DROP THEN KEY ;
0 ID-MK !
ONLY FORTH DEFINITIONS
DECIMAL
