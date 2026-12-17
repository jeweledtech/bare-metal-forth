\ ============================================
\ CATALOG: GFX
\ CATEGORY: video
\ PLATFORM: x86
\ SOURCE: hand-written
\ CONFIDENCE: medium
\ REQUIRES: HAL ( HAL-SET )
\ ============================================
\
\ The pixel contract of the binding layer,
\ and its public backend, GFX-FB: a 32-bpp
\ back-buffer in RAM, copied out to the
\ framebuffer FB-ADDR names.
\
\ Usage:
\   S" GFX" LOAD-VOCAB
\   USING GFX  GFX-FB-BIND
\   HEX FF0000 64 64 GFX-PIXEL  GFX-PRESENT
\
\ Loading binds nothing. GFX-FB-BIND binds
\ the six vectors, or says why not: it
\ needs a 32-bpp framebuffer in FB-ADDR (a
\ BIOS `vbe` boot; a UEFI boot has none
\ there yet) and a mode of at most 8 MB.
\
\ ============================================

VOCABULARY GFX
GFX DEFINITIONS
ALSO HAL
HEX

\ ---- Pixel contract ----
\ GFX-W ( -- n )  GFX-H ( -- n ) the
\   drawing surface, in pixels
\ GFX-PIXEL ( color x y -- ) one pixel,
\   color 00RRGGBB; off the surface, it
\   writes nothing
\ GFX-CLEAR ( color -- ) every pixel
\ GFX-PRESENT ( -- ) make the screen show
\   the surface
\ GFX-PRESENT-RECT ( x y w h -- ) the
\   same for one rectangle, cut to the
\   surface
\ Unbound until a backend's bind word
\ runs (GFX-FB-BIND).
HAL-VECTOR GFX-W
HAL-VECTOR GFX-H
HAL-VECTOR GFX-PIXEL
HAL-VECTOR GFX-CLEAR
HAL-VECTOR GFX-PRESENT
HAL-VECTOR GFX-PRESENT-RECT

\ ---- GFX-FB: the names only ----
\ Nothing is placed, drawn or bound yet.
VARIABLE GFB-BUF
0 GFB-BUF !
: GFB-W@ ( -- n ) 0 ;
: GFB-FITS? ( w h -- flag ) DROP DROP 0 ;
: GFB-PIXEL ( color x y -- ) DROP DROP DROP ;
: GFX-FB-BIND ( -- ) ;

PREVIOUS FORTH DEFINITIONS
DECIMAL
