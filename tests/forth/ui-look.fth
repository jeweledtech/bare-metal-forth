\ ui-look.fth - the graphics look of the shared screen parts
\ PRELOAD: UI-LOOK
\ SETUP: UI-LOOK LOOK-FONT
\ (UI-LOOK), on a boot with a 32-bpp framebuffer: a BIOS
\ `vbe` boot and a UEFI boot. The form: 0 a button at 4 2,
\ 8 cells wide, 1 a checkbox at 4 4, which has the focus.
\ The font is read on the start line (LOOK-FONT): its
\ blocks are not read from block text.
\ A1: LOOK-ON is true and UI-CORE's LOOK-XT is set. A2:
\ FORM-RENDER draws the form in pixels: the button's dark
\ edge and its light one inside it lie at its first
\ cell's corner, and the middle of the checkbox's cell is
\ its white box. A3: the pointer put on those two cells'
\ middle pixels is in a cell where a click finds the
\ button, and the checkbox. A4: LOOK-OFF clears LOOK-XT,
\ the console's panel is shown again, and FORM-RENDER
\ writes text cells: a [ where each of the two begins.
\ All values hex.
ONLY FORTH DEFINITIONS ALSO UI-CORE ALSO UI-PARSER
ALSO UI-EVENTS ALSO PS2-MOUSE ALSO MOUSE-UI ALSO GFX
ALSO UI-LOOK HEX
SUITE UI-LOOK
CREATE T-QB 40 ALLOT
: T-QL ( a n -- ) DUP >R T-QB SWAP CMOVE
  R@ 0 DO T-QB I + C@ 27 = IF 22 T-QB I + C! THEN LOOP
  T-QB R> PROCESS-LINE ;
: T-FORM ( -- ) WT-RESET S" BUTTON: 4 2 8 'Go' 1" T-QL
  S" CHECK: 4 4 'Tick' 7" T-QL 1 FOCUS-IDX ! ;
: T-PIX ( x y -- color ) GFB-W @ * + 4 * GFB-BUF @ + @ ;
: T-MID ( col row -- x y ) PY LK-CH @ 2 / +
  SWAP PX LK-CW @ 2 / + SWAP ;
: T-PTR ( x y -- ) MOUSE-YMAX @ * GFX-H 1- + GFX-H /
  NEGATE MOUSE-Y-VAR !
  MOUSE-XMAX @ * GFX-W 1- + GFX-W / MOUSE-X-VAR ! PTR-CELL ;
: T-HIT ( col row -- idx ) T-MID T-PTR
  PTR-COL @ PTR-ROW @ WIDGET-AT ;
: T-CH ( col row -- c ) 50 * + 2 * SCREEN + C@ ;
T{ A1 LOOK-ON LOOK-XT @ 0<> -> -1 -1 }T
T{ A2 T-FORM FORM-RENDER 4 PX 2 PY 2 + T-PIX
  4 PX 1+ 2 PY 3 + T-PIX 4 4 T-MID T-PIX
  -> 8A877E FFFFFF FFFFFF }T
T{ A3 280 1E0 MOUSE-BOUNDS! 4 2 T-HIT 4 4 T-HIT -> 0 1 }T
T{ A4 LOOK-OFF LOOK-XT @ FB-CON 2SWAP 2DROP FORM-RENDER
  4 2 T-CH 4 4 T-CH -> 0 280 190 5B 5B }T
END-SUITE
ONLY FORTH DEFINITIONS
DECIMAL
