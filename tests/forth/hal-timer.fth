\ hal-timer.fth - the binding layer's timer contract (HAL):
\ PRELOAD: PIT-TIMER
\ TICKS, TICK-HZ and MS, and PIT-TIMER's part in it.
\ H1: both vectors bound at load. H2: TICKS moves. H3:
\ TICK-HZ is the rate the kernel set at boot, 100. H4:
\ 0 MS returns and leaves nothing. H5: 50 MS takes 6 ticks
\ at 100 a second (5 and one more, so never less than 50
\ ms; 7 allowed for a tick between the wait's end and the
\ reading). H6: 1 MS takes 2. W1: the same wait with
\ TICK-COUNT set 3 short of its wrap: it ends, the count
\ small again. U1: TICK-HZ bound to a word giving 0: MS
\ prints "MS: tick rate unknown" and returns at once, a
\ 5 s wait not made: under 50 ticks, a tenth of it (the
\ line's print and scroll take 2 ticks or more on a UEFI
\ framebuffer); the rate bound back.
\ P1: 50 PIT-INIT binds TICK-HZ to the rate it set. P2:
\ 100 MS is then 6 ticks. P3: MS-WAIT across the wrap
\ ends. P4: 100 PIT-INIT, TICK-HZ 100. P5: the timer chip
\ reads mode 3 (status bits 3-1), as the kernel sets it.
\ K1: TIMER-POLL, the kernel's tick check without its
\ warning, gives -1; with IRQ0 masked at the interrupt
\ controller, 0, after a second of the clock chip. C1:
\ HAL-BIND-TIMER with IRQ0 masked binds TICK-HZ to 0, and
\ prints nothing: the kernel's warning at boot is the one
\ warning; with IRQ0 back, to 100.
ONLY FORTH DEFINITIONS ALSO HAL ALSO PIT-TIMER DECIMAL
SUITE HAL-TIMER
: T-Z ( -- 0 ) 0 ;
: T-MOVES ( -- f ) TICKS 4000000 BEGIN OVER TICKS <> IF
  DROP DROP -1 EXIT THEN 1- DUP 0= UNTIL DROP DROP 0 ;
: T-EL ( ms -- ticks ) TICKS SWAP MS TICKS SWAP - ;
: T-67 ( n -- f ) DUP 5 > SWAP 8 < AND ;
: T-M ( -- ) 33 INB 1 OR 33 OUTB ;
: T-U ( -- ) 33 INB 254 AND 33 OUTB ;
T{ H1 ' TICKS HAL-GET 0= ' TICK-HZ HAL-GET 0= -> 0 0 }T
T{ H2 T-MOVES -> -1 }T
T{ H3 TICK-HZ TICK-HZ-BOOT -> 100 100 }T
T{ H4 0 MS -> }T
T{ H5 50 T-EL T-67 -> -1 }T
T{ H6 1 T-EL DUP 1 > SWAP 4 < AND -> -1 }T
T{ W1 -3 TICK-COUNT ! 50 T-EL T-67 TICKS 100 < -> -1 -1 }T
T{ U1 ' T-Z ' TICK-HZ HAL-SET TICK-HZ 5000 T-EL 50 <
  ' TICK-HZ-BOOT ' TICK-HZ HAL-SET -> 0 -1 }T
T{ P1 50 PIT-INIT TICK-HZ TICKS/SEC @ -> 50 50 }T
T{ P2 100 T-EL T-67 -> -1 }T
T{ P3 -3 TICK-COUNT ! 100 MS-WAIT TICKS 100 < -> -1 }T
T{ P4 100 PIT-INIT TICK-HZ -> 100 }T
T{ P5 226 67 OUTB 64 INB 14 AND -> 6 }T
T{ K1 TIMER-POLL T-M TIMER-POLL T-U -> -1 0 }T
T{ C1 T-M HAL-BIND-TIMER T-U TICK-HZ HAL-BIND-TIMER TICK-HZ
  -> 0 100 }T
END-SUITE
ONLY FORTH DEFINITIONS
DECIMAL
