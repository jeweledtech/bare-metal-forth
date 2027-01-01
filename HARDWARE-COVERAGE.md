# ForthOS Hardware Coverage

This document tracks ForthOS coverage of physical hardware,
organized by the six hardware domains every operating system
must ultimately reach: system, processing, memory, storage,
networking, and human interface.

ForthOS covers hardware with vocabularies, not driver stacks.
Each vocabulary is a set of Forth words that address device
registers directly. There is no HAL barrier, no device model,
and no VFS. The binding layer (HAL-VECTOR, BIND) only chooses
which word runs; nothing stands between that word and the
silicon it touches. Omissions of intermediate layers found in other
operating systems are deliberate and recorded in the
Non-Goals section below.

Corrected against the repo 2026-09-29 (was last touched 2026-07-14, and
had gone stale enough to misbrief a design pass): PCI enumeration, the
NIC vocabularies, and xHCI USB HID are shipped, not planned.

Status legend:

- **COVERED** — vocabulary exists, tested, HP bare-metal validated
- **PARTIAL** — vocabulary exists; scope or validation incomplete
- **PLANNED** — on the roadmap, dependency order noted
- **EXCLUDED** — deliberate non-goal (see Non-Goals)

---

## 1. System

| Capability | Status | Notes |
|---|---|---|
| BIOS boot / bare-metal load | COVERED | Boots directly from firmware; no host OS |
| ACPI (shutdown, AML parsing) | PARTIAL | SHUTDOWN word complete on QEMU (SCI_EN handshake, `_S5_` package); HP bench validation pending |
| PCI enumeration | COVERED | `pci-enum.fth` (embedded) + `pci-bar.fth` + `pci-ids.fth` (embedded: the card table, names and drivers by vendor:device, read by the boot card report and FIRSTBOOT); class search HP bare-metal validated (HDA-1/2/3, 2026-09) |
| Power management beyond S5 | PLANNED | After PCI |

## 2. Processing

| Capability | Status | Notes |
|---|---|---|
| CPU bring-up (x86) | COVERED | NASM kernel, direct instruction-set targeting |
| Interrupt handling | PARTIAL | Sufficient for keyboard and timer operation; APIC-depth work not yet scoped |
| Timers | PARTIAL | Operational for current workloads (`pit-timer.fth`) |
| ARM64 target | PARTIAL | Metacompiler Phase C in progress; QEMU virt machine, exception vector stub in place |
| SMP / multicore | EXCLUDED | See Non-Goals |

## 3. Memory

| Capability | Status | Notes |
|---|---|---|
| Physical memory access | COVERED | Direct address read/write is a core system capability |
| Block storage buffers | COVERED | Forth block model (1024-byte blocks) |
| MMU / paging / virtual memory | EXCLUDED | See Non-Goals |

## 4. Storage

| Capability | Status | Notes |
|---|---|---|
| AHCI (SATA controller) | COVERED | Direct controller programming (`ahci.fth`) |
| NTFS read | COVERED | Full MFT walker (`ntfs.fth`); validated against 1.2M-record fragmented MFT on reference hardware |
| FAT32 read | COVERED | Reads EFI System Partition (`fat32.fth`); LFN display polish pending |
| ATAPI CD/DVD (SATA) | PARTIAL | `cd-atapi.fth`, `atapi-ahci.fth`, and `cd-files.fth` for the files of a disc; present, iron-validation scope open |
| File browser / editor over real filesystems | COVERED | HP bare-metal validated |
| NVMe | PLANNED | After PCI enumeration; required for NVMe-only modern laptops |
| USB mass storage | PLANNED | After USB core (see Human Interface) |

## 5. Networking

| Capability | Status | Notes |
|---|---|---|
| UDP console (development) | COVERED | Network console on reference platform |
| NIC vocabulary | COVERED | `rtl8168.fth` (HP bare-metal validated — carries the net console; receives: a 16-descriptor ring given to the card before receive is enabled, its side of `NET-RECV`, and a MAC loopback self-test, `RTL8168-LOOPTEST`, passed on the HP on both boot paths), `rtl8139.fth`, `ne2000.fth` (QEMU), `ne2k-recv.fth` (the NE2000's side of the receive contract, `NET-RECV`) |
| Protocol words (ARP/IP/UDP as vocabulary) | PARTIAL | `UDP-SEND` exists (`rtl8168.fth`; fixed addressing, the net console's TX path), `NET-SEND-BLOCKS` sends blocks as raw 88B5 frames (`net-dict.fth`), and the HAL's `NET-SEND` sends one frame (docs/TASK_HAL_NET_SEND.md). No receive/ARP resolution as vocabulary yet |
| DHCP | PLANNED | Missing. Addressing is fixed today; no lease client |
| 802.11 / WPA2 | PLANNED | Missing entirely. Three of four reference machines are Wi-Fi-only; needs an 802.11 MAC vocabulary, WPA2, and a vendor firmware blob (a licensing question, not only an engineering one) |
| Full socket stack | EXCLUDED | See Non-Goals |

## 6. Human Interface

| Capability | Status | Notes |
|---|---|---|
| PS/2 keyboard (i8042) | COVERED | HP bare-metal validated (`ps2-keyboard.fth`) |
| PS/2 mouse (i8042 aux) | PARTIAL | `ps2-mouse.fth`; present, iron-validation scope open |
| PS/2 mouse wheel | PARTIAL | `ps2-wheel.fth` (`PS2-WHEEL`); QEMU-proven, not yet seen on iron |
| Mouse pointer on a graphics page | QEMU | `pointer.fth` (`POINTER`): arrow, clicks, held button, wheel, over `PS2-MOUSE` and `PS2-WHEEL` |
| VGA text and graphics | COVERED | Editor, file browser, forms render on real hardware (`vga-graphics.fth`; richer `graphics.fth`/`video.fth` are paid tier-3 vocabs) |
| Pixel graphics on the framebuffer | PARTIAL | `gfx.fth`: the binding layer's pixel contract (`GFX-W`, `GFX-H`, `GFX-PIXEL`, `GFX-CLEAR`, `GFX-PRESENT`, `GFX-PRESENT-RECT`) and its backend `GFX-FB`, a clipped 32-bpp back-buffer in RAM copied out to `FB-ADDR`, clear of the console's panel (`GFX-FB-BIND`). The backend keeps a dirty box: `GFX-PRESENT` copies only what was drawn since the last one and never reads the framebuffer (`GFB-DIRTY` reads the box). QEMU-proven on a BIOS `vbe` boot (suite HAL-GFX) and on a UEFI boot, where the kernel reports the firmware's framebuffer in `FB-ADDR` (`VBE-STATUS` 5) and the console's panel lies at 0 0: a program hides it with `0 FB-CON-SHOW` while it draws and shows it again after (suites HAL-GFX-UEFI and GFX-CON under OVMF). Run on the HP on a BIOS `vbe` boot; not yet on its UEFI boot |
| Drawing words on the pixel contract | PARTIAL | `vector.fth`, vocabulary `VECTOR`: `COLOR!`, `PLOT`, `LINE` (every octant), `HLINE`, `VLINE`, `RECT`, `FILL-RECT`, `CIRCLE`, `POLYLINE` over point lists (`PT@`, `PT-NEXT`), a pen (`MOVE-TO`, `LINE-TO`, `CLOSE-PATH`), and `SGN`. `LINE` walks only the steps on the surface (outcodes for the quick answers, then the first and last visible step, so a clipped line keeps its pixels). Shapes stored count first (`DRAW-SHAPE`, `DRAW-CLOSED`), a display list of 32 words (`SHAPE:` ... `;SHAPE`, `REDRAW`, `CLEAR-SHAPES`), and frames (`FRAME`, `FRAMES-N`, `FRAMES`, which ends on a waiting key and leaves it). `PRESENT-TIMES` gives the ticks of n frames with a full and with a dirty present; `TEST-PATTERN` draws a picture to check a screen by. Every pixel goes through `GFX-PIXEL`, which clips it. QEMU-proven on a BIOS `vbe` boot (suite VECTOR, pixels read back from the back-buffer); not yet run on the HP |
| Filled shapes with smooth edges | PARTIAL | `fill-path.fth`, vocabulary `FILL-PATH`: a path of lines and curves (`P-MOVE`, `P-LINE`, `P-CURVE`, `P-QUAD`, `P-CLOSE`), filled (`P-FILL`) or drawn as a line of any width with corners, ends and dashes (`P-STROKE`), into a picture in memory, solid or see-through, inside a box or a map. Drawn by the processor, on no graphics chip. Run on the HP on 2026-12-31, on a UEFI and a BIOS `vbe` boot. |
| Framebuffer mapped write-combining | COVERED | Kernel words (`fbwc.fth`, vocabulary `FBWC`, names the tables' entries): `FB-WC` turns paging on with a map in which every address is itself (4 MB pages, the first 4 MB a 4 KB table) and gives the framebuffer's pages the write-combining type through PAT entry 1; `FB-WC-OFF` undoes only what it set: CR4's PSE bit and PAT entry 1, with CR0 and CR3 as found. The MTRRs are read, never written. It refuses, by name and with nothing changed: no 32-bpp framebuffer, no PAT or no 4 MB pages, paging already on, PAE or long mode set, an MTRR range under 4 MB. Turned on at boot by `FB-WC-BOOT`, the boot stream's last word, on a 32-bpp framebuffer, unless the boot's command line (GRUB's multiboot2 line, memdisk's) carries the word `nowc`. `GFX-FB-BIND` turns it on when it is off, unless `nowc`. QEMU: suite `FB-WC-BOOT` (UEFI and BIOS `vbe`, the pixel suites after it with it on from boot), suite `GFX-BIND-WC` (the bind, with `nowc` and without); `HAL-FB-WC`, `FB-WC-END` (UEFI and BIOS `vbe` with `nowc`, the pixel suites run between them with it on) and `FB-WC-NOFB` (`make test-forth-gfx`); QEMU does not model the gain. Timed on the HP 2026-12-17, 1366 by 768 at 32 bpp, on the UEFI boot and on the BIOS `vbe` boot: 100 full presents take 4074 ticks of 1/100 s without it and 8 with it on; `FB-WC-OFF` put CR0, CR3, CR4 and the PAT back as found on both, and the MTRRs read the same before and after. On at boot, run on the HP 2026-12-18 on the UEFI boot and the BIOS `vbe` boot: on at boot on both, CR0, CR3, CR4 and the PAT set and put back as expected; the console's SCROLL 100 takes 11 (UEFI) and 14 (BIOS `vbe`) ticks against 253 and 252 without it, 100 full presents 8 against 4075; the pixel suites pass with it on; the translated sort's UEFI run times 2 2 10 ticks against 11 11 19 without it |
| Serial console (16550 UART) | COVERED | Kernel COM1 console + `serial-16550.fth`; every QEMU test drives it |
| USB core + USB HID | PARTIAL | xHCI vocabulary + HID keyboard (`HID-POLL`, `xhci.fth`), and a list of what is on the ports (`usb-ports.fth`); QEMU-proven and exercised on the HP through the xHCI iron cards. HID-on-iron validation scope not yet closed |
| Audio | PARTIAL | `audio.fth` (PC-speaker words + AC97/HDA constants); no HDA controller driven yet. Low priority |

---

## Dependency-ordered gap list

PCI enumeration, the NIC vocabularies, and USB core + HID are done
(the 2026-07 version of this chain listed all three as open — that was
the stale brief). The remaining gaps:

1. **NVMe** — storage on NVMe-only machines (the Dell, and the newer
   ASUS behind Intel VMD). Depends on PCI (met).
2. **USB mass storage** — on the xHCI core (met).
3. **DHCP** — a lease client over the existing UDP TX path.
4. **802.11 / WPA2** — the largest gap; three of four reference
   machines are Wi-Fi-only. Blocked on a firmware-blob licensing
   question as much as on code.

Everything else in this document is either covered or excluded
by design.

## Non-Goals

The following appear in conventional kernel architectures and
are deliberately absent from ForthOS. They are policies about
how software is permitted to reach hardware, not facts about
the hardware itself.

- **HAL / device model / driver framework.** Vocabularies
  address registers directly. There is no registration layer.
- **Virtual File System.** Filesystem vocabularies (NTFS,
  FAT32) expose their own words. There is no unifying
  abstraction above them.
- **MMU-based virtual memory.** ForthOS runs against physical
  addresses. Memory safety is discipline (assertions, loud
  failures), not translation hardware.
- **Scheduler / preemptive multitasking / SMP.** One machine,
  one dictionary, one thread of control.
- **Socket abstraction.** Network words will talk to the NIC
  and to packets, not to a sockets API.

These exclusions are the product. A capability listed as
EXCLUDED is not missing; it is the layer ForthOS demonstrates
you do not need.
