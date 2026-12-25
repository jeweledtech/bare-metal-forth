\ hal-gfx-uefi.fth - the pixel contract on a UEFI boot:
\ PRELOAD: GFX
\ suite HAL-GFX's cases where the console is the kernel's
\ 640 by 400 panel at 0 0 (the launcher's --uefi: OVMF,
\ GRUB, multiboot2). FB-ADDR names the firmware's 32-bpp
\ framebuffer, VBE-STATUS is 5 and VBE-MODE 0 (G1).
\ U1, B1, D1 as in HAL-GFX. With the panel shown, K0:
\ FB-CON is 0 0 280 190. K1: a present leaves the cell
\ at 1 1, inside the panel, as it was and draws at 281 1,
\ beside it. K2: a box across the panel's right edge is
\ copied from the edge on; the cell inside keeps its mark
\ (put back after). K3: 0 FB-CON-SHOW hides the panel,
\ FB-CON is 0 0 0 0, and a present of the whole surface
\ now writes the cell at 1 1. The panel stays hidden to
\ the end of this file: every case after K3 draws where
\ it was (F1's pixel is at 5 3). Suite VECTOR, next in
\ the image, hides the panel for itself and leaves it as
\ it found it, hidden. Suite GFX-CON, the image's last,
\ shows it again. P1 to Z1 as in HAL-GFX, but O3: 3
\ pixels so far. All values hex.
\ hal-gfx.fth holds 21 of these cases word for word (U1
\ B1 D1 P1 F1 R1 R2 O1 O2 C1 Q1 V1 J0 J1 J2 J3 J4 J6 L1
\ L2 Z1) and the words T-7 to T-MK?: change both files.
ONLY FORTH DEFINITIONS ALSO HAL ALSO GFX HEX
SUITE HAL-GFX-UEFI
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
T{ G1 VBE-STATUS VBE-MODE FB-BPP FB-ADDR 0= FB-CON
  -> 5 0 20 0 0 0 280 190 }T
T{ U1 ' GFX-W HAL-GET ' GFX-PIXEL HAL-GET
  ' GFX-PRESENT HAL-GET GFB-BUF @ -> 0 0 0 0 }T
T{ B1 GFX-FB-BIND ' GFX-PIXEL HAL-GET ' GFB-PIXEL =
  GFB-BUF @ S" GFX-FB" REGION? -> -1 3400000 3400000 -1 }T
T{ D1 GFX-W FB-W = GFX-H FB-H = FB-W 0> FB-BPP
  -> -1 -1 -1 20 }T
T{ K0 FB-CON T-CX T-CY -> 0 0 280 190 0 0 }T
T{ K1 1 1 T-FB@ ABCDEF 1 1 GFX-PIXEL
  ABCDEF 281 1 GFX-PIXEL GFX-PRESENT
  1 1 T-FB@ = 281 1 T-FB@ -> -1 ABCDEF }T
T{ K2 27F 2 T-FB@ T-SV ! 27F 2 T-MK
  ABCDEF 27E 2 GFX-PIXEL ABCDEF 280 2 GFX-PIXEL
  GFB-DIRTY 2SWAP 2DROP GFX-PRESENT
  27F 2 T-MK? 280 2 T-FB@ T-SV @ 27F 2 T-FB!
  -> 3 1 -1 ABCDEF }T
T{ K3 0 FB-CON-SHOW FB-CON
  0 0 FB-W FB-H GFX-PRESENT-RECT 1 1 T-FB@
  -> 0 0 0 0 ABCDEF }T
T{ P1 0 GFX-CLEAR 123456 5 3 GFX-PIXEL
  GFB-BUF @ FB-W 3 * 5 + 4 * + @ 0 T-N<> -> 123456 1 }T
T{ F1 5 3 T-FB@ 123456 = GFX-PRESENT 5 3 T-FB@
  -> 0 123456 }T
T{ R1 111111 10 10 GFX-PIXEL 222222 30 10 GFX-PIXEL
  10 10 1 1 GFX-PRESENT-RECT 10 10 T-FB@ 30 10 T-FB@
  -> 111111 0 }T
T{ R2 -5 -5 FB-W A + FB-H A + GFX-PRESENT-RECT
  30 10 T-FB@ -> 222222 }T
T{ O1 -1 0 T-OFF FB-W 0 T-OFF 0 FB-H T-OFF 0 -1 T-OFF
  -> -1 -1 -1 -1 }T
T{ O2 1388 1388 T-OFF -1 -1 T-OFF FB-W FB-H T-OFF
  -> -1 -1 -1 }T
T{ O3 0 T-N<> -> 3 }T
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
T{ J6 222222 50 50 GFX-PIXEL 0 0 8 8 GFX-PRESENT-RECT
  GFB-DIRTY -> 50 50 1 1 }T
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
