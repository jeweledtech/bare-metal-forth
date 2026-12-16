# ForthOS Decision Log

Durable record of architectural and project decisions that aren't obvious
from the code itself. Each entry captures what was decided, why, and what
it means going forward.

---

## C/Python are bootstrap scaffolding, not part of ForthOS (April 2026)

**Principle:** The OS that boots on hardware is pure x86 assembly + Forth.
The build-time tools (C translator, Python block packer, test harnesses)
are host-side cross-development scaffolding. They never run on the target
and are not part of ForthOS.

**Origin:** Articulated in response to Forth2020 community pushback (April
2026) — the group made the classic Forth-purity critique: Forth means small,
no bloatware, no external toolchain, the system should rebuild itself "from
the ashes" in kilobytes. Resolution: every Forth needs something outside
itself to build the first image (bootstrapping); the metacompiler is what
eventually eliminates that external dependency so ForthOS rebuilds from its
own blocks.

**Consequences:**
- C translator is FROZEN as a finished bootstrap artifact. Its one job
  (binary → Forth vocabulary) works and is validated on real drivers
  (i8042prt and others on HP bare metal).
- Native-codegen branches (-t x64 / -t arm64 / -t riscv64), the optimizer,
  the RISC-V decoder, and the API mapper are abandoned by design, not
  unfinished by accident. Do NOT propose completing them.
- Dead CLI flags that parse but produce no output should either be removed
  or made to error honestly rather than silently succeeding.

**Forth-hosted translator (long-term, not a current task):** Translation in
Forth remains a legitimate future direction, philosophically aligned with the
project. Its prerequisite vocabularies already exist and work — DISASM (x86
decode, currently used for live debugging), the X86/ARM64/Thumb-2 assemblers
(machine-code emission), and the metacompiler (self-hosting) — but they have
NOT been composed toward binary translation. The C translator remains the
only working translation path. A future session should not assume the Forth
translator is partway built (it isn't), nor dismiss it as impossible (the
parts exist). The gui-harvest.fth UBT stub marks the intended hook point.

## UEFI is out of scope (May 2026)

**Superseded (2026-09-28, owner ruling; built 2026-10-12):** ForthOS
boots under UEFI through GRUB EFI and multiboot2 (UEFI-3, UEFI-4:
docs/TASK_UEFI_3_4.md), legacy BIOS where the machine offers it, from one
stick; the kernel still makes no firmware calls once it runs. The
"no abstraction layer" thesis below is restated by "Binding layer, not a
HAL barrier (October 2026)".

~~**Decision:** UEFI support will not be implemented. ForthOS boots via
BIOS INT 13h/EDD by design. Future assessments should state "BIOS:
working, UEFI: out of scope" — not "partial."~~

**Reasoning:** UEFI is a giant firmware abstraction layer. "No HAL, no
abstraction layer" is the project thesis. Implementing UEFI would
contradict the design, not complete it. The February 2026 assessment
listed UEFI as a gap under Req #7 (Direct BIOS/CPU Communication);
the May 2026 audit confirmed this is a philosophical boundary, not a
missing feature.

---

## RTL8168 RX deferred — serial covers all inbound (May 2026)

**Decision:** RTL8168 receive-side Forth words are not a current task.
Serial (COM1) covers all inbound traffic on the HP.

**Context:** The NE2000 driver has full bidirectional capability
(NE2K-RECV, BLOCK-RECV, NET-RECV in net-dict.fth), but NE2000 is
QEMU-only. The RTL8168 (HP production NIC) enables RX in hardware
config but has no Forth-level receive words — it is TX-only. UDP TX
is proven on HP bare metal.

**Reopen trigger:** High-bandwidth inbound transfer to the HP over
Ethernet that serial cannot keep up with. Nothing in the current work
(form engine, network console, file streaming) requires this. A
TCP/IP stack is downstream of this decision — moot without RX.

---

## Gap #7 gated on HP foundation boot (May 2026)

**Decision:** Gap #7 (VOCABULARY-in-target) is gated on first
validating the current metacompiled kernel boots and runs
CREATE...DOES> on HP bare metal. The two are sequenced, not
combined -- foundation on metal first, then VOCABULARY on confirmed
ground.

**Rationale:** The metacompiler is QEMU-only to date (open gap #3 in
metacompiler_open_gaps.md). ATA block reads and memory map are the
historical QEMU/HP divergence points (Bug #24 stack-collision lineage,
AHCI PRDT DBAU, VGA-CLR-ROW masking). VOCABULARY emission may lean
on the same DOES> machinery, so designing it on the unconfirmed
assumption that DOES> works on HP would braid two risks. If the
foundation boot surfaces a hardware divergence, that changes the
VOCABULARY design; if it boots clean, Gap #7 proceeds on confirmed
ground.

---

**Distinguish UBT exposure from metacompiler exposure:** When marketing or
product claims are reconciled against reality, treat these two differently.
UBT (the C translator) was marketed against the maximalist vision, so its
claims must be narrowed DOWN to the working reality (binary → Forth vocab).
The metacompiler genuinely works as claimed; if it has any commercial gap it
is in packaging/docs for a customer to invoke it, not in the capability. The
correct direction is: lower UBT's claims to match engineering; raise the
metacompiler's productization to match the capability that already exists.
Neither case is a backlog of features to build.

---

## Test targets remain full-tier-only by design (June 2026)

**Decision:** `test-vocabs`, `test-gui`, `test-integration`, `test-flush`,
and `test-file-stream` chain through `$(COMBINED)` → `$(IMAGE)` →
`$(EMBED_VOCABS)`, which includes paid vocabularies. These targets are
not part of the public build surface and will fail on a public-only clone.
This is deliberate.

**Context:** The Makefile auto-detects the build tier via
`$(wildcard forth/dict/ahci.fth)`. User-facing targets (`all`, `iso`,
`run`, `run-gui`, `run-serial`, `debug`, `test-smoke`, `test-loops`)
route through `$(ACTIVE_IMAGE)` and work on both full and free clones.
The combined-image test targets require paid vocabs by nature (they test
AHCI, NTFS, RTL8168 functionality) and cannot meaningfully run without
them.

**Residual leak:** The `EMBED_VOCABS` variable on Makefile line 44 still
names all paid vocabulary filenames in the public source. This is a
build-graph information leak (a reader can see `ahci.fth`, `ntfs.fth`,
etc.). A future refactor could move the full-tier block into a separate
`Makefile.paid` that only exists in the private repo. Low priority —
the filenames are not secret, just the content.

---

## Kernel size ceiling clarification (June 2026)

**Correction:** Prior commit messages and session handoffs stated "kernel
is at the 0x1C000 ceiling, can't add words." This was a misreading that
conflated two distinct constraints and steered decisions since 2026-05-24.

**What's actually true:** `KERNEL_PADDED_SIZE` = 0x1C000 (114,688 bytes)
is the padded image size. Code+data ends at ~111,172 bytes (measured
2026-06-11), leaving **~3,500 bytes of slack** within the current limit.
Adding small kernel words (e.g., 64 bytes for two DEFCODE words) fits
trivially with no padded-size bump and no memory-map check.

**The real constraint:** Bumping `KERNEL_PADDED_SIZE` itself (not adding
words within it) requires a memory-map collision check against the
return-stack region at 0x1C000+ (Bug #24/#26 territory). As long as
code+data stays under 114,688 bytes, no bump is needed.

**How this propagated:** Commit `4d62781` said "Not added to full-tier
EMBED_VOCABS — kernel is at 0x1C000 ceiling." Session handoffs repeated
it as a hard constraint. The settings-form vocab was kept out of
`EMBED_VOCABS` on this basis. The actual measurement (3,500 bytes free)
shows the constraint was not binding.

**Going forward:** Before claiming "no room in the kernel," measure:
build, then check `(padded_size - last_nonzero_byte)` in kernel.bin.
The padded-size ceiling is real but the headroom within it is nonzero.

---

## Firmware-provided facts are read, not hardcoded (July 2026)

**Date:** 2026-07-11
**Status:** Accepted
**Scope:** All boot paths, all architecture ports

### Statement

Any value that firmware owns — memory ranges, table locations, hardware
description structures (ACPI tables, Device Tree blobs), core topology,
interrupt routing — must be read from the authoritative firmware source at
boot. A constant in ForthOS source that duplicates a firmware-assigned value
is a defect of the stale-constant class, same severity as a silent failure
or a false `ok`.

Where a constant must exist anyway (an origin choice like `A64-ORG`, a load
address, a buffer placement), it must be paired with a boot-time assertion
that validates the choice against the firmware-provided data and fails
loudly on collision. An unvalidated origin is a latent Bug #24-class
boundary collision waiting for a firmware revision to expose it.

### Motivating incident

The ARM64 virt port placed `A64-ORG` at 0x40000000 — the same address where
QEMU places the Device Tree blob at the base of RAM. The collision corrupted
the DTB and was found by observation, not by any check. The fix (moving
`A64-ORG` to 0x40100000) is currently another unvalidated constant. This
decision requires it to be backed by an assertion: at boot, read the DTB
header at the address firmware hands us, extract `totalsize`, and verify the
kernel image and `A64-ORG` region do not overlap `[dtb_base, dtb_base +
totalsize)`. Loud failure on overlap. This assertion lands as part of the
current ARM64 Phase C arc, not after it.

### Framing

This is the five-planes discipline applied at the boot boundary. Firmware
tables (E820, ACPI, DTB) are the machine's own statement of its physical
map plane. A hardcoded firmware-owned address in vocabulary or kernel source
is the address plane leaking into the code plane — the same plane-leak class
as the UI-CORE hardcoded-address crash on the HP. The fix is the same:
factor the address out of source and into data read from the authority at
runtime.

This is explicitly **not** a hardware abstraction layer. ForthOS parses
firmware tables the same way it walks an MFT: as data structures at
addresses, exposed as named Forth words, inspectable from the prompt.
Firmware tables are inputs to the surveyor, not layers to live behind.

### Enforcement

1. **Read, don't assume.** E820 (legacy x86), UEFI GetMemoryMap (when the
   UEFI path exists), and DTB memory nodes (ARM) are parsed during survey
   and exposed as words.
2. **Assert every origin.** Any load-address or region-placement constant
   gets a boot-time (or build-time, where the data is static) assertion
   against the firmware map. Assertions fail loudly — no `ok` on a machine
   whose map contradicts our constants.
3. **Fact vs. policy filter.** External "OS best practices" material is
   evaluated item by item: does this describe a fact about the machine
   (adopt: parse it, name it, expose it) or a policy about who may touch
   the machine (evaluate against VISION.md; usually reject)? Rejections are
   documented in docs/FIRMWARE-CONTRACT.md so they are strategy, not
   omissions.

### Consequences

- Immediate: DTB-overlap assertion added to the ARM64 boot path (this arc).
- Near-term: the embed-boundary HERE-delta assertion (already queued from
  the SHUTDOWN/Bug #24 work) is the x86 sibling of this rule and should
  cite this decision when it lands.
- Ongoing: per-platform boot contracts live in docs/FIRMWARE-CONTRACT.md;
  every new port's survey-phase checklist gates on them.

---

## ARM64 boot stub: trampoline, not larger reservation (July 2026)

**Decision:** The 0x100 boot-stub reservation stays fixed. Future growth
(DTB capture, additional init) uses a trampoline: the stub captures x0
and branches to a boot-extension routine emitted in normal code space.

**Motivating incident (corrected 2026-07-14):** the original claim that
the VBAR_EL1 install "filled the stub to exactly 256/256 bytes" was never
measured — the actual extent was 164/256 (92 bytes free), confirmed by
three independent methods (sequential decode, build-time cursor, pre-VBAR
estimate). The "256/256" entered as unbacked prose and was accepted without
demanding the measurement method.

**Why the decision stands (reaffirmed 2026-07-14 with corrected facts):**
the urgency was false but the rationale never rested on it —
- A raised ceiling (0x200, 0x400) is still a ceiling — it invites filling
  and eventually hits the same problem at a higher address.
- The trampoline removes the ceiling entirely: the stub becomes a fixed
  preamble (capture, branch) and the extension routine lives in the same
  address space as all other emitted code, growing freely.
- The 0x100 reservation and its assertion become a guard on a stable,
  known-size trampoline rather than a slowly-growing blob.

**Rejected alternative:** Growing the reservation to 0x200 or larger.

**Implemented 2026-07-14** (private `00b3e0d`): x0 captured at instruction
0 via `A64-MOVX,` (64-bit MOV alias); EMIT-NEXT relocated to BOOT-EXT;
stub 164→160 of 256, extent self-reported at every build.

## ARM64 DTB-base: hybrid handoff + validated constant (July 2026)

**Decision (2026-07-15):** BOOT-EXT tests captured x0: if nonzero, uses
it as DTB address (firmware handoff from `-kernel` flow or real hardware);
if zero, falls back to `A64-DTB-BASE` config variable (validated constant
whose magic check fires every boot). RASPI3B-CONFIG uses 0 as sentinel
(forces `!DTB M` until the platform's DTB address is observed).

**Observation:** x0 = 0 on QEMU 8.2.2 `-device loader` flow
(`x0-observation-final.raw`). The ARM64 boot protocol's x0=DTB convention
belongs to the `-kernel` path. DTB located at RAM base 0x40000000
(monitor `xp` confirmed, `xp-final.raw`).

**Why hybrid over pure-constant:** the capture instruction (4 bytes) is
already built and verified; the if-nonzero check (~8 bytes) costs nothing
against BOOT-EXT's unconstrained space; and it makes the same code
correct on both the current loader flow AND future `-kernel` or real
hardware flows without any source change — the firmware speaks or it
doesn't, and the boot handles both.

**Implemented** (private `d8c6146`).

## Finding-doc boundary: internals go private (July 2026)

**Principle:** Finding docs that quote or describe PRIVATE-OWNED
internals (emitter mechanics, defect sites, source excerpts of paid
vocabularies) are private-repo documents, co-located with their
evidence. Public finding/registry docs carry capability-level
statements only — what was verified, when, outcome — plus at most a
one-line pointer to the private finding. Public docs predating this
ruling are grandfathered; new addenda to them follow the rule.

**Origin (2026-07-16):** During the #33e DO/LOOP verification arc, an
addendum quoting MC-LOOP-RT emitter internals was drafted into
`docs/finding-arm64-virt-dispatch-2026-07-07.md` — a public-tracked
registry doc. Caught pre-commit; the addendum moved to a private
finding doc alongside its raw captures, and the public doc kept a
one-line re-verification pointer.

## ARM64 +LOOP uses simplified compare, not Forth-83 fence-crossing (July 2026)

**Decision:** ARM64 +LOOP matches x86 kernel's simplified
sign-branched compare (positive: index>=limit, negative:
index<limit), NOT the Forth-83 standard fence-crossing
test (sign change of index-limit before vs after add).

**Consequence:** Negative-step loops include index=0 in
their output when limit=0 (the body runs because 0 is
not < 0). Standard fence-crossing would not execute at
the boundary. This is deliberate x86/ARM64 parity, not
a bug.

**Evidence:** See private closure-plusloop-arm64.md for
the full reference table, byte decode, and divergence
analysis.

## HP 15-bs0xx AHCI port assignment — firmware facts read at boot (July 2026)

**Observed on iron (2026-07-21):**
- AHCI ABAR = B1235000 (read from PCI BAR5 via
  `5 PCI-BAR@` at runtime, not hardcoded)
- Port 0: SATA disk (PxSIG 00000101, Gen3 link)
- Port 1: ATAPI optical drive (PxSIG EB140101, Gen1)
- Port 2: implemented, no device (PxSSTS 00000004)

**Decision:** Port numbers are discovered at boot via
PxSIG signature scan, never hardcoded. The optical
drive's port number (1 on this machine) is a firmware
fact that may differ on other hardware. FIND-ATAPI
returns whichever port reads SIG-ATAPI (EB140101).

**Consequence:** ATAPI code must not assume a specific
port index. USE-ATAPI sets AH-PORT from the discovered
AT-PORT value and starts the port's command engine
(PORT-STOP/PORT-START) on first use, since AHCI-INIT
only starts the port FIND-PORT returns (the disk).

**Evidence:** See private
closure-atapi-ahci-phase1.md for raw SCAN-PORTS
capture and the port-start transition proof.

---

## Binding layer, not a HAL barrier (October 2026)

**Decision (owner, 2026-10-11; wording approved 2026-10-12):** Rejected:
HAL as a privilege barrier or mandatory mediation layer. Adopted: HAL as
a rebindable naming contract over direct access; direct register/memory
access is never removed.

**What it means:**
- Every machine answers to the same contract words (FB-BASE, FB-FLUSH;
  BLK-READ, BLK-WRITE next). Which driver answers each one is a cell you
  can change at the ok prompt (`' NEW-WORD BIND FB-BASE`), taking effect on
  the next call.
- Nothing is mediated: @ ! C@ C! W@ W! and the port words INB INW INL OUTB
  OUTW OUTL still reach any address or port directly. A binding is a
  convenience you can bypass at any moment, never a wall.
- Publicly it is the "binding layer", which keeps "no HAL" honest in the
  sense the project always meant: no mediation layer. The vocabulary and
  its words keep the design's HAL names (HAL-VECTOR, BIND, HAL-LIST).

**Built:** slice 1 (the mechanism and the display contract), public
ecfd978, docs/TASK_HAL_DISPLAY.md.

## boot.bin touched for the BIOS VBE opt-in (November 2026)

**Decision (Lynx, 2026-11-02; signed off by Brenden, 2026-11-09, after HP run (d7b9a17); branch `unicorn-writer` only):** The
iron-proven memdisk loader `boot.bin` gains one 5-byte instruction,
`call 0x0000:0x7E08` (`9A 08 7E 00 00`), in real mode after the kernel is
loaded and before A20 / protected mode. It calls `vbe_stub` in the kernel
image, which sets a 32-bpp linear-framebuffer VBE mode only when memdisk's
command line carries the word `vbe` (the GRUB entry "ForthOS - URWriter
(graphics)"). Without `vbe` the stub only reads memory (the mBFT and the
command line) and writes the six result cells at 0x280BC; it makes no BIOS
call.

**Consequences:**
- The loader's DAP moved from offset 467 to 472. `tests/test_install.py`
  Test 46b pins the new offset, citing this entry. The installer is
  unaffected: it patches `vbr.bin` (VBR-LBA-OFF), not `boot.bin`.
- vbr.bin and the multiboot2 entry never call the stub; `kernel_start`
  zeroes the result cells for them (`test-vbe-nostub`).
- **HP validation is done:** all three BIOS GRUB entries (the existing
  memdisk entry, the chainload entry, and the URWriter entry) booted on the
  HP on 2026-11-09, over PXE (evidence: private d7b9a17,
  docs/evidence/urwriter-phase1-hp-20261109/).
- **Merged to master 2026-11-09 (082036d) with one criterion open:**
  graphics mode working from USB as well as PXE. Tracked in private
  TASK_URW_USB_GRAPHICS; it belongs to the Phase 2 boot-path-independent
  graphics trigger. tests/test_grub_cfg.py Test 8 pins the stick menu's
  current absence and fails once a USB URWriter entry lands.

## FAT32 and FILE-STREAM block-loaded; pad target and warning (November 2026)

**Decision (Brenden, 2026-11-11):** `fat32.fth` and `file-stream.fth` leave
`EMBED_VOCABS` and load from blocks, as ATAPI-AHCI and SURVEYOR already do.
The free pad of the full build is to stay at or above 12,000 B, and the build
warns below 4,096 B: `KERNEL_PAD_WARN` beside `KERNEL_PAD_FLOOR` in
`src/kernel/forth.asm`, printed by `tools/pad_report.py` to stderr. FAT32 is
not to be put back in the embed list to make a caller work.

**Changed (Brenden, 2026-12-14):** the warning line is 3,584 B, not 4,096.
The kernel's MARKER left 3,762 B free; the warning is to fire only when room
actually gets tight. The floor stays 2,048 B.

**Why:** the kernel image is padded to a fixed size and its return stack has
no slack (`RETURN_STACK_MIN` equals the room left above the pad), so the pad
cannot grow. On 2026-11-11 it had 4,307 B free and had lost 1,288 B in five
days. Nothing calls FAT32 or FILE-STREAM at boot, and no embedded vocabulary
puts either in its search order, so moving them frees 8,176 B (12,483 B
free) with no boot-time cost. The free build embeds neither and is unchanged
(23,524 B free).

**Consequences:**
- Load before use: `S" FAT32" LOAD-VOCAB` or `S" FILE-STREAM" LOAD-VOCAB`.
  `USING` only finds; it loads nothing.
- SURVEYOR loads with `LOAD-VOCAB`, which brings FAT32 through its
  `REQUIRES:` line. A raw `THRU` of SURVEYOR's range now fails at its
  `ALSO FAT32`. The G6 harness and RUNBOOK-G6 §3a changed to match; iron
  has not yet run the new sequence. DESK-CARD-G6 D3 types the same
  `LOAD-VOCAB` line, and loads FILE-STREAM before its `ALSO`.
- An installed-to-disk boot loses FAT32 and FILE-STREAM: it has no block
  store (the installer writes the VBR and kernel only), so `LOAD-VOCAB`
  finds nothing there. No installed-boot flow or card used either; they
  return with the installed block store. The specific capability lost
  until then is listing the EFI partition from an installed boot
  (`FAT32-LS` after `ALSO FAT32`).
- Detail, measurements and test changes: private
  `docs/TASK_KERNEL_PAD_HEADROOM.md`.

## Receive contract: NET-RECV, a card's side loaded apart from its driver (December 2026)

**Decision (Brenden, 2026-12-15):** the binding layer's network contract
gains its receive half: `NET-RECV ( buf maxlen -- len )` in `hal.fth`, beside
`NET-SEND`. The NE2000's side of it is a block-loaded vocabulary of its own,
NE2K-RX (`forth/dict/ne2k-recv.fth`), not part of `ne2000.fth`.

**The contract:**
- One call takes the next waiting Ethernet frame into `buf`: destination,
  source, type, payload. `len` is the frame's length without the FCS.
- 0 means nothing is waiting. It does not wait.
- A frame longer than `maxlen` is cut to `maxlen` and its rest is dropped.
  A card's side counts the frames it cut (the NE2000's: `NE2K-RX-CUT`).
- Unbound until a card's side binds it. For the NE2000: `NE2K-INIT`, then
  `S" NE2K-RX" LOAD-VOCAB`, which binds it when the card is up; loaded
  before the card is up it binds nothing, and `NE2K-NET-BIND` binds it
  after.
- The NET-RECV the entry "RTL8168 RX deferred" names is now `NET-RECV-BLOCKS`.

**Why apart from the driver:** the vector costs every image 36 B of
dictionary and 20 B of kernel pad (3,742 B free after it). A card's side
costs more, and `ne2000.fth` is loaded by images that never receive through
the contract; kept in the driver it would have taken their room. So
`ne2000.fth` is unchanged, and only what asks for NE2K-RX pays for it.

**Not decided here:** the RTL8168's receive side. "RTL8168 RX deferred"
stands as written.

**Checked by:** suite HAL-NET (`make test-forth-net`): an NE2000 on the
emulator's own network receives the gateway's reply to an ARP request.
