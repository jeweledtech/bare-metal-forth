\ ============================================
\ CATALOG: PCI-IDS
\ CATEGORY: pci
\ PLATFORM: x86
\ SOURCE: hand-written
\ CONFIDENCE: medium
\ ============================================
\
\ The one table of PCI cards ForthOS can
\ name: vendor, device, a short name, the
\ vocabulary that drives the card and the
\ word that starts it. Data only: the
\ vocabulary and the start word are names,
\ so a row may name a driver this image
\ does not hold. Class names for the
\ cards that have no row.
\
\ Usage:
\   USING PCI-IDS HEX
\   10EC 8168 ID-FIND  ( -- row | 0 )
\   ID-NAME TYPE
\   2 80 CLASS-NAME TYPE
\ A row, typed here or at the ok prompt
\ (- for no vocabulary, no start word):
\   8086 100E S" Intel e1000 GbE" CARD - -
\ The newest row for an ID is the one
\ found.
\
\ Embedded: AUTO-DETECT reads it at boot.
\ FIRSTBOOT reads it for its NIC rows.
\ ============================================

VOCABULARY PCI-IDS
PCI-IDS DEFINITIONS
HEX

\ ---- Rows ----
\ +0 link  +4 vendor(w)  +6 device(w)
\ +8 name, vocabulary, start word: three
\ counted strings, one after another.
VARIABLE ID-HEAD
0 ID-HEAD !

: ID-S, ( a l -- )
    DUP C, HERE @ OVER ALLOT SWAP CMOVE
;

\ Length of the NUL-ended text WORD left
: ID-ZLEN ( a -- a l )
    DUP BEGIN DUP C@ WHILE 1+ REPEAT
    OVER -
;

\ The next word of the line as a counted
\ string; - or the line's end lays down
\ an empty one.
: ID-TOK, ( -- )
    WORD DUP 0= IF DROP 0 C, EXIT THEN
    ID-ZLEN
    DUP 1 = IF
        OVER C@ 2D = IF
            2DROP 0 C, EXIT
        THEN
    THEN
    ID-S,
;

: CARD ( vendor device a l -- )
    HERE @ ID-HEAD @ , ID-HEAD !
    2SWAP SWAP
    HERE @ W! 2 ALLOT
    HERE @ W! 2 ALLOT
    ID-S, ID-TOK, ID-TOK, ALIGN
;

\ ---- Lookup ----
: ID-FIND ( vendor device -- row | 0 )
    ID-HEAD @
    BEGIN DUP WHILE
        DUP 4 + W@ 3 PICK = IF
            DUP 6 + W@ 2 PICK = IF
                NIP NIP EXIT
            THEN
        THEN
        @
    REPEAT
    NIP NIP
;

: ID-S ( ca -- a l ) DUP 1+ SWAP C@ ;
: ID-NEXT ( ca -- ca' ) DUP C@ + 1+ ;
: ID-NAME ( row -- a l ) 8 + ID-S ;
: ID-VOCAB ( row -- a l )
    8 + ID-NEXT ID-S
;
: ID-INIT ( row -- a l )
    8 + ID-NEXT ID-NEXT ID-S
;

\ ---- Class names ----
\ What kind of card it is, from the PCI
\ class and subclass, for a card with
\ no row.
: CLASS-NAME ( class sub -- a l )
    OVER 2 = IF
        NIP
        DUP 0 = IF DROP S" Ethernet" EXIT THEN
        80 = IF S" Wi-Fi" EXIT THEN
        S" network" EXIT
    THEN
    OVER 0C = IF
        3 = IF DROP S" USB" EXIT THEN
        DROP S" other" EXIT
    THEN
    DROP
    DUP 1 = IF DROP S" storage" EXIT THEN
    DUP 3 = IF DROP S" display" EXIT THEN
    DUP 4 = IF DROP S" audio" EXIT THEN
    6 = IF S" bridge" EXIT THEN
    S" other"
;

\ ---- The cards ----
10EC 8168 S" RTL8168 GbE" CARD RTL8168 RTL8168-INIT
10EC 8139 S" RTL8139 100M" CARD RTL8139 -
10EC 8029 S" NE2000" CARD NE2000 NE2K-INIT
8086 9D03 S" Intel AHCI" CARD AHCI AHCI-INIT
8086 2922 S" ICH9 AHCI" CARD AHCI AHCI-INIT
8086 3A22 S" ICH10 AHCI" CARD AHCI AHCI-INIT
1022 7901 S" AMD AHCI" CARD AHCI AHCI-INIT
8086 9D2F S" xHCI USB" CARD XHCI -
8086 5916 S" HD Graphics 620" CARD - -
8086 3EA0 S" UHD Graphics 620" CARD - -
8086 15A3 S" Intel I219 GbE" CARD - -
8086 10EA S" Intel I217 GbE" CARD - -
8086 100E S" Intel e1000 GbE" CARD - -
14E4 1682 S" Broadcom BCM57xx" CARD - -

FORTH DEFINITIONS
DECIMAL
