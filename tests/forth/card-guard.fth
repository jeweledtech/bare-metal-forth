\ card-guard.fth - text compiled only for a card (pci-enum.fth)
\ (owner rulings RF9, RF12, 2026-12-19; pre-registered before
\ the first run). v d EMBED-IF-CARD ... }EMBED: with the card
\ v:d found by the PCI scan the text between runs or compiles;
\ without it the text is read and dropped. Both words are
\ IMMEDIATE. QEMU always has 8086:1237 (the host bridge) and
\ never 0000:0000. G1 found: runs. G2 not found: dropped. G3
\ only the whole word }EMBED ends the skip: }EMBEDX and }EMBE
\ do not. G4 BASE after a skip as before. G5 the boot
\ stream's wrap (tools/embed-vocabs.py: BASE @ HEX v d ROT
\ BASE !) leaves BASE as it found it, card found or not. G6
\ G7 inside a definition. G8 a guard compiles nothing of its
\ own. A guard read from blocks must close in its block. All
\ values decimal.
ONLY FORTH DEFINITIONS DECIMAL
SUITE CARD-GUARD
T{ G1 32902 4663 EMBED-IF-CARD 5 }EMBED -> 5 }T
T{ G2 0 0 EMBED-IF-CARD 5 6 }EMBED 7 -> 7 }T
T{ G3 0 0 EMBED-IF-CARD 5 }EMBEDX 6 }EMBE 7 }EMBED 8 -> 8 }T
T{ G4 BASE @ 0 0 EMBED-IF-CARD HEX }EMBED BASE @ = -> -1 }T
T{ G5 BASE @ HEX 10EC 1 ROT BASE ! EMBED-IF-CARD 1 }EMBED
  BASE @ HEX 8086 1237 ROT BASE ! EMBED-IF-CARD 1 }EMBED
  BASE @ -> 1 10 }T
: T-G6 [ 0 0 ] EMBED-IF-CARD 1 }EMBED 2 ;
: T-G7 [ 32902 4663 ] EMBED-IF-CARD 1 }EMBED 2 ;
T{ G6 T-G6 -> 2 }T
T{ G7 T-G7 -> 1 2 }T
VARIABLE T-S8  VARIABLE T-S9
HERE : T-G8 [ 32902 4663 ] EMBED-IF-CARD }EMBED
  [ 0 0 ] EMBED-IF-CARD 1 }EMBED ; HERE SWAP - T-S8 !
HERE : T-G9 ; HERE SWAP - T-S9 !
T{ G8 T-S8 @ T-S9 @ = -> -1 }T
END-SUITE
