\ ============================================
\ CATALOG: DIALOG
\ CATEGORY: gui
\ PLATFORM: x86
\ SOURCE: hand-written
\ CONFIDENCE: high
\ REQUIRES: UI-CORE
\ REQUIRES: UI-PARSER
\ REQUIRES: UI-EVENTS
\ ============================================
\
\ Modal dialog over a loaded form, as Win32
\ DialogBox: returns the control ID of the
\ button that ended it (BUTTON: x y w "l" id,
\ UI-PARSER's WTO-CID), IDCANCEL on Esc.
\ MENU-RUN runs a menu form the same way,
\ but Esc returns MENU-BACK (-1): no
\ command ID (16 bits) and no submenu
\ (65536 + k, private RES-FORM) is -1.
\ A form wider or taller than 80x25 scrolls:
\ Up and Down move the view a row, Left and
\ Right 8 columns (the kernel's codes 128-
\ 131), kept within the form; a run starts
\ at 0 0 and gives the caller's view back.
\ Tab moves focus, Enter on a button ends.
\ A button given a word by CID-WIRE runs
\ it on Enter instead, and the dialog goes
\ on, as a dialog procedure handles
\ WM_COMMAND (private
\ TASK_REACTOS_NOTEPAD_FORMS).
\ On exit PAGE clears the screen and puts
\ the console cursor at 0,0, so the console
\ never scrolls a stale form.
\
\ Drop-down items: ITEM: "text" lines right
\ after a DROPBOX: line. UI-PARSER's
\ PROCESS-LINE calls DL-HOOK by name after
\ every line while DIALOG is loaded, so load
\ DIALOG before FORM-LOAD. On a focused
\ DROPBOX with items Enter opens the list;
\ Space or Down and Backspace or Up move;
\ Enter chooses; Esc closes.
\
\ Checkboxes and radio buttons (private
\ TASK_READ_AND_REBUILD_FORMS step 9 part
\ 4): CHECK: x y "text" id draws [ ] or [x]
\ and RADIO: x y "text" id g ( ) or (*),
\ the text 4 columns in. Both take focus;
\ Space toggles a checkbox, or picks a
\ radio and clears the rest of group g; the
\ dialog goes on. CHECKED? ( id -- flag )
\ reads one, as IsDlgButtonChecked. They
\ need DIALOG loaded: UI-CORE draws them
\ and UI-EVENTS asks if they take focus by
\ looking up DL-PAINT and DL-FOCUS? here.
\
\ Frames and reserved space (private
\ TASK_READ_AND_REBUILD_FORMS F1,
\ 2026-11-30): FRAME: x y w h is a widget
\ (type 12), not focusable, drawn as a box
\ of + - |, or a line of - (h 1) or | (w
\ 1). RESERVE: x y w h id is no widget:
\ nothing is drawn, the rectangle and id
\ are kept here for the program to fill.
\ RESERVES ( -- n ) counts them; RESERVED
\ ( id -- x y w h -1 | 0 ) finds one. A
\ form's first widget clears them.
\
\ Links, up-downs and progress bars (F2,
\ 2026-11-30): LINK: x y "text" id (type
\ 13) draws its text, takes focus, and
\ Enter on it ends the run with its id, as
\ a button's does; SPIN: x y id (14) draws
\ one up-down arrow cell; PROGRESS: x y w id
\ (15) draws an empty track of w cells.
\
\ Usage:
\   S" DIALOG" LOAD-VOCAB  ALSO DIALOG
\   ( a form loaded with FORM-LOAD )
\   DIALOG-RUN .
\
\ ============================================

VOCABULARY DIALOG
DIALOG DEFINITIONS
ALSO UI-CORE
ALSO UI-PARSER
ALSO UI-EVENTS

DECIMAL
2 CONSTANT IDCANCEL
-1 CONSTANT MENU-BACK
\ The kernel's navigation block (128-143):
\ the arrows; 132-137 are kept for Home,
\ End, Page Up, Page Down, Insert, Delete.
128 CONSTANT KEY-UP
129 CONSTANT KEY-DOWN
130 CONSTANT KEY-LEFT
131 CONSTANT KEY-RIGHT

\ ---- Checkbox and radio types --------
\ Past UI-CORE's types. In their widget
\ entry: checked (0 or 1), radio group.
10 CONSTANT WT-CHECK
11 CONSTANT WT-RADIO
12 CONSTANT WT-FRAME
13 CONSTANT WT-LINK
14 CONSTANT WT-SPIN
15 CONSTANT WT-PROGRESS
18 CONSTANT CH-UPDOWN
176 CONSTANT CH-TRACK
28 CONSTANT DCW-ON
29 CONSTANT DCW-GRP
40 CONSTANT CH-LPAR
41 CONSTANT CH-RPAR
42 CONSTANT CH-STAR
120 CONSTANT CH-X

\ ---- Drop-down items -------------------
\ In a DROPBOX's widget entry: item count,
\ selected (index+1, 0 none), top row shown,
\ first item's pool offset. An item in the
\ pool: a length byte, then the text.
28 CONSTANT DLW-N
29 CONSTANT DLW-SEL
30 CONSTANT DLW-TOP
32 CONSTANT DLW-FIRST
255 CONSTANT DL-NMAX

VARIABLE DL-ITEMS
VARIABLE DL-LOST
VARIABLE DL-WTC
VARIABLE DL-POS
VARIABLE DL-OPEN
VARIABLE DL-HL
\ The DROPBOX an ITEM line may join: set by
\ the line that built it, cleared by any
\ other line that is not an ITEM.
VARIABLE DL-AT
-1 DL-AT !
-1 DL-WTC !
-1 DL-OPEN !

: DL-WA ( idx -- addr )
  WT-ESIZE * WT-BASE + ;

\ Item i of the DROPBOX at widget addr wa.
: DL-IT ( wa i -- addr len )
  SWAP DLW-FIRST + @ POOL-BASE + SWAP
  DUP 0 > IF
    0 DO DUP C@ 1 + + LOOP
  ELSE DROP THEN
  DUP 1 + SWAP C@ ;

\ Equal text; length 0 never enters a loop.
: DL-SAME? ( a1 n1 a2 n2 -- flag )
  ROT OVER <> IF DROP 2DROP FALSE EXIT THEN
  DUP 0 = IF DROP 2DROP TRUE EXIT THEN
  0 DO
    OVER I + C@ OVER I + C@ <> IF
      2DROP FALSE UNLOOP EXIT THEN
  LOOP 2DROP TRUE ;

\ ---- Reserved space (F1) --------------
\ 8 bytes each: the id (a cell), then x y
\ w h (bytes, as a widget's).
128 CONSTANT RS-MAX
CREATE RS-TAB RS-MAX 8 * ALLOT
VARIABLE RS-N
: RESERVES ( -- n ) RS-N @ ;
: RS-A ( i -- a ) 8 * RS-TAB + ;
: RS-ADD ( -- )
  RS-N @ RS-MAX < 0= IF EXIT THEN
  RS-N @ RS-A >R
  P-INT R@ 4 + C!  P-INT R@ 5 + C!
  P-INT R@ 6 + C!  P-INT R@ 7 + C!
  P-INT R> !  1 RS-N +! ;
: RS-GET ( a -- x y w h )
  DUP 4 + C@ OVER 5 + C@ 2 PICK 6 + C@
  3 PICK 7 + C@ >R >R >R >R DROP
  R> R> R> R> ;
: RESERVED ( id -- x y w h -1 | 0 )
  RS-N @ ?DUP IF 0 DO
    I RS-A @ OVER = IF
      DROP I RS-A RS-GET -1 UNLOOP EXIT THEN
  LOOP THEN DROP 0 ;

\ A line built widget WT-COUNT-1. The first
\ widget of a form zeroes the counters.
: DL-BUILT ( -- )
  WT-COUNT @ 1 = IF
    0 DL-ITEMS !  0 DL-LOST !  0 RS-N ! THEN
  -1 DL-AT !
  WT-COUNT @ 1 - DL-WA
  DUP WTO-TYPE + C@ WT-DROPBOX = IF
    WT-COUNT @ 1 - DL-AT !
    0 OVER DLW-N + C!
    0 OVER DLW-SEL + C!
    0 OVER DLW-TOP + C!
    POOL-POS @ SWAP DLW-FIRST + !
  ELSE DROP THEN ;

\ ITEM: joins DL-AT's DROPBOX, else lost.
VARIABLE DA-W
VARIABLE DA-L
VARIABLE DA-A
: DL-ADD ( addr len -- )
  DA-L ! DA-A !
  DL-AT @ 0< IF 1 DL-LOST +! EXIT THEN
  DL-AT @ DL-WA DA-W !
  DA-W @ DLW-N + C@ DL-NMAX < 0= IF
    1 DL-LOST +! EXIT THEN
  DA-L @ POOL-BASE POOL-POS @ + C!
  DA-L @ 0 > IF
    DA-A @ POOL-BASE POOL-POS @ + 1 +
    DA-L @ CMOVE
  THEN
  DA-L @ 1 + POOL-POS +!
  DA-W @ W-ADDR !
  DA-W @ DLW-SEL + C@ 0 = IF
    W-LOFF@ W-LLEN@ POOL-STR DA-A @ DA-L @
    DL-SAME? IF
      DA-W @ DLW-N + C@ 1 +
      DA-W @ DLW-SEL + C!
    THEN
  THEN
  DA-W @ DLW-N + DUP C@ 1 + SWAP C!
  1 DL-ITEMS +! ;

\ CHECK: x y "text" id, RADIO: x y "text"
\ id g, either with a trailing DISABLED: a
\ label's entry, retyped, 4 cells + text.
VARIABLE DC-T
: DC-BUILD ( type -- )
  DC-T !
  P-INT P-INT P-QUOTED ADD-LABEL
  WT-COUNT @ PL-N @ > 0= IF EXIT THEN
  DC-T @ W-TYPE!  W-LLEN@ 4 + W-W!
  P-INT W-ADDR @ WTO-CID + !
  0 W-ADDR @ DCW-ON + C!
  DC-T @ WT-RADIO = IF P-INT ELSE 0 THEN
  W-ADDR @ DCW-GRP + C!
  S" DISABLED" P-MATCH IF
    WT-COUNT @ 1 - CLR-ENABLED THEN
  DL-BUILT ;

\ FRAME: x y w h: a label's entry, retyped,
\ with no text.
: DF-BUILD ( -- )
  P-INT P-INT 0 0 ADD-LABEL
  WT-COUNT @ PL-N @ > 0= IF EXIT THEN
  WT-FRAME W-TYPE!  P-INT W-W!  P-INT W-H!
  DL-BUILT ;

\ LINK: x y "text" id: a label's entry,
\ retyped, its width the text's. SPIN: x y
\ id and PROGRESS: x y w id: entries with
\ no text.
: DK-BUILD ( -- )
  P-INT P-INT P-QUOTED ADD-LABEL
  WT-COUNT @ PL-N @ > 0= IF EXIT THEN
  WT-LINK W-TYPE!  W-LLEN@ W-W!
  P-INT W-ADDR @ WTO-CID + !  DL-BUILT ;
: DS-BUILD ( type -- )
  >R P-INT P-INT 0 0 ADD-LABEL
  WT-COUNT @ PL-N @ > 0= IF R> DROP EXIT THEN
  R@ W-TYPE!  1 W-W!
  R> WT-PROGRESS = IF P-INT W-W! THEN
  P-INT W-ADDR @ WTO-CID + !  DL-BUILT ;

\ Called by PROCESS-LINE after every line,
\ with the line's parse state.
: DL-HOOK ( -- )
  WT-COUNT @ PL-N @ > IF DL-BUILT
  ELSE
    S" ITEM:" P-MATCH IF P-QUOTED DL-ADD
    ELSE -1 DL-AT !
      S" CHECK:" P-MATCH IF WT-CHECK DC-BUILD THEN
      S" RADIO:" P-MATCH IF WT-RADIO DC-BUILD THEN
      S" FRAME:" P-MATCH IF DF-BUILD THEN
      S" RESERVE:" P-MATCH IF RS-ADD THEN
      S" LINK:" P-MATCH IF DK-BUILD THEN
      S" SPIN:" P-MATCH IF WT-SPIN DS-BUILD THEN
      S" PROGRESS:" P-MATCH IF WT-PROGRESS DS-BUILD THEN
    THEN
  THEN
  WT-COUNT @ DL-WTC !  POOL-POS @ DL-POS ! ;

\ Items count only for the form loaded
\ while DIALOG was (a later FORM-LOAD runs
\ DL-HOOK too, so the stamp follows it).
: DL-VALID? ( -- flag )
  WT-COUNT @ DL-WTC @ =
  POOL-POS @ DL-POS @ = AND ;

: DL-OWA ( -- wa ) DL-OPEN @ DL-WA ;
: DL-N ( -- n ) DL-OWA DLW-N + C@ ;
: DL-W@ ( off -- n ) DL-OWA + C@ ;
\ Rows shown: the items, cut at the
\ screen's last row under the view.
: DL-VIS ( -- n )
  DL-N 24 VIEW-Y @ + WTO-Y DL-W@ - MIN
  0 MAX ;

: DL-SCROLL ( -- )
  DL-OWA DLW-TOP +
  DL-HL @ OVER C@ < IF
    DL-HL @ SWAP C! EXIT THEN
  DL-HL @ OVER C@ DL-VIS + < 0= IF
    DL-HL @ DL-VIS - 1 + SWAP C! EXIT THEN
  DROP ;

: DL-TRY-OPEN ( -- )
  DL-VALID? 0= IF EXIT THEN
  FOCUS-IDX @ DL-WA
  DUP DLW-N + C@ 0 = IF DROP EXIT THEN
  DLW-SEL + C@ 1 - 0 MAX DL-HL !
  FOCUS-IDX @ DL-OPEN !
  DL-SCROLL ;

VARIABLE DD-A
VARIABLE DD-L
VARIABLE DD-AT
VARIABLE DD-R
\ Row i of the open list: | text |.
: DL-ROW ( i -- )
  DUP DLW-TOP DL-W@ +
  DUP DL-HL @ = IF ATTR-INV
  ELSE ATTR-NORM THEN DD-AT !
  DL-OWA SWAP DL-IT DD-L ! DD-A !
  WTO-Y DL-W@ 1 + + DD-R !
  CH-BAR ATTR-NORM WTO-X DL-W@ DD-R @
  VGA-PUTC
  WTO-W DL-W@ 2 - DUP 0 > IF
    0 DO
      I DD-L @ < IF DD-A @ I + C@
      ELSE CH-SPACE THEN
      DD-AT @ WTO-X DL-W@ 1 + I +
      DD-R @ VGA-PUTC
    LOOP
  ELSE DROP THEN
  CH-BAR ATTR-NORM
  WTO-X DL-W@ WTO-W DL-W@ + 1 -
  DD-R @ VGA-PUTC ;

: DL-DRAW ( -- )
  LOOK-XT @ IF EXIT THEN
  DL-OPEN @ 0< IF EXIT THEN
  DL-VIS DUP 0 > IF
    0 DO I DL-ROW LOOP
  ELSE DROP THEN ;

\ The box text becomes the item, cut to
\ w-3 so it never runs under the v].
: DL-CHOOSE ( -- )
  DL-OWA W-ADDR !
  DL-HL @ 1 + DL-OWA DLW-SEL + C!
  DL-OWA DL-HL @ DL-IT
  SWAP POOL-BASE - W-LOFF!
  W-W@ 3 - 0 MAX MIN W-LLEN! ;

: DL-NEXT ( -- )
  DL-HL @ 1 + DUP DL-N < 0= IF
    DROP 0 THEN DL-HL ! ;
: DL-PREV ( -- )
  DL-HL @ 1 - DUP 0< IF
    DROP DL-N 1 - THEN DL-HL ! ;

: DL-KEY ( key -- )
  DUP KEY-ESC = IF
    DROP -1 DL-OPEN ! EXIT THEN
  DUP KEY-ENTER = IF
    DROP DL-CHOOSE -1 DL-OPEN ! EXIT THEN
  DUP CH-SPACE = OVER KEY-DOWN = OR IF
    DROP DL-NEXT DL-SCROLL EXIT THEN
  DUP IC-BS = SWAP KEY-UP = OR IF
    DL-PREV DL-SCROLL THEN ;

\ ---- Checkbox and radio: draw, focus --
\ UI-CORE's RENDER-WIDGET calls DL-PAINT for
\ a type it does not know, W-ADDR and
\ RW-IDX set; UI-EVENTS' FOCUSABLE? calls
\ DL-FOCUS?. [x] or (*), then a space, then
\ the text.
: DP-PUT ( ch off attr -- )
  SWAP W-X@ + W-Y@ VGA-PUTC ;
\ A frame: cell (dx, dy) of the widget.
VARIABLE DF-W  VARIABLE DF-H
: DF-PUT ( ch dx dy -- )
  W-Y@ + >R W-X@ + RW-DIM SWAP R> VGA-PUTC ;
: DF-PAINT ( -- )
  W-W@ 1 MAX DF-W !  W-H@ 1 MAX DF-H !
  DF-H @ 1 = IF DF-W @ 0 DO
    CH-DASH I 0 DF-PUT LOOP EXIT THEN
  DF-W @ 1 = IF DF-H @ 0 DO
    CH-BAR 0 I DF-PUT LOOP EXIT THEN
  DF-W @ 0 DO
    I 0= I DF-W @ 1- = OR IF CH-PLUS
    ELSE CH-DASH THEN
    DUP I 0 DF-PUT  I DF-H @ 1- DF-PUT
  LOOP
  DF-H @ 2 - ?DUP IF 0 DO
    CH-BAR 0 I 1+ DF-PUT
    CH-BAR DF-W @ 1- I 1+ DF-PUT
  LOOP THEN ;
: DL-PAINT ( type -- )
  DUP WT-FRAME = IF DROP DF-PAINT EXIT THEN
  DUP WT-LINK = IF DROP W-LOFF@ W-LLEN@ POOL-STR
    W-X@ W-Y@ RW-ATTR DRAW-AT EXIT THEN
  DUP WT-SPIN = IF DROP CH-UPDOWN 0 0 DF-PUT EXIT THEN
  DUP WT-PROGRESS = IF DROP W-W@ 1 MAX 0 DO
    CH-TRACK I 0 DF-PUT LOOP EXIT THEN
  DUP WT-CHECK = IF DROP CH-LBRACK CH-RBRACK CH-X
  ELSE WT-RADIO = IF CH-LPAR CH-RPAR CH-STAR
  ELSE EXIT THEN THEN
  W-ADDR @ DCW-ON + C@ 0= IF DROP CH-SPACE THEN
  1 RW-ATTR DP-PUT  2 RW-ATTR DP-PUT
  0 RW-ATTR DP-PUT  CH-SPACE 3 RW-DIM DP-PUT
  W-LOFF@ W-LLEN@ POOL-STR
  W-X@ 4 + W-Y@ RW-ATTR DRAW-AT ;
: DL-FOCUS? ( type -- flag )
  DUP WT-CHECK = OVER WT-RADIO = OR
  SWAP WT-LINK = OR ;

\ Space on the focused one: a checkbox
\ flips; a radio is set and every other
\ radio of its group cleared.
: DC-ON ( wa -- a ) DCW-ON + ;
VARIABLE DS-G
: DC-SPACE ( -- )
  FOCUS-IDX @ WT-COUNT @ < 0= IF EXIT THEN
  FOCUS-IDX @ DL-WA
  DUP WTO-TYPE + C@ WT-CHECK = IF
    DC-ON DUP C@ 0= 1 AND SWAP C! EXIT THEN
  DUP WTO-TYPE + C@ WT-RADIO = 0= IF
    DROP EXIT THEN
  DUP DCW-GRP + C@ DS-G !
  WT-COUNT @ 0 DO
    I DL-WA DUP WTO-TYPE + C@ WT-RADIO =
    OVER DCW-GRP + C@ DS-G @ = AND IF
      0 OVER DC-ON C! THEN DROP
  LOOP
  1 SWAP DC-ON C! ;

\ The first checkbox or radio with control
\ ID id: checked? FALSE if there is none.
: CHECKED? ( id -- flag )
  WT-COUNT @ DUP 0 > IF
    0 DO
      I DL-WA DUP WTO-TYPE + C@ DL-FOCUS? IF
        DUP WTO-CID + @ 2 PICK = IF
          DC-ON C@ 0<> NIP UNLOOP EXIT
        THEN
      THEN DROP
    LOOP
  ELSE DROP THEN DROP FALSE ;

\ ---- Control ID to action -------------
\ Every button with control ID cid gets
\ xt; n is how many. xt 0 unwires.
VARIABLE CW-N
: CID-WIRE ( xt cid -- n )
  0 CW-N !
  WT-COUNT @ DUP 0 > IF
    0 DO
      I DL-WA
      DUP WTO-TYPE + C@ WT-BUTTON = IF
        DUP WTO-CID + @ 2 PICK = IF
          2 PICK OVER WTO-XT + !
          1 CW-N +!
        THEN
      THEN DROP
    LOOP
  ELSE DROP THEN
  2DROP CW-N @ ;
HEX

VARIABLE DR-ID
VARIABLE DR-DONE
\ What Esc returns (window.fth's DR-KEY
\ calls get IDCANCEL).
VARIABLE DR-ESC
2 DR-ESC !

\ Control ID of the focused widget.
: DR-CID ( -- id )
  FOCUS-IDX @ WT-ESIZE * WT-BASE +
  WTO-CID + @ ;

: DR-END ( id -- )
  DR-ID !  TRUE DR-DONE ! ;

\ The form's right and bottom edges: x +
\ the larger of w and the text + 2; y + 1,
\ a LIST's or a FRAME's y + h.
VARIABLE DV-R
VARIABLE DV-B
: DV-EXT ( -- )
  0 DV-R !  0 DV-B !
  WT-COUNT @ DUP 0 > IF
    0 DO
      I DL-WA W-ADDR !
      W-X@ W-W@ W-LLEN@ 2 + MAX +
      DV-R @ MAX DV-R !
      W-Y@ W-TYPE@ DUP WT-LIST = SWAP
      WT-FRAME = OR IF W-H@
      ELSE 1 THEN +
      DV-B @ MAX DV-B !
    LOOP
  ELSE DROP THEN ;

\ The view moved by dx dy, kept within
\ 0..R-80 and 0..B-25.
: DV-MOVE ( dx dy -- )
  DV-EXT
  VIEW-Y @ + DV-B @ VGA-ROWS - MIN 0 MAX
  VIEW-Y !
  VIEW-X @ + DV-R @ VGA-COLS - MIN 0 MAX
  VIEW-X ! ;

\ The focused widget's word (CID-WIRE).
: DR-XT ( -- xt )
  FOCUS-IDX @ WT-ESIZE * WT-BASE +
  WTO-XT + @ ;

: DR-KEY ( key -- )
  DUP KEY-ESC = IF
    DROP DR-ESC @ DR-END EXIT THEN
  DUP CH-SPACE = IF DROP DC-SPACE EXIT THEN
  DUP KEY-UP = IF DROP 0 -1 DV-MOVE EXIT THEN
  DUP KEY-DOWN = IF DROP 0 1 DV-MOVE EXIT THEN
  DUP KEY-LEFT = IF
    DROP -8 0 DV-MOVE EXIT THEN
  DUP KEY-RIGHT = IF
    DROP 8 0 DV-MOVE EXIT THEN
  DUP KEY-TAB = IF
    DROP FOCUS-NEXT EXIT THEN
  KEY-ENTER = IF
    FOCUSED-TYPE WT-BUTTON = IF
      DR-XT ?DUP IF EXECUTE
      ELSE DR-CID DR-END THEN
    THEN
    FOCUSED-TYPE WT-DROPBOX = IF
      DL-TRY-OPEN
    THEN
    FOCUSED-TYPE WT-LINK = IF
      DR-CID DR-END
    THEN
  THEN ;

: DR-START ( esc -- )
  DR-ESC !  0 DR-ID !  FALSE DR-DONE !
  0 VIEW-X !  0 VIEW-Y !
  -1 DL-OPEN !
  0 NEXT-FOCUSABLE
  DUP 0 < IF DROP 0 THEN
  FOCUS-IDX ! ;

\ A run inside a wired button's word
\ gives DR-ESC and the view back when it
\ ends.
: DR-RUN ( esc -- id )
  DR-ESC @ >R  VIEW-X @ >R  VIEW-Y @ >R
  DR-START
  BEGIN
    FORM-RENDER  DL-DRAW
    UI-KEY DL-OPEN @ 0< IF DR-KEY
    ELSE DL-KEY THEN
    DR-DONE @
  UNTIL
  R> VIEW-Y !  R> VIEW-X !
  PAGE  5 LOOK DROP  DR-ID @  R> DR-ESC ! ;

: DIALOG-RUN ( -- id ) IDCANCEL DR-RUN ;
: MENU-RUN ( -- id ) MENU-BACK DR-RUN ;

PREVIOUS PREVIOUS PREVIOUS
FORTH DEFINITIONS
DECIMAL
