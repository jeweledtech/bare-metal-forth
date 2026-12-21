\ dict-hole.fth - the dictionary steps over a reserved gap
\ (private TASK_DICT_HOLE, FUTURE-TODO 107, rulings DH1-DH3,
\ DH8). Booted only on the test kernel built with
\ DICT_HOLE_PLANT 58000h and DICT_HOLE_END 88000h (never
\ shipped): its kept map is the HP's UEFI layout, type 1 to
\ 58000h, one reserved page, type 1 59000h-88000h, and the page
\ is filled with AAh at boot. The run's --untouched reads it
\ back afterwards: every byte still AAh.
\ H0, H1: the ceiling is the next type-1 entry's end, the hole
\ the reserved page.
\ H2: a colon body that comes within DICT_BACKSTOP (800h) of
\ the hole lays BRANCH over it and goes on past it: the header
\ at 57780h stays below, 40 tokens of 1+ run across the hop.
\ H3: a header that would start that close starts past it.
\ H4: CREATE + an ALLOT that would cross the hole is refused,
\ DICT FULL, an abort: the suite ends here.
\ Each case moves HERE back below the hole with a negative
\ ALLOT (no MARKER: its check reads the runner's own cells).
\ The order keeps the chain whole: H3's header at 59000h lays
\ over T-BR's body past the hop, never over a header, and
\ T-BR is not run again; H4's header at 57000h is below them.
\ All values hex.
ONLY FORTH DEFINITIONS HEX
SUITE HOLE
T{ H0 DICT-CEIL -> 88000 }T
T{ H1 DICT-HOLE -> 58000 59000 }T
57780 HERE @ - ALLOT
: T-BR 0
  1+ 1+ 1+ 1+ 1+ 1+ 1+ 1+ 1+ 1+ 1+ 1+ 1+ 1+ 1+ 1+ 1+ 1+ 1+ 1+
  1+ 1+ 1+ 1+ 1+ 1+ 1+ 1+ 1+ 1+ 1+ 1+ 1+ 1+ 1+ 1+ 1+ 1+ 1+ 1+ ;
T{ H2 T-BR ' T-BR 58000 < HERE @ 59000 > -> 28 -1 -1 }T
57F00 HERE @ - ALLOT CREATE T-HD
T{ H3 LATEST @ -> 59000 }T
57000 HERE @ - ALLOT CREATE T-AL
T{ H4 2000 ALLOT -> }T
END-SUITE
ONLY FORTH DEFINITIONS DECIMAL
