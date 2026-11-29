\ key-nav.fth - the navigation keys and KEY-MODS
\ (private TASK_READ_AND_REBUILD_FORMS, the key-code scheme;
\ owner's rulings 2026-11-21, pre-registered before the run).
\ KEY gives Home 132, End 133, Page Up 134, Page Down 135,
\ Insert 136, Delete 137. KEY-MODS ( -- addr ) is a byte
\ latched by each key KEY returns: 1 Shift, 2 Ctrl, 0 for
\ serial bytes. After E0 a Shift code (2A AA 36 B6) is the
\ fake Shift of a gray key with Num Lock on, and is ignored.
\ The number pad decodes as its gray twin (owner: as it is).
\ Each case feeds scancodes into the ring buffer, reads KEY
\ and KEY-MODS, then KN-OFF releases Ctrl and Shift and
\ feeds a Space, read and dropped, so the ring ends empty.
\ SUITE comes first, so an abort here is a RESULT line.
\ N19-N22 (private TASK_UNICORN_WRITER Phase 6 stage D, owner
\ 2026-11-23; FUTURE-TODO entries 10 and 11): a Ctrl or Shift
\ release taken by PS2-KEYBOARD's KB-UPDATE-MODS (as RAW-SCAN
\ takes it) clears the kernel's too; E0 37, Print Screen, is
\ no key; the pad's * (37) is still 42. N21 is last and
\ empties the ring, so a red N21 cannot shift what follows.
\ N23-N30 (private TASK_UNICORN_WRITER Phase 9 rulings 1-2,
\ owner 2026-11-28): Alt (38, and E0 38) is KEY-MODS bit 4,
\ cleared by its release (B8) and by KB-UPDATE-MODS taking
\ one; F1-F10 (3B-44), F11 (57) and F12 (58) are 144-155,
\ Shift not changing them. KN-OFF releases Alt too.
ONLY FORTH DEFINITIONS DECIMAL
SUITE KEY-NAV
ALSO PS2-KEYBOARD
: KN> ( sc -- ) KB-RING-BUF KB-RING-TAIL @
  KB-RING-COUNT @ + 15 AND + C! 1 KB-RING-COUNT +! ;
: KN-K ( -- code mods ) KEY KEY-MODS C@ ;
: KN-A ( -- code mods ) 30 KN> KN-K ;
: KN-RC ( -- ) 157 KB-UPDATE-MODS ;  \ 9D, Ctrl up
: KN-RS ( -- ) 170 KB-UPDATE-MODS ;  \ AA, Shift up
: KN-DRAIN ( -- ) 0 KB-RING-COUNT ! ;
HEX
: KN-OFF ( -- ) 9D KN> AA KN> B6 KN> B8 KN> 39 KN> KEY
  DROP ;
: KN-E ( sc -- ) E0 KN> KN> ;
: KN-C ( sc -- ) 1D KN> KN-E ;
DECIMAL
T{ N1 71 KN-E KN-K KN-OFF -> 132 0 }T  \ Home
T{ N2 79 KN-E KN-K KN-OFF -> 133 0 }T  \ End
T{ N3 73 KN-E KN-K KN-OFF -> 134 0 }T  \ Page Up
T{ N4 81 KN-E KN-K KN-OFF -> 135 0 }T  \ Page Down
T{ N5 82 KN-E KN-K KN-OFF -> 136 0 }T  \ Insert
T{ N6 83 KN-E KN-K KN-OFF -> 137 0 }T  \ Delete
T{ N7 72 KN-E KN-K KN-OFF -> 128 0 }T  \ gray Up, as before
T{ N8 75 KN-C KN-K KN-OFF -> 130 2 }T  \ Ctrl+Left
T{ N9 77 KN-C KN-K KN-OFF -> 131 2 }T  \ Ctrl+Right
T{ N10 71 KN-C KN-K KN-OFF -> 132 2 }T \ Ctrl+Home
T{ N11 79 KN-C KN-K KN-OFF -> 133 2 }T \ Ctrl+End
T{ N12 29 KN> 28 KN> KN-K KN-OFF -> 13 2 }T \ Ctrl+Enter
T{ N13 29 KN> 157 KN> 75 KN-E KN-K KN-OFF -> 130 0 }T
T{ N14 42 KN> 80 KN> KN-K KN-OFF -> 129 1 }T \ Shift+Down
T{ N15 42 KN-E 72 KN-E KN-K KN-OFF -> 128 0 }T \ fake Shift
T{ N16 42 KN> 75 KN-E KN-K KN-OFF -> 130 1 }T \ real Shift
T{ N17 30 KN> KN-K KN-OFF -> 97 0 }T   \ a
T{ N18 71 KN> KN-K KN-OFF -> 132 0 }T  \ number pad 7
T{ N19 29 KN> KN-A KN-RC KN-A KN-OFF -> 97 2 97 0 }T
T{ N20 42 KN> KN-A KN-RS KN-A KN-OFF -> 65 1 97 0 }T
T{ N22 55 KN> KN-K KN-OFF -> 42 0 }T   \ the pad's *
T{ N23 56 KN> KN-A KN-OFF -> 97 4 }T  \ Alt+a
T{ N24 56 KN-E KN-A KN-OFF -> 97 4 }T \ right Alt+a
T{ N25 56 KN> 184 KN> KN-A KN-OFF -> 97 0 }T \ Alt up
T{ N26 29 KN> 56 KN> 42 KN> KN-A KN-OFF -> 65 7 }T
: KN-RA ( -- ) 184 KB-UPDATE-MODS ;  \ B8, Alt up
T{ N27 56 KN> KN-A KN-RA KN-A KN-OFF -> 97 4 97 0 }T
\ An F-key, then a for KEY to fall to if it gives no code.
: KN-F ( sc -- code mods ) KN> 30 KN> KN-K KN-DRAIN ;
T{ N28 59 KN-F KN-OFF -> 144 0 }T  \ F1
T{ N29 65 KN-F 42 KN> 65 KN-F KN-OFF -> 150 0 150 1 }T
: KN-F3 ( -- c m c m c m ) 68 KN-F 87 KN-F 88 KN-F ;
T{ N30 KN-F3 KN-OFF -> 153 0 154 0 155 0 }T  \ F10-F12
T{ N21 42 KN-E 55 KN-E KN-A KN-OFF KN-DRAIN -> 97 0 }T
END-SUITE
ONLY FORTH DEFINITIONS
