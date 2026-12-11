\ ============================================
\ CATALOG: MOUSE-UI
\ CATEGORY: gui
\ PLATFORM: x86
\ SOURCE: hand-written
\ CONFIDENCE: medium
\ REQUIRES: PS2-MOUSE ( MOUSE-INIT MOUSE-CLICKS MOUSE-WHEEL )
\ REQUIRES: UI-CORE ( VGA-AT WT-COUNT VIEW-X )
\ REQUIRES: UI-EVENTS ( UI-KEY-XT FOCUS-IDX IC-BS )
\ REQUIRES: DIALOG ( DL-OPEN DL-HL WT-CHECK )
\ ============================================
\
\ The mouse in forms: a pointer on the 80x25
\ text screen, and a left click on a widget
\ fed to the form as the key that widget
\ answers to, so the form never knows which
\ device it came from.
\
\ The pointer is the cell under it with its
\ colours swapped. The mouse's position
\ (PS2-MOUSE, MOUSE-XMAX by MOUSE-YMAX
\ units, default 640x480) is kept on the
\ screen and scaled to a cell.
\
\ A click on:
\   a checkbox or radio  focus, then Space
\   a button, link, or
\   drop-down box        focus, then Enter
\   an input field       focus only
\   a row of an open
\   drop-down list       that row, Enter
\   off an open list     Esc (closes it)
\   anything else        nothing
\
\ A right click anywhere is Esc: it closes
\ an open list, else cancels the form.
\ The wheel (PS2-MOUSE's MOUSE-WHEEL?
\ mice) moves the highlight of an open
\ drop-down list a row a notch: toward
\ the user Space (next), away Backspace
\ (previous). Anywhere else it is
\ ignored.
\
\ MOUSE-ON puts PTR-KEY in UI-EVENTS'
\ UI-KEY, which FORM-RUN, DIALOG-RUN,
\ MENU-RUN and WINDOW's form and dialog
\ handlers read keys through. Inside
\ PTR-KEY the kernel's MOUSE-KEY is
\ KEY-MOUSE, so a mouse packet wakes KEY;
\ everywhere else it is 0 and the console
\ never sees the mouse.
\
\ Usage:
\   S" MOUSE-UI" LOAD-VOCAB  ALSO MOUSE-UI
\   MOUSE-ON     mouse in every form loop
\   MOUSE-OFF    keys only again
\   col row WIDGET-AT ( -- idx | -1 )
\
\ ============================================

VOCABULARY MOUSE-UI
MOUSE-UI DEFINITIONS
ALSO PS2-MOUSE
ALSO UI-CORE
ALSO UI-EVENTS
ALSO DIALOG
DECIMAL

\ What KEY returns for a mouse packet while
\ PTR-KEY waits. No key decodes to it.
240 CONSTANT KEY-MOUSE
\ Colours swapped: 07 <-> 70.
119 CONSTANT PTR-SWAP
1 CONSTANT BTN-LEFT
2 CONSTANT BTN-RIGHT

\ ---- Position ---------------------------
VARIABLE PTR-COL
VARIABLE PTR-ROW

\ The mouse's x kept in 0..XMAX-1 and its
\ y in -(YMAX-1)..0 (a PS/2 y grows up the
\ screen), written back so it never drifts
\ off the edge.
: PTR-CLAMP ( -- )
  MOUSE-X-VAR @ 0 MAX MOUSE-XMAX @ 1- MIN
  MOUSE-X-VAR !
  MOUSE-Y-VAR @ 0 MIN MOUSE-YMAX @ 1- NEGATE MAX
  MOUSE-Y-VAR ! ;

: PTR-CELL ( -- )
  PTR-CLAMP
  MOUSE-X-VAR @ VGA-COLS * MOUSE-XMAX @ /
  PTR-COL !
  MOUSE-Y-VAR @ NEGATE VGA-ROWS * MOUSE-YMAX @ /
  PTR-ROW ! ;

\ The pointer to the middle of a cell, as
\ the mouse's position.
: PTR-SET ( col row -- )
  2 * 1+ MOUSE-YMAX @ * VGA-ROWS 2 * /
  NEGATE MOUSE-Y-VAR !
  2 * 1+ MOUSE-XMAX @ * VGA-COLS 2 * /
  MOUSE-X-VAR !
  PTR-CELL ;

\ ---- Drawing ----------------------------
\ The attribute byte the pointer swapped,
\ and its address; -1 when none is drawn.
VARIABLE PTR-SAVED  -1 PTR-SAVED !
VARIABLE PTR-ADDR

: PTR-HIDE ( -- )
  PTR-SAVED @ 0< IF EXIT THEN
  PTR-SAVED @ PTR-ADDR @ C!
  -1 PTR-SAVED ! ;

: PTR-SHOW ( -- )
  PTR-HIDE
  PTR-COL @ PTR-ROW @ VGA-AT 1+
  DUP PTR-ADDR !
  C@ DUP PTR-SAVED !
  PTR-SWAP XOR PTR-ADDR @ C! ;

\ After a form is drawn the old cell is
\ gone: forget it, do not restore it.
: PTR-FRESH ( -- )
  -1 PTR-SAVED !  PTR-SHOW ;

\ ---- Hit-testing ------------------------
VARIABLE HT-C
VARIABLE HT-R
VARIABLE HT-IDX

\ Columns a widget covers from its x:
\ DIALOG's types (checkbox, radio, link
\ and on) keep their exact width in w;
\ UI-CORE's the larger of w and the text
\ and its brackets.
: HT-WIDTH ( -- n )
  W-TYPE@ WT-CHECK < IF
    W-W@ W-LLEN@ 2 + MAX EXIT THEN
  W-W@ ;

\ True when form cell HT-C HT-R is on the
\ widget at W-ADDR.
: HT-ON? ( -- flag )
  HT-R @ W-Y@ = 0= IF FALSE EXIT THEN
  HT-C @ W-X@ < IF FALSE EXIT THEN
  HT-C @ W-X@ HT-WIDTH + < ;

\ The widget a click at screen cell col
\ row reaches: the first visible, enabled,
\ focusable one there, or -1.
: WIDGET-AT ( col row -- idx )
  VIEW-Y @ + HT-R !  VIEW-X @ + HT-C !
  -1 HT-IDX !
  WT-COUNT @ DUP 0 > IF
    0 DO
      HT-IDX @ 0< IF
        I WT-ESIZE * WT-BASE + W-ADDR !
        W-TYPE@ FOCUSABLE? IF
          W-DW@ DW-VIS-ENA AND DW-VIS-ENA = IF
            HT-ON? IF I HT-IDX ! THEN
          THEN
        THEN
      THEN
    LOOP
  ELSE DROP THEN
  HT-IDX @ ;

\ ---- Clicks -----------------------------
\ The row of the open drop-down list at
\ screen row, or -1 when the click is off
\ it.
: LIST-ROW ( col row -- i )
  VIEW-Y @ + SWAP VIEW-X @ + SWAP
  WTO-Y DL-W@ 1+ -
  DUP 0< OVER DL-VIS < 0= OR IF
    2DROP -1 EXIT THEN
  SWAP WTO-X DL-W@ -
  DUP 0< SWAP WTO-W DL-W@ < 0= OR IF
    DROP -1 EXIT THEN ;

\ A click on the open list: the row clicked
\ is chosen (Enter); off it, Esc.
: LIST-CLICK ( -- key )
  PTR-COL @ PTR-ROW @ LIST-ROW
  DUP 0< IF DROP KEY-ESC EXIT THEN
  DLW-TOP DL-W@ + DL-HL !  KEY-ENTER ;

: CLICK-KEY ( type -- key )
  DUP WT-CHECK = OVER WT-RADIO = OR IF
    DROP CH-SPACE EXIT THEN
  WT-INPUT = IF 0 EXIT THEN
  KEY-ENTER ;

\ The buttons pressed since the last packet
\ PTR-KEY took, read once for both.
VARIABLE PTR-BTNS
\ Wheel notches not yet turned into keys.
VARIABLE PTR-WHEEL

\ A click: the key it stands for and
\ true, or false when it reaches nothing.
\ Right is Esc; left as the table above.
: PTR-CLICK ( -- key true | false )
  PTR-BTNS @ BTN-RIGHT AND IF
    KEY-ESC TRUE EXIT THEN
  PTR-BTNS @ BTN-LEFT AND 0= IF
    FALSE EXIT THEN
  DL-OPEN @ 0< 0= IF LIST-CLICK TRUE EXIT THEN
  PTR-COL @ PTR-ROW @ WIDGET-AT
  DUP 0< IF DROP FALSE EXIT THEN
  DUP FOCUS-IDX !
  WT-ESIZE * WT-BASE + C@ CLICK-KEY TRUE ;

\ ---- The key word -----------------------
\ UI-KEY's word while MOUSE-ON: a key, or
\ the key a click stands for. MOUSE-KEY
\ goes back to what it was, so a form run
\ inside another's KEY (Ctrl+W) leaves the
\ outer one still woken by the mouse.
\ One notch of the wheel as a key and true,
\ while a list is open and notches wait;
\ with no list open they are dropped.
: WHEEL-KEY ( -- key true | false )
  DL-OPEN @ 0< IF 0 PTR-WHEEL ! FALSE EXIT THEN
  PTR-WHEEL @ 0> IF -1 PTR-WHEEL +!
    CH-SPACE TRUE EXIT THEN
  PTR-WHEEL @ 0< IF 1 PTR-WHEEL +!
    IC-BS TRUE EXIT THEN
  FALSE ;

: PTR-KEY ( -- key )
  WHEEL-KEY IF EXIT THEN
  PTR-CELL PTR-FRESH
  BEGIN
    MOUSE-KEY @ >R
    KEY-MOUSE MOUSE-KEY !  KEY
    R> MOUSE-KEY !
    DUP KEY-MOUSE =
  WHILE
    DROP MOUSE-ACK
    MOUSE-CLICKS PTR-BTNS !
    MOUSE-WHEEL PTR-WHEEL +!
    PTR-CELL PTR-SHOW
    PTR-CLICK IF PTR-HIDE EXIT THEN
    WHEEL-KEY IF PTR-HIDE EXIT THEN
  REPEAT
  PTR-HIDE ;

\ ---- On and off -------------------------
: MOUSE-ON ( -- )
  MOUSE-INIT
  VGA-COLS 2 / VGA-ROWS 2 / PTR-SET
  0 MOUSE-CLICK-VAR !  MOUSE-ACK
  0 MOUSE-WHEEL-VAR !  0 PTR-WHEEL !
  ['] PTR-KEY UI-KEY-XT ! ;

: MOUSE-OFF ( -- )
  0 UI-KEY-XT !  0 MOUSE-KEY ! ;

PREVIOUS PREVIOUS PREVIOUS PREVIOUS
FORTH DEFINITIONS
DECIMAL
