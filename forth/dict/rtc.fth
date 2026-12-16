\ ============================================
\ CATALOG: RTC
\ CATEGORY: system
\ PLATFORM: x86
\ SOURCE: hand-written
\ CONFIDENCE: medium
\ ============================================
\
\ The clock chip (ports 70h and 71h), read
\ only. Nothing here knows a time zone:
\ the fields are what the chip holds.
\
\   RTC-READ ( -- ior ) the fields into
\            RTC-RAW: an update in progress
\            is waited out, and the fields
\            are read twice until both
\            readings agree. 0: read. 1: an
\            update never ended. 2: no two
\            readings agreed.
\   RTC-RAW  ( -- a ) 8 bytes: seconds,
\            minutes, hours, day, month,
\            year, the century byte (kept,
\            not used), status B
\   RTC-DEC  ( raw -- s m h d mo y ) BCD
\            unless B's bit 2; 12-hour
\            unless B's bit 1; the year is
\            2000 + its two digits
\   RTC-DAYS ( y mo d -- n ) days from
\            1601-01-01
\   RTC>SECS ( s m h d mo y -- lo hi )
\            seconds from 1601-01-01
\   RTC-SECS ( raw -- lo hi ) the two above
\
\ ============================================

VOCABULARY RTC
RTC DEFINITIONS
DECIMAL

CREATE RTC-RAW 8 ALLOT
CREATE RTC-R2 8 ALLOT
CREATE RTC-REGS 0 C, 2 C, 4 C, 7 C, 8 C, 9 C, 50 C, 11 C,
VARIABLE RTC-B

\ Bit 7 of the index port holds NMI off while a register
\ is read; RTC-DONE puts it back on.
: RTC-REG@ ( reg -- b ) 128 OR 112 OUTB 113 INB ;
: RTC-DONE ( -- ) 0 112 OUTB ;
\ RTC-WAIT: true once status A's bit 7 (update in
\ progress) reads clear.
: RTC-WAIT ( -- f )
    100000 0 DO
        10 RTC-REG@ 128 AND 0= IF -1 UNLOOP EXIT THEN
    LOOP 0 ;
: RTC-GRAB ( a -- )
    8 0 DO RTC-REGS I + C@ RTC-REG@ OVER I + C! LOOP DROP ;
: RTC-SAME? ( -- f )
    -1 8 0 DO
        RTC-RAW I + C@ RTC-R2 I + C@ <> IF DROP 0 THEN
    LOOP ;
: RTC-READ ( -- ior )
    8 0 DO
        RTC-WAIT 0= IF RTC-DONE 1 UNLOOP EXIT THEN
        RTC-RAW RTC-GRAB
        RTC-WAIT 0= IF RTC-DONE 1 UNLOOP EXIT THEN
        RTC-R2 RTC-GRAB
        RTC-SAME? IF RTC-DONE 0 UNLOOP EXIT THEN
    LOOP RTC-DONE 2 ;

: RTC-BCD ( b -- n )
    RTC-B @ 4 AND IF EXIT THEN
    DUP 4 RSHIFT 10 * SWAP 15 AND + ;
\ 12-hour: bit 7 is PM; 12 AM is hour 0, 12 PM hour 12.
: RTC-HOUR ( b -- h )
    RTC-B @ 2 AND IF RTC-BCD EXIT THEN
    DUP 128 AND >R 127 AND RTC-BCD
    DUP 12 = IF DROP 0 THEN R> IF 12 + THEN ;
: RTC-DEC ( raw -- s m h d mo y )
    DUP 7 + C@ RTC-B ! >R
    R@ C@ RTC-BCD R@ 1 + C@ RTC-BCD R@ 2 + C@ RTC-HOUR
    R@ 3 + C@ RTC-BCD R@ 4 + C@ RTC-BCD
    R> 5 + C@ RTC-BCD 2000 + ;

CREATE RTC-CUM 0 , 31 , 59 , 90 , 120 , 151 , 181 , 212 ,
243 , 273 , 304 , 334 ,
: RTC-LEAP? ( y -- f )
    DUP 4 MOD 0= OVER 100 MOD 0<> AND SWAP 400 MOD 0= OR ;
\ 1601 opens a 400-year cycle, so the leap days before
\ year y are y'/4 - y'/100 + y'/400, y' = y - 1601.
: RTC-DAYS ( y mo d -- n )
    1- >R DUP 1- CELLS RTC-CUM + @
    SWAP 2 > 2 PICK RTC-LEAP? AND IF 1+ THEN
    R> + SWAP 1601 -
    DUP 365 * OVER 4 / + OVER 100 / - SWAP 400 / + + ;
\ RTC-C?: a + b carried out of a cell (a under 2^31).
: RTC-C? ( a sum -- f ) DUP 0< IF 2DROP 0 EXIT THEN > ;
: RTC>SECS ( s m h d mo y -- lo hi )
    SWAP ROT RTC-DAYS 86400 UM* >R >R
    60 * + 60 * + R> OVER + TUCK RTC-C?
    R> SWAP IF 1+ THEN ;
: RTC-SECS ( raw -- lo hi ) RTC-DEC RTC>SECS ;

ONLY FORTH DEFINITIONS
DECIMAL
