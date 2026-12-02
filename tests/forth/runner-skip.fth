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
