\ ============================================
\ CATALOG: AES
\ CATEGORY: system
\ PLATFORM: x86
\ SOURCE: hand-written
\ CONFIDENCE: medium
\ ============================================
\ AES (FIPS 197) with keys of 16, 24 or 32 bytes, in blocks
\ chained one to the next (CBC), in place.
\   AES+ ( k n -- )  the key of n bytes at k, to encrypt
\   AES- ( k n -- )  the same, to decrypt
\   AES-IV           16 bytes: what the first block is mixed
\     with. After a run it holds what the next one needs
\   CBC+ ( a n -- )  encrypts the whole blocks of n bytes at a
\   CBC- ( a n -- )  decrypts them
VOCABULARY AES
AES DEFINITIONS
HEX
\ ---- Tables, worked out when this is loaded ----
\ AE-S what each byte becomes, AE-I the way back
CREATE AE-S 100 ALLOT  CREATE AE-I 100 ALLOT
: X2 ( b -- b ) 2* DUP 100 AND IF 11B XOR THEN ;
: GF* ( a b -- c ) 0 -ROT 8 0 DO DUP 1 AND IF
    >R TUCK XOR SWAP R> THEN 2/ SWAP X2 SWAP LOOP 2DROP ;
\ q is one over p: p goes on by times 3, q by one third
: THIRD ( q -- q ) DUP 2* XOR DUP 2 LSHIFT XOR DUP 4 LSHIFT
  XOR FF AND DUP 80 AND IF 9 XOR THEN ;
: BOX ( q -- b ) DUP 8 LSHIFT OR DUP DUP 7 RSHIFT XOR
  OVER 6 RSHIFT XOR OVER 5 RSHIFT XOR SWAP 4 RSHIFT XOR
  FF AND 63 XOR ;
: BOXES ( -- ) 63 AE-S C! 0 AE-I 63 + C! 1 1 FF 0 DO
    SWAP DUP X2 XOR SWAP THIRD
    DUP BOX 2 PICK 2DUP AE-S + C! SWAP AE-I + C! LOOP 2DROP ;
BOXES
: ROL ( x n -- x ) 2DUP LSHIFT -ROT 20 SWAP - RSHIFT OR ;
\ T0 to T3: byte change and column mixing in one step, for
\ the way that AE-W says. AE-B: the byte change alone.
CREATE T0 400 ALLOT  CREATE T1 400 ALLOT
CREATE T2 400 ALLOT  CREATE T3 400 ALLOT
VARIABLE AE-W  0 AE-W !  VARIABLE AE-B
: MIX ( b -- x ) AE-W @ 0< IF AE-I + C@ DUP 0E GF*
    OVER 9 GF* 8 LSHIFT OR OVER 0D GF* 10 LSHIFT OR
    SWAP 0B GF* 18 LSHIFT OR ELSE
  AE-S + C@ DUP 101 * 8 LSHIFT OVER X2 OR
    SWAP 3 GF* 18 LSHIFT OR THEN ;
: WAY ( w -- ) DUP AE-W @ = IF DROP EXIT THEN DUP AE-W !
  0< IF AE-I ELSE AE-S THEN AE-B !
  100 0 DO I MIX I CELLS 2DUP T0 + ! SWAP 8 ROL SWAP
    2DUP T1 + ! SWAP 8 ROL SWAP 2DUP T2 + ! SWAP 8 ROL SWAP
    T3 + ! LOOP ;
\ ---- One block ----
\ Its four columns are in A0 to A3. Decrypting is the same
\ work with the columns the other way round: 0 3 2 1.
VARIABLE A0  VARIABLE A1  VARIABLE A2  VARIABLE A3
CREATE AE-K 100 ALLOT  VARIABLE AE-R
: QT ( a b c d -- x ) 18 RSHIFT CELLS T3 + @
  SWAP 10 RSHIFT FF AND CELLS T2 + @ XOR
  SWAP 8 RSHIFT FF AND CELLS T1 + @ XOR
  SWAP FF AND CELLS T0 + @ XOR ;
: B4 ( a b c d -- x ) AE-B @ >R 18 RSHIFT R@ + C@ 8 LSHIFT
  SWAP 10 RSHIFT FF AND R@ + C@ OR 8 LSHIFT
  SWAP 8 RSHIFT FF AND R@ + C@ OR 8 LSHIFT
  SWAP FF AND R> + C@ OR ;
: RND ( k -- k ) >R A0 @ A1 @ A2 @ A3 @ QT R@ @ XOR
  A1 @ A2 @ A3 @ A0 @ QT R@ 4 + @ XOR
  A2 @ A3 @ A0 @ A1 @ QT R@ 8 + @ XOR
  A3 @ A0 @ A1 @ A2 @ QT R@ 0C + @ XOR
  A3 ! A2 ! A1 ! A0 ! R> 10 + ;
: LAST ( k -- ) >R A0 @ A1 @ A2 @ A3 @ B4 R@ @ XOR
  A1 @ A2 @ A3 @ A0 @ B4 R@ 4 + @ XOR
  A2 @ A3 @ A0 @ A1 @ B4 R@ 8 + @ XOR
  A3 @ A0 @ A1 @ A2 @ B4 R> 0C + @ XOR
  A3 ! A2 ! A1 ! A0 ! ;
: AE-1 ( -- ) AE-K @ A0 @ XOR A0 ! AE-K 4 + @ A1 @ XOR A1 !
  AE-K 8 + @ A2 @ XOR A2 ! AE-K 0C + @ A3 @ XOR A3 !
  AE-K 10 + AE-R @ 1- 0 DO RND LOOP LAST ;
\ ---- The key ----
CREATE AE-X 100 ALLOT  VARIABLE AE-N  VARIABLE AE-C
: SUBW ( x -- x ) 0 4 0 DO 8 LSHIFT OVER 18 I 3 LSHIFT -
    RSHIFT FF AND AE-S + C@ OR LOOP NIP ;
\ AE-X: a key for every round, made from the one given
: STRETCH ( k n -- ) 2/ 2/ DUP AE-N ! 6 + AE-R !
  AE-X AE-N @ CELLS CMOVE 1 AE-C !
  AE-R @ 1+ 2 LSHIFT AE-N @ DO I 1- CELLS AE-X + @
    I AE-N @ MOD DUP 0= IF DROP 18 ROL SUBW AE-C @ XOR
      AE-C @ X2 AE-C ! ELSE
    4 = AE-N @ 6 > AND IF SUBW THEN THEN
    I AE-N @ - CELLS AE-X + @ XOR I CELLS AE-X + ! LOOP ;
: AES+ ( k n -- ) STRETCH 1 WAY AE-X AE-K 100 CMOVE ;
\ backwards: the rounds from last to first, their columns the
\ other way round, and all but the two ends unmixed
: BACK ( r c -- x ) NEGATE 3 AND SWAP AE-R @ SWAP - 2 LSHIFT
  + CELLS AE-X + @ ;
: UNMIX ( x -- x ) SUBW DUP DUP DUP QT ;
: AES- ( k n -- ) STRETCH -1 WAY AE-R @ 1+ 0 DO 4 0 DO
    J I BACK J 0= J AE-R @ = OR 0= IF UNMIX THEN
    J 2 LSHIFT I + CELLS AE-K + ! LOOP LOOP ;
\ ---- Chained blocks ----
CREATE AES-IV 10 ALLOT  CREATE AE-P 10 ALLOT
: CBC+ ( a n -- ) BEGIN DUP 0F > WHILE OVER >R
    R@ @ AES-IV @ XOR A0 ! R@ 4 + @ AES-IV 4 + @ XOR A1 !
    R@ 8 + @ AES-IV 8 + @ XOR A2 !
    R@ 0C + @ AES-IV 0C + @ XOR A3 ! AE-1
    A0 @ R@ ! A1 @ R@ 4 + ! A2 @ R@ 8 + ! A3 @ R@ 0C + !
    R> AES-IV 10 CMOVE 10 - SWAP 10 + SWAP REPEAT 2DROP ;
: CBC- ( a n -- ) BEGIN DUP 0F > WHILE OVER >R
    R@ AE-P 10 CMOVE
    R@ @ A0 ! R@ 4 + @ A3 ! R@ 8 + @ A2 ! R@ 0C + @ A1 ! AE-1
    A0 @ AES-IV @ XOR R@ ! A3 @ AES-IV 4 + @ XOR R@ 4 + !
    A2 @ AES-IV 8 + @ XOR R@ 8 + !
    A1 @ AES-IV 0C + @ XOR R> 0C + !
    AE-P AES-IV 10 CMOVE 10 - SWAP 10 + SWAP REPEAT 2DROP ;
ONLY FORTH DEFINITIONS
DECIMAL
