\ put-away.fth - PUT-AWAY: a part loaded, then taken out again
\ PRELOAD: PUT-AWAY
\ The parts are made here by hand between PA-OPEN and PA-CLOSE,
\ at the top level, as MARKER's suite does; the cases read the
\ flags in RS. VA holds HERE, LATEST, FORTH's newest and the
\ vector chain before a part, negated.
\ A1: a part with a vocabulary and a driver binding is gone,
\ all four as before. A2: an empty mark, and one not closed:
\ nothing done. B1: a word compiled after the part: refused,
\ both still there. C1: the search order and CURRENT held the
\ part: FORTH in its place, the others kept. D1: ABORT-HOOK
\ runs a word of the part: refused, nothing changed; D2: put
\ back, it goes. E1: a binding older than the part holds a
\ word of it: refused, the part's own binding still listed;
\ E2: unbound, it goes. F1: an older vocabulary that gained a
\ word in the part has its newest put back.
\ G1: FOCUS-HOOK (Ctrl+W) runs a word of the part: refused;
\ put back, it goes.
ONLY FORTH DEFINITIONS ALSO HAL ALSO CATALOG-RESOLVER
ALSO PUT-AWAY HEX
SUITE PUT-AWAY
CREATE VA 4 CELLS ALLOT  CREATE RS 20 CELLS ALLOT
CREATE PM 0 , 0 , 0 ,  CREATE PN 0 , 0 , 0 ,
VARIABLE OH  VARIABLE DO0
: SNAP ( -- ) HERE @ NEGATE VA ! LATEST @ NEGATE VA 4 + !
  28048 @ NEGATE VA 8 + ! HAL-HEAD @ NEGATE VA C + ! ;
: SAME? ( -- f ) HERE @ NEGATE VA @ = LATEST @ NEGATE
  VA 4 + @ = AND 28048 @ NEGATE VA 8 + @ = AND
  HAL-HEAD @ NEGATE VA C + @ = AND ;
: R! ( f i -- ) CELLS RS + ! ;
: RV ( i -- f ) CELLS RS + @ ;
: IN? ( a l -- f ) VOCAB-PRESENT? 0<> ;
: TO-FORTH ( -- ) 28048 28044 ! ;
\ PN: all from here on, OLDX among it, before END-SUITE
PN PA-OPEN  VOCABULARY OLDV  HAL-VECTOR OLDX
SNAP PM PA-OPEN
VOCABULARY P1V  HAL-VECTOR P1X  ALSO P1V DEFINITIONS
: P1W 1 ;  PREVIOUS TO-FORTH
PM PA-CLOSE  PM PA-BACK 0 R!  SAME? 1 R!  S" P1V" IN? 2 R!
T{ A1 0 RV 1 RV 2 RV -> -1 -1 0 }T
SNAP PM PA-BACK 0 R! PM PA-OPEN PM PA-BACK 1 R! SAME? 2 R!
T{ A2 0 RV 1 RV 2 RV -> 0 0 -1 }T
PM PA-OPEN  VOCABULARY P2V  PM PA-CLOSE  : MINE 4D ;
SNAP PM PA-BACK 0 R!  SAME? 1 R!  S" P2V" IN? 2 R!  MINE 3 R!
T{ B1 0 RV 1 RV 2 RV 3 RV -> 0 -1 -1 4D }T
28040 @ DO0 !
PM PA-OPEN  VOCABULARY P3V  PM PA-CLOSE
ALSO P3V DEFINITIONS
PM PA-BACK 0 R!  28044 @ 28048 = 1 R!  28020 @ 28048 = 2 R!
28040 @ DO0 @ - 3 R!  PREVIOUS
T{ C1 0 RV 1 RV 2 RV 3 RV -> -1 -1 -1 1 }T
SNAP PM PA-OPEN  VOCABULARY P4V : P4W ;  PM PA-CLOSE
ABORT-HOOK @ OH !  ' P4W ABORT-HOOK !
PM PA-BACK 0 R!  S" P4V" IN? 1 R!  OH @ ABORT-HOOK !
PM PA-BACK 2 R!  SAME? 3 R!
T{ D1 0 RV 1 RV -> 0 -1 }T
T{ D2 2 RV 3 RV -> -1 -1 }T
SNAP PM PA-OPEN  VOCABULARY P5V : P5W ;  HAL-VECTOR P5X
PM PA-CLOSE  ' P5W ' OLDX HAL-SET  HAL-HEAD @ OH !
PM PA-BACK 0 R!  HAL-HEAD @ OH @ = 1 R!  0 ' OLDX HAL-SET
PM PA-BACK 2 R!  SAME? 3 R!
T{ E1 0 RV 1 RV -> 0 -1 }T
T{ E2 2 RV 3 RV -> -1 -1 }T
' OLDV 4 + @ NEGATE OH !
PM PA-OPEN  ALSO OLDV DEFINITIONS : P6W ;  PREVIOUS TO-FORTH
PM PA-CLOSE  PM PA-BACK 0 R!  ' OLDV 4 + @ NEGATE OH @ = 1 R!
T{ F1 0 RV 1 RV -> -1 -1 }T
SNAP PM PA-OPEN  VOCABULARY P7V : P7W ;  PM PA-CLOSE
FOCUS-HOOK @ OH !  ' P7W FOCUS-HOOK !
PM PA-BACK 0 R!  S" P7V" IN? 1 R!  OH @ FOCUS-HOOK !
PM PA-BACK 2 R!  SAME? 3 R!
T{ G1 0 RV 1 RV 2 RV 3 RV -> 0 -1 -1 -1 }T
PN PA-CLOSE PN PA-BACK DROP
END-SUITE
ONLY FORTH DEFINITIONS DECIMAL
