\ ============================================
\ CATALOG: MACHINE
\ CATEGORY: system
\ PLATFORM: x86
\ SOURCE: hand-written
\ CONFIDENCE: high
\ ============================================
\
\ The machine's name: a setting, FORTHOS
\ until set. Kept in memory only: it is
\ FORTHOS again after a restart.
\
\   MACHINE-NAME  ( -- c-addr u )
\   MACHINE-NAME! ( c-addr u -- ior )
\
\ A name is 1 to 15 characters: letters,
\ digits and hyphen, no hyphen first or
\ last. ior 0: set. 1: the length. 2: a
\ character. 3: a hyphen at an end. A
\ refused name leaves the old one.
\
\ ============================================

VOCABULARY MACHINE
MACHINE DEFINITIONS
DECIMAL

CREATE MN-BUF 16 ALLOT
VARIABLE MN-LEN

: MN-IN? ( c lo hi -- f ) >R OVER > 0= SWAP R> > 0= AND ;
: MN-OK? ( c -- f )
    DUP 45 = IF DROP -1 EXIT THEN
    DUP 48 57 MN-IN? IF DROP -1 EXIT THEN
    DUP 65 90 MN-IN? IF DROP -1 EXIT THEN
    97 122 MN-IN? ;
\ MN-CHECK: the ior MACHINE-NAME! gives for this name.
: MN-CHECK ( c-addr u -- ior )
    DUP 1 < OVER 15 > OR IF 2DROP 1 EXIT THEN
    2DUP 0 DO
        DUP I + C@ MN-OK? 0= IF
            DROP 2DROP 2 UNLOOP EXIT
        THEN
    LOOP DROP
    OVER C@ 45 = >R 1- + C@ 45 = R> OR IF 3 EXIT THEN 0 ;
: MACHINE-NAME ( -- c-addr u ) MN-BUF MN-LEN @ ;
: MACHINE-NAME! ( c-addr u -- ior )
    2DUP MN-CHECK ?DUP IF NIP NIP EXIT THEN
    DUP MN-LEN ! MN-BUF SWAP CMOVE 0 ;

70 MN-BUF C!      79 MN-BUF 1 + C!  82 MN-BUF 2 + C!
84 MN-BUF 3 + C!  72 MN-BUF 4 + C!  79 MN-BUF 5 + C!
83 MN-BUF 6 + C!  7 MN-LEN !

ONLY FORTH DEFINITIONS
DECIMAL
