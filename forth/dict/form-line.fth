\ ============================================
\ CATALOG: FORM-LINE
\ CATEGORY: gui
\ PLATFORM: x86
\ SOURCE: hand-written
\ CONFIDENCE: medium
\ REQUIRES: UI-PARSER ( PROCESS-LINE )
\ ============================================
\ One line of a form given to the parser, whole or built
\ in parts. In the line ' stands for the quote. A line
\ holds 96 bytes: what is over is cut.
\   QL  ( a n -- )  the line a n to the parser
\   LB0 ( -- )      a built line, empty
\   LB+ ( a n -- )  text at its end
\   LB# ( u -- )    a number at its end, in decimal
\   LB. ( -- )      the built line to the parser
\ The offered words and their stack effects are also in
\ form-line.json, which the build checks against this file.
VOCABULARY FORM-LINE
FORM-LINE DEFINITIONS
ALSO UI-PARSER
DECIMAL
96 CONSTANT LB-MAX
CREATE QL-B LB-MAX ALLOT  CREATE LB LB-MAX ALLOT
VARIABLE LB-N  0 LB-N !
: QL ( a n -- ) LB-MAX MIN DUP >R QL-B SWAP CMOVE
  R@ ?DUP IF 0 DO QL-B I + C@ 39 = IF 34 QL-B I + C! THEN
  LOOP THEN QL-B R> PROCESS-LINE ;
: LB0 ( -- ) 0 LB-N ! ;
: LB+ ( a n -- ) LB-MAX LB-N @ - MIN LB LB-N @ + SWAP
  DUP LB-N +! CMOVE ;
: LB# ( u -- ) DUP 9 > IF DUP 10 / RECURSE THEN
  LB-N @ LB-MAX < IF 10 MOD 48 + LB LB-N @ + C! 1 LB-N +!
  ELSE DROP THEN ;
: LB. ( -- ) LB LB-N @ QL ;
ONLY FORTH DEFINITIONS
DECIMAL
