\ ============================================
\ CATALOG: USB-PORTS
\ CATEGORY: usb
\ PLATFORM: x86
\ SOURCE: hand-written
\ REQUIRES: XHCI ( XHCI-BIND PORT-RESET ENUM-ADDRESS )
\ REQUIRES: XHCI ( GET-DESC EVAL-MPS SLOT-DOWN )
\ CONFIDENCE: medium
\ ============================================
\ What is on the USB ports, built in or plugged in: one
\ line a device, with its maker and model numbers and
\ what it is. Nothing is written to any device.
\   S" USB-PORTS" LOAD-VOCAB  USING USB-PORTS  USB-LIST
\ It takes the USB controller from the BIOS and resets
\ it: a USB keyboard the BIOS was running stops.
\ Devices behind a hub are not listed yet, only the hub.
VOCABULARY USB-PORTS
ONLY FORTH ALSO USB-PORTS DEFINITIONS
ALSO HARDWARE ALSO PCI-ENUM ALSO XHCI HEX
1000 PHYS-ALLOC CONSTANT U-BUF

: U-START ( -- flag ) U-BUF ?DMA-OK 0= IF 0 EXIT THEN
  XDCBAA @ IF -1 EXIT THEN
  XHCI-BIND 0= IF ." No USB controller below 4 GB" CR
    0 EXIT THEN
  XHCI-CLAIM 1 = IF 0 EXIT THEN SMI-OFF DROP
  XHCI-HALT 0= IF 0 EXIT THEN
  XHCI-RESET 0= IF 0 EXIT THEN
  XHCI-UP 0= IF 0 EXIT THEN
  XHCI-RUN DUP 0= IF XHCI-DOWN DROP THEN 12C MS-DELAY ;

\ The class of a device, or of its first interface when
\ the device leaves it to them (0, EF).
: U-CONFIG ( -- class ) 2 0 40 U-BUF GET-DESC CC-OK?
  0= IF 0 EXIT THEN
  U-BUF BEGIN DUP U-BUF - 38 < OVER C@ 0<> AND WHILE
    DUP 1+ C@ 4 = IF 5 + C@ EXIT THEN DUP C@ + REPEAT
  DROP 0 ;
: .U-KIND ( class -- )
  DUP 1 = IF ." audio" THEN
  DUP 3 = IF ." keyboard, mouse or other input" THEN
  DUP 7 = IF ." printer" THEN
  DUP 8 = IF ." storage" THEN
  DUP 9 = IF ." hub" THEN
  DUP 0E = IF ." camera" THEN
  DUP 0E0 = IF ." Bluetooth or other radio" THEN
  FF = IF ." maker's own kind" THEN ;

\ Byte 7 is the true packet size: put right before the
\ whole descriptor is read.
: U-DEVICE ( -- flag ) U-BUF 40 0 FILL
  1 0 8 U-BUF GET-DESC CC-OK? 0= IF 0 EXIT THEN
  U-BUF 7 + C@ DUP CTX-MPS @ <> OVER 9 > AND
  IF EVAL-MPS THEN DROP
  1 0 12 U-BUF GET-DESC CC-OK? ;
: .U-DEVICE ( -- ) U-BUF 8 + W@ .H4 ." :"
  U-BUF 0A + W@ .H4 SPACE U-BUF 4 + C@
  DUP 0= OVER 0EF = OR IF DROP U-CONFIG THEN .U-KIND ;
: U-PORT ( port# -- ) ." port " DUP .D
  DUP PORT-RESET 0= IF DROP ." no answer" CR EXIT THEN
  0A MS-DELAY
  ENUM-ADDRESS DUP 0= SWAP -3 = OR IF
    ." not addressed" CR EXIT THEN
  U-DEVICE IF .U-DEVICE ELSE ." not read" THEN CR
  SLOT-DOWN DROP ;
: USB-LIST ( -- ) BASE @ HEX
  U-START IF MAX-PORTS 1+ 1 DO
    I PORTSC@ P-CCS IF I U-PORT THEN LOOP
  ELSE ." USB did not start" CR THEN BASE ! ;
ONLY FORTH DEFINITIONS
DECIMAL
