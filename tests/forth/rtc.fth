\ rtc.fth - the clock chip's reader, the vocabulary RTC
\ PRELOAD: RTC
\ (private TASK_X64_FIRST_LEAF 69d, owner ruling R2,
\ 2026-12-11; pre-registered before the first run). The raw
\ fields are 8 bytes: seconds, minutes, hours, day, month,
\ year, the century byte (kept, not used) and status B.
\ RTC-DEC ( raw -- s m h d mo y ) decodes them: BCD unless
\ B's bit 2, 12-hour unless B's bit 1 (bit 7 of the hour is
\ PM), the year 2000 + its two digits. RTC-DAYS ( y mo d --
\ n ) counts days from 1601-01-01. D1-D4 decode planted
\ fields: BCD 24-hour; binary 24-hour; BCD 12-hour 11 PM
\ and 12 AM. C1-C5 are days: 1601-01-01 0, 1970-01-01
\ 134774, 2000-02-29 and 2000-03-01 (a leap year by 400),
\ 2100-03-01 (not one, by 100). S1 S2: RTC>SECS ( s m h d
\ mo y -- lo hi ), seconds from 1601 as a double:
\ 1970-01-01 00:00:00 is 2B6109100h, and a day and a
\ second later. L1 L2 read the chip itself: RTC-READ gives
\ 0 with every field in range, and two readings (RTC-SECS
\ ( raw -- lo hi )) do not go back. Decimal but S1 S2; a
\ BCD byte is written as its decimal value (59h is 89).
ONLY FORTH DEFINITIONS ALSO RTC DECIMAL
SUITE RTC
CREATE T-R 8 ALLOT
: T-P ( s m h d mo y b -- ) T-R 7 + C! 0 T-R 6 + C!
  T-R 5 + C! T-R 4 + C! T-R 3 + C! T-R 2 + C! T-R 1+ C!
  T-R C! ;
: T-OK? ( s m h d mo y -- f ) 2025 > >R DUP 0 > SWAP 13 <
  AND >R DUP 0 > SWAP 32 < AND >R 24 < >R 60 < >R 60 <
  R> AND R> AND R> AND R> AND R> AND ;
: T-LIVE ( -- f ) RTC-READ IF 0 EXIT THEN RTC-RAW RTC-DEC
  T-OK? ;
: T-NOW ( -- lo hi ) RTC-READ DROP RTC-RAW RTC-SECS ;
: T-FWD ( -- f ) T-NOW T-NOW ROT 2DUP <> IF > NIP NIP EXIT
  THEN 2DROP SWAP < 0= ;
T{ D1 89 88 35 49 18 38 2 T-P T-R RTC-DEC
  -> 59 58 23 31 12 2026 }T
T{ D2 59 58 23 31 12 26 6 T-P T-R RTC-DEC
  -> 59 58 23 31 12 2026 }T
T{ D3 0 48 145 1 2 39 0 T-P T-R RTC-DEC
  -> 0 30 23 1 2 2027 }T
T{ D4 0 5 18 1 2 39 0 T-P T-R RTC-DEC
  -> 0 5 0 1 2 2027 }T
T{ C1 1601 1 1 RTC-DAYS -> 0 }T
T{ C2 1970 1 1 RTC-DAYS -> 134774 }T
T{ C3 2000 2 29 RTC-DAYS -> 145790 }T
T{ C4 2000 3 1 RTC-DAYS -> 145791 }T
T{ C5 2100 3 1 RTC-DAYS 2100 2 28 RTC-DAYS - -> 1 }T
HEX
T{ S1 0 0 0 1 1 7B2 RTC>SECS -> 0B6109100 2 }T
T{ S2 1 0 0 2 1 7B2 RTC>SECS -> 0B611E281 2 }T
DECIMAL
T{ L1 T-LIVE -> -1 }T
T{ L2 T-FWD -> -1 }T
END-SUITE
ONLY FORTH DEFINITIONS DECIMAL
