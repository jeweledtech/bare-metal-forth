\ hal-gfx.fth - the binding layer's pixel contract (HAL):
\ PRELOAD: GFX
\ GFX-W GFX-H GFX-PIXEL GFX-CLEAR GFX-PRESENT
\ GFX-PRESENT-RECT, bound by GFX-FB-BIND to GFX-FB, a
\ 32-bpp back-buffer in RAM. The machine is booted as a
\ BIOS `vbe` boot (the launcher's --vbe): FB-ADDR names a
\ 32-bpp framebuffer, the console is the bottom-right
\ panel. U1: loading bound nothing. B1: GFX-FB-BIND binds,
\ the buffer is the region GFX-FB at 3400000. D1: GFX-W
\ and GFX-H are FB-W and FB-H. P1: one pixel is one cell,
\ at y * w + x. F1: it is on the framebuffer after
\ GFX-PRESENT, not before. K0: the console's panel is 640
\ by 400, at the right edge. K1: a present leaves the
\ panel alone and draws beside it. R1: GFX-PRESENT-RECT
\ copies its rectangle only. R2: a rectangle larger than
\ the surface is cut to it. O1, O2: a pixel off the
\ surface writes nothing: the cell a write that was not
\ clipped would reach (T-OFF marks it and puts it back)
\ keeps its mark: x -1, x = w, y = h, y -1, 5000 5000,
\ -1 -1, w h. Four of those cells lie outside the region
\ GFX-FB: x -1, y -1 and -1 -1 below 3400000, 5000 5000
\ above its end. T-OFF puts back what each held, so the
\ memory there is as it was after each case.
\ O3: the buffer holds the 5 pixels set so
\ far and no other. C1: GFX-CLEAR fills every cell, and
\ the cell after the last keeps its mark. Q1: 1920 by
\ 1080 and 2048 by 1024 (8 MB) fit, 2049 by 1024 does
\ not. V1: a rebinding is seen on the next call.
\ The dirty box, GFB-DIRTY ( -- x y w h ). T-MK marks a
\ cell of the framebuffer itself, T-MK? reads it back: a
\ present that does not copy a cell leaves its mark. J0:
\ after a present the box is empty. J1: one pixel: the
\ box is that pixel; the present writes its cell and not
\ the four cells beside it; the box is empty again. J2: a
\ second present with nothing drawn writes nothing. J3:
\ two pixels: the box is their bounding box, a pixel off
\ the surface does not grow it; the present copies the
\ box's far column and leaves the cells one past it. J4:
\ GFX-CLEAR marks the whole surface and the present
\ copies all of it. J5: a box that lies across the edge
\ of the console's panel is copied up to the panel; the
\ cell inside keeps its mark (put back after). J6:
\ GFX-PRESENT-RECT leaves the box as it is. H1: on this
\ boot the text screen of the display contract, FB-BASE,
\ is the kernel's SCREEN, not B8000. L1: GFX-FILL fills
\ its rectangle and no cell beside it, and the box is the
\ rectangle. L2: a rectangle across an edge is cut to the
\ surface; one off the surface, or of no width, writes
\ nothing: 0B cells are set in all. Z1: the screen is
\ left black. All values hex.
\ hal-gfx-uefi.fth holds 21 of these cases word for word
\ (U1 B1 D1 P1 F1 R1 R2 O1 O2 C1 Q1 V1 J0 J1 J2 J3 J4 J6
\ L1 L2 Z1) and the words T-7 to T-MK?: change both
\ files.
ONLY FORTH DEFINITIONS ALSO HAL ALSO GFX HEX
SUITE HAL-GFX
: T-7 ( -- 7 ) 7 ;
: T-A ( x y -- addr ) FB-W * + 4 * GFB-BUF @ + ;
: T-FB@ ( x y -- color ) FB-PITCH * SWAP 4 * + FB-ADDR + @ ;
: T-N<> ( color -- n ) 0 FB-W FB-H * 0 DO
  OVER GFB-BUF @ I 4 * + @ <> IF 1+ THEN LOOP SWAP DROP ;
: T-OFF ( x y -- f ) 2DUP T-A DUP @ >R A5A5A5A5 OVER ! >R
  FF00FF -ROT GFX-PIXEL R@ @ A5A5A5A5 = R> R> SWAP ! ;
: T-CLR ( color -- f ) 0 FB-H T-A DUP @ >R A5A5A5A5 OVER !
  >R GFX-CLEAR R@ @ A5A5A5A5 = R> R> SWAP ! ;
: T-CX ( -- x ) FB-CON DROP DROP DROP ;
: T-CY ( -- y ) FB-CON DROP DROP SWAP DROP ;
: T-FB! ( color x y -- ) FB-PITCH * SWAP 4 * + FB-ADDR + ! ;
: T-MK ( x y -- ) A5A5A5 -ROT T-FB! ;
: T-MK? ( x y -- f ) T-FB@ A5A5A5 = ;
VARIABLE T-SV
T{ U1 ' GFX-W HAL-GET ' GFX-PIXEL HAL-GET
  ' GFX-PRESENT HAL-GET GFB-BUF @ -> 0 0 0 0 }T
T{ B1 GFX-FB-BIND ' GFX-PIXEL HAL-GET ' GFB-PIXEL =
  GFB-BUF @ S" GFX-FB" REGION? -> -1 3400000 3400000 -1 }T
T{ D1 GFX-W FB-W = GFX-H FB-H = FB-W 0> FB-BPP
  -> -1 -1 -1 20 }T
T{ P1 0 GFX-CLEAR 123456 5 3 GFX-PIXEL
  GFB-BUF @ FB-W 3 * 5 + 4 * + @ 0 T-N<> -> 123456 1 }T
T{ F1 5 3 T-FB@ 123456 = GFX-PRESENT 5 3 T-FB@
  -> 0 123456 }T
T{ K0 FB-CON ROT DROP ROT DROP T-CX FB-W 280 - =
  -> 280 190 -1 }T
T{ K1 ABCDEF T-CX 1+ T-CY 1+ GFX-PIXEL
  ABCDEF T-CX 1- T-CY 1+ GFX-PIXEL GFX-PRESENT
  T-CX 1+ T-CY 1+ T-FB@ ABCDEF =
  T-CX 1- T-CY 1+ T-FB@ -> 0 ABCDEF }T
T{ R1 111111 10 10 GFX-PIXEL 222222 30 10 GFX-PIXEL
  10 10 1 1 GFX-PRESENT-RECT 10 10 T-FB@ 30 10 T-FB@
  -> 111111 0 }T
T{ R2 -5 -5 FB-W A + FB-H A + GFX-PRESENT-RECT
  30 10 T-FB@ -> 222222 }T
T{ O1 -1 0 T-OFF FB-W 0 T-OFF 0 FB-H T-OFF 0 -1 T-OFF
  -> -1 -1 -1 -1 }T
T{ O2 1388 1388 T-OFF -1 -1 T-OFF FB-W FB-H T-OFF
  -> -1 -1 -1 }T
T{ O3 0 T-N<> -> 5 }T
T{ C1 55AA33 T-CLR 55AA33 T-N<> GFB-BUF @ @
  FB-W 1- FB-H 1- T-A @ -> -1 0 55AA33 55AA33 }T
T{ Q1 780 438 GFB-FITS? 800 400 GFB-FITS?
  801 400 GFB-FITS? -> -1 -1 0 }T
T{ V1 ' T-7 ' GFX-W HAL-SET GFX-W
  ' GFB-W@ ' GFX-W HAL-SET GFX-W FB-W = -> 7 -1 }T
T{ J0 0 GFX-CLEAR GFX-PRESENT GFB-DIRTY -> 0 0 0 0 }T
T{ J1 2F 20 T-MK 31 20 T-MK 30 1F T-MK 30 21 T-MK
  123456 30 20 GFX-PIXEL GFB-DIRTY GFX-PRESENT
  30 20 T-FB@ 2F 20 T-MK? 31 20 T-MK? AND 30 1F T-MK? AND
  30 21 T-MK? AND GFB-DIRTY
  -> 30 20 1 1 123456 -1 0 0 0 0 }T
T{ J2 30 20 T-MK GFX-PRESENT 30 20 T-MK? 2F 20 T-MK?
  -> -1 -1 }T
T{ J3 111111 10 40 GFX-PIXEL 111111 18 44 GFX-PIXEL
  111111 -5 -5 GFX-PIXEL 111111 FB-W FB-H GFX-PIXEL
  GFB-DIRTY 19 40 T-MK 10 45 T-MK 18 40 T-MK GFX-PRESENT
  19 40 T-MK? 10 45 T-MK? 18 40 T-FB@ 18 44 T-FB@
  -> 10 40 9 5 -1 -1 0 111111 }T
T{ J4 55AA33 GFX-CLEAR GFB-DIRTY FB-H = SWAP FB-W = AND
  GFX-PRESENT 0 0 T-FB@ FB-W 1- 0 T-FB@ 0 FB-H 1- T-FB@
  2F 20 T-FB@ 19 40 T-FB@ GFB-DIRTY
  -> 0 0 -1 55AA33 55AA33 55AA33 55AA33 55AA33 0 0 0 0 }T
T{ J5 T-CX T-CY 1+ T-FB@ T-SV ! T-CX T-CY 1+ T-MK
  ABCDEF T-CX 1+ T-CY 1+ GFX-PIXEL
  ABCDEF T-CX 1- T-CY 1+ GFX-PIXEL GFB-DIRTY 2SWAP 2DROP
  GFX-PRESENT T-CX T-CY 1+ T-MK? T-CX 1- T-CY 1+ T-FB@
  T-SV @ T-CX T-CY 1+ T-FB! -> 3 1 -1 ABCDEF }T
T{ J6 222222 50 50 GFX-PIXEL 0 0 8 8 GFX-PRESENT-RECT
  GFB-DIRTY -> 50 50 1 1 }T
T{ H1 FB-BASE SCREEN = SCREEN B8000 =
  -> -1 0 }T
T{ L1 0 GFX-CLEAR GFX-PRESENT 445566 4 6 3 2 GFX-FILL
  4 6 T-A @ 6 7 T-A @ 7 6 T-A @ 4 8 T-A @ 3 6 T-A @
  GFB-DIRTY -> 445566 445566 0 0 0 4 6 3 2 }T
T{ L2 778899 -2 -2 4 4 GFX-FILL 1 1 T-A @ 2 2 T-A @
  778899 FB-W 1- FB-H 1- 5 5 GFX-FILL
  FB-W 1- FB-H 1- T-A @ 111111 FB-W 0 1 1 GFX-FILL
  111111 9 9 0 5 GFX-FILL 0 T-N<>
  -> 778899 0 778899 0B }T
T{ Z1 0 GFX-CLEAR GFX-PRESENT 5 3 T-FB@ -> 0 }T
END-SUITE
ONLY FORTH DEFINITIONS
DECIMAL
