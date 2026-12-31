\ ============================================
\ CATALOG: PUT-AWAY
\ CATEGORY: system
\ PLATFORM: x86
\ SOURCE: hand-written
\ REQUIRES: CATALOG-RESOLVER ( AB-FREE RL-VECTORS )
\ REQUIRES: HAL ( HAL-NEXT )
\ CONFIDENCE: medium
\ ============================================
\ Takes the last vocabularies loaded out of the dictionary
\ again, so the next one has their room. For a program that
\ loads its parts when they are needed and is done with one
\ before it loads another.
\   CREATE M 0 , 0 , 0 ,   a mark, 3 cells
\   PA-OPEN ( m -- )   before the load: from here on
\   PA-CLOSE ( m -- )  after it: up to here
\   PA-BACK ( m -- f ) what was loaded between them is gone
\     and its room is free; f 0: nothing was changed.
\ 0 when the mark is empty, when anything was compiled after
\ PA-CLOSE (the words typed at the prompt are never lost), or
\ when the system still calls into it: an interrupt, a driver
\ binding, Ctrl+W (FOCUS-HOOK), any of RELOAD-VOCAB's list
\ (RL-VECTORS).
\ The caller clears its own cells that hold words of the part.
\ Not given back: PHYS-ALLOC pages and placed regions.
VOCABULARY PUT-AWAY
PUT-AWAY DEFINITIONS
ALSO HAL ALSO CATALOG-RESOLVER
HEX
: PA-OPEN ( m -- ) HERE @ OVER ! LATEST @ OVER 4 + !
  0 SWAP 8 + ! ;
: PA-CLOSE ( m -- ) HERE @ SWAP 8 + ! ;
\ The driver bindings the part itself made go with it.
VARIABLE PA-H
: PA-HAL ( -- ) HAL-HEAD @ PA-H !
  BEGIN HAL-HEAD @ RL-IN? WHILE
    HAL-HEAD @ HAL-NEXT HAL-HEAD ! REPEAT ;
\ A search order entry, or CURRENT, of the part's: FORTH's.
: PA-ORDER ( -- ) 28048 28020 DO I @ RL-IN? IF 28048 I ! THEN
  4 +LOOP ;
: PA-BACK ( m -- f )
  DUP @ RL-LO ! DUP 8 + @ DUP RL-HI ! DUP 0=
  SWAP HERE @ <> OR IF DROP 0 EXIT THEN
  0 RL-WA ! PA-HAL RL-VECTORS
  RL-WA @ FOCUS-HOOK @ RL-IN? OR IF
    DROP PA-H @ HAL-HEAD ! 0 EXIT THEN
  PA-ORDER  RL-LO @ AB-PT !  0 AB-LVL !
  4 + DUP @ 0 AB-PTL AB-CELL !  4 + 0 SWAP !
  AB-FREE -1 ;
ONLY FORTH DEFINITIONS
DECIMAL
