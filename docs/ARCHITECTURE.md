# Bare-Metal Forth Architecture

## Overview

Bare-Metal Forth is a direct-threaded Forth-83 system that boots from bare metal on x86 hardware. The entire kernel is one assembly file (5,069 lines). It runs in 32-bit protected mode with no paging, giving identity-mapped physical memory access suitable for DMA.

## Boot Process

### Stage 1: BIOS to Protected Mode

1. BIOS loads boot sector (512 bytes) to `0x7C00`
2. Bootloader initializes segment registers
3. Enables A20 gate
4. Loads kernel (224 sectors = 112KB) from disk to `0x7E00`
5. Sets up GDT (flat model: code and data segments spanning full 4GB)
6. Switches to protected mode (CR0 bit 0, no paging)
7. Far jumps to kernel entry point

### Stage 2: Kernel Initialization

1. Set up data stack at `0x7000` (grows down into conventional memory)
2. Set up return stack at `0x28000` (grows down)
3. Initialize dictionary pointer at `0x30000`
4. Set up IDT at `0x29400` (256 entries) and remap PIC (IRQs 0x20-0x2F)
5. Install ISR stubs for timer (IRQ0), keyboard (IRQ1), mouse (IRQ12)
6. Initialize VGA text mode and serial port (COM1)
7. Evaluate embedded vocabulary blob (25 vocabularies compiled into kernel)
8. Enter outer interpreter (cold_start: INTERPRET, BRANCH, -8)

## Memory Map

```
Address Range           Size        Purpose
────────────────────────────────────────────────────────────────
0x00000 - 0x004FF       1.25 KB     IVT + BIOS Data Area
0x00500 - 0x06FFF       ~27 KB      Data stack (grows DOWN from 0x7000; from 0x7C00 to 2026-12-18)
0x07000 - 0x07BFF       3 KB        Unused after boot: the boot sector's real-mode stack runs
                                    here before the kernel. The data stack's top is a page
                                    boundary, so no push lands in the page that holds the boot
                                    sector and the kernel's first 512 bytes
0x07C00 - 0x07DFF       512 B       Boot sector
0x07E00 - 0x0C0B3       ~17 KB      Kernel code
0x0C0B4 - 0x21DFF       ~83 KB      Embedded vocabulary blob (NUL-terminated)
0x21E00 - 0x27FFF       24.5 KB     Return stack (dedicated region, grows DOWN from 0x28000)
0x28000 - 0x2804F       80 B        System variables
0x28060 - 0x28097       56 B        Block buffer headers (4 x 12 bytes)
0x28100 - 0x281FF       256 B       Terminal Input Buffer (TIB)
0x280BC - 0x280D3       24 B        BIOS VBE result cells (vbe_stub; FB-ADDR, FB-PITCH, FB-W, FB-H, ...)
0x280D4 - 0x280EF       28 B        The dictionary's bounds and a region lent for compiling (DICT-HOME
                                    leaves the address): floor, limit, then HERE, LATEST and the
                                    current vocabulary's cell and value as they were when a region
                                    was lent (HERE 0: none lent), and, after a bound refusal's
                                    abort gave one back, that refusal's message. Every bound check on HERE reads the first two; ABORT
                                    gives a lent region back
0x28200 - 0x291FF       4 KB        Block buffers (4 x 1 KB); 0x28200-0x284FF is vbe_stub's
                                    real-mode scratch before kernel_start (VbeInfo + ModeInfo);
                                    0x28500-0x291FF its E820 map, kept by kernel_start (MB2-MMAP)
0x29200                              Block buffer guard byte (NUL)
0x29400 - 0x29BFF       2 KB        IDT (256 x 8-byte entries)
0x29C00 - 0x29C3F       64 B        ISR hook table (16 IRQ dispatch slots)
0x2A000 - 0x2BFFF       8 KB        Framebuffer console (UEFI, BIOS VBE): FB_SHADOW 0x2A000 the
                                    text buffer (SCREEN), FB_DRAWN 0x2B000 what the screen shows;
                                    80 x 25 x 2 B each.  Was 0x80000-0x81FFF to 2026-11-11: nothing
                                    fixed goes in 0x80000-0x9FFFF (the dictionary's room below 0xA0000)
0x30000 - 0x9FFFF       320-640 KB  Dictionary space, up to the boot's ceiling, DICT-CEIL (2026-12-20):
                                    the end of the type-1 entry holding 0x30000, at most 0xA0000 and,
                                    on an E820 boot, base memory (40:13h, KB), on 4 KB; never below
                                    0x80000 (DICT_LIMIT, also the figure with no map). The rule keeps
                                    out what lies under 0xA0000 but is not ours: the EBDA, PXE's UNDI
                                    and memdisk's share, marked in the map or only in base memory.
                                    QEMU: 0x9F000 SeaBIOS floppy and GRUB + memdisk, 0x9E000 pxelinux +
                                    memdisk, 0xA0000 OVMF. Window 1 (FW-FOLLOW?) runs 0x500 to it.
                                    Where that entry ends below 0x80000 and the next type-1 entry
                                    starts within 64 KB, the gap is the hole, DICT-HOLE ( -- lo hi ),
                                    0 0 when none (private TASK_DICT_HOLE, 2026-12-20), and the
                                    ceiling is that entry's end: headers start past the hole, colon
                                    bodies BRANCH over it, any other store into it is DICT FULL. HP
                                    UEFI: hole 0x58000-0x58FFF (reserved page), ceiling 0x88000.
                                    The row's range is the most the ceiling reaches (tools/mem-rows.py).
0xB8000 - 0xB8F9F       4000 B      VGA text buffer (80 x 25 x 2 bytes)
0x210000 - 0x21FFFF    64 KB       [fixed] FE-BUF, NOTEPAD's and FILE-EDIT's file buffer (MAX-FILE
                                    0x10000), file-editor-core.fth; moved out of the dictionary
                                    2026-11-27 (owner). Not cleared at boot; MIRROR does not save
                                    it (a dictionary snapshot: LOOKINGGLASS restores FE-SIZE
                                    without the text). Checked by tests/forth/mem-map.fth
0x220000 - 0x22BFFF    48 KB       [fixed] The translated programs' directory (private
                                    TASK_X64_FIRST_LEAF 64); x64 test images only.
0x22C000 - 0x23FFFF    80 KB       [fixed] One row, two parts; x64 test images only.
                                    0x22C000-0x22FFFF (16 KB): the call observer's count table
                                    (private TASK_X64_FIRST_LEAF 92).
                                    0x230000-0x23FFFF (64 KB): the compile window (private
                                    TASK_X64_FIRST_LEAF 91): a translated unit compiles here, in a
                                    region lent through the kernel's DICT-HOME cells, not in the
                                    dictionary
0x240000 - 0x2FFFFF    768 KB      [fixed] The overlay's store (private TASK_X64_FIRST_LEAF 66, owner
                                    2026-12-09); x64 test images only
0x300000 - 0x3FFFFF    1 MB max    [fixed] The overlay area (private TASK_X64_FIRST_LEAF 66); x64 test
                                    images only. Its size follows the RAM figure, at most 1 MB
0x400000 - 0x7FFFFF    4 MB        [placed] UEFI boots: the boot module (block image), placed by the
                                    kernel at boot (MB2-FIT, private TASK_X64_FIRST_LEAF 70): this usual
                                    slot when the map gives it whole as type 1, else the first fit on
                                    64 KB from 0x400000, off the windows, the kernel, its stacks, the
                                    multiboot2 info block and the fixed rows. Under OVMF (ACPI NVS at
                                    0x800000) an image over 4 MB goes to 0x900000. No cap of its own:
                                    the largest free type-1 run
0x1000000 - 0x23FFFFF   20 MB       [placed] FILE-BROWSER's NTFS maps (MAP-BASE and its offsets); usual slot
0x2400000 - 0x24FFFFF   1 MB        [placed] A translated program's block (private
                                    TASK_S3A_FIRST_TRANSLATED_LEAF, owner 2026-11-30; placed: REGION).
                                    Free under OVMF (900000-1E93F000 type 1) and in the HP's UEFI
                                    map (100000-741DA000 type 1); QEMU's runs have 256 MB
0x2500000 - 0x270BFFF   2 MB+48 KB  [placed] The twin (private TASK_X64_FIRST_LEAF 65, owner 2026-12-09):
                                    a compare area of four test images only
0x270C000 - 0x271FFFF   80 KB       [placed] SHA256 suite scratch, test images only (tests/forth/sha256.fth,
                                    T-R: 65,607 bytes of a pattern, hashed; private TASK_SHA256_SPEED,
                                    owner 2026-12-18, SP18). Written when the suite runs; nothing is
                                    kept there
0x2720000 - 0x278FFFF   448 KB      [placed] CLIPBOARD's text (clipboard.fth): one text that a program
                                    leaves and another takes. Placed by the first text, not when
                                    clipboard.fth loads; with REGION's eight taken it holds none and
                                    says so, and nothing stops. 0x2790000-0x27EFFFF free
0x27F0000 - 0x27F3FFF   16 KB       [placed] FB-WC's page tables (kernel words; private TASK_FB_WC, owner
                                    2026-12-17, FW6, and 2026-12-18, WE6): the directory, the first
                                    4 MB's table and two more. Placed at boot by FB-WC-BOOT on a 32-bpp
                                    framebuffer, unless the command line says nowc; else when FB-WC runs.
                                    0x27F4000-0x27FFFFF free
0x2800000 - 0x33FFFFF   12 MB       [placed] Application region, APP-BASE: Unicorn and Rainbows Writer (private;
                                    canvas back-buffer at 0x2800000, 5 MB; memory plan v4)
0x3400000 - 0x3BFFFFF   8 MB        [placed] GFX-FB's back-buffer (gfx.fth; private TASK_VECTOR_GRAPHICS,
                                    owner 2026-12-16, V3): 32 bpp, so a mode of up to 8 MB (1920 by
                                    1080 fits). Placed when GFX-FB-BIND runs, not when gfx.fth loads
VBE LFB (PhysBasePtr)               BIOS VBE framebuffer when a `vbe` boot set a mode (MMIO)
```

Rows from 1 MB up are tagged. **[fixed]** rows sit at their address on every
machine; RAM-USABLE checks each lies in type-1 memory (or the UEFI boot
module's own range) and refuses the boot's map otherwise, so the smallest
machine is just over 4 MB, and on a UEFI boot the module needs a free
type-1 run of its own size besides. The UEFI boot module's row is placed by
the kernel at boot, by the same first fit as below but from 0x400000
(`MB2-FIT ( size -- addr | 0 )`, which also answers after boot and names a
refusal "MB2: REFUSED: no type-1 run holds the module (size <s>)"); REGION
keeps off where it went. **[placed]** rows give their usual slot: the
kernel's `REGION ( usual size c-addr u -- base )` places each when its
vocabulary loads (private FUTURE-TODO 59): the same name again gives the same
base (RELOAD-VOCAB); else the usual slot when it lies wholly in type-1 memory
and overlaps no fixed row and no placed region; else first fit from 0x800000 on
64 KB boundaries; else "RAM too small for <name> size <s> largest gap <g>".
So on any machine of 60 MB or more every placed row is at its usual slot,
whatever the load order. `REGION-FIXED` takes the usual slot or faults
"<name> region taken" (the twin, "TW"). Up to 8 regions, names of 1-15
characters; `REGION?` and `REGIONS` read the table. With no memory map
(`MMAP-FROM` 0) only the overlaps are checked: the usual slot is taken as it
always was. Code that addresses a placed region uses its base word (MAP-BASE,
XL-WIN, APP-BASE + offset, as the writer's files do), never the address.

### System Variables (0x28000)

| Offset | Name | Purpose |
|--------|------|---------|
| 0x28000 | STATE | 0 = interpreting, non-zero = compiling |
| 0x28004 | HERE | Next free dictionary address |
| 0x28008 | LATEST | Most recent dictionary entry |
| 0x2800C | BASE | Number base (default 10) |
| 0x28010 | TIB | Terminal Input Buffer address |
| 0x28014 | TOIN | Current parse offset into TIB |
| 0x28018 | BLK | Block being loaded (0 = keyboard) |
| 0x2801C | SCR | Last block listed |
| 0x28020 | SEARCH_ORDER | 8-cell vocabulary search order |
| 0x28040 | SEARCH_DEPTH | Active search order depth (1-8) |
| 0x28044 | CURRENT | Vocabulary receiving new definitions |
| 0x28048 | FORTH_LATEST | FORTH vocabulary's latest word |
| 0x2804C | BLOCK_LOADING | Block load state flag |

## Register Conventions

| Register | Forth Name | Purpose |
|----------|------------|---------|
| ESI | IP | Instruction pointer (next cell to execute) |
| EBP | RP | Return stack pointer (grows down) |
| ESP | SP | Data stack pointer (grows down) |
| EAX | W | Working register |
| EBX | - | Scratch |
| ECX | - | Scratch / loop counter |
| EDX | - | Scratch / I/O port number |
| EDI | - | Scratch |

## Threading Model

Direct-threaded code (DTC). Each compiled word contains addresses of code fields (execution tokens). The inner interpreter:

```nasm
%macro NEXT 0
    lodsd           ; EAX = [ESI], ESI += 4
    jmp [eax]       ; jump through code field
%endmacro
```

### Runtime Behaviors

| Runtime | Code Field Points To | Behavior |
|---------|---------------------|----------|
| Primitives | Native x86 code | Execute directly, end with NEXT |
| DOCOL | Colon definition entry | Push IP, set IP to parameter field |
| EXIT | Colon definition exit | Pop IP from return stack |
| DOCON | Constant | Push value from parameter field |
| DOVAR | Variable | Push address of parameter field |
| DOCREATE | CREATE'd word | Push address of data field |
| DODOES | DOES> word | Push data address, enter DOES> code |

### DOCOL / EXIT

```nasm
DOCOL:                          EXIT:
    sub ebp, 4                      mov esi, [ebp]    ; pop IP
    mov [ebp], esi   ; push IP      add ebp, 4
    add eax, 4       ; skip CFA     NEXT
    mov esi, eax     ; enter body
    NEXT
```

## Dictionary Structure

```
┌──────────────────────────────────────┐
│  Link field (4 bytes)                │  → previous entry (or 0)
├──────────────────────────────────────┤
│  Flags + Length (1 byte)             │  bit 7: IMMEDIATE
│                                      │  bit 6: HIDDEN
│                                      │  bits 0-5: name length
├──────────────────────────────────────┤
│  Name (variable, padded to 4-byte)   │
├──────────────────────────────────────┤
│  Code field (4 bytes)                │  → native code address
├──────────────────────────────────────┤
│  Parameter field (variable)          │  body of the word
└──────────────────────────────────────┘
```

## Vocabulary System

- 8-slot search order (`SEARCH_ORDER[0..7]`)
- Each slot holds the address of a vocabulary's LATEST cell
- `find_` walks the search order, then falls back to FORTH (prevents core words from becoming invisible)
- `ALSO` duplicates the top of the search order
- `PREVIOUS` removes the top entry
- `USING <vocab>` = `ALSO` + execute vocabulary word
- `VOCABULARY` creates a new vocabulary with its own LATEST chain

## Embedded Vocabularies

24 vocabularies are compiled directly into the kernel binary by `tools/embed-vocabs.py`. The tool strips comments, collapses whitespace, and produces a NUL-terminated ASCII blob. At boot, the kernel evaluates this blob through INTERPRET before entering the interactive REPL.

Embedded vocabs (full build): HARDWARE, PORT-MAPPER, ECHOPORT, PCI-ENUM, CATALOG-RESOLVER, AHCI, RTL8168, NTFS, AUTO-DETECT, FAT32, UI-CORE, UI-PARSER, UI-EVENTS, GUI-HARVEST, PS2-KEYBOARD, FILE-EDITOR-CORE, FILE-EDITOR-DISK, NOTEPAD-FORM, NOTEPAD, HELLO-FORM, HELLO-APP, FILE-STREAM, FILE-BROWSER-FORM, FILE-BROWSER.

SURVEYOR is block-loaded (unembedded 2026-09-01 to fit the physical allocator without growing the kernel pad); its dependents load it via `LOAD-VOCAB` or a catalog `THRU` before `ALSO SURVEYOR`.

## Shared Screen Parts

Every new ForthOS app is built from the shared screen parts (UI-CORE, UI-PARSER, UI-EVENTS, DIALOG, MOUSE-UI). None draws its own menus, buttons or lists; an app draws only its own content (a page, a picture, a program's output), and a missing part is added to the shared set. An app's form is described in the parser's lines, apart from how it is drawn. The parts have two looks: text cells, and UI-LOOK's pixels (a window, real fonts, an arrow pointer), which LOOK-ON turns on where there is a 32-bpp framebuffer and its font; it changes one cell, UI-CORE's LOOK-XT, and with 0 there the text look is what every part draws. FORM-LINE gives one line to the parser, whole or built in parts (QL, LB0, LB+, LB#, LB.). A shared part may have a contract, NAME.json beside NAME.fth, naming the words it offers with their stack effects; the build stops when the source does not define them so.

## Block Storage

- Each block = 1 KB = 16 lines x 64 characters (space-padded, no newlines)
- ATA PIO driver reads/writes IDE slave disk
- 4-slot LRU buffer cache: each header = `[block#:4][flags:4][age:4]`
- Flags: bit 0 = valid, bit 1 = dirty
- LOAD redirects the interpreter to read from a block buffer
- THRU uses DO/LOOP to load a range of blocks
- Block n is LBA 2n + E1h on its disk (BLOCKS_LBA_BASE: the boot sector and the padded kernel come first). On a SATA disk, ahci.fth writes blocks only below LBA 800h (BLK-CEIL-LBA), blocks 0-38Eh.

Block ranges written at run time:

| Range | Disk | Set by | Contents |
|---|---|---|---|
| blocks 0-38Eh (LBA E1h-7FEh) | QEMU only: test-x64's second SATA disk, build/ovl-spill.img (port 1) | private (TASK_X64_FIRST_LEAF 68) | the overlay's per-run scratch, never read across boots; on iron no range is set (private FUTURE-TODO 63) |

## Interrupt Infrastructure

- IDT at `0x29400` with 256 entries
- PIC remapped: IRQ 0-7 → INT 0x20-0x27, IRQ 8-15 → INT 0x28-0x2F
- Hardcoded ISRs: timer (IRQ0), keyboard (IRQ1), mouse (IRQ12)
- ISR hook table at `0x29C00` (16 slots) for Forth-level IRQ dispatch
- `IRQ-UNMASK` kernel word unmasks specific IRQ in PIC

## Network Console

`print_char` is the single output path for all text. It:
1. Sends character to serial port (COM1)
2. Buffers character in `net_buf` (256 bytes) if net console is enabled
3. On LF or buffer full: calls `net_flush` to transmit UDP packet
4. Renders character on VGA screen

`net_flush` builds an Ethernet+IP+UDP frame in the RTL8168 TX buffer, computes IP checksum, triggers TX, then polls the ISR TxOK bit to confirm the frame is on the wire before returning.

## Physical Memory Allocation

`PHYS-ALLOC` is a bump allocator for DMA buffers:
- Pool: 0x100000 (1MB) to PHYS-TOP 0x200000 (2MB), hardware.fth
- Returns page-aligned (4KB) physical addresses
- No paging means virtual = physical (identity-mapped)
- Used by AHCI (command list, FIS, command table, sector buffer) and RTL8168 (TX descriptor, TX buffer)

## Forth-83 Division

Uses floored division (not symmetric/truncated):

```
  dividend = quotient x divisor + remainder
  sign(remainder) = sign(divisor)  OR  remainder = 0
```

After x86 IDIV (which gives symmetric result), correction is applied:
```nasm
; If remainder != 0 AND sign(remainder) != sign(divisor):
;   quotient  -= 1
;   remainder += divisor
```
