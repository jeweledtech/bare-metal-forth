\ marker.fth - MARKER: a checkpoint, and the roll back to it
\ PRELOAD: MARKER-CHECK
\ (kernel: MARKER; its check, the vocabulary MARKER-CHECK).
\ A marker is made and run at the top level, between cases:
\ inside a case the runner itself holds the newest header
\ in a cell, which the check would rightly report. Each run
\ leaves flags in RS; the cases read them. VA holds HERE,
\ LATEST and FORTH's newest before a mark, VB the same
\ before a run, negated: a cell holding one of them as it
\ is would be an address inside the region. A cell is
\ laid (0 ,) before each mark after a case, for the same
\ reason: the runner keeps HERE as it was when the last
\ case began, and that would be the mark's own address.
\ R1: a marker, then words, a vocabulary and a vector: the
\ run puts HERE, LATEST, FORTH's newest and the vector
\ chain back exactly; the vocabulary is gone. R2: the
\ marker forgot itself. V1: a vocabulary older than the
\ mark that gained a word has its newest put back. V2: so
\ has a vocabulary defined inside another one. H1: a vector
\ bound to a word of the region: refused, nothing changed.
\ H2: refused under MARKER-FORCE too. H3: unbound, it rolls
\ back. S1: the search order holds a vocabulary of the
\ region: refused; S2: taken out, it rolls back. C1 C2:
\ the same for CURRENT. P1: an older VARIABLE holding an
\ address of the region: refused, nothing changed. P2:
\ MARKER-FORCE then rolls back. P3: refused; a second
\ VARIABLE planted after the refusal: MARKER-FORCE refuses.
\ P4: both cleared, it rolls back. K1: an address of the
\ region on the data stack: refused, and under MARKER-FORCE.
\ K2: dropped, it rolls back. K3: an address of the region
\ in a cell above the data stack's top (7800h; the stack is
\ empty at 7000h) is not on the stack: it rolls back. F1:
\ MARKER-FORCE on a word
\ that is no marker changes nothing. N1: with no check
\ bound ('MARKER 0), MARKER makes nothing. L1: a region
\ lent for compiling (DICT-HOME's cells; LB, 100h bytes):
\ the marker run refuses, nothing changed, the region still
\ lent. L2: given back, it rolls back, though the cells kept
\ of the region hold addresses of the marker's own region.
ONLY FORTH DEFINITIONS ALSO HAL ALSO CATALOG-RESOLVER HEX
SUITE MARKER
CREATE VA 4 CELLS ALLOT  CREATE VB 4 CELLS ALLOT
CREATE RS 20 CELLS ALLOT
VARIABLE PL  VARIABLE PL2  VARIABLE OC  VARIABLE IC
: SNAP ( v -- ) >R HERE @ NEGATE R@ ! LATEST @ NEGATE R@
  4 + ! 28048 @ NEGATE R@ 8 + ! HAL-HEAD @ NEGATE R> C + ! ;
: SAME? ( v -- f ) >R HERE @ NEGATE R@ @ = LATEST @ NEGATE
  R@ 4 + @ = AND 28048 @ NEGATE R@ 8 + @ = AND
  HAL-HEAD @ NEGATE R> C + @ = AND ;
: R! ( f i -- ) CELLS RS + ! ;
: RV ( i -- f ) CELLS RS + @ ;
: GONE? ( a l -- f ) 28048 @ HDR-FIND 0= ;
: TO-FORTH ( -- ) 28048 28044 ! ;
VA SNAP
MARKER M1
: M1-A 1 ;  VOCABULARY M1-V  HAL-VECTOR M1-X
M1
VA SAME? 0 R!  S" M1-V" VOCAB-PRESENT? 0= 1 R!
S" M1" GONE? 2 R!
T{ R1 0 RV 1 RV -> -1 -1 }T
T{ R2 2 RV -> -1 }T
VOCABULARY OLD-V
ALSO OLD-V DEFINITIONS VOCABULARY IN-V PREVIOUS TO-FORTH
' OLD-V 4 + OC !  ALSO OLD-V ' IN-V PREVIOUS 4 + IC !
OC @ @ NEGATE PL !  VA SNAP
MARKER M2
ALSO OLD-V DEFINITIONS : OV-1 ;
IN-V DEFINITIONS : IV-1 ; PREVIOUS TO-FORTH
M2
VA SAME? OC @ @ NEGATE PL @ = AND 3 R!  IC @ @ 0= 4 R!
0 PL !
T{ V1 3 RV -> -1 }T
T{ V2 4 RV -> -1 }T
0 , VA SNAP
MARKER M3
: M3-W 7 ;  ' M3-W ' NET-SEND HAL-SET
VB SNAP M3 VB SAME? 5 R!
MARKER-FORCE M3 VB SAME? 6 R!
0 ' NET-SEND HAL-SET M3 VA SAME? 7 R!
T{ H1 5 RV -> -1 }T
T{ H2 6 RV -> -1 }T
T{ H3 7 RV -> -1 }T
0 , VA SNAP
MARKER M4
VOCABULARY M4-V  ALSO M4-V
VB SNAP M4 VB SAME? 8 R!
PREVIOUS M4 VA SAME? 9 R!
T{ S1 8 RV -> -1 }T
T{ S2 9 RV -> -1 }T
0 , VA SNAP
MARKER M5
VOCABULARY M5-V  ALSO M5-V DEFINITIONS PREVIOUS
VB SNAP M5 VB SAME? A R!
TO-FORTH M5 VA SAME? B R!
T{ C1 A RV -> -1 }T
T{ C2 B RV -> -1 }T
0 , VA SNAP
MARKER M6
: M6-W 7 ;  ' M6-W PL !
VB SNAP M6 VB SAME? C R!
MARKER-FORCE M6 VA SAME? D R!
T{ P1 C RV -> -1 }T
T{ P2 D RV -> -1 }T
0 , VA SNAP
MARKER M7
: M7-W 7 ;  ' M7-W PL !
VB SNAP M7 VB SAME? E R!
' M7-W PL2 !  MARKER-FORCE M7 VB SAME? F R!
0 PL ! 0 PL2 ! M7 VA SAME? 10 R!
T{ P3 E RV F RV -> -1 -1 }T
T{ P4 10 RV -> -1 }T
0 , VA SNAP
MARKER M8
: M8-W 7 ;
VB SNAP ' M8-W M8 DROP VB SAME? 11 R!
' M8-W MARKER-FORCE M8 DROP VB SAME? 12 R!
M8 VA SAME? 13 R!
T{ K1 11 RV 12 RV -> -1 -1 }T
T{ K2 13 RV -> -1 }T
0 , VA SNAP
MARKER MB
: MB-W 7 ;  ' MB-W 7800 !
MB VA SAME? 19 R!  0 7800 !
T{ K3 19 RV -> -1 }T
0 , VA SNAP MARKER-FORCE SNAP VA SAME? 14 R!
'MARKER @ 0 'MARKER ! MARKER M9
'MARKER ! VA SAME? S" M9" GONE? AND 15 R!
T{ F1 14 RV -> -1 }T
T{ N1 15 RV -> -1 }T
: LEND ( lo hi -- ) DICT-HOME >R LATEST @ R@ 0C + !
  CURRENT @ DUP R@ 10 + ! @ R@ 14 + ! HERE @ R@ 8 + !
  R@ 4 + ! DUP R> ! HERE ! ;
0 , VA SNAP
MARKER MA
: MA-W 7 ;  CREATE LB 100 ALLOT
LB DUP 100 + LEND
VB SNAP MA VB SAME? 16 R!  280DC @ 0<> 17 R!
DICT-HOME DROP MA VA SAME? 18 R!
T{ L1 16 RV 17 RV -> -1 -1 }T
T{ L2 18 RV -> -1 }T
END-SUITE
ONLY FORTH DEFINITIONS
DECIMAL
