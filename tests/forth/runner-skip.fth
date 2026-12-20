\ runner-skip.fth - the runner's own check (private FUTURE-TODO
\ entry 27, owner 2026-12-01): after a suite's first failure,
\ every later case is skipped whole, to its }T, whether it takes
\ one line or more, and no case is split across two blocks
\ (make-test-image.py pads a case into the next block).
\ S1 fails on purpose; S2-S5 would pass, but are all skipped.
\ forth_launch.py expects RESULT RUNNER-SKIP FAIL case S1 1/5
\ and one FAIL line for the suite. A stray second line of a
\ two-line case fails by itself (-> with nothing measured).
DECIMAL
SUITE RUNNER-SKIP
T{ S1 1 -> 2 }T
T{ S2 2 2 +
  -> 4 }T
\ S3 starts on the first block's last line, line 16:
T{ S3 2 3 +
  -> 5 }T
T{ S4 4 5 +
  -> 9 }T
T{ S5 7 -> 7 }T
END-SUITE
\ RUNNER-WIDE (private TASK_X64_FIRST_LEAF 19b, owner
\ 2026-12-03): a case with more than 16 results fails by name.
\ The runner keeps 16 (T-ACT); W1's 17 were dropped and its
\ expected values compared with W0's stale ones and the cell
\ after T-ACT, so it passed by accident. forth_launch.py
\ expects RESULT RUNNER-WIDE FAIL case W1 2/3.
SUITE RUNNER-WIDE
T{ W0 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16
  -> 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 }T
T{ W1 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0
  -> T-ACT 16 CELLS + @
  1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 }T
T{ W2 7 -> 7 }T
END-SUITE
\ RUNNER-PEAK0, RUNNER-PEAK (private TASK_X64_FIRST_LEAF 91,
\ rulings BN2, BP5): the floor is on the suite's lowest free
\ dictionary (PEAK), not only on what is free at its end.
\ Each takes the dictionary up to a line and gives it back
\ inside one case; T-PK samples HERE at the top. At 8192 B
\ free the suite passes; at 8191 it fails by name, case
\ DICT, though its ROOM is what it was. forth_launch.py
\ expects RESULT RUNNER-PEAK FAIL case DICT 2/1. The line is
\ the runner's T-DLIM, the boot's ceiling (private
\ TASK_DICT_CEILING, ruling FC11), not a literal.
SUITE RUNNER-PEAK0
T{ P0 T-DLIM HERE @ - 8192 - DUP ALLOT T-PK NEGATE ALLOT
  -> }T
END-SUITE
SUITE RUNNER-PEAK
T{ P1 T-DLIM HERE @ - 8191 - DUP ALLOT T-PK NEGATE ALLOT
  -> }T
END-SUITE
