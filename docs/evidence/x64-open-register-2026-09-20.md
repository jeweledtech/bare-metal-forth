# x86 front end: the open register, 2026-09-20

**What this file is.** One place where every open finding in the x86
arc is read, replacing the `Open after (n)` / `Open after (a)` /
`Open after (o)` lines scattered through three closing sections. Those
lines are historical records of what was open at a moment and must not
be edited to stay current; this file is current and carries no history.

**Order of work (owner ruling, 2026-09-20): (aa) lands before (s).**
(s) repairs six forms sitting on an arm that mis-renders 219 opcodes.
Landing (s) first turns six reds green over a floor still wrong beneath
them and patches the two-byte map twice instead of building it once.
(s)'s pre-registration survives — the census, the address sequence, the
boundary sentence — but its differential figures are taken again after
(aa).

**Authority.** For anything with a red, `xfail_names[]` in
`tools/translator/tests/test_x86_decoder.c` is the list and this file
is a reading of it. `open_register_is_exactly_the_xfail_list` in that suite parses the
table below and fails the build if the two disagree, so this file
cannot drift (owner item 7). For a finding
with no red, this file is the only record, which is why each one
carries the **condition that mints it** rather than an intention.

## (bx) CLOSED 2026-09-27 — emitted names are guarded at 31

**The guard.** It runs over the final forth text and refuses any
defined name longer than word_'s 31. It names the long name and
truncates nothing.

**Gates** (`bx-name-guard-prereg-2026-09-27.md`):
- red `bx_RED_overlong_name_refused`, XPASS gate
  `fix-bx-xpass-gate-2026-09-27.log`;
- corpus scans over 1,322 distinct drivers. Before: exactly 7 emitted an
  over-long VOCABULARY name (Bluetooth LEEnumerator 39 and
  AvrcpTransport 34 on three machines, one `.deleteme` at 51). After:
  those 7 are refused and the other 1,315 are byte-identical.

**Source:** `derive_vocab_name` never truncates. Those 7 now need `-n`.

## (bz) CLOSED 2026-09-27 — the HDAUDBUS vocabulary finds its own base

**How it was built:**
- Pre-registered in `bz-base-finding-prereg-2026-09-27.md`, with
  correctives C1 and C2 below its Outcome line.
- Red `bz_RED_binding_words_emitted` fixed; its XPASS gate is
  `fix-bz-xpass-gate-2026-09-27.log`.
- R2, the QEMU test on two intel-hda functions: 1/16 before, 16/16 after.

**The HP run** (DESK-CARD-HDA-3, `hda3-iron-2026-09-27.log`, image
51cad6cf). With no typed address:
- COUNT is 1, and instance 0 is 00:1F.3;
- the base is B1228000;
- the eight registers equal HDA-1's;
- PCI-LIST logs one 04/03 function among 16.

**What remains open.** The HP's binding stays INFERRED, because the HP
has no pci-bound.csv. On the other three machines Windows binds
IntcAudioBus, not hdaudbus (`~/corpus/pci_bound_2026-09-27.INTAKE`),
so the multi-machine design is still open.

**Next:** (bx).

## (aj) CLOSED 2026-09-22 — stage 1 of the identity consumer

**The report now carries its first instruction-derived field.** Every
other per-function field — the classification, `has_port_io`,
`has_mmio`, the HAL calls — is set from a matched entry in the import
table, which is 320 hardware functions across eight drivers and **zero**
resting on an instruction. This one is read out of the code:

```json
"mapped_regions_analysed": true,
"mapped_regions": [
  { "api": "MmMapIoSpaceEx",
    "call_site": "0x1C0012B58",
    "park_site": "0x1C0012B70",
    "park_indexed_displacement": "0xD0" }
]
```

**Every value matches the census and the hand-check byte for byte**, and
**the key name carries the claim**: that park is
`mov %rcx,0xd0(%rax,%rbx,8)`, a scaled-indexed array element, so
`park_offset` would overstate it and only
`park_indexed_displacement` is true. The test asserts the **key**, not
just the value, which is what stops the weaker statement passing as the
stronger one.

**The statement is a negative about the device, and that is the
result.** This driver maps a region, parks the base, and the only
identity-checked load of that slot reaches `MmUnmapIoSpace`; it drives
a **port-mapped** device. Against *0 of 320*, a proven negative is the
first entry of any kind.

**Two things the first implementation got wrong, both found by running
it:**

- It looked for a store whose source is the return register. The return
  is **copied first** (`mov %rax,%rcx`), so it reported *"not stored"*,
  which is **false** — it is stored, through one copy. Now a small
  def-use set follows the value.
- It stopped at the end of the call's basic block. The park sits past
  that boundary, so the walk now continues in program order.

**Gate: exactly one name.** `test_mmio_consumer` is back to an empty
expected-failure list.

## Open, with a red (12)

**The table is the whole list, across every suite.** Until 2026-09-21
the executable check compared it against `test_x86_decoder.c`'s
`xfail_names[]` alone, so a red registered anywhere else lived outside
the check and was carried in prose as "not in the table below". **Two
such reds appeared within a day**, which is a pattern rather than an
exception, and it is exactly the condition the trap-row work exists to
prevent: a list checked by nothing.

**The check now asserts the UNION** of `xfail_names[]` across all five
suites that carry one, parsed from their sources, with the suite count
asserted so a renamed suite cannot shrink the union silently. The
`suite` column says where each red lives.

| letter | red | suite | what is wrong |
|---|---|---|---|
| (u) | `x64_RED_u_0f_map_matches_oracle` | decoder | the hand-typed no-ModRM list vs the oracle |
| (v) | `x86_RED_v_addr_size_prefix_disp16` | decoder | legacy `67` makes mod=10 a disp16 |
| (y) | `x64_RED_y_lea_register_form_invalid` | decoder | `8D C0` LEA register form is #UD |
| (ab) | `x64_RED_ab_two_byte_arm_ignores_mandatory_prefix` | decoder | the arm never reads `66`/`F2`/`F3` |
| (t) | `unknown_0f_modrm_recovery` | decoder | `0F 0D C0` is #UD and is accepted |

## Python reds (1)

**One register, two readers** (owner ruling 2026-09-28):
- The C-suite union check (`suite_census.py`, unchanged) reads the table
  above, and only rows whose first cell is a lowercase `(letter)`.
- Rows here carry the **stage** in the first cell, so it skips them.
- `tests/test_doc_drift.py` gate C reads **this** table. It asserts that
  the backticked names equal every `*_RED_*` identifier in
  `tests/*.py`, and that the heading's count equals the row count.

| stage | red | test | what is wrong |
|---|---|---|---|
| SEE | `see1_RED_decompile_prints_cell_addresses` | tests/test_forth83.py | SEE's decompile loop passes print_hex_short the cell's address (EAX), not the xt in it (EBX), forth.asm 2916-2918: it prints addresses, not the words (private TASK_SEE_CELLS, 2026-10-29; XFAIL until fixed) |

Resolved 2026-10-12: UEFI-1's `uefi1_RED_stick_boots_to_ok_under_ovmf`
(tests/test_uefi_boot.py) passed at UEFI-3 (multiboot2 entry); the test
is now the UEFI-3 gate. docs/TASK_UEFI_3_4.md.

## Open, without a red (8)

**Defect letters that are open and have no red yet**, counted so they
are not carried only in prose. A red is written when the item is taken.
The second cell is deliberately **not** a backticked test name: the
register check reads that shape as a red.

| letter | what | suite it would live in | what is wrong |
|---|---|---|---|
| (bp) | code no entry of ours reaches | discovery | Reachability conclusions ((bn), and soon (bo)) inherit this limit. Code with **no `.pdata`, no direct reference and no stored pointer** is swept into the preceding linear function, behind a `ret` or `jmp`, and is then unreachable in our CFG. Ghidra reaches it with its function-start analysis. **Evidence:** RTKVHD64.sys (newer ASUS) sites `0x161c3a`/`0x161c3b` in fn `0x160260`, whose 153-block region has roots `0x1619f7` (after a `ret`) and `0x161d44` (after a `jmp`). `.pdata` has no start from `0x1376aa` past `0x161d90`; there are 0 direct references and 0 stored pointers. These are the two (bn) false negatives against the oracle, first misattributed to decoder coverage and corrected. **No red yet:** the pass state is a design choice (a function-start heuristic, or reporting the region's reachability as *undetermined*), and it goes to the owner. Minted 2026-09-24 |
| (br) | discovery makes functions from calls decoded in non-code | discovery | A side effect of `(bm)`. Step 2 now takes the target of **every** decoded `call`, including calls decoded from bytes that are not code. 9 kept port-fact functions are such entries (every caller is outside Ghidra's listing), and **0 of 9 existed before (bm)**. They hold 2,540 uncovered port sites. How many of (bm)'s +16,593 functions are this kind is **not measured**. **No red yet:** "a call target counts only if the call is code" needs a notion of reachability or coverage that discovery, which runs before lifting, does not have. That is a design question for the owner (`measure-residual-predecessor-prereg-2026-09-24.md`). Minted 2026-09-24 |
| (bi) | the classifier vocabulary is uncited | classifier | **146 of 146** frozen vocabulary entries (`b48923e8…`) cite no pinned source (`x3-sourcing-prereg-2026-09-23.md` §A). X3's pin checked 4, all agreeing (M = 0), and 142 were never checked. Owner ruling 2026-09-23: own letter and own exit. **The first step is not a pinning campaign.** It is a yield measurement on a drawn sample, with the widened method (probe patterns beyond four, and not a control drawn from found pages), because the pass's two yields differ: 4 of 21 for uncovered HAL names against 4 of 4 for already-categorised ones, and the second is the suspicious one. Minted 2026-09-23 |
| (q) | VEX / EVEX / REX2 unmodelled | decoder | measured zero in the corpus; see *Open, deferred* for its minting condition |
| (be) | families narrower than the SDM | decoder | found by banking the SDM; unknowns, not wrong answers. Minted 2026-09-23, **split so the nonzero part is justified on its own terms** (owner): **(be-0), measured zero:** 7 legacy XMM encodings on the instruction pages but not in Tables A-4/A-5 (GFNI `66 0F38 CF`, `66 0F3A CE/CF`; Key Locker `F3 0F38 DC-DF`) and LKGS (`F2 0F 00 /6`), 0 corpus rows, with a control; and TESTUI/UIRET (`F3 0F 01 ED/EC`), left unknown by `(bd)`. **(be-n), nonzero:** LAR/LSL (`0F 02`/`03`) 3 rows in 2 binaries, INVPCID (`66 0F 38 82`) 14 rows in 1 KC binary |
| (bv) | `HDA-RESET` does not reset | vocab (private `audio.fth`) | It stores 0 then 1 with a 32-bit `!` at BAR+0x0C, which Rev 1.0a Table 2 gives to WAKEEN (0C-0D) and WAKESTS (0E-0F). CRST is bit 0 of GCTL at **0x08** (§3.3.7). It then polls 0x08 for nonzero, and on the HP CRST already reads 1 (the owner's iron reading, 2026-09-25), so it reports success without resetting. The Windows driver and Linux both put the reset at 0x08. First written that way in `75e8739` (2026-04-12), with no comment. **Own red, on the HP, before anyone changes it. Not taken yet.** Minted 2026-09-25 (`hda-iron-and-spec-2026-09-25.md`) |
| (by) | the wire echo cannot reproduce the input on an erase | kernel (`src/kernel/forth.asm`, ACCEPT and print_char) | ACCEPT echoes an erase as BS, space, BS through print_char, and print_char's VGA `.bs` path prints a space through print_char again, which mirrors to serial and net. Each erase goes out as `08 20 20 08 20` (hexdump of `hda-iron-2026-09-26.log` l.41; 30 backspace bytes in that log), and a terminal replaying it keeps two stray spaces per erased character. The input buffer is right (every such line in that log resolved). **Ruling (owner, 2026-09-26):** evidence logs are the product's record, so a wire echo that cannot reproduce the input is an instrument defect. Low priority; red when taken. Minted 2026-09-26 (`DESK-CARD-HDA-1.md` outcome) |
| (az) | DX-port scan ignores MOVSXD | lifter | `uir.c`'s backward scan for the register feeding `in`/`out` via DX matches only MOV / MOVZX / MOVSX into EDX. (p) made MOVSXD (and three-operand IMUL) visible to this reader, which never saw them while they were unknown, so it is a gap **created by (p)** (rule 24). Minted 2026-09-23 |

## (s) CLOSED 2026-09-21 — and with it the decoder queue

**Three mechanisms, all derived from the pinned oracle rather than
typed:**

| mechanism | opcodes | what was wrong |
|---|---|---|
| a trailing `imm8` after the ModRM | `0F 70`, `C2`, `C4`, `C5` | the byte was never consumed, desynchronising the walk by one |
| no ModRM at all | `0F AA` RSM | the arm consumed one that is not in the encoding |
| a `mod` field the hardware **ignores** | `0F 20`–`23` | honouring `mod=10` read a `disp32` that is not in the stream, inventing four bytes |

Plus **`0F 78`**, handled with its mandatory prefix — `66` is EXTRQ and
`F2` is INSERTQ, both ModRM plus **two** `imm8`. That is a named,
deliberate overlap with (ab), which owns prefix blindness in general and
**stays red**, because its assertion is an inequality on a different
opcode.

**Gate: exactly the seven predicted names.** Every other prediction in
the pre-registration held:

| predicted | observed |
|---|---|
| (u) reports `wrong_opcodes=1: 0F0F` | **exactly that** — `checked=2065 wrong_rows=3` |
| both one-byte sweeps' disagreeing set unchanged | 4 opcodes each, unchanged |
| **14 of 16 inputs must not move at all** | **14 did not move** |
| storport moves by its one PEXTRW row | `nostart` 2 → 1, `undecoded` +1 |
| `operand_ok` and `score` unchanged | unchanged on all 16 |
| the fixture's `.text` walks to exactly 35 lines | **35**, from 37 |

**Missed starts: 18 → 12, and the residual is exactly the attribution
written when (o) closed** — (r3) 8, one per HP driver, and (r2) 4 on
8139too. The 6 (s) rows are gone: storport 1, fixture 5. **The fixture
now has zero missed starts.**

**One instrument repaired on the way, and it is named.** The
shipped-binary check asserted that unknown mnemonics were a minority,
which tripped at 17 of 35 — because after (aa)+(ac) the decoder says
`UNKNOWN` where it used to say `NOP`, and this fixture is a *reds*
fixture. The ratio had stopped measuring what it stood for. It is
replaced by the **exact line count**, which is derived from the
artefact rather than calibrated, is strictly stronger, and **hides no
mixed link**: that signature is checks 1 and 2, which are independent
of the mnemonic. The self-test gained a case for it and is 7 cases, 0
failures.

## (aa) and (ac) CLOSED 2026-09-21

**219 of 256 two-byte opcodes rendered as NOP.** All 18 assignment sites
in the two-byte arm now call `two_byte_nop_or_unknown()`, which returns
`NOP` only for the cells **the screen** calls a no-op, read per full
`(prefix, opcode, ModRM)` byte. Closed through an XPASS gate that fired
on **exactly the ten predicted names** across all 25 suites
(`fix-aa-ac-xpass-gate-2026-09-21.log`).

**Every pre-registered invariant held, checked against the artefact:**

| predicted | observed |
|---|---|
| `operand_ok` and `score` unchanged on all 16 | unchanged on all 16 |
| `mnemonic + opcount + undecoded` conserved, input for input | conserved on all 16 |
| `mnemonic` falls close to zero | ACPI 3,279 to 177; storport 2,327 to 115; pci 2,189 to 42 |
| `opcount` falls only by the non-exempt cells in it | falls by **exactly 2 on each of the eight HP drivers, 16 total** |
| `nostart`, `beyond_extent`, `invalid_at_start` unchanged | unchanged on all 16 |
| ten names flip, and no others | ten, and the 21 that must not flip did not |

**The 16 are the PREFETCHNTA rows** — two in every HP driver, the same
block-copy routine linked eight times — and they leave agreement
*correctly*: the oracle calls them NOP, which is **(ae)**, and the
screen names them. A fix that kept them in the agreement class would
have been agreeing with a wrong oracle.

**Verified still red on the same run**, each for its stated reason:
(t) `unknown_0f_modrm_recovery` asserts `INVALID` and this gives
`UNKNOWN`; (ab) is an inequality that two `UNKNOWN`s still satisfy;
(s)×7 and (u) are length-only and no length changed.

## (ad) CLOSED 2026-09-20

`ad_invalid_does_not_lift_to_nop` is green. The lifter carries
`UIR_INVALID`, and `UIR_UNSET` takes the enum's zero value so a
zero-initialised instruction no longer reads as a no-op. Closed through
an XPASS gate that fired on **exactly one name** across all 25 suites
(`fix-ad-xpass-gate-2026-09-20.log`).

**Predictions, all four checked against the artefact:**

| predicted | observed |
|---|---|
| no corpus figure moves | the 16 decoder dumps are **byte-identical** to the pre-fix baseline, so every differential column is unchanged by construction |
| exactly one XPASS | exactly one, and the decoder suite stayed `pass=85 xfail=30 fail=0 xpass=0` |
| `-t uir` changes one instruction in one input | `8139too.ko` prints **1** `invalid` at `.text+2721`, the predicted address; the other 15 inputs print **0** |
| nothing produces the sentinel | **0** `unset` lines in any of the 16 |
| (af) does not move | `8139too.ko` still prints **845** `nop` lines |
| (control for the check below) | this row has a bracketed first cell and a backticked second cell, `like_this`, and the register check must ignore it |

**The third reader class, enumerated before the line was written**
(owner's addition): sites that zero-initialise a `uir_instruction_t`
and use it without assigning `opcode`, and anything persisting or
comparing a *numeric* opcode. **Both are empty.** Every constructor
assigns on every path — including both lifters' `default:` arms — and
no golden file, serialised form or test compares `-t uir` output or a
literal opcode number. The measured `unset=0` is that enumeration's
confirmation from the artefact rather than from the source alone.

## The decoder queue's exit, ruled 2026-09-20

**The queue ends at (s), whatever it surfaces.** New findings are
lettered, counted and parked on this register; they do **not** enter
the queue. Only a defect that makes one of the four fixes **wrong** may
interrupt it. A defect that makes one **incomplete** is parked.

**The exit was a number: 18 reds.** (aa) 1, (ac) 9, (ad) 1, (s) 7.
**All eighteen are green. THE DECODER QUEUE IS CLOSED.**

What it cost and what it bought, in one line each: nine letters minted
((t), (ab), (aa), (ac), (ad), (ae), (af), (ag), (ah)), four rules
(29–32), eighteen reds closed, and the two-byte map went from reporting
219 of 256 opcodes as no-ops to reporting what it knows and refusing
what it does not.

**What starts now: the identity consumer** — which (ag) established is
**the back half of the pipeline**, not a pass, because
`src/codegen/codegen.c` is a 35-byte placeholder and
`src/optimize/optimize.c` a 30-byte one.

**Parked, and still parked** — they did not enter the queue and do not
now: (ai) 450 rows, (ab), (t), (u)'s `0F 0F`, (ae), (af), (ah), the
ARM64/RISC-V emitter join, (r1)–(r3), (p)×2, (d'), (f), (g)×2, (v),
(y), (q). When those sixteen are green
and the remainder is parked, the decoder queue is closed and the
identity consumer starts. A queue without an exit number ends when
someone gets tired.

## (af) CLOSED 2026-09-21

Seventeen identities the decoder names lifted to `UIR_NOP`. They now
lift to **`UIR_UNMODELLED`**, a third state distinct from `UIR_UNSET`
(nobody assigned) and `UIR_INVALID` (the decoder refused). **No
semantics invented**: `ADC`/`SBB` to `ADD`/`SUB` would drop the carry
and `ROL`/`ROR` to `SHL`/`SHR` would drop the wrap.

Gate fired on **exactly one name** across 26 suites. Decoder dumps
byte-identical on 16 of 16. `hardware_functions` **320 / 0
instruction-derived**, before and after — this fix makes the IR honest,
not read, which is (ag).

**One prediction missed, and the miss is recorded.** The `-t uir`
movement was predicted at 1,089 rows across 10 inputs and observed at
**1,116 across 15**: the prediction was counted in the decoder-dump
population while the lifter walks the translator's own function set.
Counting the same seventeen identities in the lifter's population gives
**1,116 against 1,116** — exact, so nothing over-maps.

**Still owed and still blocked:** the shipped-artefact assertion. The
fixture contains none of the seventeen, measured. (ad) has the
identical debt; **one fixture edit discharges both**, appending an
`SBB` and an `06` past the trailing `RSM` where they shift nothing.

## (af), PROMOTED to prerequisite 2026-09-21

The lifter's `default:` arm at `src/ir/uir.c:442` maps seventeen
modelled x86 identities to `UIR_NOP` — **1,089 corpus rows**: `SBB`
481, `SETcc` 469, `CBW` 52, `CDQ` 32, `LEAVE` 23, `ROR` 14, `ADC` 9,
`ROL` 9, and **zero each** for `CLD`, `LOOP`, `POPAD`, `PUSHAD`, `STD`
and the four `REP_` string forms.

**Parked on 2026-09-20, promoted today, and recorded as a promotion
rather than slipped in.** It is a **dependency of the identity
consumer**: a consumer that reads instruction identity must not read a
no-op where an `SBB` was. Pre-registered separately
(`fix-af-prereg-2026-09-21.md`) because 1,089 rows across 17 identities
is a larger change than (ad)'s single row, and because the fix adds a
**third state** — `UIR_UNMODELLED`, distinct from `UIR_UNSET` (nobody
assigned) and `UIR_INVALID` (the decoder refused) — rather than
inventing semantics for seventeen instructions.

## (ag), minted 2026-09-20: the IR is write-only with respect to instruction identity

**Not a decoder defect — the missing middle of the product, and what
actually bounds tier 2.**

`grep -rn "\.opcode\|->opcode" src/ --include=*.c`, whole tree: the
lifter produces **40 distinct opcodes** and **2 are ever tested by any
analysis** — `UIR_CALL` (`semantic.c:357`) and `UIR_INT`
(`semantic.c:478`). The analysis rests on call edges, interrupts and
operand patterns, never on instruction identity.

**Upgraded 2026-09-20, and the byte counts say something stronger than
the grep did.** "No consumer reads the opcode" and "there is no
consumer" are different claims that cost differently to fix:

| file | size | contents |
|---|---|---|
| `src/codegen/codegen.c` | **35 bytes** | `/* Placeholder - Code generator */` |
| `src/optimize/optimize.c` | **30 bytes** | a placeholder comment |
| `src/api/api_map.c` | **31 bytes** | a placeholder comment |
| `src/decoders/riscv_decoder.c` | **35 bytes** | a placeholder comment |

**Two of the four pipeline stages do not exist.** There is no generic
code generator and no optimizer; `src/codegen/forth_codegen.c` is the
only generator in the tree. Found because `-Wpedantic` calls an empty
translation unit a warning, so the build had been saying it on every
run.

**And the ARM64 half is dead as well**: `uir_lift_arm64_function()` —
287 lines — has **no caller** anywhere outside its own definition, and
its bridge struct is **not** layout-compatible with `a64_decoded_t`
(160 vs 128 bytes; `cc` at 152 vs 120), so it would break on the first
cast anyone wrote.

**Why this matters to the plan, now rather than in three weeks.** The
queue is decoder → consumer → tier 1. This makes "build the consumer"
**writing the back half of the pipeline**, not adding a pass. Same
order, much bigger middle step, and the scope is visible before the
queue arrives at it.

**(aa), (ac), (ad) and (s) together make the IR _true_. None of them
makes it _used_.** Every pre-registration in this arc therefore says
**"no product figure moves"** rather than leaving a reader to infer
analyzer improvement from a decoder repair.

**Minting condition for a red:** a named consumer exists that reads an
identity other than `UIR_CALL` or `UIR_INT`. Until then a red would
assert a feature, not a defect, and the count is the artefact: **2 of
40**.

## (ah), minted 2026-09-21: the multi-architecture statement, as built

**x86-64 only. ARM64 decodes and does not lift. RISC-V has no
decoder.** Its consequence belongs in the **brief**, not only here, so
it is written into `docs/FORTHOS_MULTIARCH_DESIGN.md` beside the Vision
section that promises "the same UBT pipeline — on any silicon", and
beside the tier ladder in
`finding-emission-and-tier1-2026-09-20.md`.

| | measured |
|---|---|
| ARM64 lifter callers | **0** (`uir_lift_arm64_function`, 287 lines) |
| ARM64 bridge vs its decoder struct | **128 vs 160 bytes**, `cc` at 120 vs 152 — would break on the first cast |
| ARM64 decoder coverage | 555 lines, **48.1%** — decoding for a lifter nobody calls |
| RISC-V decoder | **773-byte placeholder comment** |
| floored-division codegen, 3 architectures | **780 lines compiled by nothing** |

**Minting condition for a red:** a caller for the ARM64 lifter exists,
at which point the bridge's layout becomes assertable the way the x86
one now is. Until then a red would assert a feature.

## (ai), parked 2026-09-21: the comparer misreads a prefixed unknown

**Found by (aa)+(ac) and parked, not fixed, under the queue rule.**
`compare_operands.py:208` tests `om == '???'` to reach `undecoded`, but
`dump_starts` appends the decoded LOCK flag, so an unknown instruction
with a `LOCK` prefix prints `???.LOCK` and falls through to
`mnemonic` instead.

**450 rows** across the corpus — ACPI 161, usbxhci 111, storport 94,
HDAudBus 33, pci 31, HP serial 10, i8042prt 6, disk 2, nmap 1, ReactOS
serial 1. Before the fix they printed `NOP.LOCK` and were `mnemonic`
legitimately; now they are unknowns wearing a suffix.

**It breaks no pre-registered invariant** — conservation holds and the
score is unchanged either way — so it does not make (aa)+(ac) *wrong*,
only the classification *incomplete*, which is exactly the case the
queue rule parks. The repair is one predicate (`om.startswith('???')`)
and is **defect-revealing, not concealing**: it moves 450 rows from
`mnemonic` into `undecoded`, making the residual `mnemonic` class
smaller and more honest.

## A standing note, from (ad): when a corpus witness is itself a symptom

(ad)'s single corpus `INVALID` sits inside **(r2)'s desync run** and is
predicted to reach **0** when (r2) lands. **Any fix whose corpus
witness is a symptom of another open defect owes this note**, because
without it a vanished count reads as proof the fix worked, and the red
is the only durable instrument.

## (ae), minted 2026-09-20: the ORACLE is confidently wrong over `0F 18`-`0F 1F`

**The first case in the arc of the oracle being wrong rather than
silent.** Ghidra 12.1.2 names **every one** of the 96 blob cells in
`0F 18`–`0F 1F` `NOP`. Swept over the **full ModRM byte** — 4 prefixes
× 8 opcodes × 256 = **8,192 cells**,
`docs/evidence/x64-nop-range-full-modrm-2026-09-20.log` — objdump names
**2,276 of them**: `PREFETCHNTA`/`T0`/`T1`/`T2`, `PREFETCHIT0` and
`PREFETCHIT1`, the whole MPX family (`BNDLDX`, `BNDSTX`, `BNDMOV`,
`BNDCU`, `BNDCL`, `BNDCN`, `BNDMK`), `CLDEMOTE`, `RDSSPD`, `ENDBR32`
and `ENDBR64`.

**It is lettered so that every past use of "the oracle says NOP" in
this range is findable.** No assertion may rest on those cells: where
the oracle and the screen differ the row is a finding, and the
exemption in (aa)/(ac) is decided by **the screen, per full
(prefix, opcode, ModRM) byte**, never by the oracle.

**Why (ae) has no red:** the defect is in an instrument we do not own,
and the only assertion available is on a fix that is not written. The
same treatment as (q). **Minting condition:** the exemption predicate
exists in code, at which point a red asserts that it consults the
screen's per-cell verdict and not the oracle's opcode-level one.

**The granularity lesson, with its REASON and not only its fact.**
Probe granularity rose three times in this arc — opcode, opcode+mod,
then prefix+opcode+mod — each rise one notch behind a counterexample.
The full-ModRM sweep ends that, and the reason is why it is permanent
rather than a one-off:

`PREFETCHIT0` is `0F 18 /7` and `PREFETCHIT1` is `0F 18 /6`, and **the
only addressing either accepts is RIP-relative**. In 64-bit mode that
is `mod=00, rm=101` — one ModRM byte per instruction and no other.
`3d` is `mod=00 reg=111 rm=101`; `35` is `mod=00 reg=110 rm=101`.
`ENDBR32`/`ENDBR64` are `fb`/`fa`, likewise single bytes.

**A mod-class predicate cannot express a single ModRM byte**, and an
instruction whose encoding admits exactly one is not a corner case —
it is what happens whenever an opcode's operand form is fixed by the
architecture. So the sweep is over the full byte from here on, and the
exemption predicate reads the full byte.

## The control set has degraded, and the remaining one is named

`nmap_service.exe` carries 71 rows of the (ac) class, three of them
`ENDBR32`. **A control that contains the thing being fixed is an input
for that fix, not a control for it.**

**`beep.sys` is the only remaining true control for this class**: zero
(aa) rows, zero (ac) rows, zero exempt rows. One control is a control
until it isn't.

**What a second would take:** a binary that (1) is 32-bit PE, so it
exercises the same loader path, (2) contains no two-byte opcode in the
219-opcode NOP class, which `scripts/denominators.py` can check before
adoption, and (3) comes from a different build chain than beep.sys
(ReactOS), so the pair is not one toolchain twice. Until then, a
"controls unchanged" claim over this class rests on **one** input and
must say so.

## The refusal contract, stated once

Four tests assert that a refused encoding has length 1: `06`, `82`,
`60`/`61` and `8F /1`. **Neither instrument attests that length** —
objdump prints `(bad)` over 1 or 4 bytes, the oracle prints nothing —
so it is **this decoder's refusal policy**, registered once by
`x64_RED_n_invalid_walk_continues`:

> An encoding the decoder refuses has **length 1** and
> `x86_decode_range` **continues** at the next byte. The length is a
> resynchronisation choice, not a decode; a longer skip would drop
> bytes a later start may need, and a break would drop the rest of the
> section.

Four tests agreeing with each other is not attestation. The sweep
scores them in their own bucket for exactly that reason.

## Open, deferred, each with the condition that mints it

**(q) VEX / EVEX / REX2 unmodelled.** Measured zero on two
instruments: 0 occurrences by bytes over 576,115 objdump instructions
and 512,000 Ghidra starts, 16 of 16 inputs.
**Minting condition:** the first corpus input containing a VEX, EVEX or
REX2 encoding. Until then a red would have no number to move
(twenty-second rule), and the zero is recorded rather than the finding
closed, because the gap is real and the corpus is what is narrow.

**(t) the two-byte map has no INVALID.** Both instruments give the same
22 two-byte opcodes as invalid; the arm has no way to say so. **(t) now
has a red** — see the table above. Its first double-attested witness is
`0F 0D C0`, the register form of PREFETCH, which is Ghidra NONE and
objdump `(bad)` while its memory forms are 3 and 7. The rest of (t)
still waits on the generator run that produces the refusal list, and is
banked separately from (s) so it does not leave with it.

*(ab) was deferred here and is now minted; see the table above. The
deferral said its only measurable instance was `0F 78`, which was true
of the **length** half only. The identity half is 1,091 exposures, and
the red is an inequality between `0F AE C0` (invalid in both
instruments) and `F3 0F AE C0` (RDFSBASE, 4 bytes in both), so it needs
no instruction modelled and (aa) cannot close it.*

## (ac), minted 2026-09-20: the explicitly-cased half of the NOP class

219 of 256 two-byte opcodes render as `X86_INS_NOP`. **59 reach the
default arm — that is (aa). The other 160 are assigned NOP at 17
explicit `case` sites — that is (ac), and (aa) cannot close any of
them.** The split is the reason the two are separate letters rather
than one: a fix to the default arm leaves 160 opcodes rendering real
instructions as no-ops, and the eight reds above would stay red through
it. (aa)'s pre-registration must predict exactly that.

The eight reds were already in the suite as *passing* tests. Each named
a real instruction in its comment and then asserted it was a no-op.
They were written because someone hit those instructions, so they are
evidence of which opcodes matter, and each now carries its SDM mnemonic
as the pre-registered target.

## Not a defect letter, but owed and easy to lose
- ~~**Bank the SDM** (owner, 2026-09-23). Two instruction families, the
  system family and the SSE family, were fixed from the manual's
  structure with no copy on disk. Every other oracle in this apparatus is
  pinned: Ghidra by snap revision, xnu by tag, the corpus by sha256. Owed:
  download the volumes, hash them, record the table numbers each family
  was drawn from (Vol. 2 Appendix A, Tables A-3/A-4/A-5 for SSE; the
  system-instruction chapter for the system family), and cite them as the
  Ghidra snap is cited. Not blocking: the objdump cross-check covers
  1.26M SSE hits and every system-family row.~~ **Resolved 2026-09-23**
  (`sdm-banking-2026-09-23.md`): 325462-092, sha256 `16a93361…`, held
  outside every repo. Pseudo-op class 36/36 identical, (bb) exceptions
  10/10 confirmed; the SSE maps omit 7 legacy XMM encodings, `(be)`; Table
  2-3 found 3 misnamed system encodings, `(bd)`.
- **512,213 is withdrawn.** It was summed from Ghidra per-instruction
  files that lived in `$(BUILDDIR)` and a clean destroyed. No
  difference may be taken against it. The reproducible pair is
  576,115 and 512,000, printed together by
  `tools/translator/scripts/denominators.py`.
- **`0F 21`, `0F 22`, `0F 23` have zero corpus witnesses** (`0F 20` has
  218). Fixture v13 gives them one each, but those three rows sit
  behind the fixture's desync region and the flow-following oracle
  never reaches them, so they are **screen-only witnesses and the
  four-opcode claim is not double-attested**. The fixture is not
  re-edited for it now; when it next opens for (s) the rows move ahead
  of the desync region and become double-attested for free.

## The NOP class, whole

| | opcodes | corpus occurrences |
|---|---|---|
| (aa) the `default:` arm | **59** | **22** |
| (ac) the 17 explicit `case` sites | **160** | **22,012** |
| **total rendering as NOP** | **219 of 256** | **22,034 of 48,244** |

Computed as a set difference, not by eye. **Forty-six per cent of every
two-byte instruction in the corpus is currently reported as a no-op**,
and (aa) moves 22 of them. Both numbers, always (rule 29).

## Closed, for the boundary

**Rebuilt 2026-09-23 from the gate logs, not from memory** (owner ruling).
Each closure is listed with the names its XPASS gate fired on, read from
the `XPASS` lines of the cited log. The previous list stopped at (a) and
duplicated (d)/(d-k). Where no log survives, the closure is listed as
**closed, no log**, and its only record is the `FIXED <date>` comment
written into the suite's `xfail_names[]` when the name was retired.

**With a banked gate log** (48 letters, 84 names, counted from the rows 2026-12-05 after (f); 47 and 83 earlier that day, 43 and 78 on 2026-10-18; before (d') this line said 38 and 73, which no count of the rows gave: the rows give 42 and 77. Logs in `docs/evidence/`; (d')'s is in the private repo's):

| closed | letter(s) | gate log | names on its XPASS lines |
|---|---|---|---|
| 2026-09-18 | (b) | `fix-b-imm64-xpass-gate-2026-09-18.log` | 1 |
| 2026-09-18 | (c), (h), (i) | `fix-c-rexb-xpass-gate-2026-09-18.log` | 3 (REX.B base; REX.X SIB index ×2) |
| 2026-09-18 | (d), (k) | `fix-dk-xpass-gate-2026-09-18.log` | 2 |
| 2026-09-18 | (e) | `fix-e-xpass-gate-2026-09-18.log` | 6 |
| 2026-09-18 | (m) | `fix-m-xpass-gate-2026-09-18.log` | 1 |
| 2026-09-19 | (n), (w) | `fix-n-xpass-gate-2026-09-19.log` | 10 |
| 2026-09-19 | (x) | `fix-x-xpass-gate-2026-09-19.log` | 3 |
| 2026-09-20 | (a) | `fix-a-xpass-gate-2026-09-20.log` | 2 (decoder + IAT resolver) |
| 2026-09-20 | (ad) | `fix-ad-xpass-gate-2026-09-20.log` | 1 |
| 2026-09-20 | (o), (z) | `fix-o-xpass-gate-2026-09-20.log` | 2 |
| 2026-09-21 | (aa), (ac) | `fix-aa-ac-xpass-gate-2026-09-21.log` | 10 |
| 2026-09-21 | (af) | `fix-af-xpass-gate-2026-09-21.log` | 1 |
| 2026-09-21 | (s) | `fix-s-xpass-gate-2026-09-21.log` | 7 |
| 2026-09-22 | (aj) | `stage1-xpass-gate-2026-09-22.log` | 1 |
| 2026-09-22 | (ak), (al), (am), (an) | `fix-ak-an-xpass-gate-2026-09-22.log` | 4 |
| 2026-09-22 | (ao) | `fix-ao-xpass-gate-2026-09-22.log` † | 1 |
| 2026-09-23 | (ba) | `fix-ba-xpass-gate-2026-09-23.log` † | 2 |
| 2026-09-23 | (bb) | `fix-bb-xpass-gate-2026-09-23.log` † | 1 |
| 2026-09-23 | (bc) | `stage2-xpass-gate-2026-09-23.log` † | 1 |
| 2026-09-23 | (bd) | `fix-bd-xpass-gate-2026-09-23.log` † | 2 |
| 2026-09-23 | (bf) | `fix-bf-xpass-gate-2026-09-23.log` † | 1 |
| 2026-09-23 | (bh) | `fix-bh-xpass-gate-2026-09-23.log` | 2 (the import sort, X1 and X2) |
| 2026-09-23 | (bj) | `fix-bj-xpass-gate-2026-09-23.log` | 3 (X3's values; change 1, the one-list encoding, had no red: its property and three independent checks are in `fix-bj-scaf-encoding-prereg-2026-09-23.md`) |
| 2026-09-24 | (bm) | `fix-bm-xpass-gate-2026-09-24.log` | 1 (discovery took a REL target re-offset; two-sided: entries missed on 225 drivers, fabricated on the 20 at image base 0x10000) |
| | (bm), reopened | — | **Scorecard reopened 2026-09-24 (owner).** (bm) was scored on the entries it restored and the 90,713 fabricated entries it removed, never on the entries it **created**. `(br)`: 9 kept port-fact functions are call targets decoded from non-code, and 0 of 9 existed before (bm). Until the count of (bm)'s +16,593 new entries that are non-code call targets exists, "(bm) improved discovery" is established only for what it removed. That is the first measurement next session, before any fix |
| 2026-09-24 | (bl) | `fix-bl-xpass-gate-2026-09-24.log` | 1 (the hardware criterion, created 2026-09-24; the three MDL routines → BUFFER_SETUP; 133 drivers emptied of hardware functions, all read first) |
| 2026-09-24 | (bk) | `fix-bk-xpass-gate-2026-09-24.log` | 1 (a thunk function's entry `jmp [IAT]` resolved as its import; 3,611 thunks on 764 drivers, iat_edges +thunk count on 1,322 of 1,322) |
| 2026-09-24 | (bn) | `fix-bn-xpass-gate-2026-09-24.log` | 1 (a port is recorded only for a reachable instruction; kept 553 of 932 port-fact functions, 135 of 136 drivers matching the model exactly; not sufficient: product zero-fact 94.75% against the oracle's 97.85–99.03%) |
| 2026-09-24 | (bo) | `fix-bo-xpass-gate-2026-09-24.log` | 1 (the port I/O flag from reachable code only; −826 hardware functions on exactly the 244 predicted drivers; HP 265) |
| 2026-09-24 | (bq) | `fix-bq-xpass-gate-2026-09-24.log` | 1 (the analyzer's interrupt scan reads reachable blocks only; −4 hardware on exactly the 4 predicted drivers) |
| 2026-09-25 | (bs) | `fix-bs-xpass-gate-2026-09-25.log` | 1 (`-f` names one function: the no-flag vocabulary cut to that word, byte-equal to the prediction on HDAudBus and i8042prt; three refusals; no-flag output unmoved on 1,338 of 1,338) |
| 2026-09-25 | (bt) | `fix-bt-xpass-gate-2026-09-25.log` | 1 (codegen emits the recorded accesses: 26 accessors, 62 access lines, 11 words on exactly the 10 predicted drivers; 1,328 drivers and every `-t report` unmoved. The same run failed (bs)'s test, whose parser predated one-line definitions; the reader was updated and checked against `-f` on 396 of 396 functions) |
| 2026-09-25 | (bu) | `fix-bu-corrective-xpass-gate-2026-09-25.log` | 1 (MAP-PHYS is `( phys size -- virt )`, with the dropped third argument on a 50-char line of its own. The first build failed U3 on a line past column 64 (`fix-bu-xpass-gate-2026-09-25.log`), and the red was restated. The corrective equals its text prediction on 1,338 of 1,338, with 232 moved) |
| 2026-09-25 | (bw) | `fix-bw-xpass-gate-2026-09-25.log` | 1 (`walk stopped` on its own line; every (bt) line on all 10 drivers ≤ 64; 1,338 of 1,338 equal the text prediction, 3 moved) |
| 2026-10-18 | (d') | `fix-dprime-xpass-gate-2026-10-18.log` (private) | 1 (REX.B on PUSH/POP 50+r/58+r and MOV B0+r/B8+r: `41 54` is PUSH R12, `41 B9` is MOV R9D; private TASK_UBT_X64_DECODE_XREF) |
| 2026-12-04 | (r1) (r2) (r3) | private TASK_X64_FIRST_LEAF 26a (private) | 3 (each Iz read at 2 bytes under a 16-bit operand: `66 68`, `66 A9`, `66 F7 /0`; red a5c1c87, green 0f83017. The rows were left here when the names left the suite; suite-census, not run at the time, found it on 2026-12-05) |
| 2026-12-04 | (g) | private TASK_X64_FIRST_LEAF 26b (private) | 2 (every decoder reader bounded: a read past the buffer is no instruction; 75c0449, the xfails removed in their own call. Left here likewise, found the same way) |
| 2026-12-05 | (f) | private TASK_X64_FIRST_LEAF 26c (private) | 1 (`x64_RED_byte_reg_sil_under_rex` rewritten to the rule as built: a byte register 4-7 keeps its number 4-7 and its name follows the prefix, `sil` under a REX, `dh` without; the listing has named them so since the owner's ruling of 2026-12-04. The old expectation, the number moved to 18, was retired by the owner) |

† **Banked 2026-09-23 from the session's scratch directory**, where the
gate run had written it. Each is the verbatim gate output, copied
unedited. `fix-ao-…` is a 3-line extract of the XPASS lines, not a full
run.

**Closed, no log** (12 letters). The gate output was overwritten, or
never written to a file. The record is the retirement comment in
`xfail_names[]` plus the outcome doc, which states the observed gate
by name:

| closed | letter(s) | retirement comment | outcome doc |
|---|---|---|---|
| 2026-09-22 | (ap) | `test_semantic.c` | `fix-abi-call-stop-prereg-*` |
| 2026-09-22 | (aq), (ar) | `test_semantic.c` | `fix-release-kill-provenance-prereg-*` |
| 2026-09-22 | (as) | `test_semantic.c` | `fix-setcc-*` |
| 2026-09-22 | (at) | `test_semantic.c` | `fix-sbb-adc-rol-ror-*` |
| 2026-09-22 | (au) | `test_x86_decoder.c` | `fix-system-family-identity-prereg-*` |
| 2026-09-22 | (av) | `test_x86_decoder.c` | `fix-crdr-operands-prereg-*` |
| 2026-09-22 | (aw) | `test_semantic.c` | `fix-movcr-operand-prereg-*` |
| 2026-09-22 | (ax) | `test_semantic.c` | `fix-none-route-prereg-*` |
| 2026-09-23 | (ay), (p) | `test_semantic.c`, `test_x86_decoder.c` | `fix-p-movsxd-imul-prereg-*` |
| 2026-09-23 | (bg) | `test_x86_decoder.c` | `fix-bg-np-spec-read-prereg-*` |

**Closed without a red** (a comparer defect; its red was a banked control
pair): (ai), 2026-09-23, controls in the translator's
`measure/comparer-controls/`.

**Total closed: 61 letters** (48 + 12 + (ai)), counted from the rows above. The lesson from the "no log" rows is the
fourth lineage rule's corollary again: *keep every gate log.* Six of this
week's logs survived only because the scratch directory had not been
cleared.

**(ai), closed 2026-09-23** (`fix-ai-comparer-lock-suffix-prereg-2026-09-23.md`):
the comparer routes `???.LOCK` as the unknown it is. The published `mnemonic`
class fell 534 → 84, `undecoded` rose by exactly 450, and nothing else moved.

**(bg), closed 2026-09-23, is the first defect class in this project
bounded entirely by the specification.** objdump and our decoder agreed on
all 228 cells (STAC, XGETBV, XSETBV, VMFUNC and GETSEC named under a prefix
the SDM marks `NP`), so no differential could ever have found them. They
were found by reading SDM 325462-092's NP/NFx column over every named row
(`fix-bg-np-spec-read-prereg-2026-09-23.md`). That is the return on banking
the manual.

> **Vocabulary hash, 2026-09-24:** frozen at `b48923e8…` until 2026-09-24; superseded by `cd4278db…` (`(bl)`, `fix-bl-buffer-setup-prereg-2026-09-24.md`: three MDL routines DMA → BUFFER_SETUP). Every figure and citation above that names `b48923e8…` was measured against that table, and is left as written.
