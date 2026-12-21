\ dict-hole-b.fth - the colon body's hop over the reserved gap
\ refuses when its BRANCH would reach the gap (private
\ TASK_DICT_HOLE, ruling DH2a). The same test kernel as
\ dict-hole.fth: gap 58000h-59000h, AAh, read back afterwards
\ by the run's --untouched.
\ B1: a header at 57700h stays below the hole; [ ALLOT ]
\ inside the body brings HERE to 57FFCh, 4 bytes under it; the
\ next compiled token would lay its 8-byte BRANCH into the gap,
\ so it is refused, DICT FULL, an abort: the suite ends here.
\ All values hex.
ONLY FORTH DEFINITIONS HEX
SUITE HOLE-B
T{ B0 DICT-HOLE -> 58000 59000 }T
57700 HERE @ - ALLOT
T{ B1 : T-B1 [ 57FFC HERE @ - ALLOT ] 1 ; -> }T
END-SUITE
ONLY FORTH DEFINITIONS DECIMAL
