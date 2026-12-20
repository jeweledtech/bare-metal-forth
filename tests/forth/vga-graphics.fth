\ vga-graphics.fth - VGA-GRAPHICS's clear and line words,
\ PRELOAD: VGA-GRAPHICS
\ read back from the card's own memory (QEMU's Bochs card,
\ 640 by 480 at 32 bpp). M1: the mode is set, the pitch is
\ 640 * 4. P1: three pixels written one at a time read
\ back: the first, a middle one, the last. C1: VGA-CLEAR
\ fills: the same three read the colour; the cell after
\ the last pixel keeps its mark. H1: VGA-HLINE, 8 long
\ from 10h: its first, a middle and its last pixel read
\ the line's colour. H2: the pixel before it and the one
\ after it keep the clear's colour. H3: a length under 1
\ draws nothing: 0 and -1 leave the pixel at x and the
\ one before it at the clear's colour. Z1: back to text
\ mode, the machine still answers. All values hex.
ONLY FORTH DEFINITIONS ALSO VGA-GRAPHICS HEX
SUITE VGA-GFX
: T-P@ ( x y -- color ) VGA-PADDR @ ;
: T-3@ ( -- first middle last ) 0 0 T-P@ 140 F0 T-P@
  27F 1DF T-P@ ;
T{ M1 280 1E0 20 VGA-MODE! VGA-LFB @ 0<> VGA-PITCH @
  -> -1 A00 }T
T{ P1 1 0 0 VGA-PIXEL! 2 140 F0 VGA-PIXEL!
  3 27F 1DF VGA-PIXEL! T-3@ -> 1 2 3 }T
T{ C1 5A5A 0 1E0 VGA-PIXEL! 112233 VGA-CLEAR T-3@
  0 1E0 T-P@ -> 112233 112233 112233 5A5A }T
T{ H1 AABBCC 10 20 8 VGA-HLINE 10 20 T-P@ 13 20 T-P@
  17 20 T-P@ -> AABBCC AABBCC AABBCC }T
T{ H2 F 20 T-P@ 18 20 T-P@ -> 112233 112233 }T
T{ H3 AABBCC 10 30 0 VGA-HLINE AABBCC 10 30 -1 VGA-HLINE
  10 30 T-P@ F 30 T-P@ -> 112233 112233 }T
T{ Z1 VGA-TEXT 1 2 + -> 3 }T
END-SUITE
ONLY FORTH DEFINITIONS
DECIMAL
