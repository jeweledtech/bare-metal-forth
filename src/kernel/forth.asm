; ============================================================================
; Bare-Metal Forth Kernel - Threaded Code Interpreter
; ============================================================================
;
; This is the core Forth system implementing:
; - Direct Threaded Code (DTC) interpreter
; - Core stack manipulation words
; - Arithmetic and logic operations
; - Memory access (@ ! C@ C!)
; - I/O primitives (direct hardware access)
; - Dictionary and compiler
;
; Register Usage:
;   ESI = Instruction Pointer (IP) - points to next word address
;   EBP = Return Stack Pointer (RSP)
;   ESP = Data Stack Pointer (PSP)
;   EAX = Working register / Top of Stack cache
;   EBX = Working register
;   ECX = Working register
;   EDX = Working register / I/O
;
; Memory Map:
;   0x00000500 - Free conventional memory (data stack grows into here)
;   0x00007000 - Data stack top (grows down into free memory)
;   0x00007C00 - Boot sector (its real-mode stack below it, before the kernel)
;   0x00007E00 - Kernel start (loaded by bootloader, 64KB)
;   0x00017E00 - Kernel end
;   0x00020000 - Return stack (grows down)
;   0x00028000 - System variables (STATE, HERE, LATEST, BASE, TIB, TOIN)
;   0x00028018 - Block/vocabulary variables (BLK, SCR, search order, etc.)
;   0x00028060 - Block buffer headers (4 x 12 bytes)
;   0x00028100 - Terminal Input Buffer (256 bytes)
;   0x00028200 - Block buffers (4 x 1024 bytes)
;   0x00029200 - Guard byte + free space
;   0x00030000 - Dictionary start
;   0x000B8000 - VGA text buffer
;
; ============================================================================

[BITS 32]
KERNEL_ORG          equ 0x7E00
[ORG KERNEL_ORG]

; ============================================================================
; Constants
; ============================================================================

; Stack locations
; The data stack is empty at 0x7000, a page boundary: its first push lands
; in the 4 KB page below the one that holds the boot sector (0x7C00) and the
; kernel's first 512 bytes.  It was 0x7C00 to 2026-12-18: QEMU's software
; emulator takes its slow path for every store into a page that holds code
; it has translated, so every push paid (private TASK_SHA256_SPEED: SHA256
; of 64 KB 633 ticks, 13 with only this changed).  0x7000-0x7BFF is unused
; after boot.  marker-check.fth's stack scan holds the same number.
DATA_STACK_TOP      equ 0x7000
; Return stack region: padded-kernel-end..RETURN_STACK_TOP
; (0x23E00-0x28000, 16.5KB).  The floor is ORG + KERNEL_PADDED_SIZE
; -- one fact, not restated as a second constant.  (The previous
; comment claimed 0x21E00-0x28000 -- stale since the 2026-05-11
; pad growth 0x1A000->0x1C000; the region was quietly 4.2KB
; smaller than documented for four months, with no assert.)
;
; RETURN_STACK_MIN is the headroom budget a build must preserve,
; enforced by a one-direction TIMES assert at the end of this
; file (shrink refused; growth needs no ceremony).  Derivation:
; 0x4200 = 16,896 bytes = 4,224 nesting levels at 4 bytes/cell.
; This is the ENVELOPE figure, not a measured peak: it equals
; today's actual headroom (0x28000 - 0x23E00), within which every
; proven workload -- metacompiler self-host, GUI panels, G6
; installer, iron sessions -- has run since 2026-05-11.  Actual
; peak return-stack depth has never been measured (owed, with the
; runtime overflow check); until it is, the budget may only be
; lowered on the strength of a measurement, not an estimate.
RETURN_STACK_TOP    equ 0x28000
RETURN_STACK_MIN    equ 0x4200

; Dictionary
DICT_START          equ 0x30000
DICT_SIZE           equ 0x50000     ; 320KB for dictionary
DICT_LIMIT          equ DICT_START + DICT_SIZE   ; 0x80000, exclusive: the
                                    ; ceiling's floor and its figure with no map
                                    ; (dict_ceil_set, DICT-CEIL)
; Backstop reserve for the INTERPRET compile-path check. Derived,
; not guessed -- and re-derived for block mode, where the original
; TIB_SIZE=256 bound did not hold: under BLK<>0 the parse source is
; a 1KB block buffer, and block loading is how every vocabulary
; arrives.  Worst single-token compilation is a string laydown now
; capped at the block boundary by the string compilers themselves
; (SQUOTE/DOTQUOTE/ABORTQUOTE stop at BLOCK_SIZE), so the worst
; case is BLOCK_SIZE + laydown overhead (XT 4 + length 4 + align 3
; + trailing XT 4) = 1039.  The 3+4 here is a CONSUMPTION BUDGET
; (max bytes one token can take), not an overrun bound -- see the
; SQUOTE guard comment for why those differ; do not "correct" 1039
; down to 1036.
; DICT_BACKSTOP-DERIVATION: 2048 = 1039 bound + 1009 slack
; ^ that line is a machine-checked anchor, not prose:
; tests/kernel_constants.py parses the marker, the arithmetic, and
; the %define below and refuses if any pair disagrees (or if the
; value is 0, the --backstop0 fixture value that once reached a
; commit); the suites import it.  Reword freely EXCEPT the marker
; line -- keep marker, N = M bound + K slack on one line.  Effective compiled-code
; ceiling is the limit - DICT_BACKSTOP; ALLOT/comma_/C, refuse
; exactly at the limit (VAR_DICT_HI: the boot's ceiling, DICT-CEIL).
; Overridable ONLY from the build (-DDICT_BACKSTOP=N, see the
; backstop0 Makefile target): experiment builds are a flag, never a
; source edit.  A throwaway DICT_BACKSTOP=0 experiment build was
; committed at 9ae68d5; this guard exists so that cannot recur.
%ifndef DICT_BACKSTOP
%define DICT_BACKSTOP (2048)
%endif
%if DICT_BACKSTOP == 0
%warning Dictionary backstop DEFEATED (defined as 0) -- experiment build only
%endif

; HERE and other system variables
VAR_STATE           equ 0x28000     ; Compilation state (0=interpret, 1=compile)
VAR_HERE            equ 0x28004     ; Dictionary pointer
VAR_LATEST          equ 0x28008     ; Latest word in dictionary
VAR_BASE            equ 0x2800C     ; Number base (default 10)
VAR_TIB             equ 0x28010     ; Terminal Input Buffer pointer
VAR_TOIN            equ 0x28014     ; >IN - offset into TIB

; Block storage variables
VAR_BLK             equ 0x28018     ; Current block being LOADed (0 = keyboard)
VAR_SCR             equ 0x2801C     ; Last block LISTed

; Vocabulary / search order variables
VAR_SEARCH_ORDER    equ 0x28020     ; 8 cells: vocabulary LATEST pointers (32 bytes)
VAR_SEARCH_DEPTH    equ 0x28040     ; Number of entries in search order (1-8)
VAR_CURRENT         equ 0x28044     ; Vocab that receives new definitions (addr of LATEST cell)
VAR_FORTH_LATEST    equ 0x28048     ; FORTH vocabulary's own LATEST pointer
VAR_BLOCK_LOADING   equ 0x2804C     ; Flag: 1 = LOAD just set up a block (skip first exhaustion check)
; Per-parse source cap for the string compilers, set by the
; STR_SOURCE_CAP macro before each quoted-string walk.  Exists
; because VAR_BLK is a PUN, not a source-identity test: cold_start
; sets BLK=1 over the multi-KB embed stream ("not interactive"),
; while the string compilers used to read BLK<>0 as "source is a
; 1KB block buffer" -- capping the embed walk at 1024 broke boot.
; The cap is derived from WHERE VAR_TIB points (inside the block
; buffer pool = BLOCK_SIZE, anywhere else = effectively unbounded),
; which cannot be punned.
; Compile into a given region.  Every bound check on HERE reads two
; cells, the floor and the limit (exclusive): DICT_START and the boot's
; ceiling (dict_ceil_set) unless a region is lent.  The seven cells from VAR_DICT_LO (DICT-HOME
; leaves their address):
;   +0 floor  +4 limit
;   +8 HERE as it was when the region was lent; 0 = none lent
;   +12 LATEST then, +16 the current vocabulary's cell, +20 its value
;   +24 ESI when a lent region was last given back.  When a bound
;       refusal's abort gave it back, that is the refusal's message in
;       this image (dict_full_msg, dict_under_msg, string_unterm_msg):
;       dict_refuse_ and abort_common keep ESI up to dict_home_.  After
;       any other abort, or DICT-HOME, it is no such address
; To lend [lo, hi): DICT-HOME, store +12, +16 and +20, then +8, then the
; bounds, then lo to HERE.  To give it back: DICT-HOME.  ABORT gives it
; back too.  While one is lent MARKER refuses, and so does a marker
; that is run (MARKER-CHECK).
VAR_DICT_LO         equ 0x280D4
VAR_DICT_HI         equ 0x280D8
VAR_DICT_HERE0      equ 0x280DC
VAR_STR_CAP         equ 0x28050     ; Source cap for one string parse (BLOCK_SIZE or 0x7FFFFFFF)

; Block buffer management
BLK_BUF_HEADERS     equ 0x28060     ; 4 headers x 12 bytes = 48 bytes
                                    ; Each: [block#(4)] [flags(4)] [age(4)]
                                    ; flags: bit 0=valid, bit 1=dirty
BLK_BUF_CUR         equ 0x28090     ; Index of current buffer (for UPDATE)
BLK_BUF_CLOCK        equ 0x28094    ; LRU age counter
BLK_IMAGE_BASE       equ 0x28098    ; Physical base of a whole combined.img in RAM (0 = none)
; UEFI-2: one block-image base.  Writers: the boot sector's memdisk probe
; (boot.asm:172-174; the cell was named MEMDISK_BASE until UEFI-2), and at
; UEFI-3 the multiboot2 module.  Readers: the vector choice at boot,
; BLOCK, LOAD, --> and ram_read_block.  Same cell, same address.
BLK_WRITE_VEC        equ 0x2809C    ; XT of active block writer ( buf-addr blk# -- ior )
BLK_READ_VEC         equ 0x280A0    ; XT of active persistent reader ( buf-addr blk# -- ior )
; Undefined-word abort (TASK_INTERPRETER_CORRECTNESS). ABORT-HOOK: XT the
; abort runs after resetting the stacks (catalog-resolver rolls back a
; failed load); 0 = none. DEF_*: HERE, LATEST and the current vocabulary's
; LATEST cell and its value, saved by ':' and cleared by ';', so an abort
; inside a definition can remove its half-made header.
VAR_ABORT_HOOK       equ 0x280A4
VAR_DEF_HERE         equ 0x280A8    ; 0 = no ':' definition in progress
VAR_DEF_LATEST       equ 0x280AC
VAR_DEF_CELL         equ 0x280B0
VAR_DEF_CELLV        equ 0x280B4
VAR_ABORT_BUSY       equ 0x280B8    ; 1 while ABORT-HOOK runs: an abort inside it skips it
BLK_NUM_BUFFERS     equ 4
BLK_HEADER_SIZE     equ 12
BLK_BUF_FLAG_VALID  equ 1
BLK_BUF_FLAG_DIRTY  equ 2
BLOCK_SIZE          equ 1024        ; 1KB per Forth block
BLK_IMAGE_BLOCKS    equ 3968        ; blocks in the image = Makefile BLOCKS_COUNT (change both)

; Kernel image size — single source of truth.
; Must match boot.asm KERNEL_SECTORS * 512 and the padding directive
; at end of this file.
KERNEL_PADDED_SIZE   equ 0x1C000     ; 112KB (224 sectors)
BOOT_SECTOR_SIZE     equ 512

; Combined image header = boot sector + kernel, used by ram_read_block
COMBINED_HEADER_SIZE equ (BOOT_SECTOR_SIZE + KERNEL_PADDED_SIZE)

; Block storage LBA offset in combined image.
; Block 0 starts at this LBA. Block N = BLOCKS_LBA_BASE + N*2.
BLOCKS_LBA_BASE      equ COMBINED_HEADER_SIZE / BOOT_SECTOR_SIZE

; Block buffer data: 4 x 1024 bytes
BLK_BUF_DATA        equ 0x28200     ; 0x28200 - 0x291FF
BLK_BUF_GUARD       equ 0x29200     ; NUL guard byte for LOAD termination

; Input buffer
TIB_START           equ 0x28100     ; Terminal Input Buffer
TIB_SIZE            equ 256

; ATA PIO port constants (primary IDE controller)
ATA_DATA            equ 0x1F0
ATA_ERROR           equ 0x1F1
ATA_SECCOUNT        equ 0x1F2
ATA_LBA_LO          equ 0x1F3
ATA_LBA_MID         equ 0x1F4
ATA_LBA_HI          equ 0x1F5
ATA_DRIVE           equ 0x1F6
ATA_CMD_STATUS      equ 0x1F7
ATA_CTRL            equ 0x3F6

; VGA
VGA_TEXT            equ 0xB8000
FB_SHADOW           equ 0x2A000         ; the framebuffer console's text buffer in RAM (UEFI-4, BIOS VBE)
FB_DRAWN            equ 0x2B000         ; what the framebuffer shows, cell by cell (SCREEN-FLUSH)
FB_CON_W            equ 80 * 8          ; the console on the framebuffer, in pixels: 80 x 25
FB_CON_H            equ 25 * 16         ; cells of the 8x16 font
FONT_BLK            equ 536             ; UEFI-4: write-catalog.py FONT_RESERVED.start
VGA_WIDTH           equ 80
VGA_HEIGHT          equ 25
VGA_ATTR            equ 0x07        ; Light gray on black

; PIC (Programmable Interrupt Controller) ports
PIC1_CMD            equ 0x20        ; Master PIC command port
PIC1_DATA           equ 0x21        ; Master PIC data port
PIC2_CMD            equ 0xA0        ; Slave PIC command port
PIC2_DATA           equ 0xA1        ; Slave PIC data port
PIC_EOI             equ 0x20        ; End-of-interrupt command

; The timer chip (8254), channel 0, which raises IRQ0.  The kernel sets its
; rate at boot on every path (init_pit), so a tick is the same length
; whatever the firmware left: a BIOS leaves divisor 65536 (18.2 a second),
; a UEFI firmware may leave another (one machine: 11932).
; 1193182 / 11932 = 99.998 ticks a second, 10.00015 ms a tick.
PIT_CH0             equ 0x40        ; Channel 0 data port
PIT_CMD             equ 0x43        ; Command port
PIT_CH0_MODE3       equ 0x36        ; Channel 0, low byte then high, mode 3
PIT_DIVISOR         equ 11932       ; 2E9Ch
TICK_HZ_BOOT        equ 100         ; The rate in whole ticks a second
TIMER_CHECK_TICKS   equ 2           ; timer_check: this many ticks must arrive
TIMER_CHECK_CAP     equ 4000000     ; ...its polls when the clock chip stands still too

; IDT (Interrupt Descriptor Table)
IDT_BASE            equ 0x29400     ; 256 entries x 8 bytes = 2048 bytes (0x29400-0x29BFF)
IDT_ENTRIES         equ 256
IDT_ENTRY_SIZE      equ 8

; ISR hook table (16 cells for future Forth-level IRQ hooks)
ISR_HOOK_TABLE      equ 0x29C00     ; 16 x 4 bytes = 64 bytes

; IRQ vector offsets (remapped)
IRQ_BASE_MASTER     equ 0x20        ; IRQ 0-7 -> INT 0x20-0x27
IRQ_BASE_SLAVE      equ 0x28        ; IRQ 8-15 -> INT 0x28-0x2F

; ISR data variables (in kernel data section, addresses resolved at assembly)
; These are labels in the data section, not EQU addresses in the sysvar area.
; Keyboard ring buffer
KB_RING_SIZE        equ 16          ; 16-byte ring buffer

; Word flags
F_IMMEDIATE         equ 0x80        ; Immediate word
F_HIDDEN            equ 0x40        ; Hidden from FIND
F_LENMASK           equ 0x3F        ; Length mask

; ECHOPORT trace buffer
TRACE_BUF_SIZE      equ 256         ; 256 entries (power of 2 for masking)
TRACE_ENTRY_SZ      equ 12          ; 12 bytes per entry
; Entry: [type:1][pad:1][port:2][value:4][caller:4]
; Types: 0=INB 1=OUTB 2=INW 3=OUTW 4=INL 5=OUTL
; caller = ESI (Forth IP) at time of I/O — points into calling word

; ============================================================================
; Threaded Code Interpreter Macros
; ============================================================================

; NEXT - Fetch next word and execute
; This is the heart of the Forth engine
%macro NEXT 0
    lodsd                   ; Load [ESI] into EAX, increment ESI
    jmp [eax]               ; Jump to code field
%endmacro

; PUSHRSP - Push to return stack
%macro PUSHRSP 1
    sub ebp, 4
    mov [ebp], %1
%endmacro

; POPRSP - Pop from return stack
%macro POPRSP 1
    mov %1, [ebp]
    add ebp, 4
%endmacro

; TRACE_PORT - Log a port I/O operation to trace ring buffer
; %1 = type byte (0-5), expects port in DX, value in EAX, caller in ESI
%macro TRACE_PORT 1
    cmp byte [trace_enabled], 0
    je %%skip
    push edi
    push ebx
    mov edi, [trace_head]
    mov ebx, edi
    and ebx, (TRACE_BUF_SIZE - 1)
    imul ebx, TRACE_ENTRY_SZ
    add ebx, trace_buf
    mov byte [ebx], %1             ; type
    mov byte [ebx+1], 0            ; pad
    mov [ebx+2], dx                ; port
    mov [ebx+4], eax               ; value
    mov [ebx+8], esi               ; caller (Forth IP)
    inc edi
    mov [trace_head], edi
    inc dword [trace_count]
    pop ebx
    pop edi
%%skip:
%endmacro

; STR_SOURCE_CAP -- classify the parse source for ONE quoted-string
; walk and set VAR_STR_CAP accordingly: BLOCK_SIZE when VAR_TIB
; points inside the block buffer pool [BLK_BUF_DATA, BLK_BUF_GUARD),
; 0x7FFFFFFF (no cap the walk can reach) for any other source --
; the interactive TIB (NUL-terminated by read_line) and the boot
; embed stream (NUL-terminated, multi-KB, runs with BLK=1: the pun
; that made a VAR_BLK test wrong here, see VAR_STR_CAP's comment).
; Clobbers EAX ONLY; run it before the loop's own VAR_TIB load.
; Loop bottoms then test 'cmp edx, [VAR_STR_CAP] / jl .copy' --
; edx is a small non-negative offset, so signed jl is exact.
; The sentinel MUST be 0x7FFFFFFF (positive max), not 0xFFFFFFFF
; or -1: the loop compare is SIGNED, so an all-ones "no cap" reads
; as -1 and jl fails on the first byte -- every non-block string
; parse would stop at length 0, looking like a string bug, not a
; constant change.  Address compares below are unsigned (jb/jae),
; correctly so.
; VAR_STR_CAP is a single global with no save/restore: string
; laydowns are sequential, never nested (a quoted string cannot
; contain a word that starts another parse), so one cell per parse
; is sufficient by construction.
%macro STR_SOURCE_CAP 0
    mov eax, [VAR_TIB]
    cmp eax, BLK_BUF_DATA
    jb %%unbounded
    cmp eax, BLK_BUF_GUARD
    jae %%unbounded
    mov dword [VAR_STR_CAP], BLOCK_SIZE
    jmp %%done
%%unbounded:
    mov dword [VAR_STR_CAP], 0x7FFFFFFF
%%done:
%endmacro

; ============================================================================
; Kernel Entry Point
; ============================================================================

; Serial port constants (COM1)
COM1_PORT       equ 0x3F8

; UEFI-2: the kernel's own GDT selectors, the same values boot.asm uses
; (CODE_SEG boot.asm:309 = 0x08, DATA_SEG boot.asm:310 = 0x10).  The IDT
; gates hard-code 0x08 (init_idt), so these must not change.
KERNEL_CODE_SEL equ 0x08
KERNEL_DATA_SEL equ 0x10

; ============================================================================
; Kernel entry and the BIOS VBE stub (private TASK_UNICORN_WRITER Phase 1)
; ============================================================================
; KERNEL_ORG (0x7E00) is where boot.asm and vbr.asm jump in protected mode:
; a jump to kernel_start.  KERNEL_ORG + 8 is vbe_stub, 16-bit code that
; boot.asm calls FAR in real mode (BIOS alive) after loading the kernel and
; before A20 / protected mode.  The stub, its data and its mode table sit
; below 0x10000 so real mode reaches them with DS = 0 (asserted below).
;
; Opt-in: the stub sets a graphics mode only when memdisk's command line
; carries the word `vbe` (the PXE label "ForthOS - URWriter (graphics)":
; linux16 /memdisk harddisk vbe).  Otherwise it records "not requested"
; and the console stays VGA text.  Either way it writes the six result
; cells at VBE_CELLS (0x280BC-0x280D3) and sets vbe_fresh.  vbe_fresh is
; in the kernel image, so every boot starts it at 0: kernel_start zeroes
; the cells unless this boot's stub wrote them (multiboot2 never calls
; the stub; a warm reboot cannot leave old values behind).  boot.asm and,
; since private TASK_X64_FIRST_LEAF 67, vbr.asm call it; it reads the E820
; memory map first (E820_BUF below).
;
; Usable: supported, colour, graphics, linear-framebuffer (attributes
; 0x99), 32 bpp, direct colour (model 6), 8:8:8 masks at bits 16/8/0
; (the banked masks at 0x1F on VBE < 3.0, the linear ones at 0x36 on 3.0+:
; the mode set is the LFB one).
; Every usable mode (up to VBE_MAX_MODES) is recorded for VBE-MODES; the
; one set is the usable mode earliest in vbe_prefs.
;
; Cells (physical, little-endian):
;   0x280BC VBE-MODE    mode number set (0 = none)
;   0x280C0 FB-ADDR     PhysBasePtr of the set mode
;   0x280C4 FB-PITCH    bytes per scan line (LinBytesPerScanLine on VBE 3+)
;   0x280C8 FB-W        0x280CC FB-H
;   0x280D0 byte 0 FB-BPP, byte 1 VBE-STATUS, byte 2 modes the BIOS
;           listed (VBE-OFFERED, capped at 255), byte 3 VBE major version
; In the kernel image (reset by every load): vbe_modes, the usable modes
; (VBE-MODES), and vbe_depths, how many supported LFB graphics modes the
; BIOS offers at 8/15/16/24/32 bpp (VBE-DEPTHS) -- what to report when
; no usable mode exists.
; VBE-STATUS: 0 not requested, 1 set, 2 4F00h failed, 3 no suitable mode,
;             4 4F02h failed, 5 no VBE call: a multiboot2 boot whose
;             firmware framebuffer is in the FB- cells (fb_report).
VBE_CELLS        equ 0x280BC
VBE_CELLS_SEG    equ 0x2800              ; real-mode segment for the cells
VBE_SCRATCH_SEG  equ 0x2820              ; 0x28200 VbeInfoBlock, 0x28400 ModeInfoBlock
VBE_MI           equ 0x200               ; ModeInfoBlock offset in the scratch segment
VBE_MAX_MODES    equ 32
VBE_ST_SET       equ 1
VBE_ST_NOINFO    equ 2
VBE_ST_NOMODE    equ 3
VBE_ST_SETFAIL   equ 4
VBE_ST_FIRMWARE  equ 5               ; multiboot2: the firmware's framebuffer, no VBE call
; E820 (private TASK_X64_FIRST_LEAF 67, owner 2026-12-10): vbe_stub reads the
; BIOS memory map into the block buffers past its own scratch, framed as a
; multiboot2 memory map tag (type 6, size, entry_size 24, version 0; an
; E820 entry is a multiboot2 entry), so kernel_start keeps it with
; mb2_keep_map.  Nothing writes 0x28500-0x291FF before that.
E820_SEG         equ 0x2850              ; 0x28500: the tag header, 16 bytes
E820_BUF         equ 0x28500
E820_MAX         equ (BLK_BUF_DATA + 0x1000 - E820_BUF - 16) / 24   ; 138

kernel_entry:
    jmp kernel_start
    times 8 - ($ - kernel_entry) db 0x90  ; vbe_stub at KERNEL_ORG + 8 (boot.asm)

[BITS 16]
vbe_stub:
    pushad
    push ds
    push es
    push fs
    push gs
    xor ax, ax
    mov ds, ax
    mov ax, VBE_CELLS_SEG
    mov fs, ax
    xor eax, eax
    mov [fs:0xBC], eax
    mov [fs:0xC0], eax
    mov [fs:0xC4], eax
    mov [fs:0xC8], eax
    mov [fs:0xCC], eax
    mov [fs:0xD0], eax
    mov byte [vbe_fresh], 1
    ; E820, until ebx 0, carry, eax not 'SMAP' or the buffer full
    mov ax, E820_SEG
    mov es, ax
    mov di, 16
    xor ebx, ebx
    xor bp, bp                            ; entries read
.e820:
    mov dword [es:di + 20], 1             ; ACPI 3 attributes: valid unless set
    mov eax, 0xE820
    mov edx, 0x534D4150                   ; 'SMAP'
    mov ecx, 24
    int 0x15
    jc .e820_end
    cmp eax, 0x534D4150
    jne .e820_end
    inc bp
    add di, 24
    test ebx, ebx
    jz .e820_end
    cmp bp, E820_MAX
    jb .e820
.e820_end:
    test bp, bp
    jz .e820_none                         ; no map: MMAP-FROM stays 0 (D6)
    movzx eax, bp
    imul eax, eax, 24
    add eax, 16
    mov dword [es:0], 6
    mov [es:4], eax
    mov dword [es:8], 24
    mov dword [es:12], 0
    mov dword [mb2_mmap_tag], E820_BUF
    mov byte [e820_fresh], 1
.e820_none:
    ; memdisk's command line: INT 13h vector -> "$INT13SF" -> mBFT -> mdi
    les bx, [0x4C]
    cmp dword [es:bx + 3], 0x544E4924     ; "$INT"
    jne .done
    cmp dword [es:bx + 7], 0x46533331     ; "13SF"
    jne .done
    mov eax, [es:bx + 27]                 ; mBFT physical address
    test eax, eax
    jz .done
    mov si, ax
    and si, 0x000F
    shr eax, 4
    mov es, ax
    cmp dword [es:si], 0x5446426D         ; "mBFT"
    jne .done
    les di, [es:si + 52]                  ; mdi cmdline (far pointer)
    push es
    push di
    mov cx, 256
    mov dl, ' '
.nscan:                                   ; the word nowc: boot_nowc
    mov al, [es:di]
    test al, al
    jz .ndone
    cmp dl, ' '
    jne .nnext
    cmp dword [es:di], 'nowc'
    jne .nnext
    mov ah, [es:di + 4]
    test ah, ah
    jz .nw
    cmp ah, ' '
    jne .nnext
.nw:
    mov byte [boot_nowc], 1
    jmp .ndone
.nnext:
    mov dl, al
    inc di
    loop .nscan
.ndone:
    pop di
    pop es
    mov cx, 256                           ; scan bound
    mov dl, ' '                           ; previous character
.scan:
    mov al, [es:di]
    test al, al
    jz .done
    cmp dl, ' '
    jne .next
    cmp word [es:di], 'vb'
    jne .next
    cmp byte [es:di + 2], 'e'
    jne .next
    mov ah, [es:di + 3]
    test ah, ah
    jz .wanted
    cmp ah, ' '
    je .wanted
.next:
    mov dl, al
    inc di
    loop .scan
    jmp .done
.wanted:
    mov ax, VBE_SCRATCH_SEG
    mov es, ax
    mov dword [es:0], 'VBE2'              ; ask for VBE 2.0+ info
    mov ax, 0x4F00
    xor di, di
    int 0x10
    mov byte [fs:0xD1], VBE_ST_NOINFO
    cmp ax, 0x004F
    jne .done
    cmp dword [es:0], 'VESA'
    jne .done
    mov al, [es:5]                        ; VbeVersion, major byte
    mov [fs:0xD3], al
    mov si, [es:0x0E]                     ; VideoModePtr, offset
    mov ax, [es:0x10]                     ; VideoModePtr, segment
    mov gs, ax
    xor bp, bp                            ; best rank so far (0 = none)
.mode:
    mov cx, [gs:si]
    cmp cx, 0xFFFF
    je .chosen
    add si, 2
    push cx
    mov ax, 0x4F01
    mov di, VBE_MI
    int 0x10
    pop cx
    cmp ax, 0x004F
    jne .mode
    cmp byte [fs:0xD2], 255               ; VBE-OFFERED
    je .counted
    inc byte [fs:0xD2]
.counted:
    mov ax, [es:VBE_MI]                   ; ModeAttributes
    and ax, 0x91                          ; supported, graphics, LFB
    cmp ax, 0x91
    jne .mode
    mov al, [es:VBE_MI + 0x19]            ; BitsPerPixel -> vbe_depths slot
    mov bx, vbe_depth_bpp
.depth:
    cmp al, [bx]
    je .dhit
    inc bx
    cmp bx, vbe_depth_bpp + 5
    jb .depth
    jmp .judge
.dhit:
    inc byte [bx + (vbe_depths - vbe_depth_bpp)]
.judge:
    mov ax, [es:VBE_MI]                   ; usable?
    and ax, 0x99
    cmp ax, 0x99
    jne .mode
    cmp byte [es:VBE_MI + 0x19], 32
    jne .mode
    cmp byte [es:VBE_MI + 0x1B], 6
    jne .mode
    mov bx, 0x1F                          ; banked masks (VBE 1.2-2.0)
    cmp byte [fs:0xD3], 3
    jb .masks
    mov bx, 0x36                          ; VBE 3.0: LinRedMaskSize.., the LFB's
.masks:
    cmp dword [es:VBE_MI + bx], 0x08081008    ; R 8@16, G 8@...
    jne .mode
    cmp word [es:VBE_MI + bx + 4], 0x0008     ; ...8, B 8@0
    jne .mode
    movzx bx, byte [vbe_nmodes]           ; record it (mode, w, h, bpp, model)
    cmp bx, VBE_MAX_MODES
    jae .rank
    shl bx, 3
    mov [vbe_modes + bx], cx
    mov ax, [es:VBE_MI + 0x12]
    mov [vbe_modes + bx + 2], ax
    mov ax, [es:VBE_MI + 0x14]
    mov [vbe_modes + bx + 4], ax
    mov word [vbe_modes + bx + 6], 0x0620 ; 32 bpp, model 6
    inc byte [vbe_nmodes]
.rank:
    mov ax, [es:VBE_MI + 0x12]
    mov dx, [es:VBE_MI + 0x14]
    push si
    mov si, vbe_prefs
    mov bx, VBE_NPREFS                    ; rank of the first preference
.pref:
    cmp ax, [si]
    jne .pnext
    cmp dx, [si + 2]
    je .phit
.pnext:
    add si, 4
    dec bx
    jnz .pref
    jmp .pdone
.phit:
    cmp bx, bp
    jbe .pdone
    mov bp, bx
    mov [fs:0xBC], cx
    mov eax, [es:VBE_MI + 0x28]           ; PhysBasePtr
    mov [fs:0xC0], eax
    movzx eax, word [es:VBE_MI + 0x10]    ; BytesPerScanLine
    cmp byte [fs:0xD3], 3
    jb .pitch
    movzx eax, word [es:VBE_MI + 0x32]    ; LinBytesPerScanLine (VBE 3.0)
.pitch:
    mov [fs:0xC4], eax
    movzx eax, word [es:VBE_MI + 0x12]
    mov [fs:0xC8], eax
    movzx eax, word [es:VBE_MI + 0x14]
    mov [fs:0xCC], eax
.pdone:
    pop si
    jmp .mode
.chosen:
    mov byte [fs:0xD1], VBE_ST_NOMODE
    test bp, bp
    jz .clear
    mov bx, [fs:0xBC]
    or bx, 0x4000                         ; linear framebuffer
    mov ax, 0x4F02
    int 0x10
    mov byte [fs:0xD1], VBE_ST_SETFAIL
    cmp ax, 0x004F
    jne .clear
    mov byte [fs:0xD1], VBE_ST_SET
    mov byte [fs:0xD0], 32
    jmp .done
.clear:
    xor eax, eax                          ; no mode set: no framebuffer to name
    mov [fs:0xBC], eax
    mov [fs:0xC0], eax
    mov [fs:0xC4], eax
    mov [fs:0xC8], eax
    mov [fs:0xCC], eax
.done:
    pop gs
    pop fs
    pop es
    pop ds
    popad
    retf

; Preferred modes, best first (the HP panel is 1366x768).
vbe_prefs:
    dw 1366, 768, 1360, 768, 1280, 800, 1280, 768, 1024, 768, 800, 600, 640, 480
VBE_NPREFS equ ($ - vbe_prefs) / 4
vbe_fresh:  db 0                          ; 1 = this boot's stub wrote VBE_CELLS
e820_fresh: db 0                          ; 1 = this boot's stub read an E820 map
vbe_nmodes: db 0                          ; usable modes recorded in vbe_modes
boot_nowc:  db 0                          ; 1 = the command line said nowc
vbe_depth_bpp: db 8, 15, 16, 24, 32
vbe_depths: db 0, 0, 0, 0, 0              ; LFB graphics modes offered per depth
    align 4
vbe_modes:  times VBE_MAX_MODES * 8 db 0  ; mode, w, h (words), bpp, model (bytes)
vbe_end:
times ((vbe_end - $$) > (0x10000 - KERNEL_ORG)) * -1 db 0   ; real mode reach (DS = 0)
[BITS 32]

kernel_start:
    ; UEFI-2: run on the kernel's own GDT, first thing.  Until now the
    ; kernel ran on the boot sector's GDT (boot.asm:282-310, at 0x7D90 in
    ; memory the kernel does not own), and a multiboot2 load (UEFI-3) has
    ; no boot sector at all.  Same descriptors, same selectors.
    lgdt [kernel_gdt_descriptor]
    jmp KERNEL_CODE_SEL:.gdt_reload_cs
.gdt_reload_cs:
    mov ax, KERNEL_DATA_SEL
    mov ds, ax
    mov es, ax
    mov fs, ax
    mov gs, ax
    mov ss, ax

    ; The E820 map vbe_stub read (TASK_X64_FIRST_LEAF 67), kept as the
    ; multiboot2 path keeps GRUB's; before the stacks: mb2_keep_map uses EBP.
    ; A multiboot2 boot never runs the stub, so it is not kept twice.
    cmp byte [e820_fresh], 0
    je .no_e820
    call mb2_keep_map
    mov byte [mmap_from], 2
.no_e820:

    ; Initialize stacks
    mov esp, DATA_STACK_TOP
    mov ebp, RETURN_STACK_TOP

    ; VBE cells: only this boot's vbe_stub may leave values there
    cmp byte [vbe_fresh], 0
    jne .vbe_fresh
    xor eax, eax
    mov edi, VBE_CELLS
    mov ecx, 6
    cld
    rep stosd
.vbe_fresh:
    call fb_report                  ; multiboot2: the firmware's framebuffer

    ; Initialize serial port (COM1) for debugging
    call init_serial

    ; Initialize variables
    mov dword [VAR_STATE], 0
    mov dword [VAR_HERE], DICT_START
    mov dword [VAR_LATEST], name_BLOCKS_LBA_BASE_CONST ; Last built-in word
    mov dword [VAR_BASE], 10
    mov dword [VAR_TIB], TIB_START
    mov dword [VAR_TOIN], 0

    ; Initialize block storage variables
    mov dword [VAR_BLK], 0
    mov dword [VAR_SCR], 0
    mov dword [VAR_BLOCK_LOADING], 0
    mov dword [BLK_BUF_CUR], 0
    mov dword [BLK_BUF_CLOCK], 0
    ; BLK_IMAGE_BASE is set by bootloader if memdisk detected; default 0
    ; (the boot sector's memdisk probe is the MEMDISK_BASE handoff)
    ; (bootloader writes it before PM switch, kernel just reads it)
    ; Block write vector: FAIL-CLOSED by default (CARRIER-0b, 2026-09-29).
    ; Was: ATA PIO writer on a cell-0 boot, loud-fail stub on memdisk.  But a
    ; cell-0 boot (installed / native VBR / UEFI) writing via (BLK-WRITE-ATA)
    ; targets IDE-slave 0x1F0 with no guard — on a SATA-in-IDE-compat machine
    ; that silently overwrites the host disk and returns ior=0.  Nothing
    ; wired / on real AHCI-NVMe hardware / in G6 relied on the ATA default
    ; (HP persistence installs the AHCI writer, which overrides this vector;
    ; the installer uses raw SEC-WRITE-VEC, not this).  So default to the
    ; loud-fail stub for every boot; N1 restores a real writer behind a
    ; positive "this is my medium" signal, and AHCI-RW still overrides at
    ; runtime.
    mov dword [BLK_WRITE_VEC], BLKWRITENONE
    mov dword [VAR_ABORT_HOOK], 0
    mov dword [VAR_ABORT_BUSY], 0
    mov dword [VAR_DEF_HERE], 0
    call dict_ceil_set              ; the ceiling from the kept map
    mov ebx, VAR_DICT_LO
    call dict_home_.bounds
    ; Block read vector: persistent reads (PBLK-READ) mirror the write
    ; vector. Disk boot: ATA reader. Memdisk boot: loud-fail stub — a
    ; persistent read must NOT fall back to the RAM copy (silent-stale
    ; is the exact bug the vector pair exists to kill).
    mov dword [BLK_READ_VEC], BLKREADATA
    cmp dword [BLK_IMAGE_BASE], 0
    je .read_vec_done
    mov dword [BLK_READ_VEC], BLKREADNONE
.read_vec_done:
    ; Clear all 4 buffer headers (block#=-1, flags=0, age=0)
    mov edi, BLK_BUF_HEADERS
    mov ecx, BLK_NUM_BUFFERS
.init_buf_headers:
    mov dword [edi], 0xFFFFFFFF     ; block# = -1 (invalid)
    mov dword [edi + 4], 0          ; flags = 0
    mov dword [edi + 8], 0          ; age = 0
    add edi, BLK_HEADER_SIZE
    loop .init_buf_headers
    ; NUL guard byte after block buffers (for LOAD termination)
    mov byte [BLK_BUF_GUARD], 0

    ; Initialize vocabulary / search order
    mov dword [VAR_FORTH_LATEST], name_BLOCKS_LBA_BASE_CONST ; FORTH vocab starts same as LATEST
    mov dword [VAR_SEARCH_DEPTH], 1
    mov dword [VAR_SEARCH_ORDER], VAR_FORTH_LATEST  ; Addr of FORTH's LATEST cell
    mov dword [VAR_CURRENT], VAR_FORTH_LATEST       ; New defs go into FORTH

    ; Initialize interrupt infrastructure (BEFORE sti)
    call init_pic                   ; Remap PIC, mask all IRQs
    call init_pit                   ; Timer chip: TICK_HZ_BOOT ticks a second
    call init_idt                   ; Build IDT, load IDTR
    sti                             ; Enable interrupts (all IRQs still masked)

    ; Drain stale scancodes from PS/2 hardware buffer.
    ; The BIOS boot menu (F9) leaves scancodes in the
    ; i8042 output buffer. If not drained before IRQ1
    ; is unmasked, the ISR feeds them into kb_ring_buf
    ; and INTERPRET consumes them as garbage commands.
    mov ecx, 16                     ; Max 16 reads (sanity bound)
.drain_ps2:
    in al, 0x64                     ; Read i8042 status
    test al, 0x01                   ; Bit 0 = output buffer full?
    jz .drain_done
    in al, 0x60                     ; Read and discard scancode
    dec ecx
    jnz .drain_ps2
.drain_done:

    ; Unmask IRQ0 (timer) + IRQ1 (keyboard)
    ; Timer needed so hlt in read_key wakes periodically for serial polling
    in al, PIC1_DATA
    and al, ~0x03                   ; Clear bits 0+1 = unmask IRQ0 + IRQ1
    out PIC1_DATA, al

    ; Clear screen (the framebuffer console first, on a BIOS VBE boot)
    call fb_vbe_setup
    call init_screen

    ; Initialize 8042 keyboard controller (needed on real hardware)
    call kbd_init_8042

    ; Drain hardware + software buffers after 8042 init.
    ; kbd_init_8042 sends commands that may leave response
    ; bytes in the output buffer; IRQ1 may have already
    ; pushed them into kb_ring_buf.
    mov ecx, 16
.drain_ps2_post:
    in al, 0x64
    test al, 0x01
    jz .drain_post_done
    in al, 0x60
    dec ecx
    jnz .drain_ps2_post
.drain_post_done:
    mov dword [kb_ring_count], 0
    mov eax, [kb_ring_head]
    mov [kb_ring_tail], eax

    ; Drain serial receive buffer (COM1 may have BIOS junk)
    cmp byte [serial_present], 0
    je .no_serial_drain
    mov ecx, 64                     ; Max 64 bytes
.drain_serial:
    mov dx, COM1_PORT + 5
    in al, dx
    test al, 1                      ; Data ready?
    jz .no_serial_drain
    mov dx, COM1_PORT
    in al, dx                       ; Read and discard
    dec ecx
    jnz .drain_serial
.no_serial_drain:

    ; Print welcome message
    mov esi, msg_welcome
    call print_string

    ; Do the timer's ticks arrive?  A named warning if not (no fallback
    ; here: another timer is the hardware layer's to bind).
    call timer_check

    ; Check for embedded vocabularies to evaluate at boot
    cmp dword [embed_size], 0
    je .no_embedded

    ; Push return frame on Forth return stack (LIFO order matching block_exhausted pop)
    ; block_exhausted pops: TIB, TOIN, BLK, ESI
    sub ebp, 4
    mov dword [ebp], embed_end_thread ; ESI: the stream's end (embed_end), then the interactive loop
    sub ebp, 4
    mov dword [ebp], 0              ; BLK: restore to 0 (interactive mode)
    sub ebp, 4
    mov dword [ebp], 0              ; TOIN: restore to 0
    sub ebp, 4
    mov dword [ebp], TIB_START      ; TIB: restore to serial input buffer

    ; Redirect interpreter to embedded source
    call embed_expand               ; the stream, unpacked at the dictionary's top; VAR_TIB at it
    times 5 nop                     ; with the call, the 10 bytes of the instruction that was here
    mov dword [VAR_TOIN], 0
    mov dword [VAR_BLK], 1          ; Nonzero: prevents interactive read_line
    mov dword [VAR_BLOCK_LOADING], 1 ; Skip first exhaustion check

.no_embedded:
    ; Enter main interpreter loop
    mov esi, cold_start
    NEXT

; ============================================================================
; UEFI-3: multiboot2 entry (docs/TASK_UEFI_3_4.md)
; ============================================================================
; GRUB (EFI) loads the kernel part of forth.img here by the address tag and
; the whole image as a module, which BLK_IMAGE_BASE then points at, as on a
; memdisk boot.  The header must sit 8-aligned in the first 32 KiB of the
; file (multiboot2 spec 3.1); here it is a few hundred bytes in.  The BIOS
; path never runs this: the boot sector jumps to KERNEL_ORG = kernel_start.

MB2_HEADER_MAGIC equ 0xE85250D6
MB2_BOOT_MAGIC   equ 0x36D76289         ; EAX at entry (spec 3.3)

    align 8
mb2_header:
    dd MB2_HEADER_MAGIC
    dd 0                                ; architecture 0: i386 protected mode
    dd mb2_header_end - mb2_header
    dd 0x100000000 - (MB2_HEADER_MAGIC + (mb2_header_end - mb2_header))
    ; address tag (2): load only the kernel, not the blocks behind it
    dw 2, 0
    dd 24
    dd mb2_header                       ; header_addr
    dd KERNEL_ORG                       ; load_addr: file offset 512
    dd KERNEL_ORG + KERNEL_PADDED_SIZE  ; load_end_addr
    dd KERNEL_ORG + KERNEL_PADDED_SIZE  ; bss_end_addr: no bss
    ; entry address tag (3)
    dw 3, 0
    dd 12
    dd mb2_entry
    dd 0                                ; pad to 8
    ; information request tag (1): the memory map (6)
    dw 1, 0
    dd 12
    dd 6
    dd 0                                ; pad to 8
    ; framebuffer tag (5), optional (flags bit 0): any size, 32 bpp (UEFI-4)
    dw 5, 1
    dd 20
    dd 0, 0, 32
    dd 0                                ; pad to 8
    ; end tag
    dw 0, 0
    dd 8
mb2_header_end:

; mb2_entry does the whole multiboot2 step before kernel_start writes any
; memory: it runs on a small stack inside the kernel image (the one range
; GRUB cannot have put the multiboot2 information, MBI, or the module in),
; reads the MBI in place, reports on serial, moves the module if it must,
; sets BLK_IMAGE_BASE, and only then jumps to kernel_start.
    align 4
mb2_stack:      times 128 db 0
mb2_stack_top:
mb2_mmap_tag:   dd 0                    ; the memory map tag in the MBI, 0 = none
mb2_flags:      db 0                    ; bit 0 multiboot2 boot, bit 1 GRUB passed an EFI tag
    align 4
fb_addr:        dd 0                    ; UEFI-4 framebuffer (0 = none usable)
fb_pitch:       dd 0
fb_width:       dd 0
fb_height:      dd 0
fb_font:        dd 0                    ; first glyph (char 1), 16 B each; 0 = no font
fb_on:          db 0                    ; 1 = print_char mirrors to the framebuffer
fb_hide:        db 0                    ; 1 = the console panel hidden (FB-CON-SHOW)
    align 4
fb_con_x:       dd 0                    ; the console's top-left pixel (FB-CON): 0, 0 on
fb_con_y:       dd 0                    ; UEFI; the bottom-right panel on BIOS VBE
fb_coff:        dd 0                    ; fb_con_y * fb_pitch + fb_con_x * 4
fb_seen:        db 0, 0, 0              ; GRUB's framebuffer tag: bpp, type, 1 = present
; HAL phase 0: firmware tables GRUB passed (the legacy scans don't work
; under UEFI): the ACPI RSDP (tag 15, else 14) and the SMBIOS entry point
; (tag 13), copied out of the MBI.  0 = none.
mb2_rsdp_len:   db 0
mb2_smbios_len: db 0
    align 4
mb2_rsdp:       times 36 db 0
mb2_smbios:     times 32 db 0
mb2_efi_st:     dd 0                    ; the EFI system table GRUB passed, 0 = none
; The memory map, kept (docs/TASK_HAL_FWMEM.md): the MBI may be overwritten
; once the module moves, and the firmware addresses are followed long after.
; Each entry below 4 GiB as [base, end, type], end exclusive (clipped at
; 4 GiB), adjacent entries of one type merged; beyond the cap, counted.
MB2_MMAP_MAX equ 64
mb2_mmap_n:     dd 0
mb2_mmap_drop:  dd 0
mb2_mmap:       times MB2_MMAP_MAX * 12 db 0
mmap_from:      db 0                    ; MMAP-FROM: 0 none, 1 multiboot2, 2 E820
    align 4

; What no module or region may take (rg_free, private TASK_X64_FIRST_LEAF
; 70, owner ruling AG1b), [lo, hi) pairs walked as one table up to
; mb2_mod_end: the kernel image, its two stacks and the multiboot2 info
; block (all inside window 1 as measured under OVMF, named all the same),
; then the windows, then the module's final range.  The info block's pair
; is [0, 0) on a BIOS boot, as the module's is.
    align 4
fit_keep:
    dd KERNEL_ORG, KERNEL_ORG + KERNEL_PADDED_SIZE
    dd 0x00000500, DATA_STACK_TOP
    dd KERNEL_ORG + KERNEL_PADDED_SIZE, RETURN_STACK_TOP
mb2_mbi:        dd 0, 0                 ; the info block GRUB passed
; Windows the kernel owns (docs/ARCHITECTURE.md memory map): data stack,
; kernel, return stack, variables, buffers (the console's FB_SHADOW and
; FB_DRAWN among them), IDT, dictionary; and the physical allocation pool.
; [lo, hi) pairs.
mb2_windows:
    dd 0x00000500, 0x00080000
    dd 0x00100000, 0x00400000
MB2_NWINDOWS equ 2
; the module's final range follows the windows: together, what ForthOS owns
; (mb2_owned); [0, 0) on a BIOS boot
mb2_mod_start:  dd 0
mb2_mod_end:    dd 0
MB2_NOWNED   equ MB2_NWINDOWS + 1
MB2_FIT_FROM equ 0x00400000            ; the module's usual slot, the end of
                                        ; the highest window (MB2-FIT)

mb2_entry:
    cli
    cld
    mov esp, mb2_stack_top
    mov byte [mb2_flags], 1
    mov edi, eax                        ; the magic, kept across init_serial
    call init_serial
    mov esi, mb2_msg_magic
    cmp edi, MB2_BOOT_MAGIC
    jne mb2_refuse
    mov [mb2_mbi], ebx                  ; the info block, kept out of MB2-FIT
    mov eax, ebx
    add eax, [ebx]
    mov [mb2_mbi + 4], eax
    ; walk the tags: the first module (3) and the memory map (6)
    lea esi, [ebx + 8]                  ; first tag (after total_size, reserved)
    mov edx, ebx
    add edx, [ebx]                      ; end of the MBI
.tag:
    cmp esi, edx
    jae .tags_done
    mov eax, [esi]                      ; tag type
    test eax, eax
    jz .tags_done                       ; end tag
    cmp eax, 6
    jne .not_mmap
    mov [mb2_mmap_tag], esi
.not_mmap:
    cmp eax, 11                         ; EFI 32-bit system table
    je .efi
    cmp eax, 12                         ; EFI 64-bit system table
    jne .not_efi
.efi:
    or byte [mb2_flags], 2
    cmp eax, 12
    jne .efi_keep
    cmp dword [esi + 12], 0             ; a 64-bit pointer above 4 GiB: not kept
    jne .not_efi
.efi_keep:
    mov eax, [esi + 8]                  ; the system table (HAL phase 0: its
    mov [mb2_efi_st], eax               ; configuration table holds SMBIOS)
    mov eax, [esi]
.not_efi:
    cmp eax, 8                          ; framebuffer info
    jne .not_fb
    mov ax, [esi + 28]                  ; bpp, type: kept for the report
    mov [fb_seen], ax
    or byte [fb_seen + 2], 1
    cmp dword [esi + 12], 0             ; address above 4 GiB: unusable here
    jne .not_fb
    cmp byte [esi + 29], 1              ; framebuffer_type 1 = direct RGB
    jne .not_fb
    cmp byte [esi + 28], 32             ; framebuffer_bpp
    jne .not_fb
    mov eax, [esi + 8]
    mov [fb_addr], eax
    mov eax, [esi + 16]
    mov [fb_pitch], eax
    mov eax, [esi + 20]
    mov [fb_width], eax
    mov eax, [esi + 24]
    mov [fb_height], eax
.not_fb:
    mov eax, [esi]                      ; the tag type again
    cmp eax, 15                         ; ACPI 2.0+ RSDP: wins over 14
    je .rsdp
    cmp eax, 14                         ; ACPI 1.0 RSDP
    jne .not_rsdp
    cmp byte [mb2_rsdp_len], 0
    jne .not_rsdp
.rsdp:
    push edi
    push edx                            ; the walk's end-of-MBI pointer
    mov edi, mb2_rsdp
    mov ecx, 36
    mov edx, 8                          ; the RSDP right after the tag head
    call mb2_copy
    mov [mb2_rsdp_len], cl
    pop edx
    pop edi
    jmp .tag_more
.not_rsdp:
    cmp eax, 13                         ; SMBIOS: major, minor, 6 reserved, EPS
    jne .tag_more
    push edi
    push edx                            ; the walk's end-of-MBI pointer
    mov edi, mb2_smbios
    mov ecx, 32
    mov edx, 16                         ; after major, minor, 6 reserved
    call mb2_copy
    mov [mb2_smbios_len], cl
    pop edx
    pop edi
.tag_more:
    mov eax, [esi]
    cmp eax, 1                          ; the command line
    jne .not_cmd
    push esi
    add esi, 8
    call wc_cmd
    pop esi
.not_cmd:
    cmp eax, 3
    jne .next
    cmp dword [mb2_mod_end], 0
    jne .next
    mov eax, [esi + 8]
    mov [mb2_mod_start], eax
    mov eax, [esi + 12]
    mov [mb2_mod_end], eax
.next:
    mov eax, [esi + 4]                  ; tag size, padded to 8
    add eax, 7
    and eax, ~7
    add esi, eax
    jmp .tag
.tags_done:
    call mb2_keep_map                   ; before the move can overwrite the MBI
    cmp dword [mb2_mmap_tag], 0
    je .no_map
    mov byte [mmap_from], 1
.no_map:
    call dict_ceil_set                  ; window 1 to the ceiling, before the module check
    mov esi, mb2_msg_nomod
    cmp dword [mb2_mod_end], 0
    je mb2_refuse
    mov esi, mb2_msg_mbi
    call mb2_puts
    mov eax, [mb2_mbi]
    call mb2_hex
    mov al, '-'
    call serial_putchar
    mov eax, [mb2_mbi + 4]
    call mb2_hex
    call mb2_crlf
    mov esi, mb2_msg_module
    call mb2_puts
    call mb2_range
    ; per window: available bytes, and every non-available entry inside it
    ; (COLLISION: reported, not acted on -- QEMU's map is not the iron's)
    mov ebx, mb2_windows
    mov ecx, MB2_NWINDOWS
.report:
    push ecx
    call mb2_window
    pop ecx
    add ebx, 8
    loop .report
    ; the module must not sit in a window: GRUB 2.12 puts it at the lowest
    ; free address from 1 MiB (measured: 0x100000, inside the pool), so it
    ; moves where MB2-FIT finds room in the kept map (its usual slot
    ; 0x400000, else the first fit on 64 KB from there, as REGION places;
    ; private TASK_X64_FIRST_LEAF 70, rulings AG1, AG7); otherwise REFUSED
    mov ebx, mb2_windows
    mov ecx, MB2_NWINDOWS
.modcheck:
    mov eax, [mb2_mod_start]
    cmp eax, [ebx + 4]                  ; start < hi
    jae .modnext
    mov eax, [mb2_mod_end]
    cmp eax, [ebx]                      ; end > lo
    ja .move
.modnext:
    add ebx, 8
    loop .modcheck
    jmp .base
.move:
    mov esi, [mb2_mod_start]            ; the source
    mov ecx, [mb2_mod_end]
    sub ecx, esi                        ; the size
    xor eax, eax
    mov [mb2_mod_start], eax            ; unplaced while MB2-FIT searches:
    mov [mb2_mod_end], eax              ; the source may be overlapped
    mov eax, ecx
    call mb2_fit                        ; keeps ECX and ESI
    test eax, eax
    jz mb2_nofit                        ; (reviewed, not run: U21b)
    mov edi, eax
    mov [mb2_mod_start], eax
    add eax, ecx
    mov [mb2_mod_end], eax
    ; the map is not read again, so the copy may overwrite the info block;
    ; the copy runs backward when the target lies above the source, so an
    ; overlap (the usual slot over a module from 0x100000) copies whole
    cmp edi, esi
    jbe .forward
    lea esi, [esi + ecx - 1]            ; target above source: copy backward
    lea edi, [edi + ecx - 1]
    std
    rep movsb
    cld
    jmp .moved
.forward:
    rep movsb
.moved:
    mov esi, mb2_msg_moved
    call mb2_puts
    call mb2_range
.base:
    mov eax, [mb2_mod_start]
    mov [BLK_IMAGE_BASE], eax
    call fb_setup
    call mb2_tables
    jmp kernel_start

; fb_setup (UEFI-4): a usable framebuffer (32 bpp, at least 80x25 cells of
; 8x16) and the font in the module's FONT_BLK -> the text buffer moves to
; FB_SHADOW and print_char draws every cell.  Reports either way.
fb_setup:
    mov esi, mb2_msg_nofb
    cmp dword [fb_addr], 0
    je .nofb
    cmp dword [fb_width], VGA_WIDTH * 8
    jb .say
    cmp dword [fb_height], VGA_HEIGHT * 16
    jb .say
    mov esi, mb2_msg_fb
    call mb2_puts
    mov eax, [fb_width]
    call mb2_hex
    mov al, 'x'
    call serial_putchar
    mov eax, [fb_height]
    call mb2_hex
    mov esi, mb2_msg_at
    call mb2_puts
    mov eax, [fb_addr]
    call mb2_hex
    call mb2_crlf
    mov eax, [mb2_mod_start]
    add eax, COMBINED_HEADER_SIZE + FONT_BLK * BLOCK_SIZE
    mov esi, mb2_msg_nofont
    cmp dword [eax], 'FNT1'
    jne .say
    cmp word [eax + 4], 0xFF01          ; first 1, count 255
    jne .say
    add eax, 16
    mov [fb_font], eax
    mov dword [vga_base], FB_SHADOW
    mov byte [fb_on], 1
    mov esi, mb2_msg_fbon
.say:
    call mb2_puts
    jmp mb2_crlf
.nofb:                                  ; say what GRUB passed, if anything
    call mb2_puts
    mov esi, mb2_msg_notag
    cmp byte [fb_seen + 2], 0
    je .say
    mov esi, mb2_msg_tag
    call mb2_puts
    movzx eax, byte [fb_seen + 1]
    call mb2_hex
    mov esi, mb2_msg_bpp
    call mb2_puts
    movzx eax, byte [fb_seen]
    call mb2_hex
    mov esi, mb2_msg_close
    jmp .say

; fb_report (private TASK_VECTOR_GRAPHICS slice 1b, ruling V2a), from
; kernel_start after it has zeroed the cells: GRUB's framebuffer (tag 8:
; 32 bpp, direct RGB, below 4 GiB) into the cells FB-ADDR FB-PITCH FB-W
; FB-H FB-BPP read.  fb_addr is 0 here on every BIOS boot (fb_vbe_setup
; runs later).  VBE-STATUS is VBE_ST_FIRMWARE, never VBE_ST_SET:
; fb_vbe_setup starts the BIOS console panel on FB-BPP 32 with
; VBE_ST_SET.  VBE-MODE, VBE-OFFERED and VBE-VERSION stay 0: no VBE call
; was made.
fb_report:
    cmp dword [fb_addr], 0
    je .ret
    mov esi, fb_addr                    ; fb_addr fb_pitch fb_width fb_height,
    mov edi, VBE_CELLS + 4              ; in FB-ADDR FB-PITCH FB-W FB-H order
    mov ecx, 4
    cld
    rep movsd
    mov word [VBE_CELLS + 20], 32 | VBE_ST_FIRMWARE << 8
.ret:
    ret

; mb2_copy: ESI -> a tag, EDX = the payload's offset in it; copy at most
; ECX bytes of the payload to EDI.  Returns ECX = bytes copied.  Keeps ESI
; and EBX (the callers save the walk's EDX around it).
mb2_copy:
    push esi
    push edx
    push ebx
    mov ebx, [esi + 4]                  ; tag size
    sub ebx, edx                        ; payload bytes
    jbe .none
    cmp ebx, ecx
    jae .n
    mov ecx, ebx
.n:
    add esi, edx
    push ecx
    rep movsb
    pop ecx
    jmp .done
.none:
    xor ecx, ecx
.done:
    pop ebx
    pop edx
    pop esi
    ret

; mb2_tables: report the copies (serial)
mb2_tables:
    mov esi, mb2_msg_rsdp
    call mb2_puts
    movzx eax, byte [mb2_rsdp_len]
    call mb2_hex
    mov esi, mb2_msg_smbios
    call mb2_puts
    movzx eax, byte [mb2_smbios_len]
    call mb2_hex
    mov esi, mb2_msg_efist
    call mb2_puts
    mov eax, [mb2_efi_st]
    call mb2_typed
    mov esi, mb2_msg_root               ; the ACPI root: the XSDT when the
    call mb2_puts                       ; revision is 2 or later and it lies
    xor eax, eax                        ; below 4 GiB, else the RSDT (the
    cmp byte [mb2_rsdp_len], 0          ; rule ACPI-TABLES uses)
    je .root
    mov eax, [mb2_rsdp + 16]            ; RSDT
    cmp byte [mb2_rsdp + 15], 2
    jb .root
    cmp dword [mb2_rsdp + 28], 0
    jne .root
    cmp dword [mb2_rsdp + 24], 0
    je .root
    mov eax, [mb2_rsdp + 24]            ; XSDT
.root:
    call mb2_typed
    mov esi, mb2_msg_map
    call mb2_puts
    mov eax, [mb2_mmap_n]
    call mb2_hex
    mov esi, mb2_msg_kept
    call mb2_puts
    mov eax, [mb2_mmap_drop]
    call mb2_hex
    mov esi, mb2_msg_dropped
    call mb2_puts
    jmp mb2_crlf

; mb2_typed: EAX = an address; prints it, ' type ' and its map type, and
; ' (ForthOS memory)' when it falls in what ForthOS owns
mb2_typed:
    push eax
    call mb2_hex
    mov esi, mb2_msg_type
    call mb2_puts
    mov eax, [esp]
    call mb2_memtype
    call mb2_hex
    pop eax
    call mb2_owned
    test eax, eax
    jz .ret
    mov esi, mb2_msg_owned
    call mb2_puts
.ret:
    ret

; mb2_keep_map: copy the memory map tag into mb2_mmap (see there)
mb2_keep_map:
    mov esi, [mb2_mmap_tag]
    test esi, esi
    jz .ret
    mov ecx, esi
    add ecx, [esi + 4]                  ; end of the tag
    mov ebp, [esi + 8]                  ; entry_size
    add esi, 16                         ; first entry
    mov edi, mb2_mmap
.ent:
    cmp esi, ecx
    jae .ret
    cmp dword [esi + 4], 0              ; at or above 4 GiB: not kept
    jne .next
    mov eax, [esi]                      ; base
    mov edx, eax
    add edx, [esi + 8]                  ; end = base + length lo
    jc .clip
    cmp dword [esi + 12], 0
    je .have
.clip:
    mov edx, 0xFFFFFFFF
.have:
    cmp edx, eax
    jbe .next
    mov ebx, [esi + 16]                 ; type
    cmp dword [mb2_mmap_n], 0
    je .new
    cmp [edi - 4], ebx                  ; same type as the last kept,
    jne .new
    cmp [edi - 8], eax                  ; and adjacent: merged
    jne .new
    mov [edi - 8], edx
    jmp .next
.new:
    cmp dword [mb2_mmap_n], MB2_MMAP_MAX
    jb .keep
    inc dword [mb2_mmap_drop]
    jmp .next
.keep:
    mov [edi], eax
    mov [edi + 4], edx
    mov [edi + 8], ebx
    add edi, 12
    inc dword [mb2_mmap_n]
.next:
    add esi, ebp
    jmp .ent
.ret:
    ret

; mb2_memtype: EAX = an address -> EAX = its type in the kept map, 0 = not
; in it.  Keeps every other register (Forth words call it: ESI is the IP).
mb2_memtype:
    push esi
    push ecx
    mov esi, mb2_mmap
    mov ecx, [mb2_mmap_n]
.l:
    jecxz .none
    cmp eax, [esi]
    jb .n
    cmp eax, [esi + 4]
    jb .hit
.n:
    add esi, 12
    dec ecx
    jmp .l
.hit:
    mov eax, [esi + 8]
    jmp .r
.none:
    xor eax, eax
.r:
    pop ecx
    pop esi
    ret

; mb2_owned: EAX = an address -> EAX = 1-2 the window, 3 the module, 0 not
; ForthOS's.  Keeps every other register.
mb2_owned:
    push esi
    push ecx
    mov esi, mb2_windows
    xor ecx, ecx
.l:
    inc ecx
    cmp ecx, MB2_NOWNED
    ja .none
    cmp eax, [esi]
    jb .n
    cmp eax, [esi + 4]
    jb .hit
.n:
    add esi, 8
    jmp .l
.hit:
    mov eax, ecx
    jmp .r
.none:
    xor eax, eax
.r:
    pop ecx
    pop esi
    ret

mb2_nofit:                              ; ECX = the size; prints and halts
    mov esi, mb2_msg_refused
    call mb2_puts
    mov esi, mb2_msg_nofit
    call mb2_puts
    mov eax, ecx
    call mb2_hex
    mov esi, mb2_msg_close1
    jmp mb2_refuse.say

mb2_refuse:                             ; ESI -> the reason; prints and halts
    push esi
    mov esi, mb2_msg_refused
    call mb2_puts
    pop esi
.say:
    call mb2_puts
    call mb2_crlf
.halt:
    cli
    hlt
    jmp .halt

mb2_range:                              ; prints mb2_mod_start-mb2_mod_end, CRLF
    mov eax, [mb2_mod_start]
    call mb2_hex
    mov al, '-'
    call serial_putchar
    mov eax, [mb2_mod_end]
    call mb2_hex
    jmp mb2_crlf

; mb2_window: EBX -> [lo, hi).  EBP = the bytes of it the map gives as
; available; prints each non-available entry overlapping it, then the
; window line.  Entries at or above 4 GiB are ignored;
; an end past 4 GiB is clipped to 0xFFFFFFFF.  No map: EBP = 0.
mb2_window:
    xor ebp, ebp
    mov esi, [mb2_mmap_tag]
    test esi, esi
    jz .print
    mov ecx, esi
    add ecx, [esi + 4]                  ; end of the tag
    mov edi, [esi + 8]                  ; entry_size
    add esi, 16                         ; first entry
.ent:
    cmp esi, ecx
    jae .print
    cmp dword [esi + 4], 0              ; base hi
    jne .done_ent
    mov eax, [esi]                      ; base
    mov edx, eax
    add edx, [esi + 8]                  ; end = base + length lo
    jc .clip
    cmp dword [esi + 12], 0             ; length hi
    je .have_end
.clip:
    mov edx, 0xFFFFFFFF
.have_end:
    cmp eax, [ebx]                      ; overlap = min(end, hi) - max(base, lo)
    jae .lo_ok
    mov eax, [ebx]
.lo_ok:
    cmp edx, [ebx + 4]
    jbe .hi_ok
    mov edx, [ebx + 4]
.hi_ok:
    cmp edx, eax
    jbe .done_ent
    cmp dword [esi + 16], 1             ; type 1 = available
    jne .collision
    sub edx, eax
    add ebp, edx
    jmp .done_ent
.collision:
    push esi
    mov esi, mb2_msg_coll
    call mb2_puts
    pop esi
    mov eax, [esi]
    call mb2_hex
    mov al, '+'
    call serial_putchar
    mov eax, [esi + 8]
    call mb2_hex
    push esi
    mov esi, mb2_msg_type
    call mb2_puts
    pop esi
    mov eax, [esi + 16]
    call mb2_hex
    call mb2_crlf
.done_ent:
    add esi, edi
    jmp .ent
.print:
    mov esi, mb2_msg_window
    call mb2_puts
    mov eax, [ebx]
    call mb2_hex
    mov al, '-'
    call serial_putchar
    mov eax, [ebx + 4]
    call mb2_hex
    mov esi, mb2_msg_avail
    call mb2_puts
    mov eax, ebp
    call mb2_hex
    mov esi, mb2_msg_of
    call mb2_puts
    mov eax, [ebx + 4]
    sub eax, [ebx]
    call mb2_hex
    call mb2_crlf
.ret:
    ret

mb2_puts:                               ; ESI -> NUL-terminated, serial only
    push eax
    push esi
.c:
    lodsb
    test al, al
    jz .end
    call serial_putchar
    jmp .c
.end:
    pop esi
    pop eax
    ret

mb2_hex:                                ; EAX, 8 hex digits, serial only
    push eax
    push ebx
    push ecx
    mov ebx, eax
    mov ecx, 8
.d:
    rol ebx, 4
    mov al, bl
    and al, 0x0F
    add al, '0'
    cmp al, '9'
    jbe .out
    add al, 'A' - '9' - 1
.out:
    call serial_putchar
    loop .d
    pop ecx
    pop ebx
    pop eax
    ret

mb2_crlf:
    push eax
    mov al, 13
    call serial_putchar
    mov al, 10
    call serial_putchar
    pop eax
    ret

mb2_msg_module:  db 'MB2: module ', 0
mb2_msg_window:  db 'MB2: window ', 0
mb2_msg_avail:   db ' available ', 0
mb2_msg_of:      db ' of ', 0
mb2_msg_coll:    db 'MB2: COLLISION ', 0
mb2_msg_type:    db ' type ', 0
mb2_msg_refused: db 'MB2: REFUSED: ', 0
mb2_msg_magic:   db 'bad multiboot2 magic in EAX', 0
mb2_msg_nomod:   db 'no module (the blocks image)', 0
mb2_msg_nofit:   db 'no type-1 run holds the module (size ', 0
mb2_msg_close1:  db ')', 0
mb2_msg_mbi:     db 'MB2: info block ', 0
mb2_msg_moved:   db 'MB2: module moved to ', 0
mb2_msg_fb:      db 'MB2: framebuffer ', 0
mb2_msg_rsdp:    db 'MB2: ACPI RSDP bytes ', 0
mb2_msg_smbios:  db ', SMBIOS entry point bytes ', 0
mb2_msg_efist:   db ', EFI system table ', 0
mb2_msg_at:      db ' at ', 0
mb2_msg_root:    db ', ACPI root ', 0
mb2_msg_map:     db ', memory map ', 0
mb2_msg_kept:    db ' kept ', 0
mb2_msg_dropped: db ' dropped', 0
mb2_msg_owned:   db ' (ForthOS memory)', 0
mb2_msg_nofb:    db 'MB2: no usable framebuffer (console on serial only)', 0
mb2_msg_notag:   db ': GRUB passed none', 0
mb2_msg_tag:     db ': GRUB passed type ', 0
mb2_msg_bpp:     db ', bpp ', 0
mb2_msg_close:   db ' (want type 1, bpp 32)', 0
mb2_msg_nofont:  db 'MB2: no font in the image (console on serial only)', 0
mb2_msg_fbon:    db 'MB2: framebuffer console on', 0

; ============================================================================
; Dictionary Header Macro
; ============================================================================

; Dictionary entry format:
; +0: Link (4 bytes) - pointer to previous word
; +4: Flags + Length (1 byte)
; +5: Name (length bytes, not null-terminated)
; +n: Padding to 4-byte alignment
; +m: Code field (pointer to code)
; +m+4: Parameter field (varies)

%macro DEFWORD 3
    ; %1 = name string, %2 = label, %3 = flags
    align 4
name_%2:
    dd link                 ; Link to previous word
    %define link name_%2
    db %3 + %%end_name - %%start_name  ; Flags + length
%%start_name:
    db %1                   ; Name
%%end_name:
    align 4
%2:
    dd DOCOL               ; Code field: this is a colon definition
    ; Parameter field follows (list of word addresses)
%endmacro

%macro DEFCODE 3
    ; %1 = name string, %2 = label, %3 = flags
    align 4
name_%2:
    dd link
    %define link name_%2
    db %3 + %%end_name - %%start_name
%%start_name:
    db %1
%%end_name:
    align 4
%2:
    dd code_%2              ; Code field points to native code
code_%2:
    ; Native code follows
%endmacro

%macro DEFVAR 3
    ; %1 = name string, %2 = label, %3 = address of variable
    ; Variable storage is at the EQU address, initialized by kernel_start
    align 4
name_%2:
    dd link
    %define link name_%2
    db %%end_name - %%start_name
%%start_name:
    db %1
%%end_name:
    align 4
%2:
    dd code_%2
code_%2:
    push %3
    NEXT
%endmacro

%macro DEFCONST 3
    ; %1 = name string, %2 = label, %3 = value
    align 4
name_%2:
    dd link
    %define link name_%2
    db %%end_name - %%start_name
%%start_name:
    db %1
%%end_name:
    align 4
%2:
    dd code_%2
code_%2:
    push %3
    NEXT
%endmacro

; ============================================================================
; Core Interpreter Routines
; ============================================================================

; DOCOL - Enter a colon definition
; Called when a Forth word (non-primitive) is executed
DOCOL:
    PUSHRSP esi             ; Save return address
    add eax, 4              ; Skip code field
    mov esi, eax            ; Set IP to parameter field
    NEXT

; ============================================================================
; Dictionary - Initialize link
; ============================================================================

    link dd 0               ; Start of linked list

; ============================================================================
; Primitive Words
; ============================================================================

; --- Stack Manipulation ---

DEFCODE "DROP", DROP, 0
    pop eax                 ; Discard TOS
    NEXT

DEFCODE "DUP", DUP, 0
    mov eax, [esp]
    push eax
    NEXT

DEFCODE "SWAP", SWAP, 0
    pop eax
    pop ebx
    push eax
    push ebx
    NEXT

DEFCODE "OVER", OVER, 0
    mov eax, [esp + 4]
    push eax
    NEXT

DEFCODE "ROT", ROT, 0
    pop eax                 ; ( a b c -- b c a )
    pop ebx
    pop ecx
    push ebx
    push eax
    push ecx
    NEXT

DEFCODE "-ROT", NROT, 0
    pop eax                 ; ( a b c -- c a b )
    pop ebx
    pop ecx
    push eax
    push ecx
    push ebx
    NEXT

DEFCODE "2DROP", TWODROP, 0
    pop eax
    pop eax
    NEXT

DEFCODE "2DUP", TWODUP, 0
    mov eax, [esp]
    mov ebx, [esp + 4]
    push ebx
    push eax
    NEXT

DEFCODE "2SWAP", TWOSWAP, 0
    pop eax                 ; ( a b c d -- c d a b )
    pop ebx
    pop ecx
    pop edx
    push ebx
    push eax
    push edx
    push ecx
    NEXT

DEFCODE "2OVER", TWOOVER, 0
    mov eax, [esp + 12]         ; ( a b c d -- a b c d a b )
    mov ebx, [esp + 8]
    push eax
    push ebx
    NEXT

DEFCODE "?DUP", QDUP, 0
    mov eax, [esp]
    test eax, eax
    jz .skip
    push eax
.skip:
    NEXT

DEFCODE "NIP", NIP, 0
    pop eax                 ; ( a b -- b )
    pop ebx
    push eax
    NEXT

DEFCODE "TUCK", TUCK, 0
    pop eax                 ; ( a b -- b a b )
    pop ebx
    push eax
    push ebx
    push eax
    NEXT

DEFCODE "PICK", PICK, 0
    pop eax                 ; n
    mov eax, [esp + eax*4]
    push eax
    NEXT

; --- Return Stack ---

DEFCODE ">R", TOR, 0
    pop eax
    PUSHRSP eax
    NEXT

DEFCODE "R>", FROMR, 0
    POPRSP eax
    push eax
    NEXT

DEFCODE "R@", RFETCH, 0
    mov eax, [ebp]
    push eax
    NEXT

DEFCODE "RDROP", RDROP, 0
    add ebp, 4
    NEXT

; --- Arithmetic ---

DEFCODE "+", ADD, 0
    pop eax
    add [esp], eax
    NEXT

DEFCODE "-", SUB, 0
    pop eax
    sub [esp], eax
    NEXT

DEFCODE "*", MUL, 0
    pop eax
    pop ebx
    imul ebx
    push eax
    NEXT

; UM* ( u1 u2 -- ud ) Forth-83 12.2: the unsigned product, low cell under
; the high cell
DEFCODE "UM*", UMSTAR, 0
    pop eax
    pop ebx
    mul ebx                 ; EDX:EAX = u1 * u2
    push eax
    push edx
    NEXT

; UM/MOD ( ud u1 -- u2 u3 ) Forth-83 12.2: remainder u2, quotient u3, all
; unsigned. A zero divisor or a quotient past 32 bits is the standard's
; error condition, and DIV would fault (#DE) on either: both are high >= u1.
DEFCODE "UM/MOD", UMSLASHMOD, 0
    pop ebx                 ; u1
    pop edx                 ; high cell
    pop eax                 ; low cell
    cmp edx, ebx
    jae .err
    div ebx                 ; EAX = quotient, EDX = remainder
    push edx
    push eax
    NEXT
.err:
    mov esi, msg_ummod
    call print_string
    jmp abort_common

; Floored division (Forth-83 semantics!)
; This is the CORRECT implementation that handles negative numbers properly
DEFCODE "/", DIV, 0
    pop ebx                 ; Divisor
    pop eax                 ; Dividend
    
    ; Check for divide by zero
    test ebx, ebx
    jz .div_zero
    
    ; Save signs
    mov ecx, eax
    xor ecx, ebx            ; ECX = sign of quotient
    
    ; Make both positive for division
    test eax, eax
    jns .pos_dividend
    neg eax
.pos_dividend:
    test ebx, ebx
    jns .pos_divisor
    neg ebx
.pos_divisor:
    
    ; Perform unsigned division
    xor edx, edx
    div ebx                 ; EAX = quotient, EDX = remainder
    
    ; Apply floored semantics:
    ; If signs differ AND there's a remainder, subtract 1 from quotient
    test ecx, ecx
    jns .positive_result
    
    ; Negative result
    test edx, edx           ; Was there a remainder?
    jz .just_negate
    inc eax                 ; Adjustment for floored division
.just_negate:
    neg eax
    
.positive_result:
    push eax
    NEXT
    
.div_zero:
    ; Division by zero - push special value
    push 0x7FFFFFFF         ; Max positive int
    NEXT

; Floored modulo (Forth-83 semantics!)
DEFCODE "MOD", MOD, 0
    pop ebx                 ; Divisor
    pop eax                 ; Dividend
    
    test ebx, ebx
    jz .mod_zero
    
    ; Standard division
    cdq                     ; Sign-extend EAX into EDX:EAX
    idiv ebx                ; EAX = quotient, EDX = remainder
    
    ; Floored MOD: remainder takes sign of divisor
    ; If remainder != 0 and signs differ, add divisor to remainder
    test edx, edx
    jz .done
    
    mov ecx, edx
    xor ecx, ebx            ; Check if signs differ
    jns .done
    
    add edx, ebx            ; Adjust for floored semantics
    
.done:
    push edx
    NEXT
    
.mod_zero:
    push 0
    NEXT

DEFCODE "/MOD", DIVMOD, 0
    pop ebx                 ; Divisor
    pop eax                 ; Dividend
    
    test ebx, ebx
    jz .divmod_zero
    
    cdq
    idiv ebx
    
    ; Apply floored semantics: if remainder and divisor have opposite
    ; signs (meaning symmetric division gave wrong result), adjust.
    ; Check: (remainder XOR divisor) < 0 means opposite signs.
    mov ecx, edx
    xor ecx, ebx
    jns .no_adjust
    
    test edx, edx
    jz .no_adjust
    
    dec eax                 ; Adjust quotient
    add edx, ebx            ; Adjust remainder
    
.no_adjust:
    push edx                ; Remainder
    push eax                ; Quotient
    NEXT
    
.divmod_zero:
    push 0
    push 0x7FFFFFFF
    NEXT

DEFCODE "1+", INCR, 0
    inc dword [esp]
    NEXT

DEFCODE "1-", DECR, 0
    dec dword [esp]
    NEXT

DEFCODE "2+", INCR2, 0
    add dword [esp], 2
    NEXT

DEFCODE "2-", DECR2, 0
    sub dword [esp], 2
    NEXT

; 2* ( n -- n*2 )  2/ ( n -- n/2 ) Forth-83: 2/ is an arithmetic shift,
; so it floors (-1 2/ is -1)
DEFCODE "2*", TWOSTAR, 0
    shl dword [esp], 1
    NEXT

DEFCODE "2/", TWOSLASH, 0
    sar dword [esp], 1
    NEXT

DEFCODE "4+", INCR4, 0
    add dword [esp], 4
    NEXT

DEFCODE "4-", DECR4, 0
    sub dword [esp], 4
    NEXT

DEFCODE "NEGATE", NEGATE, 0
    neg dword [esp]
    NEXT

DEFCODE "ABS", FABS, 0
    mov eax, [esp]
    test eax, eax
    jns .positive
    neg eax
    mov [esp], eax
.positive:
    NEXT

DEFCODE "MIN", MIN, 0
    pop eax
    pop ebx
    cmp eax, ebx
    jl .a_smaller
    push ebx
    NEXT
.a_smaller:
    push eax
    NEXT

DEFCODE "MAX", MAX, 0
    pop eax
    pop ebx
    cmp eax, ebx
    jg .a_larger
    push ebx
    NEXT
.a_larger:
    push eax
    NEXT

; --- Comparison ---

DEFCODE "=", EQU, 0
    pop eax
    pop ebx
    cmp eax, ebx
    sete al
    movzx eax, al
    neg eax                 ; 0 -> 0, 1 -> -1 (true)
    push eax
    NEXT

DEFCODE "<>", NEQU, 0
    pop eax
    pop ebx
    cmp eax, ebx
    setne al
    movzx eax, al
    neg eax
    push eax
    NEXT

DEFCODE "<", LT, 0
    pop eax
    pop ebx
    cmp ebx, eax
    setl al
    movzx eax, al
    neg eax
    push eax
    NEXT

DEFCODE ">", GT, 0
    pop eax
    pop ebx
    cmp ebx, eax
    setg al
    movzx eax, al
    neg eax
    push eax
    NEXT

DEFCODE "<=", LE, 0
    pop eax
    pop ebx
    cmp ebx, eax
    setle al
    movzx eax, al
    neg eax
    push eax
    NEXT

DEFCODE ">=", GE, 0
    pop eax
    pop ebx
    cmp ebx, eax
    setge al
    movzx eax, al
    neg eax
    push eax
    NEXT

DEFCODE "0=", ZEQU, 0
    pop eax
    test eax, eax
    setz al
    movzx eax, al
    neg eax
    push eax
    NEXT

DEFCODE "0<", ZLT, 0
    pop eax
    test eax, eax
    sets al
    movzx eax, al
    neg eax
    push eax
    NEXT

DEFCODE "0>", ZGT, 0
    pop eax
    test eax, eax
    setg al
    movzx eax, al
    neg eax
    push eax
    NEXT

DEFCODE "0<>", ZNEQU, 0
    pop eax
    test eax, eax
    setnz al
    movzx eax, al
    neg eax
    push eax
    NEXT

; --- Logic ---

DEFCODE "AND", AND, 0
    pop eax
    and [esp], eax
    NEXT

DEFCODE "OR", OR, 0
    pop eax
    or [esp], eax
    NEXT

DEFCODE "XOR", XOR, 0
    pop eax
    xor [esp], eax
    NEXT

DEFCODE "INVERT", INVERT, 0
    not dword [esp]
    NEXT

DEFCODE "LSHIFT", LSHIFT, 0
    pop ecx
    shl dword [esp], cl
    NEXT

DEFCODE "RSHIFT", RSHIFT, 0
    pop ecx
    shr dword [esp], cl
    NEXT

; --- Memory Access (The Dangerous Stuff!) ---

DEFCODE "@", FETCH, 0
    pop eax
    mov eax, [eax]
    push eax
    NEXT

DEFCODE "!", STORE, 0
    pop ebx                 ; Address
    pop eax                 ; Value
    mov [ebx], eax
    NEXT

DEFCODE "+!", ADDSTORE, 0
    pop ebx                 ; Address
    pop eax                 ; Value
    add [ebx], eax
    NEXT

DEFCODE "-!", SUBSTORE, 0
    pop ebx
    pop eax
    sub [ebx], eax
    NEXT

DEFCODE "C@", CFETCH, 0
    pop eax
    movzx eax, byte [eax]
    push eax
    NEXT

DEFCODE "C!", CSTORE, 0
    pop ebx                 ; Address
    pop eax                 ; Value
    mov [ebx], al
    NEXT

DEFCODE "W@", WFETCH, 0     ; Word (16-bit) fetch
    pop eax
    movzx eax, word [eax]
    push eax
    NEXT

DEFCODE "W!", WSTORE, 0     ; Word (16-bit) store
    pop ebx
    pop eax
    mov [ebx], ax
    NEXT

; Block memory operations
DEFCODE "CMOVE", CMOVE, 0   ; ( src dst count -- )
    PUSHRSP esi             ; Save Forth IP
    pop ecx                 ; Count
    pop edi                 ; Destination
    pop esi                 ; Source
    rep movsb
    POPRSP esi              ; Restore Forth IP
    NEXT

; SHA256-BLOCK - ( h blk -- ) one SHA-256 compression (FIPS 180-4 6.2.2):
; h is 8 cells of state, blk 64 message bytes (big-endian words, read in
; place, any alignment). The state gains the block. The schedule W (64
; cells) and the working words a..h (8 cells) are a 288-byte frame on the
; data stack, given back before NEXT. EBP is a working register here: no
; interrupt handler uses the return stack. (private TASK_SHA256_SPEED:
; the vocabulary SHA256's compression, forth/dict/sha256.fth.)
DEFCODE "SHA256-BLOCK", SHA256_BLOCK, 0
    pop ebx                 ; blk
    pop edx                 ; h
    push esi                ; Forth IP
    push ebp                ; return stack pointer
    push edx                ; h, read again at the end
    sub esp, 288
    mov edi, esp            ; W at edi+0, a..h at edi+256
    xor ecx, ecx
.load:
    mov eax, [ebx+ecx*4]
    bswap eax
    mov [edi+ecx*4], eax
    inc ecx
    cmp ecx, 16
    jb .load
.sched:                     ; W[i] = s1(W[i-2]) + W[i-7] + s0(W[i-15]) + W[i-16]
    mov eax, [edi+ecx*4-8]
    mov edx, eax
    ror eax, 17
    mov esi, edx
    ror esi, 19
    xor eax, esi
    shr edx, 10
    xor eax, edx
    add eax, [edi+ecx*4-28]
    mov edx, [edi+ecx*4-60]
    mov esi, edx
    ror esi, 7
    mov ebp, edx
    ror ebp, 18
    xor esi, ebp
    shr edx, 3
    xor esi, edx
    add eax, esi
    add eax, [edi+ecx*4-64]
    mov [edi+ecx*4], eax
    inc ecx
    cmp ecx, 64
    jb .sched
    mov edx, [esp+288]      ; h
    xor ecx, ecx
.init:
    mov eax, [edx+ecx*4]
    mov [edi+256+ecx*4], eax
    inc ecx
    cmp ecx, 8
    jb .init
    xor ecx, ecx
.round:                     ; T1 in edx, T2 in esi
    mov eax, [edi+272]      ; e
    mov edx, eax
    ror edx, 6
    mov esi, eax
    ror esi, 11
    xor edx, esi
    ror esi, 14             ; e ror 25
    xor edx, esi            ; S1(e)
    mov esi, [edi+276]
    xor esi, [edi+280]
    and esi, eax
    xor esi, [edi+280]      ; Ch(e,f,g)
    add edx, esi
    add edx, [edi+284]      ; + h
    add edx, [sha256_k+ecx*4]
    add edx, [edi+ecx*4]    ; T1
    mov eax, [edi+256]      ; a
    mov esi, eax
    ror esi, 2
    mov ebp, eax
    ror ebp, 13
    xor esi, ebp
    ror ebp, 9              ; a ror 22
    xor esi, ebp            ; S0(a)
    mov ebp, eax
    or ebp, [edi+260]
    and ebp, [edi+264]
    mov ebx, eax
    and ebx, [edi+260]
    or ebp, ebx             ; Maj(a,b,c)
    add esi, ebp            ; T2
    mov eax, [edi+280]
    mov [edi+284], eax      ; h = g
    mov eax, [edi+276]
    mov [edi+280], eax      ; g = f
    mov eax, [edi+272]
    mov [edi+276], eax      ; f = e
    mov eax, [edi+268]
    add eax, edx
    mov [edi+272], eax      ; e = d + T1
    mov eax, [edi+264]
    mov [edi+268], eax      ; d = c
    mov eax, [edi+260]
    mov [edi+264], eax      ; c = b
    mov eax, [edi+256]
    mov [edi+260], eax      ; b = a
    add edx, esi
    mov [edi+256], edx      ; a = T1 + T2
    inc ecx
    cmp ecx, 64
    jb .round
    mov edx, [esp+288]
    xor ecx, ecx
.add:
    mov eax, [edi+256+ecx*4]
    add [edx+ecx*4], eax
    inc ecx
    cmp ecx, 8
    jb .add
    add esp, 292            ; frame and h
    pop ebp
    pop esi
    NEXT
    align 4
sha256_k:                   ; FIPS 180-4 4.2.2
    dd 0x428a2f98, 0x71374491, 0xb5c0fbcf, 0xe9b5dba5, 0x3956c25b, 0x59f111f1, 0x923f82a4, 0xab1c5ed5
    dd 0xd807aa98, 0x12835b01, 0x243185be, 0x550c7dc3, 0x72be5d74, 0x80deb1fe, 0x9bdc06a7, 0xc19bf174
    dd 0xe49b69c1, 0xefbe4786, 0x0fc19dc6, 0x240ca1cc, 0x2de92c6f, 0x4a7484aa, 0x5cb0a9dc, 0x76f988da
    dd 0x983e5152, 0xa831c66d, 0xb00327c8, 0xbf597fc7, 0xc6e00bf3, 0xd5a79147, 0x06ca6351, 0x14292967
    dd 0x27b70a85, 0x2e1b2138, 0x4d2c6dfc, 0x53380d13, 0x650a7354, 0x766a0abb, 0x81c2c92e, 0x92722c85
    dd 0xa2bfe8a1, 0xa81a664b, 0xc24b8b70, 0xc76c51a3, 0xd192e819, 0xd6990624, 0xf40e3585, 0x106aa070
    dd 0x19a4c116, 0x1e376c08, 0x2748774c, 0x34b0bcb5, 0x391c0cb3, 0x4ed8aa4a, 0x5b9cca4f, 0x682e6ff3
    dd 0x748f82ee, 0x78a5636f, 0x84c87814, 0x8cc70208, 0x90befffa, 0xa4506ceb, 0xbef9a3f7, 0xc67178f2

DEFCODE "CMOVE>", CMOVEUP, 0  ; Move from high addresses down
    PUSHRSP esi             ; Save Forth IP
    pop ecx
    pop edi
    pop esi
    add esi, ecx
    dec esi
    add edi, ecx
    dec edi
    std
    rep movsb
    cld
    POPRSP esi              ; Restore Forth IP
    NEXT

DEFCODE "FILL", FILL, 0     ; ( addr count byte -- )
    pop eax                 ; Byte
    pop ecx                 ; Count
    pop edi                 ; Address (EDI doesn't affect Forth IP, but save for consistency)
    rep stosb
    NEXT

; --- Direct I/O Port Access (Ring 0 only!) ---

DEFCODE "INB", INB, 0       ; ( port -- byte )
    pop edx
    xor eax, eax
    in al, dx
    TRACE_PORT 0                ; type=INB, port=DX, val=EAX
    push eax
    NEXT

DEFCODE "INW", INW, 0       ; ( port -- word )
    pop edx
    xor eax, eax
    in ax, dx
    TRACE_PORT 2                ; type=INW
    push eax
    NEXT

DEFCODE "INL", INL, 0       ; ( port -- dword )
    pop edx
    in eax, dx
    TRACE_PORT 4                ; type=INL
    push eax
    NEXT

DEFCODE "OUTB", OUTB, 0     ; ( byte port -- )
    pop edx
    pop eax
    TRACE_PORT 1                ; type=OUTB, before write
    out dx, al
    NEXT

DEFCODE "OUTW", OUTW, 0     ; ( word port -- )
    pop edx
    pop eax
    TRACE_PORT 3                ; type=OUTW
    out dx, ax
    NEXT

DEFCODE "OUTL", OUTL, 0     ; ( dword port -- )
    pop edx
    pop eax
    TRACE_PORT 5                ; type=OUTL
    out dx, eax
    NEXT

; --- I/O ---

DEFCODE "KEY", KEY, 0       ; ( -- char )
    call read_key
    movzx eax, al              ; zero-extend: read_key sets AL only
    push eax
    NEXT

; KEY? - ( -- flag ) input is waiting: the keyboard's ring holds a byte
; (any byte: a key's release or a modifier alone among them), or COM1 is
; there (serial_present) and its line status says data is ready.  Reads
; no data port and takes nothing.
DEFCODE "KEY?", KEYQ, 0
    xor eax, eax
    cmp dword [kb_ring_count], 0
    jne .yes
    cmp byte [serial_present], 0
    je .no
    push edx
    mov dx, COM1_PORT + 5
    in al, dx
    pop edx
    and eax, 1
    jz .no
.yes:
    or eax, -1
.no:
    push eax
    NEXT

; SERIAL-PRESENT - ( -- addr ) a byte: 0 = no COM1 answered at boot
DEFVAR "SERIAL-PRESENT", SERIAL_PRESENT, serial_present

DEFCODE "EMIT", EMIT, 0     ; ( char -- )
    pop eax
    call print_char
    NEXT

DEFCODE "CR", CR, 0
    mov al, 13
    call print_char
    mov al, 10
    call print_char
    NEXT

DEFCODE "SPACE", SPACE, 0
    mov al, ' '
    call print_char
    NEXT

DEFCODE "PAGE", PAGE, 0     ; ( -- ) Clear the console's band, cursor to its first row
page_band:
    imul edi, [con_top], VGA_WIDTH * 2
    add edi, [vga_base]
    imul ecx, [con_rows], VGA_WIDTH
    mov ax, (VGA_ATTR << 8) | ' '
    rep stosw
    call fb_redraw
    mov dword [cursor_x], 0
    mov ecx, [con_top]
    mov [cursor_y], ecx
    mov dword [ser_col], 0
    mov dword [wrap_rows], 0
    call crtc_follow            ; the cursor to the band's first cell
    NEXT

; CON-REGION - ( top rows -- flag ) The console's band: rows top..top+rows-1,
; full width.  3 <= rows, top + rows <= 25; else false and nothing changes.
; True: the band is set, MORE's count restarts, and PAGE runs on it.
DEFCODE "CON-REGION", CON_REGION, 0
    pop ecx                 ; rows
    pop eax                 ; top
    cmp ecx, 3
    jb .no
    mov edx, VGA_HEIGHT
    sub edx, ecx
    jb .no                  ; rows > 25
    cmp eax, edx
    ja .no                  ; top < 0 or top + rows > 25
    mov [con_top], eax
    mov [con_rows], ecx
    mov dword [more_lines], 0
    push -1
    jmp page_band
.no:
    push 0
    NEXT

; CON-REGION@ - ( -- top rows ) The console's band
DEFCODE "CON-REGION@", CON_REGION_FETCH, 0
    push dword [con_top]
    push dword [con_rows]
    NEXT

DEFCODE "TYPE", TYPE, 0     ; ( addr len -- )
    pop ecx                 ; Length
    PUSHRSP esi             ; Save Forth IP
    pop esi                 ; Address
    test ecx, ecx
    jz .done
.loop:
    lodsb
    call print_char
    loop .loop
.done:
    POPRSP esi              ; Restore Forth IP
    NEXT

DEFCODE ".", DOT, 0         ; ( n -- ) Print number
    pop eax
    call print_number
    mov al, ' '
    call print_char
    NEXT

DEFCODE ".S", DOTS, 0       ; Show stack (non-destructive, bottom to top)
    PUSHRSP esi              ; Save Forth IP on return stack
    mov esi, msg_stack
    call print_string

    mov ecx, DATA_STACK_TOP
    sub ecx, esp
    shr ecx, 2              ; Number of items

    ; Safety cap: if depth > 64, something is wrong — cap it
    cmp ecx, 64
    jle .depth_ok
    mov ecx, 64
.depth_ok:
    ; Also guard against negative depth (ESP above DATA_STACK_TOP)
    test ecx, ecx
    jle .done

    ; Print bottom-to-top: start at deepest item (near DATA_STACK_TOP)
    ; and walk down toward ESP. Deepest item is at ESP + (depth-1)*4.
    mov edi, ecx
    shl edi, 2              ; edi = depth * 4
    add edi, esp
    sub edi, 4              ; edi = ESP + (depth-1)*4 = bottom of stack
.loop:
    test ecx, ecx
    jz .done
    mov eax, [edi]
    call print_number
    mov al, ' '
    call print_char
    sub edi, 4              ; Move toward top of stack (lower addresses)
    dec ecx
    jmp .loop
.done:
    mov al, '>'
    call print_char
    POPRSP esi               ; Restore Forth IP
    NEXT

; --- Variables and Constants ---

DEFVAR "STATE", STATE, VAR_STATE
DEFVAR "HERE", HERE, VAR_HERE
DEFVAR "LATEST", LATEST, VAR_LATEST
DEFVAR "BOOT-XT", BOOTXT, boot_xt
DEFVAR "ABORT-HOOK", ABORT_HOOK, VAR_ABORT_HOOK
DEFVAR "BASE", BASE, VAR_BASE
DEFVAR "CURRENT", CURRENT, VAR_CURRENT

DEFCONST "VERSION", VERSION, 1
DEFCONST "CELL", CELL, 4
DEFCONST "TRUE", TRUE, -1
DEFCONST "FALSE", FALSE, 0

; --- Control Flow ---

DEFCODE "EXIT", EXIT, 0
    POPRSP esi
    NEXT

DEFCODE "BRANCH", BRANCH, 0
    add esi, [esi]
    NEXT

DEFCODE "0BRANCH", ZBRANCH, 0
    pop eax
    test eax, eax
    jz code_BRANCH
    add esi, 4              ; Skip offset
    NEXT

DEFCODE "EXECUTE", EXECUTE, 0
    pop eax
    test eax, eax
    jz execute_zero
    jmp [eax]

DEFCODE "LIT", LIT, 0
    lodsd
    push eax
    NEXT

; --- Dictionary ---

DEFCODE "'", TICK, 0        ; ( "name" -- xt )
    call word_
    call find_
    test eax, eax
    jz .not_found
    push eax
    NEXT
.not_found:
    jmp abort_undefined

DEFCODE ",", COMMA, 0       ; ( x -- ) Compile x to dictionary
    pop eax
    call comma_
    NEXT

DEFCODE "C,", CCOMMA, 0     ; ( c -- ) Compile byte
    pop eax
    mov edi, [VAR_HERE]
    ; Floor first (defense in depth against a HERE that arrived
    ; below DICT_START -- C, only advances, so its own arithmetic
    ; cannot breach the floor), then ceiling; both BEFORE the
    ; store.
    cmp edi, [VAR_DICT_LO]
    jb dict_under_
    cmp edi, [VAR_DICT_HI]  ; byte must land below the exclusive
    jae dict_full_          ; ceiling
    push eax
    lea eax, [edi + 1]
    call dict_hole_         ; nor in the hole
    pop eax
    stosb
    mov [VAR_HERE], edi
    NEXT

DEFCODE "ALLOT", ALLOT, 0   ; ( n -- ) Allocate n bytes
    ; Refuse-before-mutate, both bounds: the new pointer is
    ; computed in EDX and only stored if it stays inside
    ; [DICT_START, DICT_LIMIT] (ceiling exclusive as a store
    ; target: HERE == DICT_LIMIT means the last reserved byte was
    ; 0x7FFFF, which is legal).  On refusal HERE is UNCHANGED --
    ; this is the only unbounded path, and a check after the add
    ; would leave the pointer out of bounds exactly when it
    ; matters.
    ;
    ; Branch on the SIGN of the request so the refusal message
    ; attributes the right bound (F1 defect class: a true refusal
    ; carrying the wrong diagnosis).  A positive request cannot
    ; wrap (n < 2^31, HERE < 2^20) so only the ceiling applies.
    ; A negative request can only violate the floor -- but a LARGE
    ; negative wraps EDX past zero to a huge unsigned value that
    ; is NOT below DICT_START, so the floor needs BOTH conditions:
    ; a legal dealloc must land below the old HERE (above = wrap)
    ; AND at or above DICT_START.
    ;
    ; The asymmetry between the branches is not an omission: the
    ; negative branch's first condition subsumes the ceiling
    ; (anything above the old HERE is refused, and HERE <=
    ; DICT_LIMIT by invariant), so adding a ceiling test there
    ; would be redundant -- and would attach the wrong message.
    ; Note 'add edx, eax' leaves EAX intact, which is what lets
    ; 'test eax, eax' read the request afterward; reordering that
    ; pair breaks the sign dispatch silently.
    ;
    ; Both paths assume HERE is in bounds on entry.  Nothing here
    ; defends against a HERE poked out of range (HERE ! is
    ; unguarded by design -- direct memory access is the point of
    ; the system).  Scope: this guard makes ALLOT's arithmetic
    ; safe, not the pointer it starts from.
    pop eax
    mov edx, [VAR_HERE]
    add edx, eax
    test eax, eax
    js .neg
    cmp edx, [VAR_DICT_HI]
    ja dict_full_
    xchg eax, edx
    call dict_hole_
    xchg eax, edx
    jmp .store
.neg:
    cmp edx, [VAR_HERE]     ; a legal dealloc lands BELOW here;
    ja dict_under_          ; above = wrapped past zero
    cmp edx, [VAR_DICT_LO]
    jb dict_under_          ; below the floor
.store:
    mov [VAR_HERE], edx
    NEXT

DEFCODE "CREATE", CREATE, 0
    call word_              ; Get name
    call create_
    ; Write default CFA so CREATE'd words push their parameter field address
    mov eax, [VAR_HERE]
    mov dword [eax], code_DOCREATE
    add dword [VAR_HERE], 4
    NEXT

DEFCODE "FIND", FIND, 0     ; ( -- xt | 0 )
    ; Takes nothing from the stack: searches word_buffer, the last
    ; name WORD parsed. Typed at the prompt it finds FIND itself;
    ; use WORD and FIND together inside a colon definition.
    call find_
    push eax
    NEXT

; --- Interpreter ---

; INTERPRET - Process one token from the input stream
; This is called repeatedly by cold_start: INTERPRET, BRANCH -8
; Each invocation handles exactly ONE word or number, then returns
; to the threaded code loop via NEXT. This keeps ESI/ESP/EBP clean.
DEFCODE "INTERPRET", INTERPRET, 0
    ; Stack floor (Bug #35): the token before this one popped past the
    ; data stack's top. Checked once per token, here, because every
    ; token's word has finished by the time INTERPRET runs again.
    cmp esp, DATA_STACK_TOP
    ja stack_underflow_
    ; Check if we need to read a new line
    cmp dword [VAR_TOIN], 0
    jne .have_input

    ; TOIN=0: either need new line (interactive), block just loaded, or block exhausted
    cmp dword [VAR_BLK], 0
    je .interactive              ; BLK=0: interactive mode, need new line

    ; BLK!=0: check if LOAD just set up this block
    cmp dword [VAR_BLOCK_LOADING], 0
    je .block_exhausted          ; Flag clear: block truly exhausted
    mov dword [VAR_BLOCK_LOADING], 0  ; Clear the flag
    jmp .have_input              ; Start parsing the block

.interactive:

    ; Interactive mode: print prompt and read a line
    mov al, 'o'
    call print_char
    mov al, 'k'
    call print_char
    mov al, ' '
    call print_char

    ; Flush net console so prompt appears on dev machine
    cmp byte [net_console_enabled], 0
    je .no_prompt_flush
    call net_flush
.no_prompt_flush:

    ; Save state snapshot for Ctrl+C recovery
    mov [save_esp], esp
    mov [save_ebp], ebp
    mov eax, [VAR_STATE]
    mov [save_state], eax
    mov eax, [VAR_HERE]
    mov [save_here], eax
    mov eax, [VAR_LATEST]
    mov [save_latest], eax

    ; Read a line of input
    call read_line

    ; Check for break flag (Ctrl+C during input)
    cmp byte [break_flag], 0
    je .no_break
    mov byte [break_flag], 0
    jmp .do_break
.no_break:
    mov dword [VAR_TOIN], 0

.have_input:
    ; Parse next word
    call word_
    test eax, eax
    jz .end_of_line          ; Empty = end of line, loop back for new prompt

    ; Dictionary-bounds backstop, compile path only.  Placed HERE --
    ; after word_ succeeds, before the find_/STATE dispatch -- and
    ; NOT at the compile branch of the dispatch, deliberately: the
    ; ~40 inline 'add [VAR_HERE], 4' sites this backstop exists to
    ; cover live in IMMEDIATE words (IF ELSE DO LOOP S" ." ...),
    ; which EXECUTE even when STATE=1 and so take the execute
    ; branch, never the compile branch.  Pre-dispatch is the only
    ; single site that sees immediates, non-immediates, and number
    ; literals alike, and once-per-token is exactly the granularity
    ; DICT_BACKSTOP's margin was derived for (worst single-token
    ; laydown is BLOCK_SIZE-capped by the string compilers plus
    ; 15 bytes of laydown overhead = 1039; see the derivation at
    ; the DICT_BACKSTOP definition).  Interpret mode (STATE=0) is
    ; NOT gated: recovery pokes (HERE !) must always parse.
    ; dict_full_ ends in code_ABORT, which zeroes VAR_STATE, so a
    ; mid-definition refusal lands in interpret mode with the
    ; escape hatch open (see dict_full_'s header for the full
    ; recovery-scope statement).
    cmp dword [VAR_STATE], 0
    je .no_dict_backstop
    call dict_hopc_             ; a colon body near the hole branches past it
    mov eax, [VAR_HERE]
    add eax, DICT_BACKSTOP
    cmp eax, [VAR_DICT_HI]
    ja dict_full_
.no_dict_backstop:

    ; Try to find it in the dictionary
    ; find_ returns: EAX = XT (or 0), ECX = flags+len byte
    call find_
    test eax, eax
    jz .try_number

    ; Found a word! EAX = XT, ECX = flags+len
    mov ebx, eax             ; Save XT in EBX

    ; Check compile vs interpret mode
    mov edx, [VAR_STATE]
    test edx, edx
    jz .execute_word          ; STATE=0: interpreting, always execute

    ; Compiling: check if word is IMMEDIATE
    test cl, F_IMMEDIATE
    jnz .execute_word         ; Immediate words execute even during compilation

    ; Compile the word's XT into the definition
    mov eax, ebx
    call comma_
    NEXT                      ; Return to cold_start loop for next token

.execute_word:
    mov eax, ebx
    jmp [eax]                 ; Execute the word (it will end with NEXT)

.try_number:
    ; word_buffer still has the token — try parsing as number
    call number_
    test edx, edx             ; EDX = 0 if success
    jnz .undefined

    ; Got a number in EAX
    mov edx, [VAR_STATE]
    test edx, edx
    jz .push_number

    ; Compiling: compile LIT + number
    push eax
    mov eax, LIT
    call comma_
    pop eax
    call comma_
    NEXT

.push_number:
    push eax                  ; Push number onto data stack
    NEXT

.end_of_line:
    ; Line fully consumed — NEXT returns to cold_start which loops
    ; back to INTERPRET for a new prompt
    NEXT

.undefined:
    jmp abort_undefined

.block_exhausted:
    ; Block fully parsed — restore input state saved by LOAD
    POPRSP ecx
    mov [VAR_TIB], ecx          ; Restore TIB
    POPRSP ecx
    mov [VAR_TOIN], ecx         ; Restore >IN
    POPRSP ecx
    mov [VAR_BLK], ecx          ; Restore BLK (may be 0 for interactive, or outer block#)
    POPRSP esi                  ; Restore Forth IP (returns to caller of LOAD)
    NEXT

.do_break:
    ; Ctrl+C: restore saved state
    mov esp, [save_esp]
    mov ebp, [save_ebp]
    mov eax, [save_state]
    mov [VAR_STATE], eax
    mov eax, [save_here]
    mov [VAR_HERE], eax
    mov eax, [save_latest]
    mov [VAR_LATEST], eax
    mov dword [VAR_TOIN], 0
    mov dword [VAR_BLK], 0      ; Also reset BLK on break
    mov dword [VAR_BLOCK_LOADING], 0
    ; Print break message
    push esi
    mov esi, msg_break
    call print_string
    pop esi
    NEXT

DEFCODE "WORD", FWORD, 0    ; ( -- c-addr )
    call word_
    push eax
    NEXT

DEFCODE "NUMBER", NUMBER, 0 ; ( c-addr -- n )
    pop eax                     ; Discard c-addr (number_ reads word_buffer)
    call number_
    push eax
    NEXT

; ============================================================================
; Compiler Words - The Heart of Forth
; ============================================================================

; : (COLON) - Start a new word definition
; Creates dictionary header and enters compile mode
DEFCODE ":", COLON, 0
    call word_              ; Get word name
    ; Remember the dictionary as it was, for abort_undefined's rollback
    mov eax, [VAR_HERE]
    mov [VAR_DEF_HERE], eax
    mov eax, [VAR_LATEST]
    mov [VAR_DEF_LATEST], eax
    mov ebx, [VAR_CURRENT]
    mov [VAR_DEF_CELL], ebx
    mov eax, [ebx]
    mov [VAR_DEF_CELLV], eax
    call create_            ; Create dictionary header
    
    ; Store DOCOL as first cell (makes it a threaded word)
    mov eax, [VAR_HERE]
    mov dword [eax], DOCOL
    add dword [VAR_HERE], 4
    
    ; Hide the word during compilation
    mov eax, [VAR_LATEST]
    or byte [eax + 4], F_HIDDEN
    mov dword [leave_chain], 0  ; no open DO..LOOP (TASK_KERNEL_LEAVE_F83)
    
    ; Enter compile mode
    mov dword [VAR_STATE], 1
    NEXT

; ; (SEMICOLON) - End word definition
; Compiles EXIT and exits compile mode
DEFCODE ";", SEMICOLON, F_IMMEDIATE
    ; Compile EXIT
    mov eax, [VAR_HERE]
    mov dword [eax], EXIT
    add dword [VAR_HERE], 4
    
    ; Unhide the word
    mov eax, [VAR_LATEST]
    and byte [eax + 4], ~F_HIDDEN
    mov dword [VAR_DEF_HERE], 0 ; definition complete: nothing to roll back
    
    ; Exit compile mode
    mov dword [VAR_STATE], 0
    NEXT

; IMMEDIATE - Mark the latest word as immediate
DEFCODE "IMMEDIATE", IMMEDIATE, F_IMMEDIATE
    mov eax, [VAR_LATEST]
    xor byte [eax + 4], F_IMMEDIATE    ; Toggle IMMEDIATE flag
    NEXT

; [ - Switch to interpret mode
DEFCODE "[", LBRAC, F_IMMEDIATE
    mov dword [VAR_STATE], 0
    NEXT

; ] - Switch to compile mode
DEFCODE "]", RBRAC, 0
    mov dword [VAR_STATE], 1
    NEXT

; LITERAL - Compile a literal (used at compile time)
; ( n -- )   At compile time, compiles LIT n
DEFCODE "LITERAL", LITERAL, F_IMMEDIATE
    mov eax, [VAR_HERE]
    mov dword [eax], LIT      ; Compile LIT
    pop ebx
    mov dword [eax + 4], ebx  ; Compile the number
    add dword [VAR_HERE], 8
    NEXT

; COMPILE, - Compile the xt on the stack
; ( xt -- )
DEFCODE "COMPILE,", COMPILEC, 0
    mov eax, [VAR_HERE]
    pop ebx
    mov [eax], ebx
    add dword [VAR_HERE], 4
    NEXT

; ' (TICK) in compile mode - already defined, but add COMPILE' for convenience
DEFCODE "[']", BRACKETTICK, F_IMMEDIATE
    call word_
    call find_
    test eax, eax
    jz .notfound
    ; Compile LIT <xt>
    mov ebx, [VAR_HERE]
    mov dword [ebx], LIT
    mov [ebx + 4], eax
    add dword [VAR_HERE], 8
.notfound:
    NEXT

; POSTPONE - Compile the compilation semantics of a word
; For IMMEDIATE words: compile the XT directly (execute at compile time of target)
; For non-immediate words: compile LIT <xt> COMPILE, (defer compilation)
DEFCODE "POSTPONE", POSTPONE, F_IMMEDIATE
    call word_
    call find_              ; EAX = XT, ECX = flags+len
    test eax, eax
    jz .notfound
    test cl, F_IMMEDIATE
    jnz .compile_immediate
    ; Non-immediate: compile  LIT <xt>  COMPILE,
    mov ebx, [VAR_HERE]
    mov dword [ebx], LIT
    mov [ebx + 4], eax
    mov dword [ebx + 8], COMPILEC
    add dword [VAR_HERE], 12
    NEXT
.compile_immediate:
    ; Immediate word: just compile XT directly
    mov ebx, [VAR_HERE]
    mov [ebx], eax
    add dword [VAR_HERE], 4
.notfound:
    NEXT

; ============================================================================
; Control Flow Words
; ============================================================================

; IF - Conditional branch
; ( flag -- )  At compile time: ( -- orig )
DEFCODE "IF", IF, F_IMMEDIATE
    ; Compile 0BRANCH
    mov eax, [VAR_HERE]
    mov dword [eax], ZBRANCH
    add dword [VAR_HERE], 4
    ; Push location of offset (to be patched later)
    push dword [VAR_HERE]
    ; Reserve space for offset
    add dword [VAR_HERE], 4
    NEXT

; THEN - Resolve forward branch
; ( orig -- )
DEFCODE "THEN", THEN, F_IMMEDIATE
    pop eax                    ; Get address to patch
    mov ebx, [VAR_HERE]
    sub ebx, eax               ; Calculate offset
    mov [eax], ebx             ; Patch the offset
    NEXT

; ELSE - Alternative branch
; ( orig1 -- orig2 )
DEFCODE "ELSE", ELSE, F_IMMEDIATE
    ; Compile unconditional BRANCH + reserve offset space
    mov eax, [VAR_HERE]
    mov dword [eax], BRANCH
    add dword [VAR_HERE], 4
    mov ebx, [VAR_HERE]         ; ebx = ELSE_patch (offset location for THEN)
    add dword [VAR_HERE], 4

    ; Swap: pop IF_patch, push ELSE_patch for THEN to resolve
    pop eax                     ; eax = IF_patch (from IF)
    push ebx                    ; Leave ELSE_patch for THEN

    ; Resolve IF: patch 0BRANCH offset to jump to current HERE
    mov ecx, [VAR_HERE]
    sub ecx, eax                ; offset = HERE - IF_patch
    mov [eax], ecx              ; Patch IF's forward branch
    NEXT

; BEGIN - Start of a loop
; ( -- dest )
DEFCODE "BEGIN", BEGIN, F_IMMEDIATE
    push dword [VAR_HERE]      ; Push current address
    NEXT

; UNTIL - Loop until condition is true
; ( dest -- )
DEFCODE "UNTIL", UNTIL, F_IMMEDIATE
    ; Compile 0BRANCH
    mov eax, [VAR_HERE]
    mov dword [eax], ZBRANCH
    add dword [VAR_HERE], 4
    ; Calculate backward offset
    ; BRANCH/0BRANCH use: add esi,[esi] (no lodsd advance)
    ; So offset = target - offset_cell_address
    pop ebx                    ; Get dest
    mov ecx, [VAR_HERE]
    sub ebx, ecx               ; Offset (negative for backward)
    mov [ecx], ebx
    add dword [VAR_HERE], 4
    NEXT

; AGAIN - Unconditional loop
; ( dest -- )
DEFCODE "AGAIN", AGAIN, F_IMMEDIATE
    ; Compile BRANCH
    mov eax, [VAR_HERE]
    mov dword [eax], BRANCH
    add dword [VAR_HERE], 4
    ; Calculate backward offset
    ; BRANCH uses: add esi,[esi] (no lodsd advance)
    ; So offset = target - offset_cell_address
    pop ebx
    mov ecx, [VAR_HERE]
    sub ebx, ecx
    mov [ecx], ebx
    add dword [VAR_HERE], 4
    NEXT

; WHILE - Test in middle of loop
; ( dest -- orig dest )
DEFCODE "WHILE", WHILE, F_IMMEDIATE
    ; Compile 0BRANCH
    mov eax, [VAR_HERE]
    mov dword [eax], ZBRANCH
    add dword [VAR_HERE], 4
    ; Push orig for REPEAT to patch
    push dword [VAR_HERE]
    add dword [VAR_HERE], 4
    ; Swap so dest is on top
    pop eax
    pop ebx
    push eax
    push ebx
    NEXT

; REPEAT - End of BEGIN...WHILE...REPEAT loop
; ( orig dest -- )
DEFCODE "REPEAT", REPEAT, F_IMMEDIATE
    ; Compile BRANCH back to BEGIN
    mov eax, [VAR_HERE]
    mov dword [eax], BRANCH
    add dword [VAR_HERE], 4
    ; Get dest and calculate backward offset
    ; BRANCH uses: add esi,[esi] (no lodsd advance)
    ; So offset = target - offset_cell_address
    pop ebx
    mov ecx, [VAR_HERE]
    sub ebx, ecx
    mov [ecx], ebx
    add dword [VAR_HERE], 4
    ; Patch WHILE's 0BRANCH (forward ref, already correct)
    pop eax
    mov ebx, [VAR_HERE]
    sub ebx, eax
    mov [eax], ebx
    NEXT

; DO - Counted loop start
; ( limit start -- )   At compile: ( -- do-sys )
DEFCODE "DO", DO, F_IMMEDIATE
    ; Compile (DO) which moves limit and index to return stack
    mov eax, [VAR_HERE]
    mov dword [eax], DODO       ; Compile XT (not code_DODO!)
    add dword [VAR_HERE], 4
    ; Save the enclosing loop's LEAVE chain; this loop starts empty
    push dword [leave_chain]
    mov dword [leave_chain], 0
    ; Push address for LOOP to know where to branch back
    push dword [VAR_HERE]
    NEXT

; Runtime (DO) - moves loop parameters to return stack
DEFCODE "(DO)", DODO, 0
    pop eax                    ; index
    pop ebx                    ; limit
    ; Push to return stack: limit, then index
    sub ebp, 4
    mov [ebp], ebx             ; limit
    sub ebp, 4
    mov [ebp], eax             ; index
    NEXT

; LOOP - Counted loop end
DEFCODE "LOOP", LOOP, F_IMMEDIATE
    ; Compile (LOOP)
    mov eax, [VAR_HERE]
    mov dword [eax], DOLOOP     ; Compile XT (not code_DOLOOP!)
    add dword [VAR_HERE], 4
    ; Calculate backward offset
    pop ebx                    ; Get loop start address (from DO)
    mov ecx, [VAR_HERE]
    sub ebx, ecx
    sub ebx, 4
    mov eax, [VAR_HERE]
    mov [eax], ebx
    add dword [VAR_HERE], 4
    call resolve_leaves        ; this loop's LEAVEs branch to HERE
    pop dword [leave_chain]    ; the enclosing loop's chain (from DO)
    NEXT

; Runtime (LOOP)
DEFCODE "(LOOP)", DOLOOP, 0
    ; Increment index
    mov eax, [ebp]             ; index
    inc eax
    mov [ebp], eax
    ; Compare with limit
    mov ebx, [ebp + 4]         ; limit
    cmp eax, ebx
    jge .done
    ; Branch back
    lodsd                      ; Get offset
    add esi, eax
    NEXT
.done:
    ; Exit loop - remove loop params from return stack
    add ebp, 8
    lodsd                      ; Skip offset
    NEXT

; +LOOP - Increment loop by arbitrary amount
DEFCODE "+LOOP", PLOOP, F_IMMEDIATE
    ; Compile (+LOOP)
    mov eax, [VAR_HERE]
    mov dword [eax], DOPLOOP    ; Compile XT (not code_DOPLOOP!)
    add dword [VAR_HERE], 4
    ; Same as LOOP for offset
    pop ebx
    mov ecx, [VAR_HERE]
    sub ebx, ecx
    sub ebx, 4
    mov eax, [VAR_HERE]
    mov [eax], ebx
    add dword [VAR_HERE], 4
    call resolve_leaves        ; this loop's LEAVEs branch to HERE
    pop dword [leave_chain]    ; the enclosing loop's chain (from DO)
    NEXT

; Runtime (+LOOP)
DEFCODE "(+LOOP)", DOPLOOP, 0
    pop ecx                    ; increment
    mov eax, [ebp]             ; index
    mov edx, eax               ; save old index
    add eax, ecx               ; new index
    mov [ebp], eax
    mov ebx, [ebp + 4]         ; limit
    ; Check for crossing (complex because of signed increment)
    ; Simplified: just check if index >= limit for positive increment
    test ecx, ecx
    js .negative
    cmp eax, ebx
    jge .done
    jmp .continue
.negative:
    cmp eax, ebx
    jl .done
.continue:
    lodsd
    add esi, eax
    NEXT
.done:
    add ebp, 8
    lodsd
    NEXT

; I - Get loop index
DEFCODE "I", I, 0
    mov eax, [ebp]
    push eax
    NEXT

; J - Get outer loop index
DEFCODE "J", J, 0
    mov eax, [ebp + 8]         ; Skip current loop's limit and index
    push eax
    NEXT

; LEAVE - Forth-83 (docs/references/FORTH83.TXT:2747-2757): transfers
; execution to just beyond the next LOOP or +LOOP and discards the loop
; parameters (private TASK_KERNEL_LEAVE_F83).  Immediate: compiles
; (LEAVE) and a cell that holds the previous chain link until LOOP or
; +LOOP (resolve_leaves) overwrites it with the forward offset.  Before
; 2026-11-12 LEAVE set index = limit and the loop body ran on (Forth-79).
DEFCODE "LEAVE", LEAVE, F_IMMEDIATE
    mov eax, [VAR_HERE]
    mov dword [eax], DOLEAVE    ; Compile XT
    mov ebx, [leave_chain]
    mov [eax + 4], ebx          ; link to the previous unresolved LEAVE
    add eax, 4
    mov [leave_chain], eax      ; this cell heads the chain
    add dword [VAR_HERE], 8
    NEXT

; (LEAVE) runtime: discard limit and index, branch by the inline offset
DEFCODE "(LEAVE)", DOLEAVE, 0
    add ebp, 8
    lodsd
    add esi, eax
    NEXT

; resolve_leaves: point every cell on leave_chain at VAR_HERE (just past
; the LOOP/+LOOP that called it), in (LOOP)'s offset form: target minus
; the address after the cell.  Touches eax, ebx, ecx only; no stack use
; besides its own return address.
resolve_leaves:
    mov ecx, [leave_chain]
.next:
    test ecx, ecx
    jz .done
    mov ebx, [ecx]              ; next link
    mov eax, [VAR_HERE]
    sub eax, ecx
    sub eax, 4
    mov [ecx], eax
    mov ecx, ebx
    jmp .next
.done:
    ret

; UNLOOP - Remove loop parameters from return stack
DEFCODE "UNLOOP", UNLOOP, 0
    add ebp, 8
    NEXT

; ============================================================================
; Defining Words
; ============================================================================

; VARIABLE - Create a variable
; Usage: VARIABLE name
DEFWORD "VARIABLE", VARIABLE, 0
    dd CREATE                  ; Create header
    dd LIT, 0                  ; Initial value
    dd COMMA                   ; Compile it
    dd EXIT

; CONSTANT - Create a constant
; Usage: value CONSTANT name
DEFCODE "CONSTANT", CONSTANT, 0
    call word_
    call create_
    ; Compile DOCON
    mov eax, [VAR_HERE]
    mov dword [eax], code_DOCON
    add dword [VAR_HERE], 4
    ; Compile the value
    pop ebx
    mov eax, [VAR_HERE]
    mov [eax], ebx
    add dword [VAR_HERE], 4
    NEXT

; Runtime for CONSTANT
DEFCODE "DOCON", DOCON, 0
    ; EAX still holds the XT (code field address) from NEXT/INTERPRET.
    ; The value is at [XT + 4] (right after the code field).
    push dword [eax + 4]
    NEXT

; DOCREATE - Runtime for CREATE'd words (variables, etc.)
; Pushes the parameter field address (CFA + 4) onto the data stack.
DEFCODE "DOCREATE", DOCREATE, 0
    lea eax, [eax + 4]
    push eax
    NEXT

; HIDDEN - Toggle hidden flag on a word
DEFCODE "HIDDEN", HIDDEN, 0
    pop eax                    ; xt of word
    xor byte [eax + 4], F_HIDDEN
    NEXT

; HIDE - Hide the word being defined
DEFWORD "HIDE", HIDE, 0
    dd LATEST, FETCH, HIDDEN, EXIT

; RECURSE - Compile a recursive call
DEFCODE "RECURSE", RECURSE, F_IMMEDIATE
    mov eax, [VAR_LATEST]
    ; Skip past link and name to get CFA
    movzx ebx, byte [eax + 4]  ; flags+len
    and ebx, F_LENMASK         ; just length
    lea eax, [eax + 5 + ebx]   ; skip link(4) + flags(1) + name(len)
    ; Align to 4 bytes
    add eax, 3
    and eax, ~3
    ; Compile the xt
    mov ebx, [VAR_HERE]
    mov [ebx], eax
    add dword [VAR_HERE], 4
    NEXT

; ============================================================================
; Utility Words
; ============================================================================

; WORDS - List all words in dictionary
; Walks VAR_LATEST chain, then VAR_FORTH_LATEST chain (kernel words).
; Without the second pass, kernel words (DUP, DROP, DUMP, etc.) are
; invisible after embedded vocab loading because VAR_LATEST's chain
; dead-ends in the topmost vocab.
DEFCODE "WORDS", WORDS, 0
    PUSHRSP esi                ; Save Forth IP
    mov eax, [VAR_LATEST]
.loop:
    test eax, eax
    jz .forth_pass
    push eax                   ; Save link on data stack (temp)
    ; Print word name
    movzx ecx, byte [eax + 4]  ; flags+len
    test cl, F_HIDDEN
    jnz .skip                  ; Don't print hidden words
    and ecx, F_LENMASK         ; just length
    lea esi, [eax + 5]         ; name starts after link(4) + flags(1)
.print:
    test ecx, ecx
    jz .space
    lodsb
    call print_char
    dec ecx
    jmp .print
.space:
    mov al, ' '
    call print_char
.skip:
    pop eax
    mov eax, [eax]             ; Follow link
    jmp .loop
.forth_pass:
    ; Walk the FORTH vocabulary chain (kernel built-in words)
    mov eax, [VAR_FORTH_LATEST]
.loop2:
    test eax, eax
    jz .done
    cmp dword [eax], 0         ; Link field = 0? Chain sentinel, not a real word
    je .done
    push eax
    movzx ecx, byte [eax + 4]
    test cl, F_HIDDEN
    jnz .skip2
    and ecx, F_LENMASK
    lea esi, [eax + 5]
.print2:
    test ecx, ecx
    jz .space2
    lodsb
    call print_char
    dec ecx
    jmp .print2
.space2:
    mov al, ' '
    call print_char
.skip2:
    pop eax
    mov eax, [eax]
    jmp .loop2
.done:
    mov al, 13
    call print_char
    mov al, 10
    call print_char
    POPRSP esi                 ; Restore Forth IP
    NEXT

; SEE - Decompile a word
DEFCODE "SEE", SEE, 0
    PUSHRSP esi                ; Save Forth IP
    call word_
    call find_              ; EAX = XT (points to code field), ECX = flags+len
    test eax, eax
    jz .notfound
    push eax
    ; Print word name
    mov esi, see_msg
    call print_string
    ; Print xt address
    pop eax
    push eax
    call print_hex
    mov al, ':'
    call print_char
    mov al, ' '
    call print_char
    ; Check if it's a DOCOL word
    ; EAX = XT = pointer to code field (first cell of the word body)
    pop eax
    mov ebx, [eax]             ; First cell = code pointer (DOCOL or code_xxx)
    cmp ebx, DOCOL
    jne .primitive
    ; It's a colon definition - decompile it
    add eax, 4                 ; Move past DOCOL
.decompile:
    mov ebx, [eax]
    cmp ebx, EXIT
    je .doneword
    ; Try to find word name for this xt
    push eax
    push ebx
    call print_hex_short
    mov al, ' '
    call print_char
    pop ebx
    pop eax
    ; Check for LIT
    cmp ebx, LIT
    jne .notlit
    add eax, 4
    mov ecx, [eax]
    push eax
    mov eax, ecx
    call print_number
    mov al, ' '
    call print_char
    pop eax
.notlit:
    add eax, 4
    jmp .decompile
.primitive:
    mov esi, primitive_msg
    call print_string
    jmp .done2
.doneword:
    mov al, ';'
    call print_char
.done2:
    mov al, 13
    call print_char
    mov al, 10
    call print_char
    POPRSP esi                 ; Restore Forth IP
    NEXT
.notfound:
    jmp abort_undefined        ; resets the return stack too

; DUMP - ( addr len -- ) Hex dump memory region
DEFCODE "DUMP", DUMP, 0
    pop ebx                     ; EBX = len
    pop edi                     ; EDI = addr
    PUSHRSP esi                 ; save Forth IP

    test ebx, ebx
    jz .dump_done               ; len=0: no output

.dump_line:
    ; --- Address column: 8 hex digits + ": " ---
    mov eax, edi
    call print_hex              ; preserves EBX, ECX, EDX, EDI
    mov al, ':'
    call print_char
    mov al, ' '
    call print_char

    ; --- Bytes this line: min(16, EBX) ---
    mov ecx, 16
    cmp ebx, 16
    jge .dump_full
    mov ecx, ebx
.dump_full:

    ; --- Hex column ---
    xor edx, edx
.dump_hex:
    cmp edx, ecx
    jge .dump_hex_pad
    movzx eax, byte [edi + edx]
    call print_hex_byte         ; preserves EAX, ECX
    mov al, ' '
    call print_char             ; preserves EBX, ECX, EDX, EDI
    inc edx
    jmp .dump_hex

.dump_hex_pad:
    cmp edx, 16
    jge .dump_hex_done
    mov al, ' '
    call print_char
    call print_char
    call print_char
    inc edx
    jmp .dump_hex_pad

.dump_hex_done:
    ; Gutter: one extra space (trailing space from last hex byte + this = 2)
    mov al, ' '
    call print_char

    ; --- ASCII column ---
    xor edx, edx
.dump_ascii:
    cmp edx, ecx
    jge .dump_ascii_pad
    movzx eax, byte [edi + edx]
    cmp al, 0x20
    jl .dump_dot
    cmp al, 0x7E
    jg .dump_dot
    jmp .dump_emit
.dump_dot:
    mov al, '.'
.dump_emit:
    call print_char
    inc edx
    jmp .dump_ascii

.dump_ascii_pad:
    cmp edx, 16
    jge .dump_newline
    mov al, ' '
    call print_char
    inc edx
    jmp .dump_ascii_pad

.dump_newline:
    mov al, 13
    call print_char
    mov al, 10
    call print_char

    ; Advance to next line
    add edi, ecx                ; addr += bytes_this_line
    sub ebx, ecx                ; remaining -= bytes_this_line
    jnz .dump_line

.dump_done:
    POPRSP esi                  ; restore Forth IP
    NEXT

; HERE - ( -- addr ) Return dictionary pointer
DEFCODE "HERE@", HEREADDR, 0
    push dword [VAR_HERE]
    NEXT

; LATEST@ - ( -- addr ) Return latest word
DEFCODE "LATEST@", LATESTADDR, 0
    push dword [VAR_LATEST]
    NEXT

; >BODY - ( xt -- addr ) Get body of a CREATE'd word
DEFCODE ">BODY", TOBODY, 0
    pop eax
    add eax, 4                 ; Skip past code field
    push eax
    NEXT

; DEPTH - ( -- n ) Stack depth
DEFCODE "DEPTH", DEPTH, 0
    mov eax, DATA_STACK_TOP
    sub eax, esp
    shr eax, 2                 ; Divide by 4 (cell size)
    push eax
    NEXT

; BOOT-MODE ( -- n ) how this kernel was booted: 0 BIOS from a disk (no
; memdisk), 1 BIOS through memdisk, 2 multiboot2 under BIOS, 3 multiboot2
; under UEFI (docs/TASK_UEFI_3_4.md)
DEFCODE "BOOT-MODE", BOOT_MODE, 0
    movzx eax, byte [mb2_flags]
    test eax, eax
    jz .bios
    shr eax, 1                          ; the EFI bit
    add eax, 2
    push eax
    NEXT
.bios:
    cmp dword [BLK_IMAGE_BASE], 0
    setne al
    push eax
    NEXT

; ---- The framebuffer: a BIOS `vbe` boot's mode (vbe_stub), or the
; firmware's on a multiboot2 boot (fb_report); 0 without one ----
; FB-ADDR FB-PITCH FB-W FB-H FB-BPP ( -- n ), VBE-MODE ( -- mode ),
; VBE-STATUS ( -- 0..5 ), VBE-VERSION ( -- major ),
; VBE-MODES ( -- addr n ) the usable modes, 8 bytes each: mode w h (u16),
; bpp model (u8); VBE-OFFERED ( -- n ) how many modes the BIOS listed;
; VBE-DEPTHS ( -- addr ) 5 counts: LFB graphics modes at 8/15/16/24/32 bpp.
DEFCODE "VBE-MODE", VBE_MODE, 0
    push dword [VBE_CELLS]
    NEXT
DEFCODE "FB-ADDR", FB_ADDR, 0
    push dword [VBE_CELLS + 4]
    NEXT
DEFCODE "FB-PITCH", FB_PITCH, 0
    push dword [VBE_CELLS + 8]
    NEXT
DEFCODE "FB-W", FB_W, 0
    push dword [VBE_CELLS + 12]
    NEXT
DEFCODE "FB-H", FB_H, 0
    push dword [VBE_CELLS + 16]
    NEXT
DEFCODE "FB-BPP", FB_BPP, 0
    movzx eax, byte [VBE_CELLS + 20]
    push eax
    NEXT
DEFCODE "VBE-STATUS", VBE_STATUS, 0
    movzx eax, byte [VBE_CELLS + 21]
    push eax
    NEXT
DEFCODE "VBE-VERSION", VBE_VERSION, 0
    movzx eax, byte [VBE_CELLS + 23]
    push eax
    NEXT
DEFCODE "VBE-MODES", VBE_MODES, 0
    push dword vbe_modes
    movzx eax, byte [vbe_nmodes]
    push eax
    NEXT
DEFCODE "VBE-OFFERED", VBE_OFFERED, 0
    movzx eax, byte [VBE_CELLS + 22]
    push eax
    NEXT
DEFCODE "VBE-DEPTHS", VBE_DEPTHS, 0
    push dword vbe_depths
    NEXT

; SCREEN ( -- addr ) the text buffer the screen shows: 0xB8000 on a BIOS
; text boot, FB_SHADOW with a framebuffer console (UEFI with a framebuffer,
; BIOS VBE; docs/TASK_UEFI_SCREEN.md)
DEFCODE "SCREEN", SCREEN, 0
    push dword [vga_base]
    NEXT

; SCREEN-FLUSH ( -- ) draw the changed cells of SCREEN on the framebuffer
; (a no-op on a BIOS boot)
DEFCODE "SCREEN-FLUSH", SCREEN_FLUSH, 0
    call fb_flush
    NEXT

; FB-CON ( -- x y w h ) the framebuffer console's rectangle, in pixels: the
; bottom-right panel on a BIOS VBE boot, 0 0 640 400 on UEFI, 0 0 0 0
; without one or while it is hidden (URW-CANVAS keeps its flushes out of it)
DEFCODE "FB-CON", FB_CON, 0
    xor eax, eax
    xor edx, edx
    cmp byte [fb_on], 0
    je .off
    cmp byte [fb_hide], 0
    jne .hid
    mov eax, FB_CON_W
    mov edx, FB_CON_H
.off:
    push dword [fb_con_x]
    push dword [fb_con_y]
    push eax
    push edx
    NEXT
.hid:
    push eax
    push eax
    push eax
    push eax
    NEXT

; FB-CON-SHOW ( flag -- ) 0 hides the console panel: SCREEN is still
; written, nothing is drawn, FB-CON is 0 0 0 0. Non-zero shows it again,
; every cell drawn (private TASK_UNICORN_WRITER Phase 9 ruling 4: the
; writer at 100%).
DEFCODE "FB-CON-SHOW", FB_CON_SHOW, 0
    pop eax
    test eax, eax
    setz byte [fb_hide]
    jz .h
    call fb_redraw
.h:
    NEXT

; CURSOR! ( cell -- ) the cursor to a cell, row * 80 + col: the CRTC on a
; BIOS boot, the drawn cursor on a UEFI framebuffer; off the screen, none
DEFCODE "CURSOR!", CURSOR_STORE, 0
    pop eax
    call cursor_to
    NEXT

; CURSOR-CELL ( -- addr ) the cell CURSOR! last set (-1: none)
DEFVAR "CURSOR-CELL", CURSOR_CELL_VAR, fb_cursor

; ---------------------------------------------------------------------------
; HAL slice 1 (docs/TASK_HAL_DISPLAY.md): a rebindable naming contract.
; HAL-VECTOR ( "name" -- ) lays down a word whose code field is DOVEC; its
; body is [binding cell address | header | next vector | own cell].  An
; ordinary vector's binding cell is its own fourth cell; HAL-VECTOR-AT
; ( addr "name" -- ) puts a vector over an existing cell (slice 2: the
; kernel's block writer and reader cells, BLK-WRITE-CELL / BLK-READ-CELL),
; so the vector formalizes the cell instead of duplicating it.  Calling it
; enters the bound word (two fetches, one jump).  Unbound (xt 0): `<name>: HAL vector not
; bound`, then the abort path an undefined word takes.  HAL-HEAD ( -- addr )
; is the chain of every vector, newest first.  hal.fth holds BIND, HAL-SET,
; HAL-GET, HAL-LIST and the contracts.  Direct @ ! C@ C! INB OUTB stay as
; they are: a binding is a convenience, never a wall.
; ---------------------------------------------------------------------------
hal_head:   dd 0

code_DOVEC:                         ; EAX = this vector's XT
    mov ebx, [eax + 4]              ; its binding cell
    mov ebx, [ebx]                  ; the bound XT
    test ebx, ebx
    jz .unbound
    mov eax, ebx
    jmp [eax]                       ; enter it, as NEXT would
.unbound:
    mov ebx, [eax + 8]              ; the vector's header: link, len, name
    movzx ecx, byte [ebx + 4]
    and ecx, F_LENMASK
    lea esi, [ebx + 5]
.name:
    lodsb
    call print_char
    loop .name
    mov esi, msg_unbound
    call print_string
    jmp abort_common

DEFCODE "HAL-VECTOR", HAL_VECTOR, 0
    call word_
    call create_
    mov eax, [VAR_HERE]
    lea ecx, [eax + 16]             ; its own cell
    mov dword [ecx], 0              ; unbound
    call hal_lay
    NEXT

DEFCODE "HAL-VECTOR-AT", HAL_VECTOR_AT, 0
    call word_
    call create_
    mov eax, [VAR_HERE]
    pop ecx                         ; the existing binding cell
    mov dword [eax + 16], 0
    call hal_lay
    NEXT

hal_lay:                            ; EAX = the new XT, ECX = its binding cell
    mov dword [eax], code_DOVEC
    mov [eax + 4], ecx
    mov ecx, [VAR_LATEST]
    mov [eax + 8], ecx              ; its header, for the unbound message
    mov ecx, [hal_head]
    mov [eax + 12], ecx             ; the chain
    mov [hal_head], eax
    add dword [VAR_HERE], 20
    ret

DEFCONST "BLK-WRITE-CELL", BLK_WRITE_CELL, BLK_WRITE_VEC
DEFCONST "BLK-READ-CELL", BLK_READ_CELL, BLK_READ_VEC

DEFCODE "HAL-HEAD", HAL_HEAD, 0
    push hal_head
    NEXT

; MARKER - ( "name" -- ) a checkpoint: running NAME puts the dictionary
; back as it was before NAME, NAME itself gone, or refuses.  The body:
; lo (NAME's header: what is freed is [lo, HERE)), n, then n pairs of a
; cell and the value to put back: LATEST, the vector chain's head,
; FORTH's newest word, and the newest word of every vocabulary there is,
; found by walking each chain for vocabularies, those defined inside
; another among them.  The check before the roll back is Forth
; (MARKER-CHECK), bound at 'MARKER; with none bound MARKER makes nothing.
marker_hook:    dd 0
msg_no_marker:  db 'MARKER: load MARKER-CHECK first', 13, 10, 0
msg_marker_lent: db 'MARKER: region lent', 13, 10, 0

code_DOMARK:                        ; EAX = the marker's XT
    lea ecx, [eax + 4]
    mov edx, esp
    push ecx                        ; its body
    push edx                        ; the data stack as the caller left it
    push ebp                        ; and the return stack
    mov eax, [marker_hook]
    test eax, eax
    jz .none
    jmp [eax]
.none:                              ; the check was unbound: refuse
    mov esi, msg_no_marker
.say:
    call print_string
    jmp abort_common

DEFCODE "MARKER", MARKER, 0
    call word_
    cmp dword [VAR_DICT_HERE0], 0
    jne .lent
    cmp dword [marker_hook], 0
    jne .make
    push esi
    mov esi, msg_no_marker
    call print_string
    pop esi
    NEXT
.make:
    push dword [VAR_LATEST]
    call create_
    mov edi, [VAR_HERE]             ; the marker's XT
    mov ebx, [VAR_LATEST]           ; its header: lo
    mov dword [edi], code_DOMARK
    mov [edi + 4], ebx
    add edi, 12                     ; the pairs
    mov dword [edi], VAR_LATEST
    pop dword [edi + 4]
    add edi, 8
    mov eax, hal_head
    call .pair
    mov edx, edi                    ; the first chain to walk: FORTH's
    mov eax, VAR_FORTH_LATEST
    call .pair
.chain:
    cmp edx, edi
    jae .done
    mov ecx, [edx + 4]
    add edx, 8
.word:
    jecxz .chain
    movzx eax, byte [ecx + 4]
    and eax, F_LENMASK
    lea eax, [ecx + eax + 8]
    and eax, ~3                     ; its code field
    cmp dword [eax], DOVOC
    jne .next
    add eax, 4                      ; a vocabulary: its cell
    call .pair
.next:
    mov ecx, [ecx]
    jmp .word
.done:
    mov eax, [VAR_HERE]
    mov [VAR_HERE], edi
    sub edi, eax
    sub edi, 12
    shr edi, 3
    mov [eax + 8], edi              ; n
    NEXT
.lent:                              ; a region is lent: refuse
    mov esi, msg_marker_lent
    jmp code_DOMARK.say
.pair:                              ; EAX = a cell: it and its value
    call dict_pair_
    mov [edi], eax
    mov eax, [eax]
    cmp eax, ebx                    ; the marker's own header:
    jne .put
    mov eax, [ebx]                  ; what it links to
.put:
    mov [edi + 4], eax
    add edi, 8
    ret

; UNMARK - ( body -- ) put back every pair of a marker's body, and HERE
DEFCODE "UNMARK", UNMARK, 0
    pop ebx
    mov ecx, [ebx + 4]
    lea edx, [ebx + 8]
.put:
    jecxz .here
    mov eax, [edx]
    mov edi, [edx + 4]
    mov [eax], edi
    add edx, 8
    dec ecx
    jmp .put
.here:
    mov eax, [ebx]
    mov [VAR_HERE], eax
    NEXT

DEFVAR "'MARKER", MARKER_HOOK, marker_hook

; DICT-HOME - ( -- a ) give back a lent region, if one is lent; a: the
; cells of the dictionary's bounds (see VAR_DICT_LO)
DEFCODE "DICT-HOME", DICT_HOME, 0
    call dict_home_
    push ebx
    NEXT
DEFCONST "DOMARK", DOMARK_CONST, code_DOMARK

; HAL phase 0 (docs/TASK_HAL_DISCOVERY.md): read-only discovery.
; CPUID ( leaf subleaf -- eax ebx ecx edx )
DEFCODE "CPUID", CPUID, 0
    pop ecx
    pop eax
    cpuid
    push eax
    push ebx
    push ecx
    push edx
    NEXT

; MB2-RSDP ( -- addr|0 ) / MB2-SMBIOS ( -- addr|0 ): the copies of the ACPI
; RSDP and the SMBIOS entry point GRUB passed on a multiboot2 boot
DEFCODE "MB2-RSDP", MB2_RSDP, 0
    xor eax, eax
    cmp byte [mb2_rsdp_len], 0
    je .none
    mov eax, mb2_rsdp
.none:
    push eax
    NEXT

; MB2-MEMTYPE ( addr -- type ): its type in the multiboot2 memory map kept
; at boot (1 available, 2 reserved, 3 ACPI reclaimable, 4 ACPI NVS, 5 bad),
; 0 = not in it.  MB2-OWNED ( addr -- 0|n ): 1-2 the kernel window, 3 the
; module, 0 not ForthOS's.  MB2-MMAP ( -- addr n ): the kept copy, [base,
; end, type] each; n = 0 without a multiboot2 map (docs/TASK_HAL_FWMEM.md)
DEFCODE "MB2-MEMTYPE", MB2_MEMTYPE, 0
    pop eax
    call mb2_memtype
    push eax
    NEXT

DEFCODE "MB2-OWNED", MB2_OWNED, 0
    pop eax
    call mb2_owned
    push eax
    NEXT

; MB2-OWNED-IN ( addr len -- 0|1-3 ): the first owned range (as MB2-OWNED
; numbers them) that the bytes [addr, addr+len) overlap; len 0 is the
; address alone.  The end saturates at 4 GiB: a range never wraps to 0.
DEFCODE "MB2-OWNED-IN", MB2_OWNED_IN, 0
    pop ecx                             ; len
    pop eax                             ; addr
    push esi
    push ebx
    mov edx, eax                        ; EDX = the last byte
    jecxz .last
    dec ecx
    add edx, ecx
    jnc .last
    mov edx, 0xFFFFFFFF
.last:
    mov esi, mb2_windows
    xor ecx, ecx
.l:
    inc ecx
    cmp ecx, MB2_NOWNED
    ja .none
    mov ebx, [esi + 4]                  ; hi
    cmp ebx, [esi]
    jbe .n                              ; empty: [0, 0), the module on BIOS
    cmp eax, ebx
    jae .n                              ; starts at or past hi
    cmp edx, [esi]
    jb .n                               ; ends below lo
    mov eax, ecx
    jmp .r
.n:
    add esi, 8
    jmp .l
.none:
    xor eax, eax
.r:
    pop ebx
    pop esi
    push eax
    NEXT

DEFCODE "MB2-MMAP", MB2_MMAP, 0
    push mb2_mmap
    push dword [mb2_mmap_n]
    NEXT

; MMAP-FROM ( -- 0|1|2 ): where the kept map came from: 0 none, 1 multiboot2,
; 2 E820 (vbe_stub).  RAM-USABLE ( -- u ): every type-1 byte below 4 GiB in
; the kept map (figure a, ruling U2); 0 with no map (OV-SIZE faults on
; that, D6).  First each fixed row (fixed_rows) must lie in type-1 memory
; or in the UEFI boot module's final range (K1); the first that does not:
; "RAM too small for
; memory map <lo>-<last> hits <base>-<last> type <t>" (or "hits no entry at
; <addr>") and an abort (private TASK_X64_FIRST_LEAF 67, rulings U1, D3,
; K1).
; The rows docs/ARCHITECTURE.md tags [fixed] from 1 MB to 0x3400000, [lo,
; hi) each: FE-BUF, XQ-DIR, the overlay's store and area.  The UEFI boot
; module is [placed] by the kernel itself at boot (MB2-FIT: its usual slot
; 0x400000, else the first fit; private TASK_X64_FIRST_LEAF 70).  The rows
; above 8 MB (FILE-BROWSER's NTFS maps, S3a's block, the twin, the
; application region) are [placed]: REGION gives their bases
; when their vocabularies load (private FUTURE-TODO 59, owner rulings P1,
; R4).  RAM-USABLE checks each fixed row lies in type-1 memory or in
; [mb2_mod_start, mb2_mod_end), the boot module, which mb2_entry moved
; there only over available memory; [0, 0) on a BIOS boot (rulings U1, K1:
; windows 1 and 2 are claims, not loads, and would hide firmware memory
; under the rows below 400000h).  A row added to the map is added here;
; test_doc_drift gate E checks the two agree.
    align 4
fixed_rows:
    dd 0x00210000, 0x00220000
    dd 0x00220000, 0x0022C000
    dd 0x0022C000, 0x00240000
    dd 0x00240000, 0x00300000
    dd 0x00300000, 0x00400000
fixed_rows_end:
ram_row:        dd 0                    ; RAM-USABLE's refusal: the row,
ram_ent:        dd 0                    ; the kept entry (0 = none), and
ram_at:         dd 0                    ; the first address not covered

; mmap_entry: EAX = an address -> EDI = the kept entry holding it, 0 = none.
; Keeps every other register.
mmap_entry:
    push ecx
    mov edi, mb2_mmap
    mov ecx, [mb2_mmap_n]
.l:
    jecxz .none
    cmp eax, [edi]
    jb .n
    cmp eax, [edi + 4]
    jb .r
.n:
    add edi, 12
    dec ecx
    jmp .l
.none:
    xor edi, edi
.r:
    pop ecx
    ret

; DICT-CEIL ( -- u ): the dictionary's ceiling this boot (dict_ceil_set):
; the limit dict_home_ gives once the boot's stream is done.
DEFCODE "DICT-CEIL", DICT_CEIL, 0
    push dword [dict_ceil]
    NEXT

; DICT-HOLE ( -- lo hi ): the gap the dictionary steps over, 0 0 if none.
DEFCODE "DICT-HOLE", DICT_HOLE, 0
    push dword [dict_hole]
    push dword [dict_hole + 4]
    NEXT

DEFCODE "MMAP-FROM", MMAP_FROM, 0
    movzx eax, byte [mmap_from]
    push eax
    NEXT

DEFCODE "RAM-USABLE", RAM_USABLE, 0
    xor eax, eax
    cmp byte [mmap_from], 0
    je .push
    push esi
    mov ebx, fixed_rows
.row:
    cmp ebx, fixed_rows_end
    jae .sum
    mov eax, [ebx]                      ; the first address not yet covered
.walk:
    cmp eax, [ebx + 4]
    jae .next
    call mmap_entry
    test edi, edi
    jz .own
    cmp dword [edi + 8], 1
    jne .own
    mov eax, [edi + 4]                  ; past this type-1 entry
    jmp .walk
.own:
    mov edx, eax
    cmp eax, [mb2_mod_start]            ; the boot module, [start, end)
    jb .refuse
    cmp eax, [mb2_mod_end]
    jae .refuse
    mov eax, [mb2_mod_end]              ; past the module
    jmp .walk
.next:
    add ebx, 8
    jmp .row
.sum:
    xor eax, eax
    mov esi, mb2_mmap
    mov ecx, [mb2_mmap_n]
.s:
    jecxz .done
    cmp dword [esi + 8], 1
    jne .s2
    add eax, [esi + 4]
    sub eax, [esi]
.s2:
    add esi, 12
    dec ecx
    jmp .s
.done:
    pop esi
.push:
    push eax
    NEXT
.refuse:
    mov [ram_row], ebx
    mov [ram_ent], edi
    mov [ram_at], edx
    mov esi, msg_ram_small
    call print_string
    mov ebx, [ram_row]
    mov eax, [ebx]
    call print_hex
    mov al, '-'
    call print_char
    mov ebx, [ram_row]
    mov eax, [ebx + 4]
    dec eax
    call print_hex
    mov esi, msg_ram_hits
    call print_string
    mov edi, [ram_ent]
    test edi, edi
    jz .noent
    mov eax, [edi]
    call print_hex
    mov al, '-'
    call print_char
    mov edi, [ram_ent]
    mov eax, [edi + 4]
    dec eax
    call print_hex
    mov esi, msg_ram_type
    call print_string
    mov edi, [ram_ent]
    mov eax, [edi + 8]
    call print_hex
    jmp .crlf
.noent:
    mov esi, msg_ram_none
    call print_string
    mov eax, [ram_at]
    call print_hex
.crlf:
    mov esi, msg_crlf_ram
    call print_string
    pop esi
    jmp abort_common

; REGION ( usual size c-addr u -- base ): a placed region's base (private
; FUTURE-TODO 59, owner rulings P3, A1, A4).  a) a name already placed:
; its base, no new entry (RELOAD-VOCAB).  b) else the usual slot, when
; [usual, usual+size) lies in type-1 memory and overlaps no fixed row and
; no placed region.  c) else first fit from 800000h up on 64 KB
; boundaries, by the same test.  d) else "RAM too small for <name> size
; <size> largest gap <gap>" (the longest run of free 64 KB granules from
; 800000h; kept in REGIONS) and an abort.  With no map (MMAP-FROM 0) only
; the overlaps are checked: the usual slot is taken as today.  The same
; machine and load order give the same bases; where every usual slot fits
; (>= 52 MB) they are today's addresses.  REGION-FIXED (ruling A2): the
; usual slot or "<name> region taken", never first fit.  Names 1-15
; characters ("region name not 1-15 characters"); 8 regions ("region table
; full at <name>").  REGION? ( c-addr u -- base -1 | 0 ).  REGIONS ( -- a ):
; the count, the last refusal's size and gap, its name (16 B, counted),
; then 8 entries of 24 B: base, size, name (16 B, counted).
REGION_MAX      equ 8
    align 4
region_n:       dd 0
region_rsz:     dd 0
region_rgap:    dd 0
region_rname:   times 16 db 0
region_ents:    times REGION_MAX * 24 db 0
rg_usual:       dd 0
rg_size:        dd 0
rg_run:         dd 0
rg_start:       dd 0
rg_best:        dd 0
rg_fixed:       db 0
    align 4
rg_name:        times 16 db 0

; rg_take: EBX = c-addr, ECX = u -> rg_name, counted and zero-padded; CF
; set when u is 0 or over 15.
rg_take:
    push edi
    xor eax, eax
    mov [rg_name], eax
    mov [rg_name + 4], eax
    mov [rg_name + 8], eax
    mov [rg_name + 12], eax
    test ecx, ecx
    jz .bad
    cmp ecx, 15
    ja .bad
    mov [rg_name], cl
    push esi
    mov esi, ebx
    mov edi, rg_name + 1
    cld
    rep movsb
    pop esi
    pop edi
    clc
    ret
.bad:
    pop edi
    stc
    ret

; rg_find: rg_name -> EDI = its entry, 0 = none.
rg_find:
    push ecx
    push eax
    mov edi, region_ents
    mov ecx, [region_n]
.l:
    jecxz .none
    mov eax, [edi + 8]
    cmp eax, [rg_name]
    jne .n
    mov eax, [edi + 12]
    cmp eax, [rg_name + 4]
    jne .n
    mov eax, [edi + 16]
    cmp eax, [rg_name + 8]
    jne .n
    mov eax, [edi + 20]
    cmp eax, [rg_name + 12]
    je .r
.n:
    add edi, 24
    dec ecx
    jmp .l
.none:
    xor edi, edi
.r:
    pop eax
    pop ecx
    ret

; rg_free: EAX = a, ECX = size -> CF clear when [a, a+size) is below 4 GiB,
; overlaps no fixed row, nothing in fit_keep (the kernel, its stacks, the
; info block, the windows, the boot module's final range) and no placed
; region, and (with a map) lies in type-1 memory; CF set otherwise.  Keeps
; EAX and ECX.
rg_free:
    push ebx
    push ecx
    push edx
    push edi
    mov edx, eax
    add edx, ecx                        ; the end
    jc .no
    mov ebx, fixed_rows
    mov edi, fixed_rows_end
    call rg_pairs
    jc .no
    mov ebx, fit_keep
    mov edi, mb2_mod_end + 4
    call rg_pairs
    jc .no
    mov ebx, region_ents
    mov edi, [region_n]
.pl:
    test edi, edi
    jz .m
    mov ecx, [ebx]
    add ecx, [ebx + 4]
    cmp eax, ecx
    jae .pn
    cmp [ebx], edx
    jb .no
.pn:
    add ebx, 24
    dec edi
    jmp .pl
.m:
    cmp byte [mmap_from], 0
    je .yes
    mov ecx, eax                        ; the first address not yet covered
.w:
    cmp ecx, edx
    jae .yes
    xchg eax, ecx
    call mmap_entry
    xchg eax, ecx
    test edi, edi
    jz .no
    cmp dword [edi + 8], 1
    jne .no
    mov ecx, [edi + 4]                  ; past this type-1 entry
    jmp .w
.yes:
    clc
    jmp .r
.no:
    stc
.r:
    pop edi
    pop edx
    pop ecx
    pop ebx
    ret

; rg_pairs: EBX -> [lo, hi) pairs up to EDI; CF set when one meets
; [EAX, EDX).  Keeps every register but EBX.
rg_pairs:
    cmp ebx, edi
    jae .none
    cmp eax, [ebx + 4]
    jae .n
    cmp [ebx], edx
    jb .hit
.n:
    add ebx, 8
    jmp rg_pairs
.none:
    clc
    ret
.hit:
    stc
    ret

; rg_fit: EAX = the first address, ECX = size -> CF clear and EAX = the
; first base on a 64 KB boundary from there with [base, base+size) free by
; rg_free, a granule at a time (REGION's first fit, and MB2-FIT's); CF set
; past 4 GiB, rg_best = the longest run of free granules.  Keeps ECX.
rg_fit:
    push edx
    xor edx, edx
    mov [rg_run], edx
    mov [rg_best], edx
.g:
    push ecx
    mov ecx, 0x10000
    call rg_free
    pop ecx
    jc .gap
    cmp dword [rg_run], 0
    jne .grow
    mov [rg_start], eax
.grow:
    add dword [rg_run], 0x10000
    cmp [rg_run], ecx
    jae .first
    jmp .step
.gap:
    mov edx, [rg_run]
    cmp edx, [rg_best]
    jbe .zero
    mov [rg_best], edx
.zero:
    mov dword [rg_run], 0
.step:
    add eax, 0x10000
    jnz .g
    mov edx, [rg_run]                   ; past 4 GiB: none
    cmp edx, [rg_best]
    jbe .none
    mov [rg_best], edx
.none:
    pop edx
    stc
    ret
.first:
    mov eax, [rg_start]
    pop edx
    clc
    ret

; mb2_fit: EAX = size -> EAX = where the boot module goes, 0 = nowhere: the
; usual slot MB2_FIT_FROM when it is free by rg_free, else rg_fit from
; there; 0 with no map.  The boot's move calls it with the module's range
; unset (its source may be overlapped; the copy is overlap-safe); MB2-FIT
; ( size -- addr | 0 ) runs it after boot, the module placed, and names a
; refusal (private TASK_X64_FIRST_LEAF 70, rulings AG1, AG4b, AG7).  Keeps
; ECX and ESI.
mb2_fit:
    push ecx
    mov ecx, eax
    xor eax, eax
    cmp byte [mmap_from], 0
    je .r
    mov eax, MB2_FIT_FROM
    call rg_free
    jnc .r
    call rg_fit
    jnc .r
    xor eax, eax
.r:
    pop ecx
    ret

DEFCODE "MB2-FIT", MB2_FIT, 0
    pop eax
    push esi
    mov ecx, eax
    call mb2_fit
    test eax, eax
    jnz .r
    push eax
    push ecx
    mov esi, mb2_msg_refused
    call print_string
    mov esi, mb2_msg_nofit
    call print_string
    pop eax
    call print_hex
    mov esi, mb2_msg_close1
    call print_string
    mov esi, msg_crlf_ram
    call print_string
    pop eax
.r:
    pop esi
    push eax
    NEXT

; rg_pname: prints rg_name.
rg_pname:
    movzx ecx, byte [rg_name]
    mov ebx, rg_name + 1
.l:
    jecxz .r
    mov al, [ebx]
    call print_char
    inc ebx
    dec ecx
    jmp .l
.r:
    ret

DEFCODE "REGION", RGN, 0
    mov byte [rg_fixed], 0
    jmp region_common

DEFCODE "REGION-FIXED", RGN_FIXED, 0
    mov byte [rg_fixed], 1
    jmp region_common

DEFCODE "REGION?", RGN_Q, 0
    pop ecx
    pop ebx
    call rg_take
    jc .no
    call rg_find
    test edi, edi
    jz .no
    push dword [edi]
    push dword -1
    NEXT
.no:
    push dword 0
    NEXT

DEFCODE "REGIONS", RGN_TAB, 0
    push dword region_n
    NEXT

region_common:
    pop ecx                             ; u
    pop ebx                             ; c-addr
    pop eax
    mov [rg_size], eax
    pop eax
    mov [rg_usual], eax
    call rg_take
    jc .long
    call rg_find                        ; a) placed already
    test edi, edi
    jz .new
    push dword [edi]
    NEXT
.new:
    cmp dword [region_n], REGION_MAX
    jae .full
    mov eax, [rg_usual]                 ; b) the usual slot
    mov ecx, [rg_size]
    call rg_free
    jnc .take
    cmp byte [rg_fixed], 0
    jne .taken
    mov eax, 0x800000                   ; c) first fit from 800000h
    call rg_fit
    jnc .take
    mov eax, [rg_size]                  ; d) refused
    mov [region_rsz], eax
    mov eax, [rg_best]
    mov [region_rgap], eax
    mov eax, [rg_name]
    mov [region_rname], eax
    mov eax, [rg_name + 4]
    mov [region_rname + 4], eax
    mov eax, [rg_name + 8]
    mov [region_rname + 8], eax
    mov eax, [rg_name + 12]
    mov [region_rname + 12], eax
    mov esi, msg_rg_small
    call print_string
    call rg_pname
    mov esi, msg_rg_size
    call print_string
    mov eax, [rg_size]
    call print_hex
    mov esi, msg_rg_gap
    call print_string
    mov eax, [rg_best]
    call print_hex
    jmp .crlf
.take:
    mov edi, [region_n]
    imul edi, edi, 24
    add edi, region_ents
    mov [edi], eax
    mov edx, [rg_size]
    mov [edi + 4], edx
    mov edx, [rg_name]
    mov [edi + 8], edx
    mov edx, [rg_name + 4]
    mov [edi + 12], edx
    mov edx, [rg_name + 8]
    mov [edi + 16], edx
    mov edx, [rg_name + 12]
    mov [edi + 20], edx
    inc dword [region_n]
    push eax
    NEXT
.taken:
    call rg_pname
    mov esi, msg_rg_taken
    call print_string
    jmp .crlf
.full:
    mov esi, msg_rg_full
    call print_string
    call rg_pname
    jmp .crlf
.long:
    mov esi, msg_rg_long
    call print_string
.crlf:
    mov esi, msg_crlf_ram
    call print_string
    jmp abort_common

; MB2-EFI-ST ( -- addr|0 ): the EFI system table GRUB passed (UEFI boot);
; its configuration table holds the SMBIOS entry point when GRUB passed no
; SMBIOS tag (GRUB 2.12 under OVMF passes none, measured 2026-10-12)
DEFCODE "MB2-EFI-ST", MB2_EFI_ST, 0
    push dword [mb2_efi_st]
    NEXT

DEFCODE "MB2-SMBIOS", MB2_SMBIOS, 0
    xor eax, eax
    cmp byte [mb2_smbios_len], 0
    je .none
    mov eax, mb2_smbios
.none:
    push eax
    NEXT

; SP@ - ( -- addr ) Get current data stack pointer (diagnostic)
DEFCODE "SP@", SPFETCH, 0
    push esp
    NEXT

; SP! - ( addr -- ) Set data stack pointer (dangerous! diagnostic only)
DEFCODE "SP!", SPSTORE, 0
    pop esp
    NEXT

; CHAR - Get character code
; Usage: CHAR x ( -- c )
DEFCODE "CHAR", CHAR, 0
    call word_
    movzx eax, byte [word_buffer]
    push eax
    NEXT

; [CHAR] - Compile character literal
DEFCODE "[CHAR]", BRACKETCHAR, F_IMMEDIATE
    call word_
    movzx eax, byte [word_buffer]
    mov ebx, [VAR_HERE]
    mov dword [ebx], LIT
    mov [ebx + 4], eax
    add dword [VAR_HERE], 8
    NEXT

; ============================================================================
; String Words
; ============================================================================

; S" - Compile or interpret a string
; Reads string from TIB (works in both interactive and block mode).
; In interactive mode, read_line already filled TIB with the full line.
; In block mode, TIB points to the block buffer. Either way, we
; advance TOIN past the closing '"' to consume the string from input.
DEFCODE 'S"', SQUOTE, F_IMMEDIATE
    ; Check state
    mov eax, [VAR_STATE]
    test eax, eax
    jz .interpret
    ; Compile mode: layout is [DOSQUOTE XT][length][string bytes...][align]
    mov eax, [VAR_HERE]
    mov dword [eax], DOSQUOTE       ; Compile (S") XT
    add dword [VAR_HERE], 4
    ; Reserve space for length (patch after we know it)
    mov ebx, [VAR_HERE]             ; Save length cell address
    add dword [VAR_HERE], 4
    ; Copy string characters from TIB starting at TOIN
    mov edi, [VAR_HERE]
    xor ecx, ecx
    STR_SOURCE_CAP                  ; clobbers eax; before VAR_TIB load
    ; Skip leading space after S" (word_ leaves TOIN at the delimiter)
    mov edx, [VAR_TOIN]
    mov eax, [VAR_TIB]
    cmp byte [eax + edx], ' '
    jne .copy
    inc edx
.copy:
    ; Read next character from TIB
    movzx eax, byte [eax + edx]
    test eax, eax                  ; NUL = end of interactive line
    jz .endcopy
    inc edx
    cmp al, '"'
    je .endcopy
    ; Ceiling guard on the DESTINATION, at the mutation site itself:
    ; refuse before the stosb that would land at DICT_LIMIT.  With
    ; the block-boundary stop below capping the source walk, this is
    ; unreachable by construction (the INTERPRET backstop refuses the
    ; token before a capped laydown can reach here); to be proven
    ; live once by the DICT_BACKSTOP=0 build (test's --backstop0
    ; mode).  Kept as defense in depth: this loop bypasses
    ; comma_/C, and their guards.  The -8 reserves the epilogue --
    ; but for the SUCCESSFUL exit, not the refusal: this guard
    ; jumps to dict_full_ (print + ABORT, no epilogue).  The path
    ; that needs the reservation is a closing quote found with edi
    ; just under the guard: .endcopy aligns HERE (adds nothing past
    ; a 4-aligned bound) and ." / ABORT" then store a trailing XT
    ; (4 bytes) with no guard of their own -- under a bare
    ; DICT_LIMIT guard that XT lands up to 4 bytes past the limit.
    ; Minimal reservation is 4; 8 = one spare cell, kept uniform
    ; across all three sites (S" itself lays no trailing XT).
    call dict_str_
    stosb
    inc ecx
    mov eax, [VAR_TIB]
    ; Source-bound stop, same predicate at all four sites (three
    ; compile loops + the interpret branch below): when the source
    ; is a 1KB block buffer an unterminated quote must stop at
    ; BLOCK_SIZE instead of walking into the neighbouring buffer
    ; (the trailing NUL that LOAD plants is clobbered when a nested
    ; load recycles the neighbour -- the normal --> / THRU vocab
    ; path).  The cap comes from STR_SOURCE_CAP's source-identity
    ; test, NOT from VAR_BLK: BLK=1 is also the boot embed stream's
    ; state, and capping that multi-KB walk at 1024 broke boot
    ; (see VAR_STR_CAP's comment).
    cmp edx, [VAR_STR_CAP]
    jl .copy
    ; Named refusal, not a silent fall-through to .endcopy: an
    ; unterminated quote at the block boundary means the source is
    ; malformed, and what a silent stop would compile -- a
    ; truncated string -- persists into the loaded vocabulary and
    ; surfaces later, far from its cause (bug_squote_blk_truncate).
    ; The asymmetry with the interactive NUL-end (jz .endcopy
    ; above), which stays a silent truncation, is deliberate and
    ; has a reason: at the prompt the operator sees the truncated
    ; string echo immediately and can retype the line; in block
    ; source nobody is watching the laydown.  string_unterm_
    ; shares dict_refuse_'s print+ABORT tail, so BLK/STATE reset
    ; and the load stops here instead of compiling a lie.
    jmp string_unterm_
.endcopy:
    mov [VAR_TOIN], edx
    ; Patch the length
    mov [ebx], ecx
    ; Align HERE past string data
    mov eax, edi
    add eax, 3
    and eax, ~3
    mov [VAR_HERE], eax
    NEXT
.interpret:
    ; Interpret mode: read string to temp buffer from TIB
    mov edi, string_buffer
    xor ecx, ecx
    STR_SOURCE_CAP                  ; clobbers eax; before VAR_TIB load
    ; Skip leading space after S"
    mov edx, [VAR_TOIN]
    mov eax, [VAR_TIB]
    cmp byte [eax + edx], ' '
    jne .interp_copy
    inc edx
.interp_copy:
    ; Read next character from TIB
    movzx eax, byte [eax + edx]
    test eax, eax                  ; NUL = end of interactive line
    jz .interp_done
    inc edx
    cmp al, '"'
    je .interp_done
    stosb
    inc ecx
    mov eax, [VAR_TIB]
    ; Source-bound stop -- same source-identity predicate as the
    ; compile loop above (see the comment there).  This branch stays
    ; a SILENT stop, unlike the compile loops' string_unterm_
    ; refusal: the interpret-mode truncation under BLK is the still-
    ; open bug_squote_blk_truncate, whose own red-first fix is owed
    ; separately -- this edit only removes the VAR_BLK pun from its
    ; predicate, it does not close that bug.
    cmp edx, [VAR_STR_CAP]
    jl .interp_copy
.interp_done:
    mov [VAR_TOIN], edx
    push dword string_buffer
    push ecx
    NEXT

; Runtime (S")
DEFCODE '(S")', DOSQUOTE, 0
    lodsd                      ; Get length
    push esi                   ; String address
    push eax                   ; Length
    add esi, eax               ; Skip past string
    add esi, 3
    and esi, ~3                ; Align
    NEXT

; ." - Print string (always compile mode, since it's IMMEDIATE)
; Reads string from TIB, same as S" above.
DEFCODE '."', DOTQUOTE, F_IMMEDIATE
    ; Interpret mode: print the string now and lay nothing down.
    cmp dword [VAR_STATE], 0
    jne .compile
    mov bl, '"'
    jmp print_parsed
.compile:
    ; Layout: [DOSQUOTE XT][length][string bytes...][align][TYPE XT]
    mov eax, [VAR_HERE]
    mov dword [eax], DOSQUOTE       ; Compile (S") XT
    add dword [VAR_HERE], 4
    ; Reserve space for length
    mov ebx, [VAR_HERE]             ; Save length cell address
    add dword [VAR_HERE], 4
    ; Copy string characters from TIB
    mov edi, [VAR_HERE]
    xor ecx, ecx
    STR_SOURCE_CAP                  ; clobbers eax; before VAR_TIB load
    ; Skip leading space after ."
    mov edx, [VAR_TOIN]
    mov eax, [VAR_TIB]
    cmp byte [eax + edx], ' '
    jne .copy
    inc edx
.copy:
    ; Read next character from TIB
    movzx eax, byte [eax + edx]
    test eax, eax                  ; NUL = end of interactive line
    jz .done
    inc edx
    cmp al, '"'
    je .done
    ; Destination ceiling + block-boundary stop: same pair as SQUOTE's
    ; compile loop, same reasons (see the comment there) -- this loop
    ; bypasses comma_/C, and their guards, and in block mode the
    ; source is a 1KB block buffer, not a NUL-terminated TIB line.
    call dict_str_
    stosb
    inc ecx
    mov eax, [VAR_TIB]
    ; Source-bound stop from STR_SOURCE_CAP's source-identity test,
    ; not VAR_BLK -- same predicate, same reasons as SQUOTE's
    ; compile loop (see the comment there).
    cmp edx, [VAR_STR_CAP]
    jl .copy
    ; Named refusal for block-boundary exhaustion -- same refusal,
    ; same interactive/block asymmetry, same reasons as SQUOTE's
    ; compile loop (see the comment there).
    jmp string_unterm_
.done:
    mov [VAR_TOIN], edx
    ; Patch length
    mov [ebx], ecx
    ; Align HERE past string data
    mov eax, edi
    add eax, 3
    and eax, ~3
    mov [VAR_HERE], eax
    ; Compile TYPE
    mov eax, [VAR_HERE]
    mov dword [eax], TYPE
    add dword [VAR_HERE], 4
    NEXT

; ============================================================================
; ABORT / ABORT" - Forth-83 error exit
; ============================================================================

; ABORT ( -- ) Empty the data stack and re-enter the interpreter.
; ABORT also does the work of QUIT. This kernel has no QUIT word --
; its interpreter loop is the cold_start thread -- so "re-enter the
; interpreter" means resetting the return stack and pointing IP there.
; VAR_TIB must go back to TIB_START: read_line always fills TIB_START,
; so aborting out of a block LOAD (where VAR_TIB is the block buffer)
; would otherwise parse the stale buffer forever.
DEFCODE "ABORT", ABORT, 0
    jmp abort_common            ; one route: roll-back, ABORT-HOOK, embed message

; (ABORT") ( flag c-addr u -- ) Compiled runtime for ABORT".
; The message is laid down by (S"), exactly as ." does it, so (S")
; has already advanced IP past the inline string before this word
; runs. That is why this word reads no inline data of its own and
; both paths below leave IP correct.
DEFCODE '(ABORT")', PAREN_ABORTQ, 0
    pop ecx                     ; Length
    pop edx                     ; Address
    pop eax                     ; Flag
    test eax, eax
    jz .no_abort                ; False: nothing printed, carry on
    ; True: ESI (Forth IP) is free to clobber -- code_ABORT
    ; reloads it with cold_start.
    mov esi, edx
    test ecx, ecx
    jz .fired
.loop:
    lodsb
    call print_char
    loop .loop
.fired:
    mov al, 13
    call print_char
    mov al, 10
    call print_char
    jmp code_ABORT
.no_abort:
    NEXT

; ABORT" - IMMEDIATE, compile-only.
; Layout: [(S") XT][length][string bytes...][align][(ABORT") XT]
; Identical to ." except for the XT compiled after the string, so
; the two stay on one string convention rather than two.
DEFCODE 'ABORT"', ABORTQUOTE, F_IMMEDIATE
    mov eax, [VAR_HERE]
    mov dword [eax], DOSQUOTE       ; Compile (S") XT
    add dword [VAR_HERE], 4
    ; Reserve space for length
    mov ebx, [VAR_HERE]             ; Save length cell address
    add dword [VAR_HERE], 4
    ; Copy string characters from TIB
    mov edi, [VAR_HERE]
    xor ecx, ecx
    STR_SOURCE_CAP                  ; clobbers eax; before VAR_TIB load
    ; Skip leading space after ABORT"
    mov edx, [VAR_TOIN]
    mov eax, [VAR_TIB]
    cmp byte [eax + edx], ' '
    jne .copy
    inc edx
.copy:
    movzx eax, byte [eax + edx]
    test eax, eax                  ; NUL = end of interactive line
    jz .done
    inc edx
    cmp al, '"'
    je .done
    ; Destination ceiling + block-boundary stop: same pair as SQUOTE's
    ; compile loop, same reasons (see the comment there) -- this loop
    ; bypasses comma_/C, and their guards, and in block mode the
    ; source is a 1KB block buffer, not a NUL-terminated TIB line.
    call dict_str_
    stosb
    inc ecx
    mov eax, [VAR_TIB]
    ; Source-bound stop from STR_SOURCE_CAP's source-identity test,
    ; not VAR_BLK -- same predicate, same reasons as SQUOTE's
    ; compile loop (see the comment there).
    cmp edx, [VAR_STR_CAP]
    jl .copy
    ; Named refusal for block-boundary exhaustion -- same refusal,
    ; same interactive/block asymmetry, same reasons as SQUOTE's
    ; compile loop (see the comment there).
    jmp string_unterm_
.done:
    mov [VAR_TOIN], edx
    ; Patch length
    mov [ebx], ecx
    ; Align HERE past string data
    mov eax, edi
    add eax, 3
    and eax, ~3
    mov [VAR_HERE], eax
    ; Compile (ABORT") instead of TYPE -- the only difference from ."
    mov eax, [VAR_HERE]
    mov dword [eax], PAREN_ABORTQ
    add dword [VAR_HERE], 4
    NEXT

; ============================================================================
; Comments
; ============================================================================

; ( - Start comment until )
DEFCODE "(", PAREN, F_IMMEDIATE
    cmp dword [VAR_BLK], 0
    je .interactive_paren

    ; Block mode: scan block buffer for ')'
    mov eax, [VAR_TIB]
    mov ecx, [VAR_TOIN]
.block_scan:
    cmp ecx, BLOCK_SIZE
    jge .block_done
    movzx edx, byte [eax + ecx]
    inc ecx
    cmp edx, ')'
    jne .block_scan
.block_done:
    mov [VAR_TOIN], ecx
    NEXT

.interactive_paren:
    ; Interactive mode: the whole line is already in TIB (NUL-terminated);
    ; scan it for ')'. End of line ends the comment. (Reading keys here
    ; waited for input that never came: the serial-paren wedge.)
    mov eax, [VAR_TIB]
    mov ecx, [VAR_TOIN]
.iscan:
    movzx edx, byte [eax + ecx]
    test edx, edx
    jz .idone
    cmp edx, 13
    je .idone
    cmp edx, 10
    je .idone
    inc ecx
    cmp edx, ')'
    jne .iscan
.idone:
    mov [VAR_TOIN], ecx
    NEXT

; .( - ( "text<paren>" -- ) Print text up to ')' now, in either state
; (IMMEDIATE). Reads the current source like '(' does.
DEFCODE ".(", DOTPAREN, F_IMMEDIATE
    mov bl, ')'
    jmp print_parsed

; \ - Line comment (skip to end of current line)
; In block mode: advance >IN to next 64-char line boundary
; In interactive mode: advance >IN past end of TIB line
DEFCODE '\', BACKSLASH, F_IMMEDIATE
    cmp dword [VAR_BLK], 0
    je .interactive_skip

    ; Block mode: advance TOIN to next multiple of 64 (line boundary)
    mov eax, [VAR_TOIN]
    add eax, 63
    and eax, ~63               ; Round up to next 64-byte boundary
    cmp eax, BLOCK_SIZE
    jle .set_toin
    mov eax, BLOCK_SIZE        ; Cap at block size
.set_toin:
    mov [VAR_TOIN], eax
    NEXT

.interactive_skip:
    ; Interactive mode: skip remaining chars in TIB line
    mov eax, [VAR_TIB]
    mov ecx, [VAR_TOIN]
.scan:
    movzx edx, byte [eax + ecx]
    test edx, edx             ; NUL?
    jz .end_line
    cmp edx, 13               ; CR?
    je .end_line
    cmp edx, 10               ; LF?
    je .end_line
    inc ecx
    jmp .scan
.end_line:
    mov [VAR_TOIN], ecx
    NEXT

; ============================================================================
; Memory and Arithmetic Extensions
; ============================================================================

; CELLS - ( n -- n*cell )
DEFCODE "CELLS", CELLS, 0
    pop eax
    shl eax, 2                 ; Multiply by 4
    push eax
    NEXT

; CELL+ - ( addr -- addr+cell )
DEFCODE "CELL+", CELLPLUS, 0
    pop eax
    add eax, 4
    push eax
    NEXT

; CHARS - ( n -- n )  (In this implementation, chars = bytes)
DEFCODE "CHARS", CHARS, 0
    NEXT

; CHAR+ - ( addr -- addr+1 )
DEFCODE "CHAR+", CHARPLUS, 0
    pop eax
    inc eax
    push eax
    NEXT

; ALIGNED - ( addr -- aligned-addr )
DEFCODE "ALIGNED", ALIGNED, 0
    pop eax
    add eax, 3
    and eax, ~3
    push eax
    NEXT

; ALIGN - Align HERE
DEFCODE "ALIGN", FALIGN, 0
    mov eax, [VAR_HERE]
    add eax, 3
    and eax, ~3
    mov [VAR_HERE], eax
    NEXT

; MOVE - ( src dst u -- ) Copy u bytes
DEFCODE "MOVE", MOVE, 0
    PUSHRSP esi                ; Save Forth IP
    pop ecx                    ; count
    pop edi                    ; dst
    pop esi                    ; src
    rep movsb
    POPRSP esi                 ; Restore Forth IP
    NEXT

; ERASE - ( addr u -- ) Fill with zeros
DEFCODE "ERASE", ERASE, 0
    pop ecx                    ; count
    pop edi                    ; addr
    xor al, al
    rep stosb
    NEXT

; BLANK - ( addr u -- ) Fill with spaces
DEFCODE "BLANK", BLANK, 0
    pop ecx
    pop edi
    mov al, ' '
    rep stosb
    NEXT

; ============================================================================
; Numeric Output Extensions
; ============================================================================

; HEX - Set base to 16
DEFCODE "HEX", HEX, 0
    mov dword [VAR_BASE], 16
    NEXT

; DECIMAL - Set base to 10
DEFCODE "DECIMAL", DECIMAL, 0
    mov dword [VAR_BASE], 10
    NEXT

; U. - Print unsigned
DEFCODE "U.", UDOT, 0
    pop eax
    call print_unsigned
    mov al, ' '
    call print_char
    NEXT

; .R - Print right-justified in field
DEFCODE ".R", DOTR, 0
    pop ebx                    ; width
    pop eax                    ; number
    ; TODO: Implement proper right-justified printing
    call print_number
    NEXT

; --- Special ---

DEFCODE "BYE", BYE, 0
    ; Halt the system
    cli
    hlt
    jmp code_BYE

; ============================================================================
; Block Storage Words
; ============================================================================

; BLK - ( -- addr ) Address of variable holding current block# (0=keyboard)
DEFVAR "BLK", BLK, VAR_BLK

; SCR - ( -- addr ) Address of variable holding last LISTed block#
DEFVAR "SCR", SCR, VAR_SCR

; BLOCK - ( n -- addr ) Get buffer address for block n, reading from disk if needed
DEFCODE "BLOCK", BLOCK, 0
    pop eax                     ; block#
    call blk_find_buffer        ; EDI=buffer addr, EBX=header addr, CF=needs load
    jnc .cached
    call blk_read               ; returns only on a good read
.cached:
    push edi
    NEXT

; BUFFER - ( n -- addr ) Get buffer for block n without reading from disk
DEFCODE "BUFFER", BUFFER, 0
    pop eax                     ; block#
    call blk_find_buffer        ; EDI=buffer addr, EBX=header addr
    ; Mark valid without reading (caller will write the data)
    or dword [ebx + 4], BLK_BUF_FLAG_VALID
    push edi
    NEXT

; UPDATE - ( -- ) Mark current buffer as dirty (modified)
DEFCODE "UPDATE", UPDATE, 0
    mov eax, [BLK_BUF_CUR]     ; Current buffer index
    imul eax, BLK_HEADER_SIZE
    or dword [BLK_BUF_HEADERS + eax + 4], BLK_BUF_FLAG_DIRTY
    NEXT

; SAVE-BUFFERS - ( -- ) Write all dirty buffers to disk
DEFCODE "SAVE-BUFFERS", SAVEBUFFERS, 0
    PUSHRSP esi                 ; Defensive save (blk_flush_one preserves ESI)
%ifdef DEBUG_FLUSH
    push eax
    mov al, '['
    call serial_putchar
    mov al, 13
    call serial_putchar
    mov al, 10
    call serial_putchar
    pop eax
%endif
    mov ebx, BLK_BUF_HEADERS
    mov ecx, BLK_NUM_BUFFERS
.flush_loop:
    push ecx
    push ebx
    call blk_flush_one
    pop ebx
    pop ecx
    add ebx, BLK_HEADER_SIZE
    dec ecx
    jnz .flush_loop
%ifdef DEBUG_FLUSH
    push eax
    mov al, ']'
    call serial_putchar
    mov al, 13
    call serial_putchar
    mov al, 10
    call serial_putchar
    pop eax
%endif
    POPRSP esi
    NEXT

; EMPTY-BUFFERS - ( -- ) Discard all buffers (clear headers, no write)
DEFCODE "EMPTY-BUFFERS", EMPTYBUFFERS, 0
    mov edi, BLK_BUF_HEADERS
    mov ecx, BLK_NUM_BUFFERS
.clear_loop:
    mov dword [edi], 0xFFFFFFFF     ; block# = invalid
    mov dword [edi + 4], 0          ; flags = 0
    mov dword [edi + 8], 0          ; age = 0
    add edi, BLK_HEADER_SIZE
    dec ecx
    jnz .clear_loop
    NEXT

; DISCARD-BLOCK - ( blk# -- ) Drop block blk#'s buffer if cached, dirty or
; not, without writing it: a later BLOCK reads the medium again. For a
; caller that has just written blk# around the cache (MIRROR writes
; through the vector), so no stale copy is read or flushed over it.
DEFCODE "DISCARD-BLOCK", DISCARDBLOCK, 0
    pop eax
    mov edi, BLK_BUF_HEADERS
    mov ecx, BLK_NUM_BUFFERS
.scan:
    cmp [edi], eax
    jne .next
    mov dword [edi], 0xFFFFFFFF     ; block# = invalid
    mov dword [edi + 4], 0          ; flags = 0
.next:
    add edi, BLK_HEADER_SIZE
    dec ecx
    jnz .scan
    NEXT

; FLUSH - ( -- ) Save all dirty buffers then discard them
DEFWORD "FLUSH", FLUSH, 0
    dd SAVEBUFFERS
    dd EMPTYBUFFERS
    dd EXIT

; ============================================================================
; Block Write Vector — pluggable writer backend
; ============================================================================
; BLK_WRITE_VEC holds the XT of the active block writer.
; Writer contract: ( buf-addr blk# -- ior )  ior 0 = success, nonzero = fail.
; A writer may be a DEFCODE primitive or a Forth colon definition —
; blk_flush_one invokes it via execute_xt, which threads through EXECUTE
; so DOCOL words work (never `call` a CFA from asm; T-ALIAS lesson).
; Writers MUST NOT call block-layer words (BLOCK/BUFFER/SAVE-BUFFERS):
; blk_flush_one is not re-entrant.
; Boot default: (BLK-WRITE-ATA). Memdisk boot: (BLK-WRITE-NONE).

; (BLK-WRITE-ATA) - ( buf-addr blk# -- ior ) Default ATA PIO block writer.
; LBA = blk# * 2 + BLOCKS_LBA_BASE, two 512-byte sectors per block.
DEFCODE "(BLK-WRITE-ATA)", BLKWRITEATA, 0
    PUSHRSP esi                 ; ata_write_sector uses ESI as data source
    pop eax                     ; blk#
    pop esi                     ; buf-addr (source for rep outsw)
    shl eax, 1                  ; LBA = blk# * 2
    add eax, BLOCKS_LBA_BASE
    mov ebx, eax
    call ata_write_sector       ; clobbers EAX/ECX/EDX, advances ESI by 512
    jc .fail
    inc ebx                     ; second sector (EBX preserved across call)
    call ata_write_sector
    jc .fail
    POPRSP esi
    push dword 0                ; ior = 0: success
    NEXT
.fail:
    POPRSP esi
    push dword 1                ; ior = 1: ATA timeout/error (CF was set)
    NEXT

; (BLK-WRITE-NONE) - ( buf-addr blk# -- ior ) Always-fail stub.
; Installed at boot when BLK_IMAGE_BASE is set: PXE/memdisk boot has no
; block write path until a vocabulary installs one (e.g. AHCI).
DEFCODE "(BLK-WRITE-NONE)", BLKWRITENONE, 0
    pop eax
    pop eax
    push dword 1                ; ior = 1: no writer for this boot environment
    NEXT

; (BLK-WRITE-RAM) - ( buf-addr blk# -- ior ) Copy the block into the image's
; RAM copy (BLK_IMAGE_BASE, memdisk and UEFI boots), where BLOCK reads it:
; kept until reboot, never written to the medium. ior 1 with no RAM image or
; blk# past the image's BLK_IMAGE_BLOCKS. Never bound at boot: the
; fail-closed default (CARRIER-0b) stays, so a save never looks done when it
; will vanish at reboot. NET-DICT's NET-RECV-BLOCKS binds it for one receive
; and puts the writer it found back on every way out.
DEFCODE "(BLK-WRITE-RAM)", BLKWRITERAM, 0
    pop eax                     ; blk#
    pop edx                     ; buf-addr
    cmp dword [BLK_IMAGE_BASE], 0
    je .fail
    cmp eax, BLK_IMAGE_BLOCKS
    jae .fail
    shl eax, 10                 ; block# * 1024
    add eax, COMBINED_HEADER_SIZE
    add eax, [BLK_IMAGE_BASE]
    mov edi, eax                ; destination: the block in the RAM image
    mov ecx, esi                ; save the Forth IP
    mov esi, edx                ; source: the buffer
    mov edx, ecx
    mov ecx, 256                ; 256 dwords = 1024 bytes
    rep movsd
    mov esi, edx                ; restore the Forth IP
    push dword 0                ; ior = 0: in the RAM image
    NEXT
.fail:
    push dword 1                ; ior = 1: no RAM image, or past its end
    NEXT

; BLK-WRITER! - ( xt -- ) Install a block writer (e.g. from the AHCI vocab)
DEFCODE "BLK-WRITER!", BLKWRITERSTORE, 0
    pop eax
    mov [BLK_WRITE_VEC], eax
    NEXT

; BLK-WRITER@ - ( -- xt ) Inspect the active block writer
DEFCODE "BLK-WRITER@", BLKWRITERFETCH, 0
    push dword [BLK_WRITE_VEC]
    NEXT

; ============================================================================
; Block Read Vector — pluggable persistent-read backend (M4c)
; ============================================================================
; BLK_READ_VEC holds the XT of the active persistent reader.
; Reader contract: ( buf-addr blk# -- ior )  ior 0 = success, nonzero = fail.
; Two-store model: RAM memdisk = immutable code store (kernel BLOCK, LOAD —
; untouched); disk gap = mutable data store, reached ONLY through this
; vector pair. On memdisk boot the default reader fails loudly rather than
; falling back to the RAM copy — silent-stale reads are the bug this kills.

; (BLK-READ-ATA) - ( buf-addr blk# -- ior ) Default ATA PIO persistent reader.
; LBA = blk# * 2 + BLOCKS_LBA_BASE, two 512-byte sectors per block.
; ata_read_sector: EBX = LBA, EDI = dest; does NOT clobber ESI (rep insw),
; advances EDI by 512, preserves EBX — no IP save/restore needed here.
DEFCODE "(BLK-READ-ATA)", BLKREADATA, 0
    pop eax                     ; blk#
    pop edi                     ; buf-addr (dest for rep insw)
    shl eax, 1                  ; LBA = blk# * 2
    add eax, BLOCKS_LBA_BASE
    mov ebx, eax
    call ata_read_sector        ; clobbers EAX/ECX/EDX, advances EDI by 512
    jc .fail
    inc ebx                     ; second sector (EBX preserved across call)
    call ata_read_sector
    jc .fail
    push dword 0                ; ior = 0: success
    NEXT
.fail:
    push dword 1                ; ior = 1: ATA timeout/error (CF was set)
    NEXT

; (BLK-READ-NONE) - ( buf-addr blk# -- ior ) Loud-fail stub.
; Installed at boot when BLK_IMAGE_BASE is set: PXE/memdisk boot has no
; persistent read path until a vocabulary installs one (e.g. AHCI).
; Announces itself: a persistent read with no medium behind it must say
; so — it must NEVER quietly serve the RAM copy instead.
DEFCODE "(BLK-READ-NONE)", BLKREADNONE, 0
    pop eax                     ; blk#
    pop edx                     ; buf-addr, discarded
    push eax                    ; keep blk# for the announcement
    push esi
    mov esi, msg_blk_read_fail
    call print_string
    pop esi
    pop eax
    call print_unsigned         ; blk# in current BASE
    mov al, 13
    call print_char
    mov al, 10
    call print_char
    push dword 1                ; ior = 1: no reader for this boot environment
    NEXT

; BLK-READER! - ( xt -- ) Install a persistent reader (e.g. from AHCI vocab)
DEFCODE "BLK-READER!", BLKREADERSTORE, 0
    pop eax
    mov [BLK_READ_VEC], eax
    NEXT

; BLK-READER@ - ( -- xt ) Inspect the active persistent reader
DEFCODE "BLK-READER@", BLKREADERFETCH, 0
    push dword [BLK_READ_VEC]
    NEXT

; PBLK-READ - ( buf-addr blk# -- ior ) Persistent block read via the vector.
; The Forth-callable entry: dispatches BLK_READ_VEC through execute_xt so
; the installed reader may be a DEFCODE or a colon definition (second
; customer of the trampoline, after blk_flush_one).
; COHERENCY INVARIANT: a persistent read must observe all prior persistent
; writes in the same session. SET-SAVE stages via BUFFER and ends with
; UPDATE SAVE-BUFFERS — it always leaves the target block clean on success,
; so PBLK-READ after SET-SAVE is coherent by construction. Any OTHER caller
; that dirties the target block through the cache must SAVE-BUFFERS before
; PBLK-READ. Readers MUST NOT call block-layer words (BLOCK/BUFFER).
DEFCODE "PBLK-READ", PBLKREAD, 0
    mov eax, [BLK_READ_VEC]
    call execute_xt             ; preserves ESI; args/result on data stack
    NEXT

; ============================================================================
; Block Source Loading Words
; ============================================================================

; LIST - ( n -- ) Display block n as 16 lines x 64 characters
DEFCODE "LIST", LIST, 0
    pop eax
    mov [VAR_SCR], eax          ; Remember for SCR

    ; Get block buffer (reads from disk if needed)
    call blk_find_buffer
    jnc .have_data
    call blk_read               ; returns only on a good read

.have_data:
    PUSHRSP esi                 ; Save Forth IP
    mov esi, edi                ; ESI = buffer data for printing

    ; Print 16 lines
    xor ecx, ecx               ; Line counter
.line_loop:
    cmp ecx, 16
    jge .done

    ; Print line number (right-justified in 2 digits)
    push ecx
    push esi
    mov eax, ecx
    call print_number
    mov al, ':'
    call print_char
    mov al, ' '
    call print_char
    pop esi
    pop ecx

    ; Print 64 characters of this line
    push ecx
    mov edx, 64
.char_loop:
    lodsb
    ; Replace control chars with space for display
    cmp al, 32
    jge .printable
    mov al, ' '
.printable:
    call print_char
    dec edx
    jnz .char_loop
    pop ecx

    ; Newline
    mov al, 13
    call print_char
    mov al, 10
    call print_char

    inc ecx
    jmp .line_loop

.done:
    POPRSP esi
    NEXT

; LOAD - ( n -- ) Interpret Forth source from block n
; Saves current input state on return stack, redirects interpreter to block buffer
DEFCODE "LOAD", LOAD, 0
    pop eax                     ; block#

    ; Get block buffer
    call blk_find_buffer
    jnc .have_data
    call blk_read               ; returns only on a good read
    mov eax, [ebx]              ; block#

.have_data:
    ; No NUL stamp here: block parsing is terminated by word_'s
    ; source-identity bound (TIB+BLOCK_SIZE), not by a planted NUL.
    ; The old stamp at [edi + BLOCK_SIZE] wrote byte 0 of the
    ; NEIGHBOURING slot's cached data on every cache hit (Bug #34).
    push eax

    ; Save current input state on return stack
    PUSHRSP esi                 ; Save Forth IP
    mov ecx, [VAR_BLK]
    PUSHRSP ecx                 ; Save old BLK
    mov ecx, [VAR_TOIN]
    PUSHRSP ecx                 ; Save old >IN
    mov ecx, [VAR_TIB]
    PUSHRSP ecx                 ; Save old TIB

    ; Redirect input to block buffer
    pop eax                     ; Restore block#
    mov [VAR_BLK], eax
    mov [VAR_TIB], edi          ; TIB now points to block buffer
    mov dword [VAR_TOIN], 0     ; Start parsing from beginning
    mov dword [VAR_BLOCK_LOADING], 1  ; Signal: don't treat first TOIN=0 as exhaustion

    ; Jump into interpreter loop — it will parse from block buffer
    mov esi, cold_start
    NEXT

; --> - ( -- ) Chain-load next block (immediate)
DEFCODE "-->", CHAIN, F_IMMEDIATE
    mov eax, [VAR_BLK]
    test eax, eax
    jz .not_loading             ; Not in a LOAD, ignore
    inc eax
    mov [VAR_BLK], eax

    ; Get next block buffer
    call blk_find_buffer
    jnc .have_next
    call blk_read               ; returns only on a good read

.have_next:
    ; No NUL stamp (Bug #34 -- see LOAD's .have_data comment);
    ; word_'s source-identity bound terminates block parsing.
    mov [VAR_TIB], edi
    mov dword [VAR_TOIN], 0
.not_loading:
    NEXT

; THRU - ( n1 n2 -- ) Load blocks n1 through n2
DEFWORD "THRU", THRU, 0
    dd INCR                     ; ( first last+1 ) — include last block
    dd SWAP                     ; ( last+1 first )
    dd DODO                     ; DO
    dd I                        ;   I
    dd LOAD                     ;   LOAD
    dd DOLOOP                   ;   LOOP
    dd -16                      ;   (backward offset: I is 4 cells before here)
    dd EXIT

; ============================================================================
; Vocabulary / Search Order Words
; ============================================================================

; DOVOC runtime — executed when a vocabulary word runs
; Replaces top of search order with this vocabulary's LATEST cell address
DOVOC:
    lea eax, [eax + 4]         ; Address of vocab's LATEST cell (param field IS the cell)
    mov [VAR_SEARCH_ORDER], eax ; Replace top of search order
    NEXT

; VOCABULARY - ( "name" -- ) Create a new vocabulary
; Creates a word with DOVOC runtime. Parameter field = address of a new LATEST cell.
DEFCODE "VOCABULARY", VOCABULARY, 0
    call word_                  ; Parse vocabulary name
    call create_                ; Create dictionary header

    ; Write DOVOC as code field
    mov eax, [VAR_HERE]
    mov dword [eax], DOVOC
    add dword [VAR_HERE], 4

    ; Allocate and initialize a LATEST cell for this vocabulary (starts empty = 0)
    mov eax, [VAR_HERE]
    mov dword [eax], 0          ; This vocab's LATEST = 0 (empty)
    add dword [VAR_HERE], 4
    NEXT

; DEFINITIONS - ( -- ) Set compilation vocabulary to top of search order
DEFCODE "DEFINITIONS", DEFINITIONS, 0
    mov eax, [VAR_SEARCH_ORDER] ; Top of search order = addr of a LATEST cell
    mov [VAR_CURRENT], eax
    NEXT

; ALSO - ( -- ) Duplicate top of search order (push a copy)
DEFCODE "ALSO", ALSO, 0
    mov eax, [VAR_SEARCH_DEPTH]
    cmp eax, 8
    jge .full                   ; Max 8 entries
    ; Shift all entries down by one cell
    lea ebx, [VAR_SEARCH_ORDER + eax * 4]  ; End of current entries
    mov ecx, eax               ; Number of entries to shift
.shift:
    test ecx, ecx
    jz .done_shift
    mov edx, [ebx - 4]         ; Source
    mov [ebx], edx              ; Dest (one cell higher)
    sub ebx, 4
    dec ecx
    jmp .shift
.done_shift:
    ; Top entry is now duplicated (ORDER[0] still has original)
    inc dword [VAR_SEARCH_DEPTH]
    NEXT
.full:                          ; refused: an ALSO here would drop the top
    mov esi, msg_order_full
    call print_string
    jmp abort_common

; PREVIOUS - ( -- ) Remove top entry from search order
DEFCODE "PREVIOUS", PREVIOUS, 0
    mov eax, [VAR_SEARCH_DEPTH]
    cmp eax, 1
    jle .minimum                ; Must keep at least 1
    ; Shift all entries up by one cell
    dec eax
    mov [VAR_SEARCH_DEPTH], eax
    xor ecx, ecx
.shift:
    cmp ecx, eax
    jge .done
    mov edx, [VAR_SEARCH_ORDER + ecx * 4 + 4]  ; Next entry
    mov [VAR_SEARCH_ORDER + ecx * 4], edx        ; Move up
    inc ecx
    jmp .shift
.done:
.minimum:
    NEXT

; ONLY - ( -- ) Reset search order to just FORTH
DEFCODE "ONLY", ONLY, 0
    mov dword [VAR_SEARCH_DEPTH], 1
    mov dword [VAR_SEARCH_ORDER], VAR_FORTH_LATEST
    mov dword [VAR_CURRENT], VAR_FORTH_LATEST
    NEXT

; FORTH - ( -- ) Replace top of search order with FORTH vocabulary
DEFCODE "FORTH", FORTH, 0
    mov dword [VAR_SEARCH_ORDER], VAR_FORTH_LATEST
    NEXT

; ORDER - ( -- ) Display the current search order
DEFCODE "ORDER", ORDER, 0
    PUSHRSP esi
    ; Print "Search: "
    mov esi, msg_search
    call print_string

    mov ecx, [VAR_SEARCH_DEPTH]
    xor edx, edx
.print_loop:
    cmp edx, ecx
    jge .print_current
    push ecx
    push edx
    ; Print the address of each vocab LATEST cell
    mov eax, [VAR_SEARCH_ORDER + edx * 4]
    call print_hex
    mov al, ' '
    call print_char
    pop edx
    pop ecx
    inc edx
    jmp .print_loop

.print_current:
    ; Print "Compile: "
    mov esi, msg_compile
    call print_string
    mov eax, [VAR_CURRENT]
    call print_hex
    mov al, 13
    call print_char
    mov al, 10
    call print_char

    POPRSP esi
    NEXT

; USING - ( "name" -- ) Parse vocabulary name, add to search order
; Equivalent to: ALSO <vocab-name>
DEFCODE "USING", USING, 0
    call word_                  ; Parse vocabulary name
    call find_                  ; Find the vocabulary word
    test eax, eax
    jz .not_found

    ; Execute ALSO first (duplicate top of search order)
    push eax                    ; Save vocab XT
    mov eax, [VAR_SEARCH_DEPTH]
    cmp eax, 8
    jge .refuse                 ; full: ALSO's refusal, not a dropped top
    lea ebx, [VAR_SEARCH_ORDER + eax * 4]
    mov ecx, eax
.shift:
    test ecx, ecx
    jz .done_shift
    mov edx, [ebx - 4]
    mov [ebx], edx
    sub ebx, 4
    dec ecx
    jmp .shift
.done_shift:
    inc dword [VAR_SEARCH_DEPTH]
.full:
    ; Now execute the vocabulary word (replaces top of search order)
    pop eax                     ; XT of vocabulary word
    jmp [eax]                   ; Execute it (DOVOC sets ORDER[0], then NEXT)

.refuse:
    mov esi, msg_order_full
    call print_string
    jmp abort_common

.not_found:
    jmp abort_undefined

; ============================================================================
; Interrupt Infrastructure - Dictionary Words
; ============================================================================

; TICK-COUNT - ( -- addr ) Address of ISR tick counter variable
DEFVAR "TICK-COUNT", TICK_COUNT, isr_tick_count

; TICK-HZ-BOOT - ( -- n ) Ticks a second as the kernel sets the timer at boot
; (true rate 99.998: PIT_DIVISOR above)
DEFCONST "TICK-HZ-BOOT", TICK_HZ_BOOT_CONST, TICK_HZ_BOOT

; TIMER-CHECK - ( -- flag ) -1 when the timer's ticks arrive; 0, after the
; warning "TIMER: no PIT ticks; bind another timer", when none does within
; a second of the clock chip.  Run once at boot.
DEFCODE "TIMER-CHECK", TIMER_CHECK, 0
    call timer_check
    push eax
    NEXT

; TIMER-POLL - ( -- flag ) TIMER-CHECK without its warning
DEFCODE "TIMER-POLL", TIMER_POLL, 0
    call timer_poll
    push eax
    NEXT

; IDT-BASE - ( -- addr ) Base address of the IDT
DEFCONST "IDT-BASE", IDT_BASE_CONST, IDT_BASE

; IRQ-UNMASK - ( irq# -- ) Unmask a specific IRQ in the PIC
DEFCODE "IRQ-UNMASK", IRQ_UNMASK, 0
    pop eax                     ; irq#
    cmp eax, 8
    jae .slave
    ; Master PIC (IRQ 0-7): read mask, clear bit, write back
    mov ecx, eax
    mov dx, PIC1_DATA
    in al, dx
    mov ebx, 1
    shl ebx, cl
    not ebx
    and eax, ebx
    out dx, al
    NEXT
.slave:
    ; Slave PIC (IRQ 8-15): unmask on slave AND unmask IRQ2 on master (cascade)
    sub eax, 8
    mov ecx, eax
    mov dx, PIC2_DATA
    in al, dx
    mov ebx, 1
    shl ebx, cl
    not ebx
    and eax, ebx
    out dx, al
    ; Also unmask IRQ2 (cascade) on master
    mov dx, PIC1_DATA
    in al, dx
    and al, ~(1 << 2)          ; Clear bit 2 (IRQ2 = cascade)
    out dx, al
    NEXT

; KB-RING-BUF - ( -- addr ) Address of keyboard scancode ring buffer
DEFCONST "KB-RING-BUF", KB_RING_BUF_CONST, kb_ring_buf

; KB-RING-TAIL - ( -- addr ) Address of ring buffer tail (read position)
DEFVAR "KB-RING-TAIL", KB_RING_TAIL, kb_ring_tail

; KB-RING-COUNT - ( -- addr ) Address of ring buffer count
DEFVAR "KB-RING-COUNT", KB_RING_COUNT, kb_ring_count

; KEY-MODS - ( -- addr ) byte latched by each key KEY returns:
; 1 = Shift, 2 = Ctrl (PS2-KEYBOARD's KB-MODS bits); 0 for a
; byte over serial. Ctrl+Left is 130 with 2 set.
DEFVAR "KEY-MODS", KEY_MODS_VAR, key_mods
; KEY-HELD - ( -- addr ) the kernel's held modifiers: +0 Ctrl,
; +1 Shift, 1 = down. read_key_raw sets and clears them; PS2-
; KEYBOARD's KB-UPDATE-MODS clears them on a release it takes
; (a RAW-SCAN program), so a release is never lost to the
; kernel (private FUTURE-TODO entry 10).
DEFVAR "KEY-HELD", KEY_HELD_VAR, ctrl_held

; MOUSE-PKT-BUF - ( -- addr ) Address of the 4-byte mouse packet buffer
DEFCONST "MOUSE-PKT-BUF", MOUSE_PKT_BUF_CONST, mouse_pkt_buf

; MOUSE-PKT-READY - ( -- addr ) Address of mouse packet ready flag
DEFVAR "MOUSE-PKT-READY", MOUSE_PKT_READY, mouse_pkt_ready

; MOUSE-X-VAR - ( -- addr ) Address of mouse X position variable
DEFVAR "MOUSE-X-VAR", MOUSE_X_VAR, mouse_x

; MOUSE-Y-VAR - ( -- addr ) Address of mouse Y position variable
DEFVAR "MOUSE-Y-VAR", MOUSE_Y_VAR, mouse_y

; MOUSE-BTN-VAR - ( -- addr ) Address of mouse button state variable
DEFVAR "MOUSE-BTN-VAR", MOUSE_BTN_VAR, mouse_btn

; MOUSE-CLICK-VAR - ( -- addr ) Buttons pressed since it was last cleared:
; the ISR ORs in each button that goes down, so a press and release that
; both land between two reads still count.  Forth clears it.
DEFVAR "MOUSE-CLICK-VAR", MOUSE_CLICK_VAR, mouse_click

; MOUSE-PKT-LEN - ( -- addr ) Bytes in a packet: 3, or 4 once PS2-WHEEL's
; WHEEL-INIT has turned a wheel mouse's wheel on.  MOUSE-PKT-IDX - ( -- addr )
; how many of them have come.  Set both only while the mouse is stopped.
DEFVAR "MOUSE-PKT-LEN", MOUSE_PKT_LEN_VAR, mouse_pkt_len
DEFVAR "MOUSE-PKT-IDX", MOUSE_PKT_IDX_VAR, mouse_pkt_idx

; MOUSE-WHEEL-VAR - ( -- addr ) Wheel notches not yet read, signed: positive
; toward the user (down), negative away.  Stays 0 with 3-byte packets.
DEFVAR "MOUSE-WHEEL-VAR", MOUSE_WHEEL_VAR, mouse_wheel

; MOUSE-KEY - ( -- addr ) 0, or the code KEY returns when it would sleep
; and a mouse packet is ready (MOUSE-PKT-READY set).  A form loop sets it
; around its KEY so mouse movement wakes it; 0 everywhere else.
DEFVAR "MOUSE-KEY", MOUSE_KEY_VAR, mouse_key

; MORE-ON - ( -- ) Enable line-count pagination (pause every 23 lines)
DEFCODE "MORE-ON", MORE_ON, 0
    mov byte [more_enabled], 1
    mov dword [more_lines], 0
    NEXT

; MORE-OFF - ( -- ) Disable pagination
DEFCODE "MORE-OFF", MORE_OFF, 0
    mov byte [more_enabled], 0
    mov dword [more_lines], 0
    NEXT

; MORE-LINES - ( -- addr ) Variable: current line count
DEFVAR "MORE-LINES", MORE_LINES_VAR, more_lines

; MORE-ENABLED - ( -- addr ) Address of more_enabled flag byte (0=off, 1=on)
DEFCODE "MORE-ENABLED", MORE_ENABLED_W, 0
    push more_enabled
    NEXT

; NET-CON-ON - ( -- ) Enable net console output mirroring
DEFCODE "NET-CON-ON", NET_CON_ON, 0
    mov byte [net_console_enabled], 1
    NEXT

;  FOCUS-HOOK ( -- addr ) xt run when Ctrl+W is read, 0 = none
DEFVAR "FOCUS-HOOK", FOCUS_HOOK_VAR, focus_hook

;  FOCUS-BUSY ( -- addr ) byte, nonzero while FOCUS-HOOK runs; ABORT
;  clears it (abort_common), so it also says a switch ended by an ABORT
DEFVAR "FOCUS-BUSY", FOCUS_BUSY_VAR, focus_busy

;  FOCUS-SWITCH ( -- flag ) run FOCUS-HOOK as Ctrl+W does; false when
;  none is set or one is already running
DEFCODE "FOCUS-SWITCH", FOCUS_SWITCH, 0
    call focus_switch
    neg eax
    push eax
    NEXT

; NET-CON-OFF - ( -- ) Disable net console, reset buffer
DEFCODE "NET-CON-OFF", NET_CON_OFF, 0
    mov byte [net_console_enabled], 0
    mov dword [net_buf_pos], 0
    NEXT

; NET-CON-ENABLED - ( -- addr ) Address of net_console_enabled flag byte (0=off, 1=on)
DEFCODE "NET-CON-ENABLED", NET_CON_ENABLED_W, 0
    push net_console_enabled
    NEXT

; NET-FLUSH - ( -- ) Flush any partial net console buffer as UDP packet
DEFCODE "NET-FLUSH", NET_FLUSH, 0
    cmp byte [net_console_enabled], 0
    je .nf_skip
    call net_flush
.nf_skip:
    NEXT

; NET-HDR - ( -- addr ) Address of 42-byte frame header template
DEFVAR "NET-HDR", NET_HDR_VAR, net_frame_hdr

; NET-RTL-BASE - ( -- addr ) Kernel copy of RTL-BASE for net_flush
DEFVAR "NET-RTL-BASE", NET_RTL_BASE_VAR, net_rtl_base

; NET-TX-DESC - ( -- addr ) Kernel copy of TX descriptor address
DEFVAR "NET-TX-DESC", NET_TX_DESC_VAR, net_tx_desc

; NET-TX-BUF - ( -- addr ) Kernel copy of TX buffer address
DEFVAR "NET-TX-BUF", NET_TX_BUF_VAR, net_tx_buf

; ECHOPORT kernel trace variables
DEFCODE "TRACE-ENABLED", TRACE_ENABLED_W, 0  ; ( -- addr )
    push trace_enabled
    NEXT

DEFCODE "TRACE-HEAD", TRACE_HEAD_W, 0       ; ( -- addr )
    push trace_head
    NEXT

DEFCODE "TRACE-COUNT", TRACE_COUNT_W, 0     ; ( -- addr )
    push trace_count
    NEXT

DEFCODE "TRACE-BUF", TRACE_BUF_W, 0         ; ( -- addr )
    push trace_buf
    NEXT

DEFCODE "TRACE-ENTRY-SZ", TRACE_ENTRY_SZ_W, 0  ; ( -- n )
    push TRACE_ENTRY_SZ
    NEXT

DEFCODE "TRACE-BUF-SIZE", TRACE_BUF_SIZE_W, 0  ; ( -- n )
    push TRACE_BUF_SIZE
    NEXT

; ============================================================================
; Metacompiler Support - Internal Routine Addresses
; ============================================================================
; Expose assembly helper addresses so the metacompiler can
; emit CALL instructions to them via CALL-ABS,.

DEFCONST "ADDR-READ-KEY", ADDR_READ_KEY, read_key
DEFCONST "ADDR-PRINT-CHAR", ADDR_PRINT_CHAR, print_char
DEFCONST "ADDR-PRINT-NUM", ADDR_PRINT_NUM, print_number
DEFCONST "ADDR-PRINT-STR", ADDR_PRINT_STR, print_string
DEFCONST "ADDR-WORD", ADDR_WORD_FN, word_
DEFCONST "ADDR-FIND", ADDR_FIND_FN, find_
DEFCONST "ADDR-NUMBER", ADDR_NUMBER_FN, number_
DEFCONST "ADDR-CREATE", ADDR_CREATE_FN, create_
DEFCONST "ADDR-COMMA", ADDR_COMMA_FN, comma_
DEFCONST "ADDR-READ-LINE", ADDR_READ_LINE, read_line
DEFCONST "ADDR-WORD-BUF", ADDR_WORD_BUF, word_buffer
DEFCONST "ADDR-MSG-UNDEF", ADDR_MSG_UNDEF, msg_undefined
DEFCONST "ADDR-COLD-START", ADDR_COLD_START, cold_start
DEFCONST "ADDR-EMBED-SIZE", ADDR_EMBED_SIZE, embed_size
DEFCONST "ADDR-TIB", ADDR_TIB, VAR_TIB
DEFCONST "ADDR-TOIN", ADDR_TOIN, VAR_TOIN
DEFCONST "ADDR-STRING-BUF", ADDR_STRING_BUF, string_buffer
; ---------------------------------------------------------------------------
; The framebuffer mapped write-combining (private TASK_FB_WC, owner rulings
; FW3 to FW7, WE2 to WE6).  Paging on with an identity map of 4 GB (4 MB
; pages, the first 4 MB in 4 KB pages), the framebuffer's pages through PAT
; entry 1 set to WC; the MTRRs are read, never written.  Intel SDM vol. 3A
; (253668): 11.5.2.2 table 11-7, 11.11.8, 11.11.9, 11.12.3, 11.12.4.
; FB-WC-BOOT, the boot stream's last word, turns it on unless the command
; line said nowc (wc_cmd; vbe_stub's scan); FB-WC-OFF undoes only what
; FB-WC set (WE4).  forth/dict/fbwc.fth names the tables' slot and entries.
; No word here leaves protected mode; one that does must run FB-WC-OFF first.
; ---------------------------------------------------------------------------
    align 4
wc_on_c:    dd 0                ; WC-ON: -1 between FB-WC and FB-WC-OFF
wc_base_c:  dd 0                ; WC-BASE: the tables, 0 = not placed
wc_p0_c:    dd 0                ; WC-P0: first page number
wc_p1:      dd 0
wc_nt:      dd 0
wc_pl:      dd 0                ; the PAT's low half as found
wc_c3:      dd 0                ; CR3 as found
wc_c4:      dd 0                ; CR4 as found
wc_name:    db 'FB-WC'

DEFCODE "WC-CR0@", WC_CR0, 0
    mov eax, cr0
    push eax
    NEXT
DEFCODE "WC-CR3@", WC_CR3, 0
    mov eax, cr3
    push eax
    NEXT
DEFCODE "WC-CR4@", WC_CR4, 0
    mov eax, cr4
    push eax
    NEXT
DEFCODE "WC-MSR@", WC_MSR, 0    ; ( msr -- lo hi )
    pop ecx
    rdmsr
    push eax
    push edx
    NEXT
DEFCONST "WC-ON", WC_ON_A, wc_on_c
DEFCONST "WC-BASE", WC_BASE_A, wc_base_c
DEFCONST "WC-P0", WC_P0_A, wc_p0_c
DEFCONST "WC-C3", WC_C3_A, wc_c3
DEFCONST "WC-C4", WC_C4_A, wc_c4
DEFCODE "FB-WC?", FB_WC_Q, 0
    push dword [wc_on_c]
    NEXT
DEFCODE "BOOT-NOWC", BOOT_NOWC, 0
    movzx eax, byte [boot_nowc]
    neg eax
    push eax
    NEXT

; predicates: EAX in, EAX out (-1/0; PG: 1/0)
wc_cpu: and eax, 0x10028
        cmp eax, 0x10028
        jmp wc_eq
wc_pae: and eax, 0x20
        jmp wc_ne
wc_lme: and eax, 0x100
        jmp wc_ne
wc_low: test eax, 0xFFC00000
wc_eq:  sete al
        jmp wc_flag
wc_ne:  test eax, eax
        setnz al
wc_flag: movzx eax, al
        neg eax
        ret
; wc_small: EBX basehi, ECX masklo, EDX maskhi -> EAX
wc_small:
        xor eax, eax
        test ebx, edx
        jnz .r
        test ecx, 0x800
        jz .r
        mov eax, ecx
        and eax, 0x3FF000
        jmp wc_ne
.r:     ret
; wc_efer -> EAX: EFER's low half, or 0 where not reported
wc_efer:
        push ebx
        mov eax, 0x80000000
        cpuid
        xor edx, edx
        cmp eax, 0x80000001
        jb .z
        mov eax, 0x80000001
        cpuid
        test edx, 0x20100800
        mov edx, 0
        jz .z
        mov ecx, 0xC0000080
        rdmsr
        mov edx, eax
.z:     mov eax, edx
        pop ebx
        ret
; wc_id -> EAX: CPUID.01h EDX
wc_id:  push ebx
        mov eax, 1
        cpuid
        mov eax, edx
        pop ebx
        ret
; wc_mtrr -> EAX: -1 if a valid pair below 4 GiB covers under 4 MB
wc_mtrr:
        push ebx
        push esi
        push edi
        xor edi, edi
        call wc_id
        test eax, 0x1000
        jz .r
        mov ecx, 0xFE
        rdmsr
        movzx esi, al
        mov ecx, 0x200
.l:     test esi, esi
        jz .r
        rdmsr
        mov ebx, edx            ; base, high half
        inc ecx
        rdmsr
        push ecx
        mov ecx, eax
        call wc_small
        pop ecx
        or edi, eax
        inc ecx
        dec esi
        jmp .l
.r:     mov eax, edi
        pop edi
        pop esi
        pop ebx
        ret
; wc_pages -> EAX: the framebuffer's 4 KB pages
wc_pages:
        mov eax, [VBE_CELLS + 8]
        imul eax, [VBE_CELLS + 16]
        mov edx, [VBE_CELLS + 4]
        and edx, 0xFFF
        add eax, edx
        add eax, 0xFFF
        shr eax, 12
        ret

DEFCODE "WC-CPU?", WC_CPU_Q, 0
    mov edx, wc_cpu
    jmp wc_pred
DEFCODE "WC-PAE?", WC_PAE_Q, 0
    mov edx, wc_pae
    jmp wc_pred
DEFCODE "WC-LME?", WC_LME_Q, 0
    mov edx, wc_lme
    jmp wc_pred
DEFCODE "WC-LOW?", WC_LOW_Q, 0
    mov edx, wc_low
wc_pred:
    pop eax
    call edx
    push eax
    NEXT
DEFCODE "WC-PG?", WC_PG_Q, 0
    pop eax
    shr eax, 31
    push eax
    NEXT
DEFCODE "WC-SMALL?", WC_SMALL_Q, 0  ; ( basehi masklo maskhi -- f )
    pop edx
    pop ecx
    pop ebx
    call wc_small
    push eax
    NEXT
DEFCODE "WC-EFER", WC_EFER, 0
    call wc_efer
    push eax
    NEXT
DEFCODE "WC-MTRR?", WC_MTRR_Q, 0
    call wc_mtrr
    push eax
    NEXT
DEFCODE "WC-PAGES", WC_PAGES, 0
    call wc_pages
    push eax
    NEXT

; wc_in: EAX page -> CF clear if in [p0, p1)
wc_in:  cmp eax, [wc_p0_c]
        jb .no
        cmp eax, [wc_p1]
        cmc
        ret
.no:    stc
        ret

; WC-BUILD ( fb pages -- ) the tables at WC-BASE; paging not touched
DEFCODE "WC-BUILD", WC_BUILD, 0
    pop ecx
    pop eax
    call wc_build
    NEXT
; wc_build: EAX fb, ECX pages
wc_build:
    pushad
    shr eax, 12
    mov [wc_p0_c], eax
    add eax, ecx
    mov [wc_p1], eax
    mov dword [wc_nt], 1
    mov edi, [wc_base_c]
    mov eax, 0x83                       ; the directory: 4 MB pages
    xor ecx, ecx
.d: mov [edi + ecx * 4], eax
    add eax, 0x400000
    inc ecx
    cmp ecx, 0x400
    jb .d
    lea eax, [edi + 0x1000]
    xor edx, edx                        ; directory entry 0: the first table
    call wc_tab
    mov eax, [wc_p0_c]
    shr eax, 10
    mov ebp, eax                        ; d
.w: mov eax, [wc_p1]
    dec eax
    shr eax, 10
    cmp ebp, eax
    ja .x
    mov eax, ebp
    shl eax, 10
    call wc_in
    jc .t
    add eax, 0x3FF
    call wc_in
    jc .t
    or byte [edi + ebp * 4], 8          ; whole: PWT on the 4 MB page
    jmp .n
.t: inc dword [wc_nt]
    mov eax, [wc_nt]
    shl eax, 12
    add eax, edi
    mov edx, ebp
    call wc_tab
.n: inc ebp
    jmp .w
.x: popad
    ret
; wc_tab: EAX a 4 KB table, EDX the 4 MB page it maps; EDI the directory
wc_tab:
    lea ebx, [eax + 3]
    mov [edi + edx * 4], ebx
    shl edx, 10                         ; first page number
    xor ecx, ecx
.l: lea ebx, [edx + ecx]
    push eax
    mov eax, ebx
    call wc_in
    pop eax
    mov esi, 3
    jc .p
    mov esi, 0x0B
.p: shl ebx, 12
    or ebx, esi
    mov [eax + ecx * 4], ebx
    inc ecx
    cmp ecx, 0x400
    jb .l
    ret

; wc_on_seq: EAX patlo, EDX pathi, EDI cr4, EBX cr3 (11.11.8)
wc_on_seq:
    pushfd
    cli
    call wc_cd
    mov ecx, 0x277
    wrmsr
    mov cr4, edi
    mov cr3, ebx
    mov eax, cr0
    or eax, 0x80000000
    mov cr0, eax
    jmp $+2
    jmp wc_nc
; wc_off_seq: the same registers, undone in reverse order
wc_off_seq:
    pushfd
    cli
    push eax
    call wc_cd
    mov eax, cr0
    and eax, 0x7FFFFFFF
    mov cr0, eax
    jmp $+2
    mov cr3, ebx
    mov cr4, edi
    pop eax
    mov ecx, 0x277
    wrmsr
wc_nc:
    wbinvd
    mov eax, cr3
    mov cr3, eax
    mov eax, cr0
    and eax, 0x9FFFFFFF
    mov cr0, eax
    popfd
    ret
wc_cd:                                  ; CD 1, NW 0; WBINVD (keeps EAX)
    push eax
    mov eax, cr0
    or eax, 0x40000000
    and eax, 0xDFFFFFFF
    mov cr0, eax
    wbinvd
    pop eax
    ret

; (WC-PRE) ( -- f ) FB-WC's refusals, each a line
DEFCODE "(WC-PRE)", WC_PRE, 0
    push esi
    mov esi, wc_m_on
    cmp dword [wc_on_c], 0
    jne .no
    mov esi, wc_m_fb
    cmp dword [VBE_CELLS + 4], 0
    je .no
    cmp byte [VBE_CELLS + 20], 32
    jne .no
    mov esi, wc_m_low
    mov eax, [VBE_CELLS + 4]
    call wc_low
    test eax, eax
    jnz .no
    mov esi, wc_m_cpu
    call wc_id
    call wc_cpu
    test eax, eax
    jz .no
    mov esi, wc_m_pg
    mov eax, cr0
    test eax, eax
    js .no
    mov esi, wc_m_pae
    mov eax, cr4
    test al, 0x20
    jnz .no
    call wc_efer
    test ah, 1
    jnz .no
    mov esi, wc_m_mtrr
    call wc_mtrr
    test eax, eax
    jnz .no
    pop esi
    push dword -1
    NEXT
.no:
    call wc_say
    pop esi
    push dword 0
    NEXT
wc_say:                                 ; ESI -> a line, then CR LF
    call print_string
    mov esi, msg_crlf_ram
    jmp print_string

; (WC-GO) ( base -- f ) the tables built at base, then the change
DEFCODE "(WC-GO)", WC_GO, 0
    pop eax
    test eax, eax
    jz .no                              ; REGION said why
    mov [wc_base_c], eax
    push esi
    call wc_pages
    mov ecx, eax
    mov eax, [VBE_CELLS + 4]
    call wc_build
    mov ecx, 0x277
    rdmsr
    mov [wc_pl], eax
    mov ebx, cr3
    mov [wc_c3], ebx
    and eax, 0xFFFF00FF
    or eax, 0x100                       ; PAT entry 1: WC
    mov edi, cr4
    mov [wc_c4], edi
    or edi, 0x10                        ; PSE
    mov ebx, [wc_base_c]
    call wc_on_seq
    mov dword [wc_on_c], -1
    pop esi
    push dword -1
    NEXT
.no:
    push eax
    NEXT

DEFWORD "FB-WC", FB_WC, 0
    dd WC_PRE, ZBRANCH
    dd .no - $
    dd LIT, 0x27F0000, LIT, 0x4000, LIT, wc_name, LIT, 5, RGN, WC_GO, EXIT
.no:
    dd LIT, 0, EXIT

; FB-WC-OFF ( -- f ) paging off; PSE cleared and PAT entry 1 put back,
; the rest of CR4 and the PAT as they are now; CR3 as found
DEFCODE "FB-WC-OFF", FB_WC_OFF, 0
    cmp dword [wc_on_c], 0
    jne .on
    push esi
    mov esi, wc_m_off
    call wc_say
    pop esi
    push dword 0
    NEXT
.on:
    mov ecx, 0x277
    rdmsr
    and eax, 0xFFFF00FF
    mov ecx, [wc_pl]
    and ecx, 0xFF00
    or eax, ecx
    mov edi, cr4
    and edi, ~0x10
    mov ebx, [wc_c3]
    call wc_off_seq
    mov dword [wc_on_c], 0
    push dword -1
    NEXT

; FB-WC-BOOT ( -- ) the boot stream's last word: FB-WC on a 32-bpp
; framebuffer unless the command line said nowc; silent without one
DEFWORD "FB-WC-BOOT", FB_WC_BOOT, 0
    dd FB_ADDR, ZBRANCH
    dd .x - $
    dd FB_BPP, LIT, 32, EQU, ZBRANCH
    dd .x - $
    dd BOOT_NOWC, ZEQU, ZBRANCH
    dd .x - $
    dd FB_WC, DROP
.x:
    dd EXIT

wc_m_on:   db 'FB-WC: on already', 0
wc_m_fb:   db 'FB-WC: no 32-bpp framebuffer', 0
wc_m_low:  db 'FB-WC: framebuffer below 4 MB', 0
wc_m_cpu:  db 'FB-WC: no PAT or no 4 MB pages', 0
wc_m_pg:   db 'FB-WC: paging is on', 0
wc_m_pae:  db 'FB-WC: PAE or long mode is set', 0
wc_m_mtrr: db 'FB-WC: an MTRR range under 4 MB', 0
wc_m_off:  db 'FB-WC-OFF: not on', 0


; wc_cmd: ESI -> GRUB's command line (multiboot2 tag 1); the word nowc
; sets boot_nowc
wc_cmd:
    pushad
    mov dl, ' '
.l: mov al, [esi]
    test al, al
    jz .r
    cmp dl, ' '
    jne .n
    cmp dword [esi], 'nowc'
    jne .n
    mov ah, [esi + 4]
    test ah, ah
    jz .y
    cmp ah, ' '
    jne .n
.y: mov byte [boot_nowc], 1
    jmp .r
.n: mov dl, al
    inc esi
    jmp .l
.r: popad
    ret

DEFCONST "BLOCKS-LBA-BASE", BLOCKS_LBA_BASE_CONST, BLOCKS_LBA_BASE

; ============================================================================
; Low-Level Support Routines
; ============================================================================

; ----------------------------------------------------------------------------
; init_serial - Initialize COM1 serial port (115200 baud, 8N1)
; ----------------------------------------------------------------------------
init_serial:
    push eax
    push edx
    ; Probe COM1: write scratch register, read back. If mismatch, no UART.
    mov dx, COM1_PORT + 7   ; Scratch register
    mov al, 0xA5
    out dx, al
    in al, dx
    cmp al, 0xA5
    je .com1_found
    mov byte [serial_present], 0
    pop edx
    pop eax
    ret
.com1_found:
    mov byte [serial_present], 1
    mov dx, COM1_PORT + 1
    xor al, al
    out dx, al              ; Disable interrupts
    mov dx, COM1_PORT + 3
    mov al, 0x80
    out dx, al              ; Enable DLAB (set baud rate divisor)
    mov dx, COM1_PORT + 0
    mov al, 1               ; Divisor 1 = 115200 baud
    out dx, al
    mov dx, COM1_PORT + 1
    xor al, al
    out dx, al              ; High byte of divisor
    mov dx, COM1_PORT + 3
    mov al, 0x03
    out dx, al              ; 8 bits, no parity, 1 stop bit
    mov dx, COM1_PORT + 2
    mov al, 0xC7
    out dx, al              ; Enable FIFO, clear, 14-byte threshold
    mov dx, COM1_PORT + 4
    mov al, 0x0B
    out dx, al              ; IRQs enabled, RTS/DSR set
    pop edx
    pop eax
    ret

; ----------------------------------------------------------------------------
; kbd_init_8042 - Explicitly initialize the 8042 keyboard controller
; Needed on some hardware where CSM/GRUB transition disables the keyboard
; ----------------------------------------------------------------------------
kbd_init_8042:
    pushad
    cli                     ; Prevent ISR from consuming 8042 responses

    ; Flush any pending data from 8042 output buffer
.flush:
    in al, 0x64
    test al, 1              ; OBF set?
    jz .flushed
    in al, 0x60             ; Read and discard
    jmp .flush
.flushed:

    ; Disable keyboard interface during configuration
    call .wait_input
    mov al, 0xAD             ; Disable keyboard
    out 0x64, al

    ; Read current controller command byte
    call .wait_input
    mov al, 0x20             ; Read command byte
    out 0x64, al
    call .wait_output
    in al, 0x60             ; Get command byte
    mov bl, al              ; Save it

    ; Write new command byte: enable keyboard interrupt, enable keyboard, scancode translation ON
    call .wait_input
    mov al, 0x60             ; Write command byte
    out 0x64, al
    call .wait_input
    mov al, bl
    or al, 0x01             ; Bit 0: enable keyboard interrupt (IRQ1)
    or al, 0x40             ; Bit 6: scancode translation (set 2 → set 1)
    and al, ~0x10           ; Bit 4: clear = keyboard interface enabled
    out 0x60, al

    ; Re-enable keyboard interface
    call .wait_input
    mov al, 0xAE             ; Enable keyboard
    out 0x64, al

    ; Reset keyboard (0xFF) — triggers re-initialization on real hardware
    call .wait_input
    mov al, 0xFF
    out 0x60, al

    ; Wait for ACK (0xFA) for reset
    mov ecx, 0x20000000
.wait_reset_ack:
    in al, 0x64
    test al, 1
    jnz .got_reset_ack
    dec ecx
    jnz .wait_reset_ack
    jmp .send_enable        ; Timeout — try enable scanning anyway
.got_reset_ack:
    in al, 0x60             ; Consume ACK (0xFA)

    ; Wait for self-test result (0xAA) — can take up to 750ms
    mov ecx, 0x40000000
.wait_bat:
    in al, 0x64
    test al, 1
    jnz .got_bat
    dec ecx
    jnz .wait_bat
    jmp .send_enable        ; Timeout — proceed anyway
.got_bat:
    in al, 0x60             ; Consume self-test result (0xAA)

.send_enable:
    ; Send 0xF4 (Enable Scanning) — required after reset
    call .wait_input
    mov al, 0xF4
    out 0x60, al

    ; Wait for ACK
    mov ecx, 0x20000000
.wait_f4_ack:
    in al, 0x64
    test al, 1
    jnz .got_f4_ack
    dec ecx
    jnz .wait_f4_ack
    jmp .init_done          ; Timeout — proceed
.got_f4_ack:
    in al, 0x60             ; Consume ACK

.init_done:
    sti                     ; Re-enable interrupts after init complete
    popad
    ret

.wait_input:
    ; Wait for 8042 input buffer empty (bit 1 of port 0x64 clear)
    push ecx
    mov ecx, 0x10000
.wi_loop:
    in al, 0x64
    test al, 2
    jz .wi_done
    dec ecx
    jnz .wi_loop
.wi_done:
    pop ecx
    ret

.wait_output:
    ; Wait for 8042 output buffer full (bit 0 of port 0x64 set)
    push ecx
    mov ecx, 0x10000
.wo_loop:
    in al, 0x64
    test al, 1
    jnz .wo_done
    dec ecx
    jnz .wo_loop
.wo_done:
    pop ecx
    ret


; ----------------------------------------------------------------------------
; print_hex_byte - Print AL as 2 hex digits to VGA
; ----------------------------------------------------------------------------
print_hex_byte:
    push eax
    push ecx
    mov cl, al              ; save byte
    shr al, 4              ; high nibble
    call .nibble
    mov al, cl             ; low nibble
    and al, 0x0F
    call .nibble
    pop ecx
    pop eax
    ret
.nibble:
    add al, '0'
    cmp al, '9'
    jle .digit
    add al, 7              ; 'A'-'9'-1
.digit:
    call print_char
    ret

; ----------------------------------------------------------------------------
; print_hex_word - Print AX as 4 hex digits to VGA
; ----------------------------------------------------------------------------
print_hex_word:
    push eax
    push eax
    shr eax, 8
    call print_hex_byte     ; high byte
    pop eax
    call print_hex_byte     ; low byte
    pop eax
    ret


; ----------------------------------------------------------------------------
; init_pic - Remap PIC and mask all IRQs
; IRQ 0-7 -> INT 0x20-0x27, IRQ 8-15 -> INT 0x28-0x2F
; ----------------------------------------------------------------------------
;; init_pit - Set the timer chip's channel 0 to TICK_HZ_BOOT ticks a second:
;; mode 3, divisor PIT_DIVISOR, low byte then high.  Called before sti, with
;; IRQ0 still masked.
init_pit:
    push eax
    mov al, PIT_CH0_MODE3
    out PIT_CMD, al
    mov al, PIT_DIVISOR & 0xFF
    out PIT_CH0, al
    mov al, PIT_DIVISOR >> 8
    out PIT_CH0, al
    pop eax
    ret

;; timer_check - EAX = -1 once TIMER_CHECK_TICKS more ticks have arrived.
;; If they have not by the time the clock chip's seconds have changed twice
;; (a whole second; each read taken with no update in progress), or after
;; TIMER_CHECK_CAP polls when that chip stands still too: prints
;; msg_no_ticks and gives EAX = 0.  Interrupts must be on.  Polls, no hlt.
;; timer_poll is the same check and prints nothing.
timer_check:
    call timer_poll
    test eax, eax
    jnz .said
    push esi
    mov esi, msg_no_ticks
    call print_string
    pop esi
.said:
    ret

timer_poll:
    pushad
    mov ebx, [isr_tick_count]
    add ebx, TIMER_CHECK_TICKS      ; the count to reach
    mov ecx, TIMER_CHECK_CAP
    mov edx, 0x02FF                 ; DH: changes left; DL: last seconds (FF: none read)
.poll:
    mov eax, [isr_tick_count]
    sub eax, ebx
    jns .ok
    mov al, 0x8A                    ; status A (bit 7 of the index: NMI off)
    out 0x70, al
    in al, 0x71
    test al, 0x80                   ; update in progress: read nothing
    jnz .next
    mov al, 0x80                    ; seconds
    out 0x70, al
    in al, 0x71
    cmp al, dl
    je .next
    cmp dl, 0xFF                    ; the first reading only sets DL
    mov dl, al
    je .next
    dec dh
    jz .none
.next:
    dec ecx
    jnz .poll
.none:
    xor al, al
    out 0x70, al                    ; NMI back on
    mov dword [esp + 28], 0         ; pushad's EAX
    popad
    ret
.ok:
    xor al, al
    out 0x70, al
    mov dword [esp + 28], -1
    popad
    ret

init_pic:
    push eax
    push edx

    ; ICW1: begin initialization sequence (cascade mode, ICW4 needed)
    mov al, 0x11
    out PIC1_CMD, al
    out PIC2_CMD, al

    ; ICW2: vector offsets
    mov al, IRQ_BASE_MASTER     ; Master PIC: IRQ 0 -> INT 0x20
    out PIC1_DATA, al
    mov al, IRQ_BASE_SLAVE      ; Slave PIC: IRQ 8 -> INT 0x28
    out PIC2_DATA, al

    ; ICW3: cascade wiring
    mov al, 0x04                ; Master: slave on IRQ2 (bit 2)
    out PIC1_DATA, al
    mov al, 0x02                ; Slave: cascade identity 2
    out PIC2_DATA, al

    ; ICW4: 8086 mode
    mov al, 0x01
    out PIC1_DATA, al
    out PIC2_DATA, al

    ; Mask all IRQs initially (0xFF = all masked)
    mov al, 0xFF
    out PIC1_DATA, al
    out PIC2_DATA, al

    pop edx
    pop eax
    ret

; ----------------------------------------------------------------------------
; init_idt - Build 256-entry IDT at IDT_BASE, load IDTR
; Default: all entries point to isr_default (just iret)
; Specific: IRQ0 (timer), IRQ1 (keyboard), IRQ12 (mouse)
; ----------------------------------------------------------------------------
init_idt:
    push eax
    push ebx
    push ecx
    push edx
    push edi

    ; First, fill all 256 entries with the default handler
    mov edi, IDT_BASE
    mov ecx, IDT_ENTRIES
    mov ebx, isr_default        ; Default handler address
.fill_idt:
    mov eax, ebx
    mov word [edi], ax          ; Offset low 16 bits
    mov word [edi+2], 0x08      ; Code segment selector (GDT code seg)
    mov byte [edi+4], 0         ; Reserved
    mov byte [edi+5], 0x8E      ; Present, DPL=0, 32-bit interrupt gate
    shr eax, 16
    mov word [edi+6], ax        ; Offset high 16 bits
    add edi, IDT_ENTRY_SIZE
    dec ecx
    jnz .fill_idt

    ; The processor's own faults: 0, and 5 to 19 (1 to 4 keep isr_default)
    mov edi, IDT_BASE + 19 * IDT_ENTRY_SIZE
    mov eax, fault_stubs + 19 * 5
.fill_faults:
    call .set_vector
    sub edi, IDT_ENTRY_SIZE
    sub eax, 5
    cmp edi, IDT_BASE + 5 * IDT_ENTRY_SIZE
    jae .fill_faults
    mov edi, IDT_BASE
    mov eax, fault_stubs
    call .set_vector

    ; Install specific ISR handlers
    ; IRQ0 (INT 0x20) - Timer
    mov eax, isr_timer
    mov edi, IDT_BASE + (IRQ_BASE_MASTER + 0) * IDT_ENTRY_SIZE
    mov word [edi], ax
    shr eax, 16
    mov word [edi+6], ax

    ; IRQ1 (INT 0x21) - Keyboard
    mov eax, isr_keyboard
    mov edi, IDT_BASE + (IRQ_BASE_MASTER + 1) * IDT_ENTRY_SIZE
    mov word [edi], ax
    shr eax, 16
    mov word [edi+6], ax

    ; IRQ12 (INT 0x2C) - Mouse
    mov eax, isr_mouse
    mov edi, IDT_BASE + (IRQ_BASE_SLAVE + 4) * IDT_ENTRY_SIZE
    mov word [edi], ax
    shr eax, 16
    mov word [edi+6], ax

    ; Load IDTR
    lidt [idt_descriptor]

    ; Initialize ISR data
    mov dword [isr_tick_count], 0
    mov dword [kb_ring_head], 0
    mov dword [kb_ring_tail], 0
    mov dword [kb_ring_count], 0
    mov dword [mouse_pkt_idx], 0
    mov dword [mouse_pkt_ready], 0
    mov dword [mouse_x], 0
    mov dword [mouse_y], 0
    mov dword [mouse_btn], 0
    mov dword [mouse_click], 0
    mov dword [mouse_key], 0
    mov dword [mouse_pkt_len], 3
    mov dword [mouse_wheel], 0

    ; Clear ISR hook table (16 cells)
    mov edi, ISR_HOOK_TABLE
    xor eax, eax
    mov ecx, 16
.clear_hooks:
    mov [edi], eax
    add edi, 4
    dec ecx
    jnz .clear_hooks

    pop edi
    pop edx
    pop ecx
    pop ebx
    pop eax
    ret

.set_vector:                    ; EDI = the IDT entry, EAX = the handler; keeps both
    mov [edi], ax
    rol eax, 16
    mov [edi+6], ax
    rol eax, 16
    ret

; UEFI-2: the kernel's own GDT, byte for byte boot.asm:284-301 --
; null, 0x08 code (ring 0, exec/read, 4 GB flat), 0x10 data (ring 0,
; read/write, 4 GB flat).  It lives in the kernel image.
align 8
kernel_gdt:
    dd 0, 0                                 ; 0x00 null
    dw 0xFFFF, 0x0000                       ; 0x08 code: limit 15:0, base 15:0
    db 0x00, 10011010b, 11001111b, 0x00     ;      base 23:16, access, flags|limit, base 31:24
    dw 0xFFFF, 0x0000                       ; 0x10 data
    db 0x00, 10010010b, 11001111b, 0x00
kernel_gdt_end:
kernel_gdt_descriptor:
    dw kernel_gdt_end - kernel_gdt - 1      ; 0x17, as boot.asm's
    dd kernel_gdt

; IDT descriptor for LIDT
idt_descriptor:
    dw IDT_ENTRIES * IDT_ENTRY_SIZE - 1   ; Limit (2048 - 1 = 0x7FF)
    dd IDT_BASE                            ; Base address

; ----------------------------------------------------------------------------
; ISR: Default handler (unhandled interrupts)
; ----------------------------------------------------------------------------
isr_default:
    iret

; ----------------------------------------------------------------------------
; Processor faults: say which and where, then ABORT to ok
; A fault returned to with iret runs the same instruction again, forever.
; Each stub is a 5-byte call, so the address it pushes tells the vector.
; ----------------------------------------------------------------------------
fault_stubs:
    times 20 call fault_
fault_:
    pop eax
    sub eax, fault_stubs + 5
    xor edx, edx
    mov ecx, 5
    div ecx                     ; EAX = the vector
    pop ebx                     ; the address, or the error code before it
    mov edx, 0x27D00            ; vectors 8, 10-14 and 17 push one
    bt edx, eax
    jnc .at
    pop ebx
.at:
    mov esp, DATA_STACK_TOP     ; a fault in here cannot walk the stack down
    cld
    sti
    mov esi, msg_fault_divide
    test eax, eax
    jz .say
    mov esi, msg_fault_opcode
    cmp al, 6
    je .say
    mov esi, msg_fault_protect
    cmp al, 13
    je .say
    mov esi, msg_fault_other
.say:
    call print_string
    aam                         ; AH = tens, AL = ones
    add ax, '00'
    push eax
    mov al, ah
    call print_char
    pop eax
    call print_char
    mov esi, msg_fault_at
    call print_string
    mov eax, ebx
    call print_hex
    mov al, ':'
    call print_char
    mov ecx, 8                  ; the bytes there
.bytes:
    mov al, ' '
    call print_char
    mov al, [ebx]
    call print_hex_byte
    inc ebx
    loop .bytes
    mov esi, msg_fault_end
    call print_string
    jmp abort_common

execute_zero:                   ; EXECUTE of 0: no word is there to run
    mov esi, msg_execute_zero
    call print_string
    jmp abort_common

msg_fault_divide:  db 13, 10, 'DIVIDE FAULT ', 0
msg_fault_opcode:  db 13, 10, 'INVALID INSTRUCTION, FAULT ', 0
msg_fault_protect: db 13, 10, 'PROTECTION FAULT ', 0
msg_fault_other:   db 13, 10, 'PROCESSOR FAULT ', 0
msg_fault_at:      db ' at ', 0
msg_fault_end:     db 13, 10, 0
msg_execute_zero:  db 13, 10, 'EXECUTE of 0', 13, 10, 0

; ----------------------------------------------------------------------------
; ISR: Timer (IRQ0 / INT 0x20)
; Increments tick counter, sends EOI to master PIC
; ----------------------------------------------------------------------------
isr_timer:
    pushad
    inc dword [isr_tick_count]
    mov al, PIC_EOI
    out PIC1_CMD, al            ; EOI to master PIC
    popad
    iret

; ----------------------------------------------------------------------------
; ISR: Keyboard (IRQ1 / INT 0x21)
; Reads scancode from port 0x60 into 16-byte ring buffer
; ----------------------------------------------------------------------------
isr_keyboard:
    pushad
    in al, 0x60                 ; Read scancode from keyboard controller

    ; Check if ring buffer is full
    mov ecx, [kb_ring_count]
    cmp ecx, KB_RING_SIZE
    jge .kb_full                ; Drop scancode if buffer full

    ; Write to ring buffer at head position
    mov edi, [kb_ring_head]
    mov byte [kb_ring_buf + edi], al

    ; Advance head with wrap-around
    inc edi
    cmp edi, KB_RING_SIZE
    jb .kb_no_wrap
    xor edi, edi
.kb_no_wrap:
    mov [kb_ring_head], edi
    inc dword [kb_ring_count]

.kb_full:
    mov al, PIC_EOI
    out PIC1_CMD, al            ; EOI to master PIC
    popad
    iret

; ----------------------------------------------------------------------------
; ISR: Mouse (IRQ12 / INT 0x2C)
; Reads data byte into the packet buffer. When MOUSE-PKT-LEN bytes (3, or 4
; with a wheel) are collected, decodes them and sets mouse_pkt_ready.
; IRQ12 is on slave PIC (IRQ 8+4), so EOI goes to BOTH PIC2 and PIC1.
; ----------------------------------------------------------------------------
isr_mouse:
    pushad
    in al, 0x60                 ; Read data byte from PS/2 controller

    ; Store byte in packet buffer at current index.  A packet's first
    ; byte always has bit 3 set; one without it is dropped, so a lost
    ; byte costs one packet instead of every packet after it.
    mov edi, [mouse_pkt_idx]
    test edi, edi
    jnz .mouse_store
    test al, 0x08
    jz .mouse_partial
.mouse_store:
    mov byte [mouse_pkt_buf + edi], al

    ; Advance packet index
    inc edi
    cmp edi, [mouse_pkt_len]
    jb .mouse_partial

    ; Full packet received — decode it
    ; Byte 0: buttons/signs, Byte 1: X movement, Byte 2: Y movement,
    ; Byte 3 (4-byte packets only): wheel
    movzx eax, byte [mouse_pkt_buf]    ; buttons/flags byte
    mov ebx, eax
    and ebx, 0x07                       ; Low 3 bits = button state
    mov ecx, [mouse_btn]
    not ecx
    and ecx, ebx                        ; buttons that just went down
    or [mouse_click], ecx
    mov [mouse_btn], ebx

    ; X movement (sign-extend using bit 4 of byte 0)
    movzx ecx, byte [mouse_pkt_buf + 1]
    test eax, 0x10                      ; X sign bit
    jz .mouse_x_pos
    or ecx, 0xFFFFFF00                  ; Sign-extend negative
.mouse_x_pos:
    add [mouse_x], ecx

    ; Y movement (sign-extend using bit 5 of byte 0)
    movzx ecx, byte [mouse_pkt_buf + 2]
    test eax, 0x20                      ; Y sign bit
    jz .mouse_y_pos
    or ecx, 0xFFFFFF00                  ; Sign-extend negative
.mouse_y_pos:
    add [mouse_y], ecx

    ; Wheel: byte 3's low nibble, signed
    cmp dword [mouse_pkt_len], 4
    jne .mouse_done
    movzx ecx, byte [mouse_pkt_buf + 3]
    shl ecx, 28
    sar ecx, 28
    add [mouse_wheel], ecx
.mouse_done:

    ; Reset packet index, set ready flag
    xor edi, edi
    mov dword [mouse_pkt_ready], 1

.mouse_partial:
    mov [mouse_pkt_idx], edi

    ; EOI to both slave and master PIC (IRQ12 is on slave)
    mov al, PIC_EOI
    out PIC2_CMD, al            ; EOI to slave PIC
    out PIC1_CMD, al            ; EOI to master PIC
    popad
    iret

; ----------------------------------------------------------------------------
; serial_putchar - Write character in AL to serial port
; ----------------------------------------------------------------------------
serial_putchar:
    cmp byte [serial_present], 0
    je .skip                ; No COM1 — don't touch serial ports
    push edx
    push eax
    mov dx, COM1_PORT + 5
.wait:
    in al, dx
    test al, 0x20           ; Transmit buffer empty?
    jz .wait
    pop eax
    mov dx, COM1_PORT
    out dx, al
    pop edx
.skip:
    ret

; ----------------------------------------------------------------------------
; serial_getchar - Read character from serial port into AL (non-blocking)
; Returns: AL = char, CF clear = data available, CF set = no data
; (Previously used ZF which broke on NULL characters)
; ----------------------------------------------------------------------------
serial_getchar:
    cmp byte [serial_present], 0
    je .no_data             ; No COM1 hardware — skip
    push edx
    mov dx, COM1_PORT + 5
    in al, dx
    test al, 1              ; Data ready?
    jz .no_data_pop
    mov dx, COM1_PORT
    in al, dx
    pop edx
    clc                     ; CF=0: data available
    ret
.no_data_pop:
    pop edx
.no_data:
    stc                     ; CF=1: no data
    ret

; ----------------------------------------------------------------------------
; init_screen - Initialize VGA text mode
; ----------------------------------------------------------------------------
init_screen:
    push eax
    push ecx
    push edi
    
    ; Clear screen
    mov edi, [vga_base]
    mov ecx, VGA_WIDTH * VGA_HEIGHT
    mov ax, (VGA_ATTR << 8) | ' '
    rep stosw
    call fb_redraw

    ; Reset cursor
    mov dword [cursor_x], 0
    mov dword [cursor_y], 0
    mov dword [ser_col], 0
    mov dword [wrap_rows], 0
    
    pop edi
    pop ecx
    pop eax
    ret

; ----------------------------------------------------------------------------
; net_flush - Flush net console buffer as UDP packet via RTL8168 TX
; Called from print_char when LF detected or buffer full.
; Uses pre-built frame header template at net_frame_hdr (42 bytes).
; Patches: IP total length, IP ID, IP checksum, UDP length.
; Synchronous: waits for TxOK in ISR before returning.
; ----------------------------------------------------------------------------
net_flush:
    pushad
    mov byte [net_flushing], 1

    mov ecx, [net_buf_pos]
    test ecx, ecx
    jz .nf_done

    ; Copy 42-byte header template to TX-BUF
    mov edi, [net_tx_buf]
    mov esi, net_frame_hdr
    push ecx
    push edi                    ; save TX-BUF base
    mov ecx, 42
    rep movsb
    ; EDI now at TX-BUF + 42

    ; Copy payload (net_buf) to TX-BUF + 42
    pop ebx                     ; EBX = TX-BUF base
    pop ecx                     ; ECX = payload_len
    mov esi, net_buf
    push ecx
    rep movsb

    ; Compute frame length (min 60)
    pop ecx                     ; payload_len
    lea edx, [ecx + 42]
    cmp edx, 60
    jge .nf_no_pad
    mov edx, 60
.nf_no_pad:
    push edx                    ; save frame_len

    ; Patch IP total length at offset 16 (big-endian)
    lea eax, [ecx + 28]
    mov byte [ebx + 16], ah
    mov byte [ebx + 17], al

    ; Patch UDP length at offset 38 (big-endian)
    lea eax, [ecx + 8]
    mov byte [ebx + 38], ah
    mov byte [ebx + 39], al

    ; Patch IP ID at offset 18 (big-endian)
    inc dword [net_pkt_id]
    mov eax, [net_pkt_id]
    mov byte [ebx + 18], ah
    mov byte [ebx + 19], al

    ; Zero IP checksum field at offset 24
    mov word [ebx + 24], 0

    ; Compute IP checksum: sum 10 big-endian 16-bit words
    ; IP header starts at offset 14 in frame
    xor eax, eax
    lea esi, [ebx + 14]
    mov ecx, 10
.nf_cksum:
    movzx edx, byte [esi]
    shl edx, 8
    movzx edi, byte [esi + 1]
    or edx, edi
    add eax, edx
    add esi, 2
    dec ecx
    jnz .nf_cksum

    ; Fold carry (twice)
    mov edx, eax
    shr edx, 16
    and eax, 0xFFFF
    add eax, edx
    mov edx, eax
    shr edx, 16
    add eax, edx
    and eax, 0xFFFF
    xor eax, 0xFFFF

    ; Store checksum at offset 24 (big-endian)
    mov byte [ebx + 24], ah
    mov byte [ebx + 25], al

    ; Set up TX descriptor
    pop edx                     ; frame_len
    mov edi, [net_tx_desc]
    or edx, 0xF0000000          ; OWN + EOR + FS + LS
    mov [edi], edx              ; opts1
    mov dword [edi + 4], 0      ; opts2
    mov [edi + 8], ebx          ; buf addr low (= TX-BUF)
    mov dword [edi + 12], 0     ; buf addr high

    ; Clear TX status, trigger TX, wait for wire completion
    mov eax, [net_rtl_base]
    mov word [eax + 0x3E], 0x000C   ; Clear TxOK + TxErr (w1c)
    mov byte [eax + 0x38], 0x40     ; TxPoll = NPQ

    ; Wait for TxOK or TxErr (ISR bits 2-3) — frame on wire
    mov ecx, 100000
.nf_wait_txok:
    test word [eax + 0x3E], 0x000C
    jnz .nf_txdone
    pause
    dec ecx
    jnz .nf_wait_txok
.nf_txdone:
    mov word [eax + 0x3E], 0x000C   ; Acknowledge TX status
    movzx ecx, word [eax + 0x3E]   ; Read-back flushes PCI posted writes

    ; Reset buffer
    mov dword [net_buf_pos], 0

.nf_done:
    mov byte [net_flushing], 0
    popad
    ret

; ----------------------------------------------------------------------------
; print_char - Print character in AL to both VGA and serial port.  Serial
; gets every byte as before; VGA wraps at column 80 onto the next row.
; ----------------------------------------------------------------------------
print_char:
    call mirror_char        ; Serial and net console: every byte, unchanged

    push ebx
    push ecx
    push edx
    push edi

    cmp al, 13              ; Carriage return
    je .cr
    cmp al, 10              ; Line feed
    je .lf
    cmp al, 8               ; Backspace
    je .bs

    ; Normal character.  Deferred wrap: a full row (cursor_x = 80) moves
    ; to the next row only when the 81st character comes, so 80 characters
    ; then CR LF, and the bottom-right cell, behave as before.  The wrap is
    ; VGA only (serial has no columns), counts for MORE, and marks the new
    ; row as continuing the one above (wrap_rows) for backspace.
    cmp dword [cursor_x], VGA_WIDTH
    jl .in_row
    mov dword [cursor_x], 0
    push eax
    call vga_newline
    pop eax
    mov ecx, [cursor_y]
    bts dword [wrap_rows], ecx
.in_row:
    call vga_put
    inc dword [cursor_x]
    inc dword [ser_col]     ; the column as it was before the deferred wrap
    cmp dword [ser_col], VGA_WIDTH
    jl .done
    mov dword [ser_col], 0
    jmp .done

.cr:
    mov dword [cursor_x], 0
    mov dword [ser_col], 0
    jmp .done

.lf:
    cmp dword [cursor_x], VGA_WIDTH     ; a pending wrap ends with this LF
    jl .lf_row
    mov dword [cursor_x], 0
.lf_row:
    push eax
    call vga_newline
    pop eax
    mov ecx, [cursor_y]
    btr dword [wrap_rows], ecx
    jmp .done

.bs:
    ; Serial: a space follows the backspace when the old column (ser_col)
    ; was not 0, exactly as before this change.
    cmp dword [ser_col], 0
    je .bs_vga
    dec dword [ser_col]
    push eax
    mov al, ' '
    call mirror_char
    pop eax
.bs_vga:
    ; VGA: erase the cell left of the cursor; at column 0 of a row that
    ; continues the one above, that is column 79 of the row above.
    cmp dword [cursor_x], 0
    jne .bs_erase
    mov ecx, [cursor_y]
    cmp ecx, [con_top]
    jbe .done
    btr dword [wrap_rows], ecx
    jnc .done
    dec dword [cursor_y]
    mov dword [cursor_x], VGA_WIDTH
.bs_erase:
    dec dword [cursor_x]
    push eax
    mov al, ' '
    call vga_put
    pop eax

.done:
    pop edi
    pop edx
    pop ecx
    pop ebx
    ret

; ----------------------------------------------------------------------------
; mirror_char - AL to the serial port and, when on, the net console buffer
; (flushed on LF or full).  print_char's first step; also its backspace's
; space, which serial gets but the VGA path writes itself.
; ----------------------------------------------------------------------------
mirror_char:
    call serial_putchar

    ; --- Net console: buffer char for UDP ---
    cmp byte [net_console_enabled], 0
    je .no_net
    cmp byte [net_flushing], 0
    jne .no_net
    push edx
    movzx edx, al
    push eax
    mov eax, [net_buf_pos]
    mov byte [net_buf + eax], dl
    inc eax
    mov [net_buf_pos], eax
    pop eax
    pop edx
    ; Flush on LF (0x0A) or buffer full
    cmp al, 10
    je .net_do_flush
    cmp dword [net_buf_pos], 256
    jge .net_do_flush
    jmp .no_net
.net_do_flush:
    push eax
    call net_flush
    pop eax
.no_net:
    ret

; ----------------------------------------------------------------------------
; vga_put - AL at (cursor_x, cursor_y), attribute VGA_ATTR; the cursor does
; not move.  Mirrors the cell to the framebuffer when fb_on.  Clobbers AH.
; ----------------------------------------------------------------------------
vga_put:
    push ecx
    push edi
    mov edi, [vga_base]
    mov ecx, [cursor_y]
    imul ecx, VGA_WIDTH * 2
    add edi, ecx
    mov ecx, [cursor_x]
    shl ecx, 1
    add edi, ecx
    mov ah, VGA_ATTR
    stosw
    cmp byte [fb_on], 0
    je .ret
    push eax
    mov eax, [cursor_y]
    imul eax, VGA_WIDTH
    add eax, [cursor_x]
    call fb_cell
    pop eax
.ret:
    pop edi
    pop ecx
    ret

; ----------------------------------------------------------------------------
; vga_newline - cursor_y to the next row, scrolling at the bottom (wrap_rows
; scrolls with the rows); then MORE's row count and pause.  Clobbers EAX,
; ECX.  Used by LF and by the deferred wrap.
; ----------------------------------------------------------------------------
vga_newline:
    inc dword [cursor_y]
    mov ecx, [con_top]
    add ecx, [con_rows]         ; the band's bottom (exclusive)
    cmp [cursor_y], ecx
    jl .more
    dec ecx
    mov [cursor_y], ecx
    call scroll_screen
.more:
    ; MORE pagination: count rows and pause when a screen is full
    cmp byte [more_enabled], 0
    je .ret
    inc dword [more_lines]
    mov eax, [con_rows]
    sub eax, 2                  ; a band's rows less the pause and the prompt
    cmp [more_lines], eax
    jl .ret
    ; Pause: print "-- more --" and wait for keypress
    push esi
    mov esi, msg_more
    call print_string
    call read_key               ; Wait for any key
    ; Clear the "-- more --" line: CR + spaces + CR
    mov al, 13
    call serial_putchar
    mov dword [cursor_x], 0
    mov dword [ser_col], 0
    mov ecx, 12
.more_clear:
    mov al, ' '
    push ecx
    call print_char
    pop ecx
    dec ecx
    jnz .more_clear
    mov al, 13
    call serial_putchar
    mov dword [cursor_x], 0
    mov dword [ser_col], 0
    pop esi
    mov dword [more_lines], 0
.ret:
    ret

; ----------------------------------------------------------------------------
; scroll_screen - Scroll VGA text buffer up one line
; ----------------------------------------------------------------------------
scroll_screen:
    push ecx
    push edx
    push esi
    push edi

    ; wrap_rows: the band's bits move up one row, the others stay
    mov ecx, [con_rows]
    mov eax, 1
    shl eax, cl
    dec eax
    mov ecx, [con_top]
    shl eax, cl                 ; EAX = the band's bits
    mov edx, [wrap_rows]
    and edx, eax
    shr edx, 1
    and edx, eax
    not eax
    and eax, [wrap_rows]
    or eax, edx
    mov [wrap_rows], eax

    imul edi, [con_top], VGA_WIDTH * 2
    add edi, [vga_base]
    lea esi, [edi + VGA_WIDTH * 2]
    imul ecx, [con_rows], VGA_WIDTH
    sub ecx, VGA_WIDTH
    rep movsw

    ; Clear last line
    mov ecx, VGA_WIDTH
    mov ax, (VGA_ATTR << 8) | ' '
    rep stosw
    call fb_redraw

    pop edi
    pop esi
    pop edx
    pop ecx
    ret

; ----------------------------------------------------------------------------
; fb_cell / fb_redraw / fb_flush (UEFI-4): draw text-buffer cells to the
; framebuffer as 8x16 glyphs in the VGA palette (fg = attribute bits 0-3,
; bg = bits 4-6).  fb_cell: EAX = cell index; it also records the cell in
; FB_DRAWN.  The font is code page 437; character 0 is a space.  fb_flush draws
; only the cells that differ from FB_DRAWN: the forms and the editors write
; the text buffer directly (SCREEN), and the key waits flush it.  All three
; are no-ops unless fb_on.
; ----------------------------------------------------------------------------
fb_palette:
    dd 0x000000, 0x0000AA, 0x00AA00, 0x00AAAA, 0xAA0000, 0xAA00AA, 0xAA5500, 0xAAAAAA
    dd 0x555555, 0x5555FF, 0x55FF55, 0x55FFFF, 0xFF5555, 0xFF55FF, 0xFFFF55, 0xFFFFFF
fb_fg:  dd 0
fb_bg:  dd 0
fb_cursor: dd -1                        ; the cursor's cell (CURSOR-CELL); -1 = none
fb_cell:
    cmp byte [fb_on], 0
    je .ret
    cmp byte [fb_hide], 0
    jne .ret                            ; hidden: SCREEN only, nothing drawn
    cmp eax, VGA_WIDTH * VGA_HEIGHT
    jae .ret                            ; off the screen (no cursor: -1)
    pushad
    mov ebx, eax
    mov esi, [vga_base]
    movzx eax, word [esi + ebx * 2]     ; character, attribute
    mov [FB_DRAWN + ebx * 2], ax
    movzx ecx, ah
    mov edx, ecx
    and ecx, 15
    mov ecx, [fb_palette + ecx * 4]
    mov [fb_fg], ecx
    shr edx, 4
    and edx, 7
    mov edx, [fb_palette + edx * 4]
    mov [fb_bg], edx
    movzx eax, al
    dec eax                             ; the first glyph is character 1
    jns .glyph
    mov eax, ' ' - 1                    ; character 0 is a space
.glyph:
    shl eax, 4
    add eax, [fb_font]
    mov esi, eax                        ; 16 glyph rows
    mov eax, ebx
    xor edx, edx
    mov ecx, VGA_WIDTH
    div ecx                             ; EAX = row, EDX = column
    shl eax, 4                          ; pixel y = row * 16
    imul eax, [fb_pitch]
    shl edx, 5                          ; pixel x * 4 bytes = column * 32
    add eax, edx
    add eax, [fb_addr]
    add eax, [fb_coff]                  ; where the console sits
    mov edi, eax
    mov ecx, 16
.row:
    mov bl, [esi]
    inc esi
    push edi
    mov edx, 8
.px:
    mov eax, [fb_bg]
    shl bl, 1
    jnc .bg
    mov eax, [fb_fg]
.bg:
    stosd
    dec edx
    jnz .px
    pop edi
    add edi, [fb_pitch]
    dec ecx
    jnz .row
    mov eax, [esp + 28]                 ; the cell (pushad's EAX)
    cmp eax, [fb_cursor]
    jne .done
    mov eax, [fb_pitch]
    sub edi, eax
    sub edi, eax                        ; glyph rows 14 and 15: the cursor
    mov eax, [fb_fg]
    mov edx, 2
.ul:
    push edi
    mov ecx, 8
    rep stosd
    pop edi
    add edi, [fb_pitch]
    dec edx
    jnz .ul
.done:
    popad
.ret:
    ret

fb_flush:
    cmp byte [fb_on], 0
    je .ret
    push eax
    push edx
    push esi
    mov esi, [vga_base]
    xor eax, eax
.cell:
    mov dx, [esi + eax * 2]
    cmp dx, [FB_DRAWN + eax * 2]
    je .same
    call fb_cell
.same:
    inc eax
    cmp eax, VGA_WIDTH * VGA_HEIGHT
    jb .cell
    pop esi
    pop edx
    pop eax
.ret:
    ret

; fb_vbe_setup (URWriter Phase 2): a BIOS boot whose vbe_stub set a 32-bpp
; mode (VBE-STATUS 1) of at least 640x400, with the image in RAM (memdisk,
; BLK_IMAGE_BASE) holding the font at FONT_BLK -> the UEFI-4 console draws
; on that framebuffer too, an 80x25 panel at the bottom right (FB-CON);
; the text buffer moves to FB_SHADOW.  Otherwise nothing changes.
fb_vbe_setup:
    cmp word [VBE_CELLS + 20], 0x0120   ; FB-BPP 32, VBE-STATUS 1
    jne .ret
    mov eax, [VBE_CELLS + 12]
    sub eax, FB_CON_W
    jb .ret
    mov edx, [VBE_CELLS + 16]
    sub edx, FB_CON_H
    jb .ret
    mov ecx, [BLK_IMAGE_BASE]
    jecxz .ret
    add ecx, COMBINED_HEADER_SIZE + FONT_BLK * BLOCK_SIZE
    cmp dword [ecx], 'FNT1'
    jne .ret
    cmp word [ecx + 4], 0xFF01          ; first 1, count 255
    jne .ret
    add ecx, 16
    mov [fb_font], ecx
    mov [fb_con_x], eax
    mov [fb_con_y], edx
    cld                                 ; rep movsd below: kernel_start's cld is skipped on vbe boots
    mov esi, VBE_CELLS + 4              ; FB-ADDR FB-PITCH FB-W FB-H, in
    mov edi, fb_addr                    ; fb_addr fb_pitch fb_width fb_height order
    mov ecx, 4
    rep movsd
    imul edx, [fb_pitch]
    lea eax, [edx + eax * 4]
    mov [fb_coff], eax
    mov dword [vga_base], FB_SHADOW
    mov byte [fb_on], 1
.ret:
    ret

fb_redraw:
    cmp byte [fb_on], 0
    je .ret
    push eax
    xor eax, eax
.cell:
    call fb_cell
    inc eax
    cmp eax, VGA_WIDTH * VGA_HEIGHT
    jb .cell
    pop eax
.ret:
    ret

; ----------------------------------------------------------------------------
; print_string - Print null-terminated string at ESI
; ----------------------------------------------------------------------------
print_string:
    push eax
    push esi
.loop:
    lodsb
    test al, al
    jz .done
    call print_char
    jmp .loop
.done:
    pop esi
    pop eax
    ret

; ----------------------------------------------------------------------------
; print_number - Print signed number in EAX using current BASE
; ----------------------------------------------------------------------------
print_number:
    push ebx
    push ecx
    push edx
    push esi
    push edi

    mov edi, num_buffer + 32
    mov byte [edi], 0

    mov ebx, [VAR_BASE]
    test eax, eax
    jns .positive

    ; Negative
    push eax
    mov al, '-'
    call print_char
    pop eax
    neg eax

.positive:
    mov ecx, eax

.digit_loop:
    xor edx, edx
    div ebx

    cmp dl, 10
    jl .decimal
    add dl, 'A' - 10
    jmp .store
.decimal:
    add dl, '0'
.store:
    dec edi
    mov [edi], dl

    test eax, eax
    jnz .digit_loop

    ; Print the number
    mov esi, edi
    call print_string

    pop edi
    pop esi
    pop edx
    pop ecx
    pop ebx
    ret

; ----------------------------------------------------------------------------
; print_unsigned - Print unsigned number in EAX using current base
; ----------------------------------------------------------------------------
print_unsigned:
    push ebx
    push ecx
    push edx
    push esi
    push edi

    mov edi, num_buffer + 32
    mov byte [edi], 0

    mov ebx, [VAR_BASE]
    test ebx, ebx
    jnz .valid_base
    mov ebx, 10                 ; Default to decimal
.valid_base:

.digit_loop:
    xor edx, edx
    div ebx

    cmp dl, 10
    jl .decimal
    add dl, 'A' - 10
    jmp .store
.decimal:
    add dl, '0'
.store:
    dec edi
    mov [edi], dl

    test eax, eax
    jnz .digit_loop

    ; Print the number
    mov esi, edi
    call print_string

    pop edi
    pop esi
    pop edx
    pop ecx
    pop ebx
    ret

; ----------------------------------------------------------------------------
; print_hex - Print 8-digit hex number in EAX
; ----------------------------------------------------------------------------
print_hex:
    push ebx
    push ecx
    push edx
    
    mov ecx, 8                  ; 8 hex digits
    mov ebx, eax
    
.next_digit:
    rol ebx, 4                  ; Rotate left to get next nibble
    mov al, bl
    and al, 0x0F
    cmp al, 10
    jl .decimal
    add al, 'A' - 10
    jmp .print
.decimal:
    add al, '0'
.print:
    call print_char
    dec ecx
    jnz .next_digit
    
    pop edx
    pop ecx
    pop ebx
    ret

; ----------------------------------------------------------------------------
; print_hex_short - Print 4-digit hex number in EAX (lower 16 bits)
; ----------------------------------------------------------------------------
print_hex_short:
    push ebx
    push ecx
    push edx
    
    mov ecx, 4                  ; 4 hex digits
    mov ebx, eax
    shl ebx, 16                 ; Move to upper 16 bits for rotation
    
.next_digit:
    rol ebx, 4                  ; Rotate left to get next nibble
    mov al, bl
    and al, 0x0F
    cmp al, 10
    jl .decimal
    add al, 'A' - 10
    jmp .print
.decimal:
    add al, '0'
.print:
    call print_char
    dec ecx
    jnz .next_digit
    
    pop edx
    pop ecx
    pop ebx
    ret

; ----------------------------------------------------------------------------
; read_key - Wait for and return a keypress in AL
; Tracks Ctrl key state. Ctrl+C returns 3 (ETX); read_line sets break_flag.
; ----------------------------------------------------------------------------
read_key:
    call read_key_raw
    cmp al, 0x17                ; the focus-switch key (Ctrl+W)
    jne .rk_ret
    push eax
    call focus_switch
    pop eax
    jz .rk_ret                  ; not run: Ctrl+W goes to the caller
    jmp read_key
.rk_ret:
    ret

; focus_switch - run FOCUS-HOOK unless none is set or one is running.
; EAX = 1 (ZF clear) when it ran, 0 (ZF set) when not.
focus_switch:
    xor eax, eax
    cmp dword [focus_hook], 0
    je .fs_ret
    cmp byte [focus_busy], 0
    jne .fs_ret
    mov byte [focus_busy], 1
    pushad
    mov eax, [focus_hook]
    call execute_xt
    popad
    mov byte [focus_busy], 0
    call crtc_follow
    inc eax
.fs_ret:
    test eax, eax
    ret

; crtc_follow - the cursor to (cursor_x, cursor_y), through cursor_to
crtc_follow:
    pushad
    mov eax, [cursor_y]
    imul eax, eax, VGA_WIDTH
    mov ecx, [cursor_x]
    cmp ecx, VGA_WIDTH - 1
    jbe .cf_x
    mov ecx, VGA_WIDTH - 1
.cf_x:
    add eax, ecx
    call cursor_to
    popad
    ret

; cursor_to - EAX = a cell (row * 80 + col).  Records it in fb_cursor (-1
; when off the screen); BIOS: the CRTC cursor there; UEFI framebuffer: the
; old cell redrawn without the cursor, the new one with it (fb_cell).
cursor_to:
    pushad
    mov ecx, eax
    cmp eax, VGA_WIDTH * VGA_HEIGHT
    jb .ct_on
    or eax, -1                  ; off the screen: no cursor drawn
.ct_on:
    xchg eax, [fb_cursor]       ; EAX = the cell it was on
    cmp byte [fb_on], 0
    je .ct_crtc
    call fb_cell                ; the old cell, without it
    mov eax, [fb_cursor]
    call fb_cell                ; the new cell, with it
    popad
    ret
.ct_crtc:
    mov dx, 0x3D4
    mov al, 0x0F
    out dx, al
    inc dx
    mov al, cl
    out dx, al
    dec dx
    mov al, 0x0E
    out dx, al
    inc dx
    mov al, ch
    out dx, al
    popad
    ret

read_key_raw:
    push ebx

.wait:
    ; Check serial port first (for QEMU testing)
    call serial_getchar
    jc .try_kbd             ; CF set = no serial data
    ; Got serial character in AL (Ctrl+C arrives as 3 already)
    mov byte [key_mods], 0  ; no Shift or Ctrl over serial
    pop ebx
    ret

.try_kbd:
    ; Check keyboard ring buffer (filled by IRQ1 ISR)
    cmp dword [kb_ring_count], 0
    jne .read_ring
    ; A form loop's MOUSE-KEY: a ready mouse packet wakes KEY with it
    mov eax, [mouse_key]
    test eax, eax
    jz .idle
    cmp dword [mouse_pkt_ready], 0
    je .idle
    pop ebx
    ret
.idle:
    call fb_flush           ; UEFI: show what the screen memory holds now
    hlt                     ; Sleep until interrupt (timer/keyboard)
    jmp .wait

.read_ring:
    ; Read scancode from ring buffer
    push edi
    mov edi, [kb_ring_tail]
    movzx eax, byte [kb_ring_buf + edi]
    inc edi
    cmp edi, KB_RING_SIZE
    jb .no_wrap
    xor edi, edi
.no_wrap:
    mov [kb_ring_tail], edi
    dec dword [kb_ring_count]
    pop edi

.got_scancode:

    ; E0 prefix: kept for the next byte only. A gray key decodes
    ; as its number-pad twin; E0 only marks a fake Shift.
    cmp al, 0xE0
    jne .not_e0
    mov byte [kb_e0], 1
    jmp .wait
.not_e0:
    xor bl, bl
    xchg bl, [kb_e0]        ; BL = 1 when this byte follows E0

    ; Track Ctrl key state (scancode 0x1D = press, 0x9D = release)
    cmp al, 0x1D
    je .ctrl_press
    cmp al, 0x9D
    je .ctrl_release
    ; Alt (0x38; E0 38 the right Alt): KEY-MODS 4
    cmp al, 0x38
    je .alt_press
    cmp al, 0xB8
    je .alt_release

    ; Track Shift key state. After E0, 2A/AA/36/B6 is the fake
    ; Shift around a gray key with Num Lock on: ignored (2A and
    ; 36 give 0 in the tables, AA and B6 are releases).
    test bl, bl
    jnz .not_shift
    cmp al, 0x2A            ; Left Shift press
    je .shift_press
    cmp al, 0x36            ; Right Shift press
    je .shift_press
    cmp al, 0xAA            ; Left Shift release
    je .shift_release
    cmp al, 0xB6            ; Right Shift release
    je .shift_release
.not_shift:
    ; E0 37 is Print Screen (its E0 2A was ignored above): no
    ; key. A plain 37 is the number pad's * (private FUTURE-TODO
    ; entry 11).
    test bl, bl
    jz .not_prtsc
    cmp al, 0x37
    je .wait
.not_prtsc:

    ; Caps Lock toggle (press only; release 0xBA falls through to >= 0x80)
    cmp al, 0x3A
    je .caps_toggle

    ; Key release? (bit 7 set = release, unsigned >= 0x80)
    cmp al, 0x80
    jae .wait

    ; Check for Ctrl+C: Ctrl held + 'c' scancode (0x2E)
    cmp byte [ctrl_held], 0
    je .normal_key
    cmp al, 0x2E            ; 'c' scancode
    je .ctrl_c
    cmp al, 0x11            ; 'w' scancode
    jne .normal_key
    mov al, 0x17
    jmp .check_result

.normal_key:
    ; Look up ASCII — use shifted table if Shift held
    movzx ebx, al
    cmp byte [shift_held], 0
    jne .use_shift_table
    mov al, [scancode_to_ascii + ebx]
    jmp .apply_caps
.use_shift_table:
    mov al, [scancode_to_ascii_shift + ebx]

.apply_caps:
    ; Caps Lock toggles letter case (a-z <-> A-Z)
    cmp byte [caps_lock], 0
    je .check_result
    cmp al, 'a'
    jb .check_upper
    cmp al, 'z'
    ja .check_result
    sub al, 0x20            ; lowercase -> uppercase
    jmp .check_result
.check_upper:
    cmp al, 'A'
    jb .check_result
    cmp al, 'Z'
    ja .check_result
    add al, 0x20            ; uppercase -> lowercase

.check_result:
    test al, al
    jz .wait

.latch_mods:                ; KEY-MODS: 4 Alt, 2 Ctrl, 1 Shift
    mov bl, [ctrl_held]
    add bl, bl
    or bl, [shift_held]
    mov bh, [alt_held]
    shl bh, 2
    or bl, bh
    mov [key_mods], bl
    pop ebx
    ret

.ctrl_press:
    mov byte [ctrl_held], 1
    jmp .wait

.ctrl_release:
    mov byte [ctrl_held], 0
    jmp .wait

.shift_press:
    mov byte [shift_held], 1
    jmp .wait

.alt_press:
    mov byte [alt_held], 1
    jmp .wait

.alt_release:
    mov byte [alt_held], 0
    jmp .wait

.shift_release:
    mov byte [shift_held], 0
    jmp .wait

.caps_toggle:
    xor byte [caps_lock], 1
    jmp .wait

.ctrl_c:
    mov al, 3               ; ETX (Ctrl+C character); read_line sets break_flag
    jmp .latch_mods

; ============================================================================
; Interpreter support routines
; ============================================================================
; (interpret_ has been replaced by inline code in code_INTERPRET above)

; ----------------------------------------------------------------------------
; word_ - Parse next word from input, return address in EAX
; ----------------------------------------------------------------------------
word_:
    push ebx
    push ecx
    push edi
    push esi

    ; Source-identity bound in EBX (same test as STR_SOURCE_CAP,
    ; same reason: VAR_BLK is a PUN -- the boot embed stream runs
    ; with BLK=1 over a multi-KB NUL-terminated source that must
    ; NOT be capped at BLOCK_SIZE).  A source inside the block
    ; buffer pool is bounded at TIB+BLOCK_SIZE; every other source
    ; (interactive TIB, embed stream) is NUL-terminated by its
    ; producer and gets the address sentinel.  The sentinel is
    ; 0xFFFFFFFF and BOTH bound compares below are UNSIGNED address
    ; compares (jae), so no reachable ESI equals it -- this is not
    ; the signed-sentinel trap (see VAR_STR_CAP's 0x7FFFFFFF note):
    ; nothing here reads EBX as a signed quantity.
    ; This bound is what TERMINATES block parsing: LOAD/--> no
    ; longer plant a NUL at [buffer+BLOCK_SIZE].  That stamp landed
    ; on byte 0 of the NEIGHBOURING slot's cached data on every
    ; cache HIT, turning that block's next reload into a silent
    ; no-op (Bug #34, tests/test_block_reload.py -- the HP
    ; second-THRU 14-error spew, 2026-09-05).
    mov esi, [VAR_TIB]
    mov ebx, 0xFFFFFFFF
    cmp esi, BLK_BUF_DATA
    jb .unbounded
    cmp esi, BLK_BUF_GUARD
    jae .unbounded
    lea ebx, [esi + BLOCK_SIZE]
.unbounded:
    add esi, [VAR_TOIN]

    ; Skip leading spaces
.skip_space:
    cmp esi, ebx
    jae .empty                  ; bound reached = source exhausted
    lodsb
    cmp al, ' '
    je .skip_space
    cmp al, 9               ; Tab
    je .skip_space
    
    test al, al             ; End of line?
    jz .empty
    cmp al, 13
    je .empty
    cmp al, 10
    je .empty
    
    ; Found start of word
    dec esi
    mov edi, word_buffer
    xor ecx, ecx
    
.copy_word:
    cmp esi, ebx
    jae .word_at_bound          ; bound mid-word: word ends here
    lodsb
    cmp al, ' '
    je .end_word
    cmp al, 9
    je .end_word
    test al, al
    jz .end_word
    cmp al, 13
    je .end_word
    cmp al, 10
    je .end_word

    ; Convert to uppercase for dictionary matching
    cmp al, 'a'
    jb .no_upper
    cmp al, 'z'
    ja .no_upper
    sub al, 0x20
.no_upper:
    stosb
    inc ecx
    cmp ecx, 31             ; Max word length
    jl .copy_word
    jmp .end_word           ; max-length cutoff keeps its OLD fall-through
                            ; (.end_word, dec esi and all) -- preserved
                            ; verbatim, quirk included, so the bound fix
                            ; changes nothing for >31-char words

.word_at_bound:
    ; Bound reached mid-word: NO delimiter was consumed, so skip
    ; the .end_word back-up (its dec would point back INTO the
    ; word's last character).  ESI == bound here, so the NEXT word_
    ; call trips the .skip_space bound check and reports source
    ; exhaustion via .empty.
    mov byte [edi], 0       ; Null terminate
    jmp .update_toin

.end_word:
    mov byte [edi], 0       ; Null terminate

    ; CRITICAL: lodsb advanced ESI past the delimiter. If the delimiter
    ; was NUL/CR/LF (end-of-line), we must NOT advance past it — otherwise
    ; the next word_ call reads leftover garbage from previous, longer lines.
    ; Fix: always back up to point AT the delimiter. For space/tab delimiters,
    ; the next word_ call will simply skip it in .skip_space.
    dec esi

.update_toin:
    ; Update >IN
    mov eax, esi
    sub eax, [VAR_TIB]
    mov [VAR_TOIN], eax

    mov eax, word_buffer
    pop esi
    pop edi
    pop ecx
    pop ebx
    ret

.empty:
    xor eax, eax
    mov dword [VAR_TOIN], 0
    pop esi
    pop edi
    pop ecx
    pop ebx
    ret

; ----------------------------------------------------------------------------
; find_ - Find word in dictionary
; Input: word in word_buffer
; Output: EAX = XT (or 0 if not found), ECX = flags+len byte (if found)
; ----------------------------------------------------------------------------
find_:
    push ebx
    push edx
    push edi
    push esi

    ; Get word length from word_buffer
    mov esi, word_buffer
    xor ecx, ecx
.len_loop:
    lodsb
    test al, al
    jz .got_len
    inc ecx
    jmp .len_loop
.got_len:
    mov edx, ecx            ; EDX = word length

    ; Walk the search order: VAR_SEARCH_ORDER[0..depth-1]
    ; Each entry is the address of a vocabulary's LATEST cell
    xor ecx, ecx            ; ECX = search order index

.next_vocab:
    cmp ecx, [VAR_SEARCH_DEPTH]
    jge .not_found

    ; Get chain head for this vocabulary
    push ecx                 ; Save search order index
    mov eax, [VAR_SEARCH_ORDER + ecx * 4]  ; Address of LATEST cell
    mov ebx, [eax]           ; Dereference: actual latest word in this vocab

.search_loop:
    test ebx, ebx
    jz .vocab_exhausted

    ; Get flags+length byte
    movzx eax, byte [ebx + 4]

    ; Skip hidden words
    test al, F_HIDDEN
    jnz .next_word

    ; Compare length (mask out flags)
    mov ecx, eax
    and ecx, F_LENMASK
    cmp ecx, edx
    jne .next_word

    ; Compare names (repe cmpsb clobbers ESI/EDI/ECX)
    lea esi, [ebx + 5]      ; Name in dictionary
    mov edi, word_buffer
    push ecx
    repe cmpsb
    pop ecx
    jne .next_word

    ; Found! Get flags+len byte
    pop ecx                  ; Discard saved search order index
    movzx ecx, byte [ebx + 4]   ; ECX = flags+length byte

    ; Calculate XT (skip to code field)
    mov eax, edx             ; Name length
    lea eax, [ebx + 5 + eax] ; Skip link(4) + flags(1) + name(len)
    add eax, 3               ; Round up
    and eax, ~3              ; Align to 4 bytes

    pop esi
    pop edi
    pop edx
    pop ebx
    ret

.next_word:
    mov ebx, [ebx]          ; Follow link
    jmp .search_loop

.vocab_exhausted:
    pop ecx                  ; Restore search order index
    inc ecx
    jmp .next_vocab

.not_found:
    ; Fallback: always search the FORTH vocabulary as a last resort.
    ; This ensures core words (DEFINITIONS, FORTH, ORDER, etc.) remain
    ; reachable even when the search order contains only empty vocabularies.
    mov ebx, [VAR_FORTH_LATEST]
.forth_fallback:
    test ebx, ebx
    jz .truly_not_found

    movzx eax, byte [ebx + 4]
    test al, F_HIDDEN
    jnz .forth_next

    mov ecx, eax
    and ecx, F_LENMASK
    cmp ecx, edx
    jne .forth_next

    lea esi, [ebx + 5]
    mov edi, word_buffer
    push ecx
    repe cmpsb
    pop ecx
    jne .forth_next

    ; Found in FORTH fallback
    movzx ecx, byte [ebx + 4]
    mov eax, edx
    lea eax, [ebx + 5 + eax]
    add eax, 3
    and eax, ~3
    pop esi
    pop edi
    pop edx
    pop ebx
    ret

.forth_next:
    mov ebx, [ebx]
    jmp .forth_fallback

.truly_not_found:
    xor eax, eax
    xor ecx, ecx
    pop esi
    pop edi
    pop edx
    pop ebx
    ret

; ----------------------------------------------------------------------------
; number_ - Parse number from word_buffer
; Returns: EAX = number, EDX = 0 on success, -1 on failure
; ----------------------------------------------------------------------------
number_:
    push ebx
    push ecx
    push esi
    
    mov esi, word_buffer
    xor eax, eax
    xor ecx, ecx            ; Accumulator
    mov ebx, [VAR_BASE]
    xor edx, edx            ; Sign flag
    
    ; Check for negative
    cmp byte [esi], '-'
    jne .parse_loop
    inc edx                 ; Set sign flag
    inc esi
    
.parse_loop:
    movzx eax, byte [esi]
    test al, al
    jz .done
    
    ; Convert character to digit
    cmp al, '0'
    jl .error
    cmp al, '9'
    jle .decimal
    
    ; Could be hex
    or al, 0x20             ; Lowercase
    cmp al, 'a'
    jl .error
    cmp al, 'z'
    jg .error
    sub al, 'a' - 10
    jmp .got_digit
    
.decimal:
    sub al, '0'
    
.got_digit:
    cmp eax, ebx            ; Check against base
    jge .error
    
    imul ecx, ebx
    add ecx, eax
    inc esi
    jmp .parse_loop
    
.done:
    mov eax, ecx
    test edx, edx
    jz .positive
    neg eax
.positive:
    xor edx, edx            ; Success
    pop esi
    pop ecx
    pop ebx
    ret
    
.error:
    mov edx, -1             ; Failure
    pop esi
    pop ecx
    pop ebx
    ret

; ----------------------------------------------------------------------------
; dict_full_ - shared refusal for the dictionary bounds guards
;
; Jump-only target (no ret): code_ABORT resets ESP/EBP and reloads
; ESI with cold_start, so anything the caller pushed (comma_'s edi,
; INTERPRET's frame) is discarded with the rest of the aborted
; state -- same convention as (ABORT").  Note ESP here is the FORTH
; DATA STACK (DTC convention: ESI=IP, EBP=RP, ESP=SP), so a
; caller's push and print_string's return address land on the
; user's data stack; the refusal path deliberately abandons them
; for code_ABORT's ESP reset to sweep away.  Do NOT "fix" this by
; popping before the jmp -- there is nothing to balance, the whole
; stack is about to be discarded.
;
; code_ABORT also zeroes VAR_STATE (verified: 'mov dword
; [VAR_STATE], 0' in its body), which is what makes a refusal
; recoverable rather than terminal: a mid-definition refusal lands
; the operator in interpret mode.  Without that clear, a backstop
; firing on ';' would wedge the machine in compile mode -- the
; guard would make a full dictionary WORSE.
;
; Recovery scope, stated precisely: the choke points (ALLOT,
; comma_, C,, create_) fire in BOTH modes -- an interpret-mode ','
; at the ceiling is still refused.  Only the INTERPRET backstop is
; STATE-gated.  The actual escape hatch is that 'HERE !' is a
; plain store with no guard on it, so the operator can always move
; the pointer back down regardless of mode.  A refused
; interpret-mode ALLOT at a full dictionary is the guard working,
; not the guard broken.
; ----------------------------------------------------------------------------
; Two labels, one tail: each message is true about which bound was
; hit (F1's cost was a true refusal carrying the wrong leg's
; message; "DICT FULL" on an underflow is the same defect class).
; Ceiling violations jump to dict_full_, floor violations to
; dict_under_; both share dict_refuse_'s print + abort.
dict_under_:
    mov esi, dict_under_msg
    jmp dict_refuse_
; string_unterm_ - block-boundary exhaustion in the S" / ." /
; ABORT" compile loops: the source walk hit BLOCK_SIZE with no
; closing quote.  A third message on the same tail because this
; refusal is about the SOURCE, not the dictionary -- "DICT FULL"
; here would be the F1 defect class again (true refusal, wrong
; leg's message).
string_unterm_:
    mov esi, string_unterm_msg
    jmp dict_refuse_
dict_full_:                     ; MUST remain immediately above
    mov esi, dict_full_msg      ; dict_refuse_ -- fallthrough is
dict_refuse_:                   ; load-bearing
    call print_string           ; keeps ESI: abort_common's dict_home_
                                ; leaves it as a lent region's reason
    jmp code_ABORT

dict_full_msg  db 13, 10, "DICT FULL", 13, 10, 0
dict_under_msg db 13, 10, "DICT UNDERFLOW", 13, 10, 0
string_unterm_msg db 13, 10, "UNTERMINATED STRING", 13, 10, 0

; ----------------------------------------------------------------------------
; comma_ - Compile cell in EAX to dictionary
; ----------------------------------------------------------------------------
; The ceiling for a store at EDI, one entry per size; each keeps every
; register and leaves through dict_full_ when the store would not fit.
; dict_cell_: a cell (EDI + 4 may equal the limit).  dict_pair_: two
; cells.  dict_str_: the string compilers' byte, refused from limit - 8
; on (the 8: see S").
dict_cell_:
    push eax
    lea eax, [edi + 4]
    jmp dict_str_.cmp
dict_pair_:
    push eax
    lea eax, [edi + 8]
    jmp dict_str_.cmp
dict_str_:
    push eax
    lea eax, [edi + 9]
.cmp:
    cmp eax, [VAR_DICT_HI]
    ja dict_full_
    call dict_hole_
    pop eax
    ret

; dict_home_ - a lent region given back: HERE, LATEST and the current
; vocabulary's cell as they were, the bounds the dictionary's own.
; With none lent, only the bounds.  Leaves EBX the cells' address;
; uses EAX and EDX.
dict_home_:
    mov ebx, VAR_DICT_LO
    mov eax, [ebx + 8]
    test eax, eax
    jz .bounds
    mov [VAR_HERE], eax
    mov [ebx + 24], esi             ; after a bound refusal: its message
    mov eax, [ebx + 12]
    mov [VAR_LATEST], eax
    mov edx, [ebx + 16]
    mov eax, [ebx + 20]
    mov [edx], eax
.bounds:
    jmp dict_home_bounds            ; the limit is a cell now (dict_top)
    times 13 int3                   ; with the jmp, the 18 bytes of the code that was here

comma_:
    push edi
    mov edi, [VAR_HERE]
    ; Floor check: comma_ only advances HERE, so its own
    ; arithmetic cannot breach the floor.  This exists because a
    ; HERE that ARRIVED below DICT_START (poked, or left there by
    ; a bug outside the guard) would otherwise be written through
    ; without complaint -- defense in depth against a corrupt
    ; pointer, not against this routine's math.
    cmp edi, [VAR_DICT_LO]
    jb dict_under_
    call dict_cell_             ; cell must fit entirely below the
    stosd                       ; ceiling; check BEFORE the store
    mov [VAR_HERE], edi
    pop edi
    ret

; ----------------------------------------------------------------------------
; create_ - Create dictionary header for word in word_buffer
; ----------------------------------------------------------------------------
create_:
    ; Bounds entry check BEFORE the first store: create_ writes the
    ; header at HERE first and moves the pointer second, so a check
    ; after the VAR_HERE update would be a check after the
    ; corruption.  Margin derivation: worst header is [LINK:4]
    ; [FLAGS+LEN:1][NAME:<=31][align to 4][CFA:4] = 36 bytes
    ; aligned + 4 = 40; the guard uses 72 (40 + 32 slack) so the
    ; defining word that called create_ (COLON, CONSTANT, CREATE)
    ; has room to lay its own CFA/value cells without a second
    ; check.  Generous on purpose -- refusing a few dozen bytes
    ; early costs nothing; a header that half-writes costs a
    ; corrupted chain.  Placed before the register pushes: reads
    ; memory only, needs no scratch register, and dict_full_
    ; discards the stack anyway.
    call dict_hop_              ; a header near the hole starts past it
    push eax
    mov eax, [VAR_HERE]
    cmp eax, [VAR_DICT_LO]
    jb dict_under_
    add eax, 72
    call dict_hole_
    cmp eax, [VAR_DICT_HI]
    pop eax
    ja dict_full_
    ; Floor (same placement discipline: ahead of the first store
    ; AND the register pushes).  create_ only advances HERE; this
    ; exists because a header written through a HERE that arrived
    ; below DICT_START would land in the sysvar/TIB/block-buffer
    ; region -- defense in depth against a corrupt pointer, not
    ; against this routine's math.

    push eax
    push ebx
    push ecx
    push edi
    push esi

    mov edi, [VAR_HERE]

    ; Write link: chain into the current vocabulary
    mov ebx, [VAR_CURRENT]      ; Address of current vocab's LATEST cell
    mov eax, [ebx]              ; Dereference: actual latest word in this vocab
    stosd

    ; Calculate name length
    mov esi, word_buffer
    xor ecx, ecx
.len:
    lodsb
    test al, al
    jz .got_len
    inc ecx
    jmp .len
.got_len:

    ; Write flags + length
    mov al, cl
    stosb

    ; Write name
    mov esi, word_buffer
    rep movsb

    ; Align to 4 bytes
    mov eax, edi
    add eax, 3
    and eax, ~3
    mov edi, eax

    ; Update current vocab's LATEST and global LATEST and HERE
    mov eax, [VAR_HERE]         ; Address of new word header
    mov ebx, [VAR_CURRENT]
    mov [ebx], eax              ; Update current vocab's LATEST
    mov [VAR_LATEST], eax       ; Also update global LATEST (for ; IMMEDIATE etc.)
    mov [VAR_HERE], edi

    pop esi
    pop edi
    pop ecx
    pop ebx
    pop eax
    ret

; ----------------------------------------------------------------------------
; read_line - Read a line of input into TIB
; If Ctrl+C is pressed during input, break_flag is set and line is discarded.
; ----------------------------------------------------------------------------
read_line:
    push ebx
    push ecx
    push edi

    mov edi, TIB_START
    xor ecx, ecx

.loop:
    call crtc_follow
    call read_key

    ; Check for Ctrl+C break (read_key returns 3 = ETX)
    cmp al, 3
    je .break

    cmp al, 13              ; Carriage return (Enter via keyboard)
    je .done
    cmp al, 10              ; Line feed (Enter via serial)
    je .done
    cmp al, 8               ; Backspace
    je .backspace
    cmp al, 127             ; DEL (Backspace via serial terminal)
    je .backspace
    mov ah, al              ; 0x80-0x9F: the navigation keys and
    and ah, 0xE0            ; the F-keys, never text at the prompt
    cmp ah, 0x80
    je .loop

    cmp ecx, TIB_SIZE - 1
    jge .loop               ; Buffer full

    stosb
    inc ecx
    call print_char         ; Echo
    jmp .loop

.backspace:
    test ecx, ecx
    jz .loop
    dec edi
    dec ecx
    mov al, 8
    call print_char
    mov al, ' '
    call print_char
    mov al, 8
    call print_char
    jmp .loop

.break:
    ; Discard line, null-terminate at start; INTERPRET acts on the flag
    mov byte [break_flag], 1
    mov edi, TIB_START
    mov byte [edi], 0
    mov al, 13
    call print_char
    mov al, 10
    call print_char
    pop edi
    pop ecx
    pop ebx
    ret

.done:
    mov byte [edi], 0       ; Null terminate
    mov al, 13
    call print_char
    mov al, 10
    call print_char

    pop edi
    pop ecx
    pop ebx
    ret

; ============================================================================
; ATA PIO Driver
; ============================================================================

; ----------------------------------------------------------------------------
; ata_wait_ready - Wait for ATA drive to be ready (BSY clear)
; Clobbers: AL, DX
; ----------------------------------------------------------------------------
ata_wait_ready:
    mov dx, ATA_CMD_STATUS
    mov ecx, 10000000           ; timeout ~100ms at 3GHz
.wait:
    in al, dx
    test al, 0x80               ; BSY bit
    jz .ready
    dec ecx
    jnz .wait
    stc                         ; CF=1: timeout
    ret
.ready:
    clc                         ; CF=0: success
    ret

; ----------------------------------------------------------------------------
; ata_wait_drq - Wait for DRQ (data request) after command
; Returns: CF clear = OK, CF set = error
; Clobbers: AL, DX
; ----------------------------------------------------------------------------
ata_wait_drq:
    mov dx, ATA_CMD_STATUS
    mov ecx, 10000000           ; timeout ~100ms at 3GHz
.wait:
    in al, dx
    test al, 0x80               ; Still busy?
    jnz .check_timeout
    test al, 0x01               ; ERR bit?
    jnz .error
    test al, 0x08               ; DRQ bit?
    jnz .ready
.check_timeout:
    dec ecx
    jnz .wait
    stc                         ; timeout
    ret
.error:
    stc
    ret
.ready:
    clc
    ret

; ----------------------------------------------------------------------------
; ata_read_sector - Read one 512-byte sector via ATA PIO
; Input:  EBX = LBA sector number, EDI = destination buffer
; Output: CF clear = success, CF set = error
; Clobbers: EAX, ECX, EDX
; Note: Does NOT clobber ESI (uses rep insw with EDI only)
; ----------------------------------------------------------------------------
ata_read_sector:
    call ata_wait_ready
    jc .done                     ; bail on timeout

    ; Set sector count = 1
    mov dx, ATA_SECCOUNT
    mov al, 1
    out dx, al

    ; Set LBA bytes
    mov dx, ATA_LBA_LO
    mov al, bl
    out dx, al

    mov dx, ATA_LBA_MID
    mov al, bh
    out dx, al

    mov dx, ATA_LBA_HI
    mov eax, ebx
    shr eax, 16
    out dx, al

    ; Drive select: IDE slave (index=1), LBA mode, top 4 LBA bits
    mov dx, ATA_DRIVE
    mov eax, ebx
    shr eax, 24
    and al, 0x0F
    or al, 0xF0                 ; LBA mode + slave (bit 4 = 1)
    out dx, al

    ; Send READ SECTORS command
    mov dx, ATA_CMD_STATUS
    mov al, 0x20
    out dx, al

    ; Wait for data
    call ata_wait_drq
    jc .done

    ; Read 256 words (512 bytes) from data port
    mov dx, ATA_DATA
    mov ecx, 256
    rep insw

    clc
.done:
    ret

; ----------------------------------------------------------------------------
; blk_read - read block [EBX] into its buffer EDI, from the memdisk image or
; over ATA PIO, and mark it valid. A failed read is an error (Forth-83
; BLOCK has no flag): prints "BLOCK READ FAIL <n>" and takes ABORT's route,
; leaving the buffer not valid, so the next read of it tries again.
; Input: EBX = header addr, EDI = buffer addr. Preserves EBX, EDI, ESI.
; Clobbers EAX, ECX, EDX. Returns only on a good read.
; ----------------------------------------------------------------------------
blk_read:
    push edi
    push ebx
    mov eax, [ebx]              ; block#
    cmp dword [BLK_IMAGE_BASE], 0
    jne .ram
    shl eax, 1                  ; LBA = block# * 2
    add eax, BLOCKS_LBA_BASE    ; + base offset in combined image
    mov ebx, eax
    call ata_read_sector
    jc .fail
    inc ebx                     ; EDI already advanced by rep insw
    call ata_read_sector
    jc .fail
    jmp .good
.ram:
    call ram_read_block
.good:
    pop ebx
    or dword [ebx + 4], BLK_BUF_FLAG_VALID
    pop edi
    ret
.fail:
    pop ebx                     ; header addr
    mov eax, [ebx]              ; block#
    push eax
    mov esi, msg_blk_read_fail  ; ESI is free: abort_common reloads IP
    call print_string
    pop eax
    call print_unsigned         ; blk# in current BASE
    mov al, 13
    call print_char
    mov al, 10
    call print_char
    jmp abort_common

; ----------------------------------------------------------------------------
; ram_read_block - Copy one 1024-byte block from memdisk RAM image
; Input:  EAX = block number
;         EDI = destination buffer (in BLK_BUF_DATA pool)
; The combined image layout in RAM:
;   BLK_IMAGE_BASE + 0       = boot sector (512 bytes)
;   BLK_IMAGE_BASE + 512     = kernel (KERNEL_PADDED_SIZE bytes)
;   BLK_IMAGE_BASE + COMBINED_HEADER_SIZE = block 0 (1024 bytes)
;   ...
; So block N byte offset = COMBINED_HEADER_SIZE + N * 1024
; Clobbers: EAX, ECX, ESI (restores ESI before return)
; ----------------------------------------------------------------------------
; COMBINED_HEADER_SIZE defined near top of file (derived from KERNEL_PADDED_SIZE)

ram_read_block:
    push esi                        ; Preserve Forth IP
    ; Source address: BLK_IMAGE_BASE + COMBINED_HEADER_SIZE + block# * 1024
    shl eax, 10                     ; block# * 1024
    add eax, COMBINED_HEADER_SIZE   ; + boot+kernel prefix
    add eax, [BLK_IMAGE_BASE]         ; + RAM base address
    mov esi, eax                    ; ESI = source
    mov ecx, 256                    ; 256 dwords = 1024 bytes
    rep movsd                       ; copy to [EDI]
    pop esi                         ; Restore Forth IP
    ret

; ----------------------------------------------------------------------------
; ata_write_sector - Write one 512-byte sector via ATA PIO
; Input:  EBX = LBA sector number, ESI = source buffer
; Output: CF clear = success, CF set = error
; Clobbers: EAX, ECX, EDX, ESI (caller must save/restore Forth IP!)
; ----------------------------------------------------------------------------
ata_write_sector:
    call ata_wait_ready
    jc .done                     ; bail on timeout

    ; Set sector count = 1
    mov dx, ATA_SECCOUNT
    mov al, 1
    out dx, al

    ; Set LBA bytes
    mov dx, ATA_LBA_LO
    mov al, bl
    out dx, al

    mov dx, ATA_LBA_MID
    mov al, bh
    out dx, al

    mov dx, ATA_LBA_HI
    mov eax, ebx
    shr eax, 16
    out dx, al

    ; Drive select: IDE slave, LBA mode, top 4 LBA bits
    mov dx, ATA_DRIVE
    mov eax, ebx
    shr eax, 24
    and al, 0x0F
    or al, 0xF0                 ; LBA mode + slave
    out dx, al

    ; Send WRITE SECTORS command
    mov dx, ATA_CMD_STATUS
    mov al, 0x30
    out dx, al

    ; Wait for DRQ
    call ata_wait_drq
    jc .done

    ; Write 256 words (512 bytes) to data port
    mov dx, ATA_DATA
    mov ecx, 256
    rep outsw

    ; Flush write cache
    call ata_wait_ready
    jc .done                     ; bail on timeout
    mov dx, ATA_CMD_STATUS
    mov al, 0xE7                ; FLUSH CACHE command
    out dx, al
    call ata_wait_ready
    jc .done                     ; bail on timeout

    clc
.done:
    ret

; ----------------------------------------------------------------------------
; print_parsed - print the current source up to the delimiter in BL (or end
; of line / the source bound), skipping one leading space; advance >IN.
; Used by interpret-mode ." and by .( . Ends with NEXT.
; ----------------------------------------------------------------------------
print_parsed:
    STR_SOURCE_CAP                  ; clobbers eax; sets VAR_STR_CAP
    mov edx, [VAR_TOIN]
    mov eax, [VAR_TIB]
    cmp byte [eax + edx], ' '
    jne .loop
    inc edx
.loop:
    cmp edx, [VAR_STR_CAP]
    jge .done
    mov eax, [VAR_TIB]
    movzx eax, byte [eax + edx]
    test eax, eax
    jz .done
    inc edx
    cmp al, bl
    je .done
    push edx
    push ebx
    call print_char
    pop ebx
    pop edx
    jmp .loop
.done:
    mov [VAR_TOIN], edx
    NEXT

; ----------------------------------------------------------------------------
; stack_underflow_ - INTERPRET found ESP above DATA_STACK_TOP: a word popped
; an empty stack (Bug #35). Says so and aborts as an undefined name does:
; both stacks and the input emptied, a half-made definition removed,
; ABORT-HOOK run. Before this, SP stayed above the top, DEPTH read ~2^30
; and a DEPTH-driven loop walked SP up into memory until a warm reset.
; ----------------------------------------------------------------------------
stack_underflow_:
    mov esi, msg_underflow
    call print_string
    jmp abort_common

; ----------------------------------------------------------------------------
; abort_undefined - an undefined name ends the input, as Forth-83's ABORT.
; Reached by jmp from the four not-found sites: INTERPRET, ' (TICK), SEE,
; USING; the name is in word_buffer. Prints "<name> ? ", and from the boot
; embed stream also "EMBED ABORTED at <name>: ..."; inside a ':' definition
; puts HERE, LATEST and the current vocabulary's LATEST cell back as ':'
; found them; empties both stacks and the input (ABORT's reset); runs
; ABORT-HOOK (a failed vocabulary load is rolled back there; an abort
; inside the hook skips it, says so, and clears the mark); re-enters the
; interpreter. Never returns.
; ----------------------------------------------------------------------------
abort_undefined:
    mov esi, word_buffer
    call print_string
    mov esi, msg_undefined
    call print_string
abort_common:                       ; HAL: an unbound vector joins here
    call embed_abort                ; ZF: this abort stops the boot's stream (every route says so)
    times 5 nop                     ; with the call, the 10 bytes of the compare that was here
    jne .not_embed
    mov esi, msg_embed_aborted
    call print_string
    mov esi, word_buffer
    call print_string
    mov esi, msg_embed_tail
    call print_string
.not_embed:
    mov byte [focus_busy], 0
    cmp dword [VAR_STATE], 0
    je .no_def
    mov eax, [VAR_DEF_HERE]
    test eax, eax
    jz .no_def
    mov [VAR_HERE], eax
    mov eax, [VAR_DEF_LATEST]
    mov [VAR_LATEST], eax
    mov ebx, [VAR_DEF_CELL]
    mov eax, [VAR_DEF_CELLV]
    mov [ebx], eax
.no_def:
    call dict_home_                 ; a lent region: given back
    mov dword [VAR_DEF_HERE], 0
    mov dword [leave_chain], 0
    mov dword [VAR_STATE], 0
    mov esp, DATA_STACK_TOP
    mov ebp, RETURN_STACK_TOP
    mov dword [VAR_TIB], TIB_START
    mov dword [VAR_TOIN], 0
    mov dword [VAR_BLK], 0
    mov dword [VAR_BLOCK_LOADING], 0
    mov eax, [VAR_ABORT_HOOK]
    test eax, eax
    jz .no_hook
    cmp dword [VAR_ABORT_BUSY], 0
    jne .hook_failed                ; re-entered from inside the hook
    mov dword [VAR_ABORT_BUSY], 1
    mov esi, cold_start             ; a sane IP for execute_xt to save
    call execute_xt
    mov esp, DATA_STACK_TOP         ; drop whatever the hook left
    mov dword [VAR_ABORT_BUSY], 0
    jmp .no_hook
.hook_failed:
    ; The hook itself hit an undefined word: don't call it again (that
    ; recursed forever); clear the mark so the next abort runs it; say so.
    mov dword [VAR_ABORT_BUSY], 0
    mov esi, msg_hook_failed
    call print_string
.no_hook:
    mov esi, cold_start
    NEXT

; ============================================================================
; Block Buffer Manager
; ============================================================================

; ----------------------------------------------------------------------------
; blk_find_buffer - Find or allocate a buffer for a given block number
; Input:  EAX = block number
; Output: EDI = buffer data address
;         EBX = header address
;         CF set = buffer needs loading from disk, CF clear = already cached
; Clobbers: ECX, EDX
; ----------------------------------------------------------------------------
blk_find_buffer:
    push eax
    mov edx, eax                ; EDX = requested block#

    ; Search existing buffers for a match
    mov ebx, BLK_BUF_HEADERS
    mov ecx, BLK_NUM_BUFFERS
.search:
    cmp [ebx], edx              ; block# match?
    jne .next_search
    test dword [ebx + 4], BLK_BUF_FLAG_VALID
    jz .next_search
    ; Found! Update age for LRU
    inc dword [BLK_BUF_CLOCK]
    mov eax, [BLK_BUF_CLOCK]
    mov [ebx + 8], eax          ; Update age
    ; Calculate buffer index and data address
    mov eax, ebx
    sub eax, BLK_BUF_HEADERS
    push edx
    xor edx, edx
    push ebx
    mov ebx, BLK_HEADER_SIZE
    div ebx                     ; EAX = buffer index
    pop ebx
    pop edx
    mov [BLK_BUF_CUR], eax
    imul eax, BLOCK_SIZE
    lea edi, [BLK_BUF_DATA + eax]
    pop eax
    clc                         ; Already cached
    ret

.next_search:
    add ebx, BLK_HEADER_SIZE
    dec ecx
    jnz .search

    ; Not found — find a free buffer or LRU victim
    mov ebx, BLK_BUF_HEADERS
    mov ecx, BLK_NUM_BUFFERS
    xor eax, eax                ; Best candidate index
    mov edi, 0xFFFFFFFF         ; Lowest age so far (for LRU)
    push esi                    ; Save temporarily

    ; First pass: look for a free (invalid) buffer
    mov esi, BLK_BUF_HEADERS
    xor ecx, ecx
.find_free:
    cmp ecx, BLK_NUM_BUFFERS
    jge .find_lru
    test dword [esi + 4], BLK_BUF_FLAG_VALID
    jz .found_slot
    ; Track LRU while searching
    mov ebx, [esi + 8]         ; age
    cmp ebx, edi
    jae .not_older             ; unsigned: the 0xFFFFFFFF start is the largest age
    mov edi, ebx               ; New lowest age
    mov eax, ecx               ; Remember this index
.not_older:
    add esi, BLK_HEADER_SIZE
    inc ecx
    jmp .find_free

.find_lru:
    ; No free buffer — use LRU victim (index in EAX)
    ; If victim is dirty, flush it first
    imul ebx, eax, BLK_HEADER_SIZE
    add ebx, BLK_BUF_HEADERS
    test dword [ebx + 4], BLK_BUF_FLAG_DIRTY
    jz .setup_slot
    pop esi
    push edx                   ; Save requested block#
    push eax                   ; Save victim index: blk_flush_one clobbers EAX
    call blk_flush_one
    pop eax
    pop edx
    push esi                   ; Re-save
    jmp .setup_slot

.found_slot:
    ; Free buffer at index ECX
    mov eax, ecx
    imul ebx, eax, BLK_HEADER_SIZE
    add ebx, BLK_BUF_HEADERS

.setup_slot:
    pop esi                    ; Restore
    ; Set up the header
    mov [ebx], edx             ; block#
    mov dword [ebx + 4], 0    ; flags = 0 (not valid yet, caller will set)
    inc dword [BLK_BUF_CLOCK]
    mov ecx, [BLK_BUF_CLOCK]
    mov [ebx + 8], ecx        ; age
    mov [BLK_BUF_CUR], eax    ; Current buffer index

    ; Calculate data address
    imul eax, BLOCK_SIZE
    lea edi, [BLK_BUF_DATA + eax]

    pop eax                    ; Restore original block#
    stc                        ; Needs loading from disk
    ret

; ----------------------------------------------------------------------------
; execute_xt - Invoke a Forth XT from assembly context
; Input:  EAX = XT (CFA address); data stack holds the word's arguments
; Output: data stack holds the word's results
; Preserves: ESI (Forth IP); EBP is net-zero (2 cells pushed, 2 popped).
; Clobbers: EAX, ECX, EDX plus whatever the executed word clobbers.
; Mechanism: parks the asm return address and ESI on the return stack,
; points ESI at a static 2-cell thread [EXECUTE, exec_xt_resume], NEXT.
; EXECUTE pops the XT and jumps through its code field:
;   - DEFCODE word: its trailing NEXT fetches exec_xt_resume directly.
;   - Colon word: DOCOL pushes our thread IP; EXIT pops it back; its
;     NEXT then fetches exec_xt_resume.
; exec_xt_resume is a headerless CFA whose code restores ESI and jumps
; back to the asm caller. This kernel's NEXT is `lodsd; jmp [eax]` —
; dispatch is INDIRECT through the code field, so thread cells hold CFAs
; and exec_xt_resume must be a cell pointing at its code, not the code
; itself. Never `call` a CFA from asm (Bug #30 / T-ALIAS lesson).
; ----------------------------------------------------------------------------
execute_xt:
    pop edx                     ; asm return address (was on data stack)
    PUSHRSP edx                 ; park it on the return stack
    PUSHRSP esi                 ; save Forth IP
    push eax                    ; XT for EXECUTE to pop
    mov esi, exec_xt_thread
    NEXT

align 4
exec_xt_thread:
    dd EXECUTE                  ; pops XT, jumps into the word
    dd exec_xt_resume           ; regains control afterward

align 4
exec_xt_resume:
    dd exec_xt_resume_code      ; CFA: code field -> resume code
exec_xt_resume_code:
    POPRSP esi                  ; restore Forth IP
    POPRSP edx                  ; asm return address
    jmp edx

; ----------------------------------------------------------------------------
; blk_flush_one - Write a dirty buffer back through the block-write vector
; Input:  EBX = header address (must point to a valid buffer)
; Success: writer ior = 0 -> clear dirty flag.
; Failure: prints "BLOCK WRITE FAIL <blk#>", leaves the buffer DIRTY.
;   (The eviction path will still reuse the buffer — there is nowhere to
;   put the data — but the loss is now announced, never silent.)
; Preserves EBX, EDI, ESI (Forth IP). Clobbers: EAX, ECX, EDX
; ----------------------------------------------------------------------------
blk_flush_one:
    test dword [ebx + 4], BLK_BUF_FLAG_DIRTY
    jz .not_dirty

    push ebx
    push edi

    ; Calculate buffer data address from header address
    mov eax, ebx
    sub eax, BLK_BUF_HEADERS
    push edx
    push ebx
    xor edx, edx
    mov ecx, BLK_HEADER_SIZE
    div ecx                     ; EAX = buffer index
    pop ebx
    pop edx

%ifdef DEBUG_FLUSH
    ; Trace entry: F<slot> <block#_hex> <flags_hex>
    push eax                    ; save buffer index
    push eax
    mov al, 'F'
    call serial_putchar
    pop eax
    add al, '0'                 ; slot index as ASCII digit
    call serial_putchar
    mov al, ' '
    call serial_putchar
    mov eax, [ebx]              ; block#
    call serial_print_hex
    mov al, ' '
    call serial_putchar
    mov eax, [ebx + 4]          ; flags
    call serial_print_hex
    mov al, 13
    call serial_putchar
    mov al, 10
    call serial_putchar
    pop eax                     ; restore buffer index
%endif

    imul eax, BLOCK_SIZE
    add eax, BLK_BUF_DATA       ; EAX = buffer data address

    ; Invoke active writer through the vector: ( buf-addr blk# -- ior )
    push eax                    ; buf-addr (under)
    push dword [ebx]            ; blk# (top)
    mov eax, [BLK_WRITE_VEC]
    call execute_xt             ; preserves ESI; clobbers EAX/ECX/EDX
    pop eax                     ; ior (0 = success)

    pop edi
    pop ebx

    test eax, eax
    jnz .write_fail

    ; Clear dirty flag (keep valid)
    and dword [ebx + 4], ~BLK_BUF_FLAG_DIRTY

.not_dirty:
    ret

.write_fail:
    ; Loud failure: announce the loss, leave buffer DIRTY.
    ; (EBX/EDI already restored — both exit paths pop what entry pushed.)
    push dword [ebx]            ; blk# — print calls below clobber registers
    push esi
    mov esi, msg_blk_write_fail
    call print_string
    pop esi
    pop eax
    call print_unsigned         ; blk# in current BASE
    mov al, 13
    call print_char
    mov al, 10
    call print_char
    ret

%ifdef DEBUG_FLUSH
; ----------------------------------------------------------------------------
; serial_print_hex - Print 8-digit hex number in EAX to serial port only
; (Does not touch VGA, unlike print_hex which calls print_char)
; ----------------------------------------------------------------------------
serial_print_hex:
    push ebx
    push ecx
    push edx
    mov ecx, 8
    mov ebx, eax
.next_digit:
    rol ebx, 4
    mov al, bl
    and al, 0x0F
    cmp al, 10
    jl .decimal
    add al, 'A' - 10
    jmp .emit
.decimal:
    add al, '0'
.emit:
    call serial_putchar
    dec ecx
    jnz .next_digit
    pop edx
    pop ecx
    pop ebx
    ret
%endif

; ============================================================================
; Cold Start Word List
; ============================================================================

cold_start:
    dd INTERPRET
    dd BRANCH
    dd -8                   ; Loop back to INTERPRET

; ============================================================================
; Data
; ============================================================================

cursor_x:       dd 0
cursor_y:       dd 0
ser_col:        dd 0     ; the column print_char kept before the deferred wrap (serial only)
con_top:        dd 0     ; the console's band (CON-REGION): first row
con_rows:       dd VGA_HEIGHT ; and its height
wrap_rows:      dd 0     ; bit y: row y continues row y-1 (a deferred wrap made it)
vga_base:       dd VGA_TEXT             ; the text buffer: VGA, or FB_SHADOW (framebuffer console)

; Ctrl+C break handler state
ctrl_held:      db 0                ; 1 = Ctrl key currently pressed
shift_held:     db 0                ; 1 = Shift key currently pressed
caps_lock:      db 0                ; 1 = Caps Lock active
serial_present: db 1                ; 0 = no COM1 hardware (set by init_serial probe)
break_flag:     db 0                ; 1 = Ctrl+C detected, pending break
key_mods:       db 0                ; KEY-MODS: 2 = Ctrl, 1 = Shift
kb_e0:          db 0                ; 1 = the last scancode was E0
alt_held:       db 0                ; 1 = Alt held (KEY-MODS 4); KEY-HELD + 7
                align 4
save_esp:       dd 0                ; Snapshot: data stack pointer
save_ebp:       dd 0                ; Snapshot: return stack pointer
save_state:     dd 0                ; Snapshot: compiler STATE
save_here:      dd 0                ; Snapshot: dictionary HERE pointer
save_latest:    dd 0                ; Snapshot: LATEST word pointer

msg_no_ticks:   db 'TIMER: no PIT ticks; bind another timer', 13, 10, 0
msg_welcome:    db 'Bare-Metal Forth v0.1 - Ship Builders System', 13, 10
%if DICT_BACKSTOP == 0
                ; Defeated-backstop images must announce themselves: an
                ; unmarked experiment image is how the first backstop0
                ; run got mistaken for a guard observation.
                db '*** DICT_BACKSTOP=0 EXPERIMENT BUILD -- DO NOT SHIP ***', 13, 10
%endif
                db 'Type WORDS to see available commands', 13, 10, 0
msg_stack:      db '<', 0
msg_undefined:  db ' ? ', 13, 10, 0
msg_underflow:  db 13, 10, 'STACK UNDERFLOW', 13, 10, 0
msg_ummod:      db 13, 10, 'UM/MOD OUT OF RANGE', 13, 10, 0
msg_unbound:    db ': HAL vector not bound', 13, 10, 0
msg_ram_small:  db 'RAM too small for memory map ', 0
msg_ram_hits:   db ' hits ', 0
msg_ram_type:   db ' type ', 0
msg_ram_none:   db 'no entry at ', 0
msg_crlf_ram:   db 13, 10, 0
msg_rg_small:   db 'RAM too small for ', 0
msg_rg_size:    db ' size ', 0
msg_rg_gap:     db ' largest gap ', 0
msg_rg_taken:   db ' region taken', 0
msg_rg_full:    db 'region table full at ', 0
msg_rg_long:    db 'region name not 1-15 characters', 0
msg_order_full: db 'SEARCH ORDER FULL', 13, 10, 0
msg_embed_aborted: db 'EMBED ABORTED at ', 0
msg_embed_tail: db ': later embedded vocabularies not loaded', 13, 10, 0
msg_hook_failed: db 'ABORT-HOOK failed: an aborted load was not rolled back', 13, 10, 0
msg_blk_write_fail: db 'BLOCK WRITE FAIL ', 0
msg_blk_read_fail:  db 'BLOCK READ FAIL ', 0
msg_break:      db 'BREAK', 13, 10, 0
msg_more:       db '-- more --', 0
see_msg:        db 'SEE: ', 0
primitive_msg:  db '<primitive>', 0
msg_search:     db 'Search: ', 0
msg_compile:    db ' Compile: ', 0

word_buffer:    times 32 db 0
num_buffer:     times 36 db 0
string_buffer:  times 256 db 0

; Scancode to ASCII table (simplified US layout)
scancode_to_ascii:
    db 0, 27, '1234567890-=', 8, 9       ; 0x00-0x0F
    db 'qwertyuiop[]', 13, 0, 'as'       ; 0x10-0x1F
    db 'dfghjkl;', 39, '`', 0, '\zxcv'   ; 0x20-0x2F
    db 'bnm,./', 0, '*', 0, ' '          ; 0x30-0x3F
    db 0                                  ; 0x3A Caps Lock
    db 0x90, 0x91, 0x92, 0x93, 0x94       ; 0x3B-0x3F F1-F5
    db 0x95, 0x96, 0x97, 0x98, 0x99       ; 0x40-0x44 F6-F10
    db 0, 0                               ; 0x45-0x46
    db 0x84                               ; 0x47 Home
    db 0x80, 0x86, 0, 0x82                ; 0x48 Up, 0x49 PgUp, 0x4B Left
    db 0, 0x83, 0, 0x85                   ; 0x4D Right, 0x4F End
    db 0x81, 0x87, 0x88, 0x89             ; 0x50 Down, PgDn, Ins, Del
    times 3 db 0                          ; 0x54-0x56
    db 0x9A, 0x9B                         ; 0x57 F11, 0x58 F12
    times 39 db 0                         ; 0x59-0x7F

; Shifted scancode to ASCII table (US layout)
scancode_to_ascii_shift:
    db 0, 27, '!@#$%^&*()_+', 8, 9       ; 0x00-0x0F
    db 'QWERTYUIOP{}', 13, 0, 'AS'       ; 0x10-0x1F
    db 'DFGHJKL:', 34, '~', 0, '|ZXCV'   ; 0x20-0x2F
    db 'BNM<>?', 0, '*', 0, ' '          ; 0x30-0x3F
    db 0                                  ; 0x3A Caps Lock
    db 0x90, 0x91, 0x92, 0x93, 0x94       ; 0x3B-0x3F F1-F5
    db 0x95, 0x96, 0x97, 0x98, 0x99       ; 0x40-0x44 F6-F10
    db 0, 0                               ; 0x45-0x46
    db 0x84                               ; 0x47 Home
    db 0x80, 0x86, 0, 0x82                ; 0x48 Up, 0x49 PgUp, 0x4B Left
    db 0, 0x83, 0, 0x85                   ; 0x4D Right, 0x4F End
    db 0x81, 0x87, 0x88, 0x89             ; 0x50 Down, PgDn, Ins, Del
    times 3 db 0                          ; 0x54-0x56
    db 0x9A, 0x9B                         ; 0x57 F11, 0x58 F12
    times 39 db 0                         ; 0x59-0x7F

; ============================================================================
; ISR Data
; ============================================================================

; Timer tick counter (incremented by IRQ0 ISR)
isr_tick_count:     dd 0

; Keyboard ring buffer (16 bytes, filled by IRQ1 ISR)
kb_ring_buf:        times KB_RING_SIZE db 0
                    align 4
kb_ring_head:       dd 0            ; Write position (used by ISR only)
kb_ring_tail:       dd 0            ; Read position (used by Forth)
kb_ring_count:      dd 0            ; Number of bytes in buffer

; Mouse packet buffer (3 or 4 bytes, filled by IRQ12 ISR)
mouse_pkt_buf:      times 4 db 0
mouse_pkt_idx:      dd 0            ; Current byte index in packet
mouse_pkt_ready:    dd 0            ; 1 = a full packet available
mouse_pkt_len:      dd 3            ; 3, or 4 with the wheel on
mouse_wheel:        dd 0            ; Wheel notches not yet read

; Mouse state (decoded from packets)
mouse_x:            dd 0            ; Accumulated X position
mouse_y:            dd 0            ; Accumulated Y position
mouse_btn:          dd 0            ; Button state (low 3 bits)
mouse_click:        dd 0            ; Buttons pressed since Forth cleared it
mouse_key:          dd 0            ; 0, or KEY's code for a ready packet

; MORE pagination state
more_enabled:       db 0            ; 0 = off (default), 1 = on
                    align 4
more_lines:         dd 0            ; Lines printed since last pause

; Net console state (UDP output mirror)
focus_hook:             dd 0        ; xt run on Ctrl+W, 0 = none
leave_chain:            dd 0        ; open loop's unresolved LEAVE cells (DO..LOOP)
focus_busy:             db 0
                        align 4
net_console_enabled:    db 0        ; 1 = mirror output to UDP
net_flushing:           db 0        ; 1 = flush in progress (re-entrancy guard)
                        align 4
net_buf_pos:            dd 0        ; Current position in output buffer
net_rtl_base:           dd 0        ; Copy of RTL-BASE (MMIO address)
net_tx_desc:            dd 0        ; TX descriptor physical address
net_tx_buf:             dd 0        ; TX frame buffer physical address
net_pkt_id:             dd 0        ; IP packet ID counter
net_frame_hdr:          times 42 db 0   ; Pre-built Ethernet+IP+UDP header
net_buf:                times 256 db 0  ; Output character buffer

; ECHOPORT trace state
trace_enabled:      db 0            ; 0 = off, 1 = on
                    align 4
trace_head:         dd 0            ; Next write index (wraps via AND mask)
trace_count:        dd 0            ; Total entries logged (may exceed BUF_SIZE)
trace_buf:          times (TRACE_BUF_SIZE * TRACE_ENTRY_SZ) db 0

; ============================================================================
; Embedded Vocabularies (evaluated at boot, no block storage needed)
; ============================================================================
; Built by: python3 tools/embed-vocabs.py build/embedded.bin <files...>
; Contains comment-stripped Forth source as a NUL-terminated token stream,
; packed (tools/lzss.py; build/embedded.lzs).  At boot the kernel unpacks it
; at the top of the dictionary, evaluates it before the interactive prompt,
; and zeroes the area again.

%ifndef EMBED_FILE
  %define EMBED_FILE "build/embedded.bin"
%endif
; The kernel carries the packed stream, <name>.lzs, which the tool writes
; beside EMBED_FILE's <name>.bin.
%strlen EMBED_FILE_LEN EMBED_FILE
%substr EMBED_FILE_EXT EMBED_FILE EMBED_FILE_LEN - 3, 4
%ifnidn EMBED_FILE_EXT, ".bin"
  %error EMBED_FILE must be named *.bin
%endif
%substr EMBED_FILE_STEM EMBED_FILE 1, EMBED_FILE_LEN - 4
%strcat EMBED_LZS EMBED_FILE_STEM, ".lzs"
%ifndef EMBED_FILL
  %define EMBED_FILL 0              ; what the stream's area is filled with when it is given back
%endif

; The dictionary's limit (exclusive), as dict_home_ gives it: the ceiling
; (dict_ceil), but the base of the unpacked stream while the boot reads it,
; so a boot that outgrows the room under the stream gets DICT FULL.  Other
; than the ceiling: the stream is in memory.
dict_top:       dd DICT_LIMIT
; dict_ceil_set - the dictionary's ceiling, set at boot from the kept map
; (private TASK_DICT_CEILING, FUTURE-TODO 105, rulings FC1, FC4a): the end
; of the type-1 entry holding DICT_START, at most A0000h (VGA and ROM
; above), on an E820 boot also at most the BIOS's base memory (40:13h, KB:
; the EBDA, PXE's UNDI and memdisk take their share there, marked or not),
; rounded down to 4 KB; never below DICT_LIMIT, which stays the floor and
; the figure with no map.  A raised ceiling also ends window 1 (FW-FOLLOW?,
; FW-SPAN?, MB2-FIT), on every boot path.  Called from mb2_entry once the
; map is kept and again from kernel_start (the same figure).  Keeps every
; register.
dict_ceil:      dd DICT_LIMIT
; dict_hole: [lo, hi), a gap of memory not to be written that the dictionary
; steps over (private TASK_DICT_HOLE, FUTURE-TODO 107): 0 0 when none.  Set
; only where the map's type-1 entry holding DICT_START ends below the floor
; (DICT_LIMIT) and a next type-1 entry starts at most DICT_HOLE_MAX later;
; the ceiling is then that entry's end (capped as below), and the stream's
; area must fit between the hole and the ceiling.  HP UEFI: [58000, 59000),
; ceiling 88000.  Without it the floor would cover the gap.
DICT_HOLE_MAX   equ 0x10000
dict_hole:      dd 0, 0
dict_ceil_set:
    pushad
%ifdef DICT_HOLE_PLANT
    call dict_plant_
%endif
    cmp byte [mmap_from], 0
    je .done
    mov eax, DICT_START
    call mmap_entry
    test edi, edi
    jz .done
    cmp dword [edi + 8], 1
    jne .done
    mov eax, [edi + 4]
    xor ebp, ebp                    ; no hole
    cmp eax, DICT_LIMIT
    jae .cap
    mov ebx, eax                    ; ends below the floor: the gap's lo
    mov esi, eax
.walk:
    mov eax, esi
    call mmap_entry
    test edi, edi
    jz .nohole                      ; unmapped: no next run
    cmp dword [edi + 8], 1
    je .found
    mov esi, [edi + 4]
    mov eax, esi
    sub eax, ebx
    cmp eax, DICT_HOLE_MAX
    jbe .walk
.nohole:
    mov eax, ebx
    jmp .cap
.found:
    add esi, 0xFFF
    and esi, 0xFFFFF000             ; hi
    mov ebp, ebx
    and ebp, 0xFFFFF000             ; lo
    mov eax, [edi + 4]
.cap:
    cmp eax, 0xA0000
    jbe .low
    mov eax, 0xA0000
.low:
    cmp byte [mmap_from], 2
    jne .round
    movzx edx, word [0x413]
    shl edx, 10
    cmp eax, edx
    jbe .round
    mov eax, edx
.round:
    and eax, 0xFFFFF000
    cmp eax, DICT_LIMIT
    jbe .done
    test ebp, ebp
    jz .set
    mov ecx, [embed_size]           ; the stream's area above the hole
    add ecx, 0xFFF
    and ecx, 0xFFFFF000
    mov edx, eax
    sub edx, esi
    jb .done
    cmp edx, ecx
    jb .done
    mov [dict_hole], ebp
    mov [dict_hole + 4], esi
.set:
    mov [dict_ceil], eax
    mov [dict_top], eax
    mov [mb2_windows + 4], eax      ; window 1 runs up to the ceiling
.done:
    popad
    ret

; dict_hole_ - EAX: the end (exclusive) of a store that starts at HERE:
; refused (dict_full_) when it would reach into the hole from below it.
; Not while a region is lent: its bounds are its own.  Keeps every register.
dict_hole_:
    cmp eax, [dict_hole]
    jbe .ok
    push eax
    mov eax, [VAR_HERE]
    cmp eax, [dict_hole + 4]
    pop eax
    jae .ok
    cmp dword [VAR_DICT_HERE0], 0
    jne .ok
    jmp dict_full_
.ok:
    ret

; dict_hop_ - from create_: a header that would start within DICT_BACKSTOP
; of the hole starts past it (HERE := hi).  dict_hopc_ - from INTERPRET's
; compile path: a colon body that close lays BRANCH over the hole and goes
; on past it; any other compile (LATEST not a colon definition) is refused.
; Keep every register.
dict_hop_:
    push eax
    call dict_near_
    jnc .r
    mov eax, [dict_hole + 4]
    mov [VAR_HERE], eax
.r:
    pop eax
    ret
dict_hopc_:
    push eax
    call dict_near_
    jnc dict_hop_.r
    push ecx
    mov ecx, [VAR_LATEST]
    movzx eax, byte [ecx + 4]
    and eax, F_LENMASK
    lea eax, [ecx + eax + 8]
    and eax, ~3
    cmp dword [eax], DOCOL
    jne dict_full_
    mov ecx, [VAR_HERE]
    lea eax, [ecx + 8]              ; the BRANCH and its offset must end
    cmp eax, [dict_hole]            ; at or below the hole (DH2a): an
    ja dict_full_                   ; ALLOT inside [ ] can bring HERE to lo
    mov dword [ecx], BRANCH
    mov eax, [dict_hole + 4]
    mov [VAR_HERE], eax
    sub eax, ecx
    sub eax, 4
    mov [ecx + 4], eax
    pop ecx
    pop eax
    ret
; dict_near_ - CF set when no region is lent, HERE is below the hole's hi
; and HERE + DICT_BACKSTOP reaches past its lo.  Uses EAX.
dict_near_:
    cmp dword [VAR_DICT_HERE0], 0
    jne .no
    mov eax, [VAR_HERE]
    cmp eax, [dict_hole + 4]
    jae .no
    add eax, DICT_BACKSTOP
    cmp eax, [dict_hole]
    jbe .no
    stc
    ret
.no:
    clc
    ret

%ifdef DICT_HOLE_PLANT
; test builds only: split the kept map's entry holding DICT_START so a
; reserved gap [DICT_HOLE_PLANT, +1000h) follows, the next type-1 entry
; ending at DICT_HOLE_END and the rest of the old entry reserved: the HP's
; UEFI map in QEMU.  Once.
dict_plant_done: db 0
dict_plant_:
    cmp byte [dict_plant_done], 0
    jne .r
    cmp byte [mmap_from], 0
    je .r
    mov byte [dict_plant_done], 1
    mov eax, DICT_START
    call mmap_entry
    test edi, edi
    jz .r
    mov edx, [edi + 4]              ; the old end
    mov dword [edi + 4], DICT_HOLE_PLANT
    mov ecx, [mb2_mmap_n]
    lea ebx, [ecx + ecx * 2]
    lea ebx, [mb2_mmap + ebx * 4]
    mov dword [ebx], DICT_HOLE_PLANT
    mov dword [ebx + 4], DICT_HOLE_PLANT + 0x1000
    mov dword [ebx + 8], 2
    mov dword [ebx + 12], DICT_HOLE_PLANT + 0x1000
    mov dword [ebx + 16], DICT_HOLE_END
    mov dword [ebx + 20], 1
    mov dword [ebx + 24], DICT_HOLE_END
    mov [ebx + 28], edx
    mov dword [ebx + 32], 2
    add dword [mb2_mmap_n], 3
    mov edi, DICT_HOLE_PLANT        ; the gap filled AAh: a test reads it back
    mov ecx, 0x1000
    mov al, 0xAA
    cld
    rep stosb
.r:
    ret
%endif
msg_embed_sum:  db 'EMBED CHECKSUM BAD', 13, 10, 0

; dict_home_'s bounds (it jumps here): the dictionary's own.
dict_home_bounds:
    mov dword [ebx], DICT_START
    mov eax, [dict_top]
    mov [ebx + 4], eax
    and dword [ebx + 8], 0
    ret

; embed_expand - unpack the stream into [the ceiling - its size rounded up
; to 4 KB, the ceiling), lower the dictionary's limit to that base and point
; VAR_TIB at it.  A stream whose sum is wrong is said and zeroed: it ends
; at its first byte, nothing loaded.  Called once, from kernel_start, with
; no region lent; keeps EBP.  The format: tools/lzss.py.
embed_expand:
    mov ecx, [embed_size]
    lea eax, [ecx + 0xFFF]
    and eax, 0xFFFFF000
    mov edi, [dict_ceil]
    sub edi, eax
    mov [dict_top], edi
    mov [VAR_DICT_HI], edi
    mov [VAR_TIB], edi
    lea ebx, [edi + ecx]            ; the stream's end
    mov esi, embed_items
    xor edx, edx
    inc edx                         ; flags: none left (a 1 above the last)
    cld
.item:
    cmp edi, ebx
    jae .unpacked
    shr edx, 1
    jnz .flag
    lodsb                           ; the next eight flags
    mov dl, al
    inc dh
    shr edx, 1
.flag:
    jnc .copy
    movsb
    jmp .item
.copy:
    xor eax, eax
    lodsw
    mov ecx, eax
    shr ecx, 12
    add ecx, 3
    and ah, 0x0F
    not eax                         ; -(bytes back)
    push esi
    lea esi, [edi + eax]
    rep movsb
    pop esi
    jmp .item
.unpacked:
    mov esi, [dict_top]
    mov ecx, [embed_size]
    xor eax, eax
    xor edx, edx
.sum:
    lodsb
    rol edx, 1
    add edx, eax
    loop .sum
    cmp edx, [embed_sum]
    je .done
    mov esi, msg_embed_sum
    call print_string
    call embed_fill.zero
.done:
    ret

; embed_fill - the stream's area filled (zeroed) and the dictionary's limit
; the ceiling again; a lent region's limit is left alone (dict_home_ gives
; the ceiling when the region is given back).  Keeps every register and the
; flags.  .zero: the area zeroed only, the limit left low.
embed_fill:
    pushfd
    pushad
    mov al, EMBED_FILL
    call .area
    mov eax, [dict_ceil]
    mov [dict_top], eax
    cmp dword [VAR_DICT_HERE0], 0
    jne .lent
    mov [VAR_DICT_HI], eax
.lent:
    popad
    popfd
    ret
.zero:
    xor eax, eax
.area:
    mov edi, [dict_top]
    mov ecx, [dict_ceil]
    sub ecx, edi
    cld
    rep stosb
    ret

; embed_abort - for abort_common.  ZF set: the abort stops the boot's
; stream itself (VAR_TIB is at its base), which abort_common then says.
; Any abort while the stream is in memory gives its area back: the abort
; empties the return stack, so embed_end will not run.  Keeps every
; register.
embed_abort:
    push eax
    mov eax, [dict_top]
    cmp eax, [dict_ceil]
    je .none
    cmp [VAR_TIB], eax
    call embed_fill
    pop eax
    ret
.none:
    pop eax
    test esp, esp                   ; ZF clear
    ret

; The stream's end: INTERPRET's block-exhausted pop comes here.
embed_end_thread:
    dd embed_end
embed_end:
    dd $ + 4
    call embed_fill
    mov esi, cold_start
    mov eax, [boot_xt]
    test eax, eax
    jz .none
    jmp [eax]
.none:
    NEXT
; BOOT-XT: 0 in the product. When the embedded text stored a word's
; execution token here, that word runs once, after the text's area is
; given back and before the prompt; when it returns the prompt follows.
boot_xt: dd 0

; ADDR-EMBED-SIZE: the raw stream's size, the packed file's first cell
; (0: no stream, the boot goes straight to the prompt).
embed_size:
    incbin EMBED_LZS
embed_sum   equ embed_size + 4
embed_items equ embed_size + 8

; ============================================================================
; End of Kernel
; ============================================================================

; Build-time adjacency asserts (unforgiving, both directions).
; STR_SOURCE_CAP classifies the parse source by address range
; [BLK_BUF_DATA, BLK_BUF_GUARD), so the map must hold exactly:
; the TIB ends exactly at BLK_BUF_DATA (a TIB parse must NOT
; classify as block source) and the 4-buffer pool ends exactly at
; BLK_BUF_GUARD.  Each pair errors (negative TIMES) on ANY
; inequality; when equal it emits zero bytes.  Placed here, ahead
; of the padding directive, so a stray positive-side emission is
; absorbed as padding instead of shifting kernel code -- failure
; is loud (negative TIMES) or inert, never displacing.
times (BLK_BUF_DATA - (TIB_START + TIB_SIZE)) db 0
times ((TIB_START + TIB_SIZE) - BLK_BUF_DATA) db 0
times (BLK_BUF_GUARD - (BLK_BUF_DATA + BLK_NUM_BUFFERS * BLOCK_SIZE)) db 0
times ((BLK_BUF_DATA + BLK_NUM_BUFFERS * BLOCK_SIZE) - BLK_BUF_GUARD) db 0

; Return-stack minimum-headroom assert (one direction: a shrink
; below RETURN_STACK_MIN goes negative and fails the build;
; growth above the minimum emits pad-absorbed zeros and needs no
; ceremony).  Guards the headroom itself, not a boundary value --
; an equality pin here would invite the mechanical fix of bumping
; the pinned constant to match a grown pad, shrinking the stack
; again with the assert green.  Owed since the +2KB embed
; regression; the region it guards was quietly violated for four
; months before that (2026-05-11 pad growth moved the kernel end
; from 0x21E00 to 0x23E00 with nothing to catch it).  The return
; stack has NO runtime overflow check: this margin is the only
; protection that structure has.
times (RETURN_STACK_TOP - (KERNEL_ORG + KERNEL_PADDED_SIZE) - RETURN_STACK_MIN) db 0

; Free-pad floor (owner, 2026-10-12): the kernel content must leave at
; least KERNEL_PAD_FLOOR bytes of KERNEL_PADDED_SIZE.  The count is 0 when
; it holds (emits nothing) and -1 when it doesn't (the build fails).
; tools/pad_report.py prints the free pad on every kernel build.
KERNEL_PAD_FLOOR    equ 2048
times ((KERNEL_PADDED_SIZE - ($ - $$)) < KERNEL_PAD_FLOOR) * -1 db 0
; Free-pad warning (owner, 2026-11-11): below KERNEL_PAD_WARN bytes free,
; tools/pad_report.py prints a WARNING line; the build still succeeds.
; An equ emits no bytes.
; Lowered from 4096 (owner ruling TM24, 2026-12-14): MARKER left 3762 B
; free; the warning is to fire only when room actually gets tight.
; Raised to 8192 (owner ruling KR9, 2026-12-17): the embedded stream is
; carried packed, so the pad is tens of KB and the line can sit higher.
KERNEL_PAD_WARN     equ 8192

; Pad kernel to match bootloader's KERNEL_SECTORS (KERNEL_PADDED_SIZE bytes)
times KERNEL_PADDED_SIZE - ($ - $$) db 0
