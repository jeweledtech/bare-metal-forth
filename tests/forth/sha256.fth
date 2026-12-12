\ sha256.fth - SHA-256 (FIPS 180-4), the vocabulary SHA256
\ PRELOAD: SHA256
\ (private TASK_X64_FIRST_LEAF 69d, owner ruling R7a,
\ 2026-12-11; pre-registered before the first run). SHA256
\ ( a u -- h ) gives the digest's address: 8 cells, each one
\ big-endian word of it. The vectors are FIPS 180-4's own:
\ N1 the empty message, N2 "abc", N3 the 56-byte message
\ abcdbcdecdef...nopq, which pads into two blocks. N4: "abc"
\ given in two parts is N2's digest. N5 N6: SHA256= on equal
\ and on unequal digests. N7: a second message after a first
\ starts clean (N1 again). All values hex.
ONLY FORTH DEFINITIONS ALSO SHA256 HEX
SUITE SHA256
CREATE T-ABC 61 C, 62 C, 63 C,
CREATE T-M 38 ALLOT  CREATE T-K 8 CELLS ALLOT
: T-G ( i -- ) 4 0 DO DUP 61 + I + OVER 4 * I + T-M + C!
  LOOP DROP ;
: T-FILL ( -- ) 0E 0 DO I T-G LOOP ;
: T-H8 ( h -- x0 x1 x2 x3 x4 x5 x6 x7 ) 8 0 DO DUP I CELLS
  + @ SWAP LOOP DROP ;
: T-2P ( -- h ) SHA256-INIT T-ABC 1 SHA256+ T-ABC 1+ 2
  SHA256+ SHA256-END ;
: T-KEEP ( h -- ) T-K 8 CELLS CMOVE ;
T-FILL
T{ N1 0 0 SHA256 T-H8 -> 0E3B0C442 98FC1C14 9AFBF4C8
  996FB924 27AE41E4 649B934C 0A495991B 7852B855 }T
T{ N2 T-ABC 3 SHA256 T-H8 -> 0BA7816BF 8F01CFEA 414140DE
  5DAE2223 0B00361A3 96177A9C 0B410FF61 0F20015AD }T
T{ N3 T-M 38 SHA256 T-H8 -> 248D6A61 0D20638B8 0E5C02693
  0C3E6039 0A33CE459 64FF2167 0F6ECEDD4 19DB06C1 }T
T{ N4 T-2P T-H8 -> 0BA7816BF 8F01CFEA 414140DE
  5DAE2223 0B00361A3 96177A9C 0B410FF61 0F20015AD }T
T{ N5 T-ABC 3 SHA256 T-KEEP T-ABC 3 SHA256 T-K SHA256=
  -> -1 }T
T{ N6 T-ABC 2 SHA256 T-K SHA256= -> 0 }T
T{ N7 0 0 SHA256 @ -> 0E3B0C442 }T
END-SUITE
ONLY FORTH DEFINITIONS DECIMAL
