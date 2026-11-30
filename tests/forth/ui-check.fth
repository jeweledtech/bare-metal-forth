\ ui-check.fth - checkboxes and radio buttons in a form
\ PRELOAD: DIALOG
\ (private TASK_READ_AND_REBUILD_FORMS step 9, part 4;
\ pre-registered 2026-11-18 before the first run). DIALOG
\ reads CHECK: x y "text" id and RADIO: x y "text" id g
\ through UI-PARSER's DL-HOOK: types 10 and 11, 4 cells and
\ the text, which UI-CORE draws through DIALOG's DL-PAINT and
\ UI-EVENTS focuses through DL-FOCUS?. A checkbox draws [ ]
\ or [x], a radio ( ) or (*), a space, then the text at x+4.
\ Space toggles a checkbox, or sets a radio and clears the
\ others of its group; the dialog goes on. CHECKED? reads one
\ by control ID. The form, built line by line (' stands for
\ the quote): 0 a checkbox, 1-3 radios in groups 1 1 2, 4 a
\ disabled checkbox with no text, 5 a button.
\ C19-C24 (private TASK_READ_AND_REBUILD_FORMS F1, owner
\ 2026-11-30, pre-registered before the build): FRAME: x y w
\ h is a widget of type 12, not focusable, drawn as a box of
\ + - | (w or h of 1: a line of - or |). RESERVE: x y w h id
\ is no widget: nothing is drawn, DIALOG keeps the rectangle
\ and id; RESERVES ( -- n ) counts them and RESERVED ( id --
\ x y w h -1 | 0 ) finds one. A form's first widget clears
\ them. FFORM: 0 a title, 1-3 frames, then two reserved.
\ C25-C30 (F2, pre-registered before the build): LINK: x y
\ "text" id is type 13, focusable, its text drawn (inverse
\ when focused), Enter ending the run with its id; SPIN: x y
\ id type 14, one cell 18 (the up-down arrow); PROGRESS: x y
\ w id type 15, w cells of 176; neither of those focusable.
\ GFORM: 0 a title, 1 a link, 2 a spin, 3 a bar, 4 a button.
ONLY FORTH DEFINITIONS ALSO UI-CORE ALSO UI-PARSER
ALSO UI-EVENTS ALSO DIALOG DECIMAL
CREATE QL-BUF 64 ALLOT
: QL ( a n -- ) DUP >R QL-BUF SWAP CMOVE
  R@ 0 DO QL-BUF I + C@ 39 = IF 34 QL-BUF I + C! THEN LOOP
  QL-BUF R> PROCESS-LINE ;
: CFORM ( -- ) WT-RESET
  S" CHECK: 2 3 'Opt' 7" QL
  S" RADIO: 2 5 'A' 21 1" QL
  S" RADIO: 2 6 'B' 22 1" QL
  S" RADIO: 2 7 'C' 23 2" QL
  S" CHECK: 2 9 '' 8 DISABLED" QL
  S" BUTTON: 2 11 6 'OK' 1" QL ;
: AT@ ( c r -- ch ) VGA-AT C@ ;
: AT-A ( c r -- attr ) VGA-AT 1+ C@ ;
: TY ( i -- type ) DL-WA C@ ;
: ON@ ( i -- n ) DL-WA DCW-ON + C@ ;
: GRP@ ( i -- n ) DL-WA DCW-GRP + C@ ;
: CID@ ( i -- n ) DL-WA WTO-CID + @ ;
: SPK ( -- ) CH-SPACE DR-KEY ;
: FFORM ( -- ) WT-RESET
  S" LABEL: 0 0 'F'" QL
  S" FRAME: 2 2 5 3" QL
  S" FRAME: 10 2 4 1" QL
  S" FRAME: 16 2 1 3" QL
  S" RESERVE: 20 3 6 2 2001" QL
  S" RESERVE: 30 3 4 1 2002" QL ;
: WB ( i off -- n ) SWAP DL-WA + C@ ;
: GFORM ( -- ) WT-RESET
  S" LABEL: 0 0 'G'" QL
  S" LINK: 2 2 'Go' 31" QL
  S" SPIN: 10 2 32" QL
  S" PROGRESS: 2 4 6 33" QL
  S" BUTTON: 2 6 6 'OK' 1" QL ;
: TBK ( -- ) KEY-TAB DR-KEY ;
SUITE ui-check
T{ C1 CFORM WT-COUNT @ 0 TY 1 TY 3 TY 4 TY -> 6 10 11 11 10 }T
T{ C2 0 CID@ 1 GRP@ 2 GRP@ 3 GRP@ 3 CID@ -> 7 1 1 2 23 }T
T{ C3 0 DL-WA W-ADDR ! W-W@ 4 DL-WA W-ADDR ! W-W@ -> 7 4 }T
T{ C4 4 WIDGET-ENA? 0= 0 WIDGET-ENA? 0= -> -1 0 }T
T{ C5 10 FOCUSABLE? 11 FOCUSABLE? 12 FOCUSABLE? 1 FOCUSABLE?
  -> -1 -1 0 0 }T
T{ C6 IDCANCEL DR-START FOCUS-IDX @ FORM-RENDER 2 3 AT@
  3 3 AT@ 4 3 AT@ 5 3 AT@ 6 3 AT@ -> 0 91 32 93 32 79 }T
T{ C7 2 5 AT@ 3 5 AT@ 4 5 AT@ 6 5 AT@ 2 9 AT@
  -> 40 32 41 65 91 }T
T{ C8 2 3 AT-A 6 3 AT-A 5 3 AT-A 2 5 AT-A 2 9 AT-A
  -> 112 112 7 7 8 }T
T{ C9 SPK 0 ON@ DR-DONE @ FORM-RENDER 3 3 AT@ -> 1 0 120 }T
T{ C10 SPK 0 ON@ 7 CHECKED? -> 0 0 }T
T{ C11 TBK FOCUS-IDX @ SPK 1 ON@ 2 ON@ 3 ON@ -> 1 1 0 0 }T
T{ C12 TBK SPK 1 ON@ 2 ON@ 3 ON@ -> 0 1 0 }T
T{ C13 TBK SPK 1 ON@ 2 ON@ 3 ON@ -> 0 1 1 }T
T{ C14 SPK 3 ON@ FORM-RENDER 3 6 AT@ 3 5 AT@ 3 7 AT@
  -> 1 42 32 42 }T
T{ C15 22 CHECKED? 21 CHECKED? 23 CHECKED? 99 CHECKED?
  1 CHECKED?
  -> -1 0 -1 0 0 }T
T{ C16 TBK FOCUS-IDX @ -> 5 }T
T{ C17 KEY-ENTER DR-KEY DR-ID @ DR-DONE @ -> 1 -1 }T
T{ C18 CFORM 0 ON@ 1 ON@ 22 CHECKED? DEPTH -> 0 0 0 3 }T
T{ C19 FFORM WT-COUNT @ 1 TY 2 TY 3 TY RESERVES
  -> 4 12 12 12 2 }T
T{ C20 1 WTO-X WB 1 WTO-Y WB 1 WTO-W WB 1 WTO-H WB
  2 WTO-W WB 2 WTO-H WB 3 WTO-W WB 3 WTO-H WB
  -> 2 2 5 3 4 1 1 3 }T
T{ C21 IDCANCEL DR-START FORM-RENDER 2 2 AT@ 3 2 AT@
  6 2 AT@ 2 3 AT@ 3 3 AT@ 6 4 AT@ -> 43 45 43 124 32 43 }T
T{ C22 10 2 AT@ 13 2 AT@ 14 2 AT@ 16 2 AT@ 16 4 AT@
  16 5 AT@ -> 45 45 32 124 124 32 }T
T{ C23 2001 RESERVED 2002 RESERVED 99 RESERVED
  -> 20 3 6 2 -1 30 3 4 1 -1 0 }T
T{ C24 20 3 AT@ 25 4 AT@ CFORM RESERVES 2001 RESERVED
  -> 32 32 0 0 }T
T{ C25 GFORM WT-COUNT @ 1 TY 2 TY 3 TY -> 5 13 14 15 }T
T{ C26 13 FOCUSABLE? 14 FOCUSABLE? 15 FOCUSABLE? 1 CID@
  2 CID@ 3 CID@ -> -1 0 0 31 32 33 }T
T{ C27 IDCANCEL DR-START FOCUS-IDX @ FORM-RENDER 2 2 AT@
  3 2 AT@ 2 2 AT-A 10 2 AT@ -> 1 71 111 112 18 }T
T{ C28 2 4 AT@ 7 4 AT@ 8 4 AT@ 2 6 AT@ -> 176 176 32 91 }T
T{ C29 TBK FOCUS-IDX @ TBK FOCUS-IDX @ -> 4 1 }T
T{ C30 KEY-ENTER DR-KEY DR-ID @ DR-DONE @ -> 31 -1 }T
END-SUITE
ONLY FORTH DEFINITIONS
