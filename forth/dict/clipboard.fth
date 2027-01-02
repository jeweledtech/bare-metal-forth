\ ============================================
\ CATALOG: CLIPBOARD
\ CATEGORY: system
\ PLATFORM: x86
\ SOURCE: hand-written
\ CONFIDENCE: medium
\ REQUIRES: (none)
\ ============================================
\ One text that any program can leave and any other can take.
\ It stays when the program that left it is put away.
\   CLIP0  ( -- )       empty it, to put a new text in
\   CLIP-C ( c -- )     one letter more
\   CLIP-S ( a n -- )   a text more
\   CLIP$  ( -- a n )   the text; n 0 when there is none, or
\     when more was put in than goes in
\   CLIP-OVER? ( -- f ) more was put in than goes in; right
\     after CLIP0: there is no memory for a text
\   CLIP-ID ( -- n )    goes up with each new text: who took
\     one can tell a newer one by it
\ Letters are cp1252; 13 ends a line, 9 is a tab.
\ Contract: clipboard.json.
VOCABULARY CLIPBOARD
CLIPBOARD DEFINITIONS
HEX
70000 CONSTANT CLIP-MAX
\ the memory is asked for by the first text. CLIP-N is past
\ the end until there is some, so nothing is written
VARIABLE CLIP-A  0 CLIP-A !
VARIABLE CLIP-N  CLIP-MAX 1+ CLIP-N !
VARIABLE CLIP-I  0 CLIP-I !
\ f: there is memory. REGION stops the program that asks when
\ its eight are taken, and a copy must not: then there is none
: CLIP-MEM? ( -- f ) CLIP-A @ IF -1 EXIT THEN
  S" CLIPBOARD" REGION? 0= IF REGIONS @ 8 < 0= IF 0 EXIT THEN
    2720000 CLIP-MAX S" CLIPBOARD" REGION THEN CLIP-A ! -1 ;
: CLIP0 ( -- ) CLIP-MEM? IF 0 ELSE CLIP-MAX 1+ THEN CLIP-N !
  1 CLIP-I +! ;
\ CLIP-N counts on past the end, so a text cut short is known
: CLIP-C ( c -- ) CLIP-N @ DUP CLIP-MAX < IF
    CLIP-A @ + C! ELSE 2DROP THEN 1 CLIP-N +! ;
: CLIP-S ( a n -- ) ?DUP IF 0 DO DUP I + C@ CLIP-C LOOP THEN
  DROP ;
: CLIP-OVER? ( -- f ) CLIP-N @ CLIP-MAX > ;
: CLIP$ ( -- a n ) CLIP-A @ CLIP-N @ CLIP-OVER? IF
    DROP 0 THEN ;
: CLIP-ID ( -- n ) CLIP-I @ ;
ONLY FORTH DEFINITIONS
DECIMAL
