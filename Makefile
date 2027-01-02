# Bare-Metal Forth Makefile
# The Ship Builder's System

# nasm is pinned: the committed kernel hashes are nasm 2.16.01's (3.01
# builds a different kernel.bin).  NASM names the binary, from the command
# line (make NASM=/path/to/nasm) or the environment; it is exported so the
# Python tools and tests that assemble use the same one.  Any other version
# is refused before anything builds (clean and help excepted).
NASM ?= nasm
export NASM
NASM_PIN := 2.16.01
ifneq ($(filter-out clean help,$(MAKECMDGOALS))$(if $(MAKECMDGOALS),,all),)
NASM_GOT := $(word 3,$(shell $(NASM) -v 2>/dev/null))
ifneq ($(NASM_GOT),$(NASM_PIN))
$(info nasm: '$(NASM)' is $(if $(NASM_GOT),version $(NASM_GOT),not runnable); this build needs $(NASM_PIN).)
$(info nasm: install 2.16.01 beside your system nasm, then point NASM at it:)
$(info nasm:   curl -LO https://www.nasm.us/pub/nasm/releasebuilds/2.16.01/nasm-2.16.01.tar.xz)
$(info nasm:   tar xf nasm-2.16.01.tar.xz && cd nasm-2.16.01)
$(info nasm:   ./configure --prefix=$$HOME/.local/opt/nasm-2.16.01 && make && make install)
$(info nasm:   make NASM=$$HOME/.local/opt/nasm-2.16.01/bin/nasm ...   (or export NASM=...))
$(error nasm $(NASM_PIN) required)
endif
endif
QEMU = qemu-system-i386
QEMU64 = qemu-system-x86_64

# Directories
SRC_BOOT = src/boot
SRC_KERNEL = src/kernel
BUILD = build

# Files
BOOTLOADER = $(BUILD)/boot.bin
VBR = $(BUILD)/vbr.bin
KERNEL = $(BUILD)/kernel.bin
IMAGE = $(BUILD)/bmforth.img
BLOCKS = $(BUILD)/blocks.img
COMBINED = $(BUILD)/combined.img
COMBINED_IDE = $(BUILD)/combined-ide.img
NTFS_TEST = test-data/ntfs-test.img
IMAGE_FREE = $(BUILD)/bmforth-free.img

# Auto-detect build tier: full (paid vocabs present) or free (public only)
ifneq ($(wildcard forth/dict/ahci.fth),)
  BUILD_TIER = full
  ACTIVE_IMAGE = $(IMAGE)
else
  BUILD_TIER = free
  ACTIVE_IMAGE = $(IMAGE_FREE)
endif
# A target that needs the private vocabularies builds no image in the free
# tier: its run-mode guard skips (public mode) or fails (private mode)
# before one is needed (private TASK_PUBLIC_CLONE_SUITE).
FULL_ONLY = $(if $(filter full,$(BUILD_TIER)),$(1))

# Default target — builds whichever tier the working tree supports
all: $(ACTIVE_IMAGE)

# Create build directory
$(BUILD):
	mkdir -p $(BUILD)

# Assemble bootloader
$(BOOTLOADER): $(SRC_BOOT)/boot.asm | $(BUILD)
	$(NASM) -f bin -o $@ $<

# Assemble VBR chainload variant (sibling of boot.bin, never replaces it)
$(VBR): $(SRC_BOOT)/vbr.asm | $(BUILD)
	$(NASM) -f bin -o $@ $<

# Embedded vocabularies (evaluated at boot, no block storage needed)
# The demo apps (hello, notepad, file browser) are block-loaded, not
# embedded (TASK_KERNEL_PAD_MOVE): S" NOTEPAD" LOAD-VOCAB etc. first.
EMBED_VOCABS = forth/dict/hardware.fth forth/dict/hal.fth forth/dict/port-mapper.fth forth/dict/echoport.fth forth/dict/pci-enum.fth forth/dict/pci-ids.fth forth/dict/catalog-resolver.fth forth/dict/ahci.fth forth/dict/rtl8168.fth forth/dict/ntfs.fth forth/dict/auto-detect.fth forth/dict/ui-core.fth forth/dict/ui-parser.fth forth/dict/ui-events.fth forth/dict/gui-harvest.fth forth/dict/ps2-keyboard.fth forth/dict/file-editor-core.fth forth/dict/file-editor-disk.fth forth/dict/wc-boot.fth
EMBEDDED = $(BUILD)/embedded.bin

# Free-tier vocabularies (public-tracked only, no paid/gitignored content)
# Excludes: file-editor-disk (NTFS/AHCI), file-stream (NTFS/AHCI/RTL8168),
#   file-browser (NTFS). NOTEPAD works RAM-only via file-editor-core vectors.
EMBED_VOCABS_FREE = forth/dict/hardware.fth forth/dict/hal.fth forth/dict/port-mapper.fth forth/dict/echoport.fth \
    forth/dict/pci-enum.fth forth/dict/pci-ids.fth forth/dict/catalog-resolver.fth forth/dict/ps2-keyboard.fth \
    forth/dict/ui-core.fth forth/dict/ui-parser.fth forth/dict/ui-events.fth \
    forth/dict/gui-harvest.fth forth/dict/file-editor-core.fth forth/dict/notepad-form.fth \
    forth/dict/notepad.fth forth/dict/hello-form.fth forth/dict/hello-app.fth \
    forth/dict/settings-form.fth forth/dict/settings.fth \
    forth/dict/file-browser-form.fth forth/dict/wc-boot.fth

EMBEDDED_FREE = $(BUILD)/embedded-free.bin
# The free tier builds the usual names (kernel.bin, bmforth.img,
# combined.img) from the free set: a public clone has no private file to
# embed (private TASK_PUBLIC_CLONE_SUITE, Q1). kernel.bin then equals
# kernel-free.bin (test-public-clone P3).
ifeq ($(BUILD_TIER),free)
  EMBED_VOCABS := $(EMBED_VOCABS_FREE)
endif
KERNEL_FREE = $(BUILD)/kernel-free.bin

# For tools/evidence-snapshot.sh: make expands its own variable
# (continuations and all), so no external parser exists to drift.
.PHONY: print-embed-vocabs test-port-inventory test-kill-traps FORCE
FORCE:
print-embed-vocabs:
	@echo $(EMBED_VOCABS)

# The list itself is a prerequisite: removing a file from EMBED_VOCABS
# changes no remaining file's timestamp, so without this stamp the old
# stream (and kernel) silently stayed. Rewritten only when the list changes.
$(BUILD)/embed-vocabs.list: FORCE | $(BUILD)
	@echo "$(EMBED_VOCABS)" | cmp -s - $@ || echo "$(EMBED_VOCABS)" > $@

$(EMBEDDED): $(EMBED_VOCABS) tools/embed-vocabs.py tools/lzss.py $(BUILD)/embed-vocabs.list | $(BUILD)
	python3 tools/embed-vocabs.py --card forth/dict/rtl8168.fth=10EC:8168 $@ $(EMBED_VOCABS)

# Assemble kernel (depends on embedded vocab binary)
$(KERNEL): $(SRC_KERNEL)/forth.asm $(EMBEDDED) tools/pad_report.py | $(BUILD)
	$(NASM) -f bin -o $@ $<
	@python3 tools/pad_report.py $< $(BUILD)/pad-report.d

# Create disk image
# Bootloader at sector 0, kernel starting at sector 1
$(IMAGE): $(BOOTLOADER) $(KERNEL) tools/boot_gate.py
	@echo "Creating disk image..."
	cat $(BOOTLOADER) $(KERNEL) > $@
	@# Pad to 1.44MB floppy size (optional, helps with some emulators)
	@# truncate -s 1474560 $@
	@echo "Disk image created: $@"
	@echo "  Bootloader: $$(stat -c%s $(BOOTLOADER)) bytes"
	@echo "  Kernel: $$(stat -c%s $(KERNEL)) bytes"
	@echo "  Total: $$(stat -c%s $@) bytes"
	@# Boot-log gate (TASK_INTERPRETER_CORRECTNESS): an undefined word in the
	@# embedded boot stream fails the build; the image is removed, not kept.
	@python3 tools/boot_gate.py $@ || { rm -f $@; exit 1; }

# --- Free-tier build (public vocabularies only) ---

$(BUILD)/embed-vocabs-free.list: FORCE | $(BUILD)
	@echo "$(EMBED_VOCABS_FREE)" | cmp -s - $@ || echo "$(EMBED_VOCABS_FREE)" > $@

$(EMBEDDED_FREE): $(EMBED_VOCABS_FREE) tools/embed-vocabs.py tools/lzss.py $(BUILD)/embed-vocabs-free.list | $(BUILD)
	python3 tools/embed-vocabs.py $@ $(EMBED_VOCABS_FREE)

$(KERNEL_FREE): $(SRC_KERNEL)/forth.asm $(EMBEDDED_FREE) | $(BUILD)
	$(NASM) -f bin -dEMBED_FILE='"build/embedded-free.bin"' -o $@ $<

$(IMAGE_FREE): $(BOOTLOADER) $(KERNEL_FREE) tools/boot_gate.py
	@echo "Creating free-tier disk image..."
	cat $(BOOTLOADER) $(KERNEL_FREE) > $@
	@echo "Free-tier image: $@ ($$(stat -c%s $@) bytes)"
	@python3 tools/boot_gate.py $@ || { rm -f $@; exit 1; }

free: $(IMAGE_FREE)

# --- Card test images (test recipes only; the product is $(IMAGE)) ---
# The product compiles rtl8168.fth, and auto-detect.fth's lines that use
# it, only when the PCI scan finds 10EC:8168 (pci-enum.fth's
# EMBED-IF-CARD); QEMU has no such card and cannot be given its ID.
# bmforth-card.img: every guard on 10EC:8168 tests for 1234:1111, the
# VGA every QEMU machine here has, so it boots as a machine with the
# card. bmforth-unguarded.img: no guard at all, the text compiled as
# before the guards: the card image's dictionary must equal its own.
IMAGE_CARD = $(BUILD)/bmforth-card.img
IMAGE_UNGUARDED = $(BUILD)/bmforth-unguarded.img
CARD_TEST_IDS = 10EC:8168=1234:1111

$(BUILD)/embedded-card.bin: $(EMBED_VOCABS) tools/embed-vocabs.py tools/lzss.py $(BUILD)/embed-vocabs.list | $(BUILD)
	python3 tools/embed-vocabs.py --card forth/dict/rtl8168.fth=10EC:8168 --card-as $(CARD_TEST_IDS) $@ $(EMBED_VOCABS)

$(BUILD)/embedded-unguarded.bin: $(EMBED_VOCABS) tools/embed-vocabs.py tools/lzss.py $(BUILD)/embed-vocabs.list | $(BUILD)
	python3 tools/embed-vocabs.py --unguard $@ $(EMBED_VOCABS)

$(BUILD)/kernel-card.bin $(BUILD)/kernel-unguarded.bin: $(BUILD)/kernel-%.bin: $(SRC_KERNEL)/forth.asm $(BUILD)/embedded-%.bin | $(BUILD)
	$(NASM) -f bin -dEMBED_FILE='"build/embedded-$*.bin"' -o $@ $<

$(IMAGE_CARD) $(IMAGE_UNGUARDED): $(BUILD)/bmforth-%.img: $(BOOTLOADER) $(BUILD)/kernel-%.bin tools/boot_gate.py
	cat $(BOOTLOADER) $(BUILD)/kernel-$*.bin > $@
	@python3 tools/boot_gate.py $@ || { rm -f $@; exit 1; }

card-images: $(IMAGE_CARD) $(IMAGE_UNGUARDED)

run-free: $(IMAGE_FREE)
	$(QEMU) -drive file=$(IMAGE_FREE),format=raw,if=floppy -nographic

# --- Sync check (every private file's copy here vs the private repo) ---
# Compares, against the private repo:
#   - forth/dict/<v>.fth for each v in PAID_VOCABS (when present locally);
#   - every tests/*.py the private repo tracks, when present locally
#     (DIVERGED). A script tracked here too is public-owned: reported as
#     SHARED and not compared;
#   - every tests/*.py this repo ignores and that is on disk must be tracked
#     in the private repo (MISSING), so a private-only script cannot live
#     in one working tree alone;
#   - every file the private repo tracks that is on disk here and not
#     tracked here must be ignored here (LEAK RISK), so one `git add`
#     cannot publish it. Files tracked in both repos are not checked here.
# With no private repo it prints SKIPPED and exits 0; never a silent pass.
PRIVATE_REPO ?= ../forthos-vocabularies
# The run mode of a recipe whose test is private (tests/run_mode.py, private
# TASK_TEST_COUNT_LINES): exit 0 to run; 10 SKIPPED (public mode), the recipe
# exits 0; 1 FAIL (PRIVATE_REPO set and absent, or present without a file).
RUN_MODE = PRIVATE_REPO='$(PRIVATE_REPO)' PRIVATE_REPO_ORIGIN='$(origin PRIVATE_REPO)' python3 tests/run_mode.py
RUN_MODE_END = rc=$$?; [ $$rc = 10 ] && exit 0; [ $$rc = 0 ] || exit 1
PAID_VOCABS = ahci rtl8168 ntfs auto-detect fat32 surveyor file-editor-disk log-harness lic-observe cd-atapi hal-machines atapi-ahci cd-files text-lines open-file office-text office-book sheet-view product pdf-text picture png jpeg prog-check known-calls urw-canvas urw-fonts urw-doc urw-layout urw-edit urw-file urw-txt urw-rtf urw-net urw-ntfs urw-find urw-spell urwriter urw-mouse urw-docx ccitt truetype ps-font pdf-font pdf-page pdf-lock

check-sync:
	@$(RUN_MODE) check-sync --reason 'no private repo to compare'; $(RUN_MODE_END); \
	echo "Running check-sync..."; \
	FAIL=0; \
	for v in $(PAID_VOCABS); do \
		LOCAL="forth/dict/$$v.fth"; \
		REMOTE="$(PRIVATE_REPO)/forth/dict/$$v.fth"; \
		if [ ! -f "$$LOCAL" ]; then continue; fi; \
		if [ ! -f "$$REMOTE" ]; then \
			echo "MISSING in private repo: $$REMOTE"; FAIL=1; continue; \
		fi; \
		if ! diff -q "$$LOCAL" "$$REMOTE" >/dev/null 2>&1; then \
			echo "DIVERGED: $$v.fth"; \
			FAIL=1; \
		fi; \
	done; \
	for f in $$(git -C "$(PRIVATE_REPO)" ls-files -- 'tests/*.py' | grep -E '^tests/[^/]+\.py$$'); do \
		if git ls-files --error-unmatch -- "$$f" >/dev/null 2>&1; then \
			echo "SHARED (tracked in both repos; public-owned, not compared): $$f"; \
			continue; \
		fi; \
		if [ ! -f "$$f" ]; then continue; fi; \
		if ! cmp -s "$$f" "$(PRIVATE_REPO)/$$f"; then \
			echo "DIVERGED: $$f"; FAIL=1; \
		fi; \
	done; \
	for f in $$(git ls-files --others --ignored --exclude-standard -- 'tests/*.py' | grep -E '^tests/[^/]+\.py$$'); do \
		if ! git -C "$(PRIVATE_REPO)" ls-files --error-unmatch -- "$$f" >/dev/null 2>&1; then \
			echo "MISSING in private repo: $$f"; FAIL=1; \
		fi; \
	done; \
	LEAK=$$(git -C "$(PRIVATE_REPO)" ls-files | while IFS= read -r f; do \
		[ -e "$$f" ] || continue; \
		git ls-files --error-unmatch -- "$$f" >/dev/null 2>&1 && continue; \
		git check-ignore -q -- "$$f" || echo "$$f"; \
	done); \
	if [ -n "$$LEAK" ]; then \
		printf '%s\n' "$$LEAK" | sed 's/^/LEAK RISK (tracked in private, on disk here, not ignored here): /'; \
		FAIL=1; \
	fi; \
	COPIES=$$(git -C "$(PRIVATE_REPO)" ls-files | while IFS= read -r f; do \
		[ -e "$$f" ] || continue; \
		git ls-files --error-unmatch -- "$$f" >/dev/null 2>&1 && continue; \
		git check-ignore -q -- "$$f" || continue; \
		case " $(addprefix forth/dict/,$(addsuffix .fth,$(PAID_VOCABS))) " in *" $$f "*) continue;; esac; \
		case "$$f" in tests/*/*) ;; tests/*.py) continue;; esac; \
		echo "C $$f"; \
		cmp -s "$$f" "$(PRIVATE_REPO)/$$f" || echo "D $$f"; \
	done); \
	printf '%s\n' "$$COPIES" | sed -n 's/^D /DIVERGED: /p'; \
	if printf '%s\n' "$$COPIES" | grep -q '^D '; then FAIL=1; fi; \
	echo "check-sync: $$(printf '%s\n' "$$COPIES" | grep -c '^C ') build copies compared"; \
	if [ $$FAIL -ne 0 ]; then \
		echo "check-sync FAILED: a private file's copy here diverged or is missing, or a private file is at leak risk"; \
		exit 1; \
	fi; \
	echo "check-sync OK: every private file's copy here matches the private repo"

# check-sync compares every private-owned copy (private
# TASK_CHECK_SYNC_BUILD_COPIES): stale copies made in a scratch clone of
# PRIVATE_REPO only, host only, no QEMU.
# tools/sync_copies.py (private TASK_SYNC_COPIES): copy each private-tracked
# file to the same path wherever this .gitignore ignores it, never touching a
# tracked path. Host only, a scratch public/private repo pair; no port.
test-sync-copies:
	@echo "Running sync_copies gates..."; \
	python3 tests/test_sync_copies.py

test-check-sync:
	@$(RUN_MODE) test-check-sync --reason 'no private repo to compare'; $(RUN_MODE_END); \
	echo "Running check-sync test..."; \
	PRIVATE_REPO='$(PRIVATE_REPO)' PRIVATE_REPO_ORIGIN='$(origin PRIVATE_REPO)' python3 tests/test_check_sync.py

# Run in QEMU (text mode, no graphics)
run: $(ACTIVE_IMAGE)
	$(QEMU) -drive format=raw,file=$(ACTIVE_IMAGE) -nographic

# Run in QEMU with graphics
run-gui: $(ACTIVE_IMAGE)
	$(QEMU) -drive format=raw,file=$(ACTIVE_IMAGE)

# Run with debugging enabled (GDB server on port 1234)
debug: $(ACTIVE_IMAGE)
	$(QEMU) -drive format=raw,file=$(ACTIVE_IMAGE) -s -S -nographic &
	@echo "QEMU started with GDB server on localhost:1234"
	@echo "Connect with: gdb -ex 'target remote localhost:1234'"

# Run with serial output to terminal
run-serial: $(ACTIVE_IMAGE)
	$(QEMU) -drive format=raw,file=$(ACTIVE_IMAGE) -serial mon:stdio -nographic

# --- Block Storage Targets ---

# All vocabulary sources — anything that should land in the catalog
VOCAB_SOURCES := $(wildcard forth/dict/*.fth) \
                 $(wildcard $(PRIVATE_REPO)/forth/dict/*.fth)

# Create blank 3.875MB blocks disk (3968 x 1K blocks; code store past block 2048, MIRROR 216-535; fonts):
# on a UEFI boot the kernel places the image in the largest free type-1 run (forth.asm MB2-FIT; no 4 MB cap)
BLOCKS_COUNT = 3968
# (src/kernel/forth.asm BLK_IMAGE_BLOCKS bounds (BLK-WRITE-RAM) by it: change both)
# The image depends on what it carries (private TASK_X64_FIRST_LEAF 16a, owner
# 2026-12-03): every vocabulary source, the catalog writer and the raw
# payloads, so `make $(BLOCKS)` remakes it after any of them changes instead
# of saying "up to date". Zeroed first, every time: write-catalog writes only
# the blocks it places, so a reused image kept old source in reserved ranges
# and its old size. A failed write removes the image, so it is never left
# half-written and "up to date". (Its prerequisites are listed after URN1's
# definition below, where URF1, URS1 and URN1 are known.) The writer runs here
# itself (WRITE_CATALOG, shared with write-catalog), never through a recursive
# $(MAKE): make runs a $(MAKE) line even under -n, which skips the dd, so a
# `make -n` that reached it recursed without end (16a's first form; found by
# test-public-clone taking 6275 s in the snapshot).
WRITE_CATALOG = python3 tools/write-catalog.py $(BLOCKS) forth/dict/ \
	        --raw VBR-TEMPLATE=$(VBR) $(if $(URF1),--raw URF1=$(URF1)) \
	        $(if $(URS1),--raw URS1=$(URS1)) \
	        $(if $(URN1),--raw URN1=$(URN1)) \
	        --raw UIF1=$(UIF1)
$(BLOCKS): | $(BUILD)
	@echo "Populating catalog into $(BLOCKS)..."
	dd if=/dev/zero of=$(BLOCKS) bs=1024 count=$(BLOCKS_COUNT) 2>/dev/null
	$(WRITE_CATALOG) || { rm -f $(BLOCKS); exit 1; }
blocks: $(BLOCKS)

# Stamp file proves the catalog has been written into $(BLOCKS)
# for the current set of vocab sources.  If write-catalog fails,
# the stamp is not created and the next build retries.
#
# $(VBR) is a prerequisite because the catalog now carries the VBR
# template as a raw payload. A catalog built from a stale vbr.bin
# yields a template that passes its OWN sum check while being the
# wrong build; the G6 harness compares against the host's
# build/vbr.bin and would catch it, but at the wrong layer and with
# far worse attribution.
# URF1: the writer's font set (private TASK_UNICORN_WRITER fonts), copied
# in by tools/sync_copies.py and written by write-catalog as a raw payload
# after VBR-TEMPLATE; absent in a public-only clone, which builds without it.
URF1 = $(wildcard forth/fonts/fonts.urf)
# URS1: the writer's US English word list (private TASK_UNICORN_WRITER
# Phase 8), copied in by tools/sync_copies.py with its notice file and
# written as a raw payload like URF1; absent in a public-only clone.
URS1 = $(wildcard forth/spell/us.wl)
# URN1: the writer's third-party notices (private TASK_UNICORN_WRITER
# Phase 9 ruling 9), built by the private tools/notices/notices.py with
# NOTICES.txt beside it; a raw payload like URS1, absent in a
# public-only clone.
URN1 = $(wildcard forth/notices/notices.urn)
# UIF1: the font of the shared screen parts' graphics look (ui-look.fth),
# 12 faces named by number, with its licence and its source entry beside it
# in forth/ui-font/. Public, so every clone has it. The last raw payload:
# adding it moved no block of another payload.
UIF1 = forth/ui-font/ui-font.urf
$(BLOCKS): $(VOCAB_SOURCES) tools/write-catalog.py tools/make_font_blocks.py $(VBR) $(URF1) $(URS1) $(URN1) $(UIF1)
# A vocabulary's contract (NAME.json beside NAME.fth) is checked by
# write-catalog before it writes, so the image depends on each of them.
$(BLOCKS): $(wildcard forth/dict/*.json)
# The stamp now only marks that $(BLOCKS) was made (16a): the image itself
# depends on the sources and writes the catalog.
$(BUILD)/.catalog.stamp: $(BLOCKS)
	@touch $@

# Run with block storage attached (combined image)
run-blocks: $(COMBINED) $(COMBINED_IDE)
	$(QEMU) -drive format=raw,file=$(COMBINED) \
	        -drive format=raw,file=$(COMBINED_IDE),if=ide,index=1 \
	        -nographic

# Run with block storage and graphics
run-blocks-gui: $(COMBINED) $(COMBINED_IDE)
	$(QEMU) -drive format=raw,file=$(COMBINED) \
	        -drive format=raw,file=$(COMBINED_IDE),if=ide,index=1

# Write Forth source into a block (auto-spans multiple blocks for long files)
# Usage: make write-block BLK=0 SRC=forth/dict/myfile.fth
write-block: $(BLOCKS)
	python3 tools/write-block.py $(BLOCKS) $(BLK) $(SRC)

# Build vocabulary catalog and write all .fth files to blocks disk
# Block 0: reserved, Block 1: catalog, Block 2+: vocabularies
#
# --raw VBR-TEMPLATE: the installer's VBR template, delivered as a
# catalog-addressed BINARY block (same shape as the *-form.fth data
# blocks: found by CATALOG-FIND, read as data, never interpreted).
# This is what lets INSTALL arm VBR-TPL with zero pokes, replacing
# the 512 hand-typed C! lines that blocked the iron session.
write-catalog: $(BLOCKS) $(VBR) $(URF1) $(URS1) $(URN1) $(UIF1)
	$(WRITE_CATALOG)

# --- Combined Image ---

# Combined image: kernel + blocks concatenated
# Block N is at LBA BLOCKS_LBA_BASE + N*2, where BLOCKS_LBA_BASE =
# image size / 512 (see forth.asm COMBINED_HEADER_SIZE; currently 225).
# Depends on .catalog.stamp so vocab sources are always in the disk.
$(COMBINED): $(IMAGE) $(BUILD)/.catalog.stamp
	cat $(IMAGE) $(BLOCKS) > $(COMBINED)
	@echo "Combined image: $(COMBINED)"
	@SECT=$$(( $$(stat -c%s $(IMAGE)) / 512 )); \
	echo "  Kernel: $$(stat -c%s $(IMAGE)) bytes (LBA 0-$$((SECT - 1)))"; \
	echo "  Blocks: $$(stat -c%s $(BLOCKS)) bytes (LBA $$SECT+)"
	@echo "  Total:  $$(stat -c%s $(COMBINED)) bytes"

combined: $(COMBINED) $(COMBINED_IDE)

# In-machine test image (TASK_FORTH_TEST_RUNNER): combined.img byte for
# byte, then a generated banner block, then tests/forth/ source blocks in
# load order. The --verify pass re-reads the file and fails unless the
# product part hashes identical to combined.img. Not a test-* target: it
# builds, it does not test.
TEST_IMG = $(BUILD)/test.img
TEST_FTH = $(wildcard tests/forth/runner.fth tests/forth/state-core.fth tests/forth/forth83.fth tests/forth/ui-clip.fth tests/forth/ui-check.fth tests/forth/key-nav.fth tests/forth/mem-map.fth tests/forth/hal-timer.fth tests/forth/hal-input.fth tests/forth/marker.fth tests/forth/put-away.fth tests/forth/clipboard.fth tests/forth/runner-skip.fth)
$(TEST_IMG): $(COMBINED) tools/make-test-image.py tools/write-block.py $(TEST_FTH)
	@python3 tools/make-test-image.py $(COMBINED) $@ $(TEST_FTH)
	@python3 tools/make-test-image.py --verify $(COMBINED) $@
forth-test-image: $(TEST_IMG)
.PHONY: forth-test-image

# usb-image — compose a complete writable ForthOS disk image (loopback file,
# not /dev/sdX) plus its .sha256 files and a releases.json fragment, per
# TASK_FORTHOS_CREATOR.md §1/§3.  Server-side only; the Creator app never
# composes.  Compose needs root (losetup/mount/grub-install); packaging does
# not.  make-uefi-usb.sh keeps the interactive /dev/sdX path and its NVMe guard.
#   make usb-image VERSION=0.9.3
usb-image: $(COMBINED)
	VERSION="$(VERSION)" bash tools/make-usb-image.sh

# check-coverage — fail if a hardware-device vocabulary (by catalog CATEGORY)
# exists in forth/dict/ but HARDWARE-COVERAGE.md does not name it. Makes the
# 2026-09-29 staleness class (shipped vocab, doc still says PLANNED) a build
# failure. Fast, offline; wired into `make test`.
check-coverage:
	@bash tools/check-coverage.sh

# desk-hashes — write the CURRENT build's trip parameters to
# build/desk-hashes.txt at desk-prep time: the two image hashes AND every
# vocabulary's catalog block range (the full layout from catalog_layout.py,
# the same parser the G6 harness and completeness gate use). Desk cards point
# at this file instead of pinning hashes or `N M THRU` ranges inline, so a
# catalog shift (CARRIER-0b, the firstboot-wizard merge, a vocab that grew)
# cannot silently invalidate a trip document: the shift moves a vocab's blocks
# and changes combined.img together, and both re-derive here. The operator
# compares the stick against the combined.img line and reads each card's
# vocab (PCI-BAR, HDAUDBUS, XHCI, ...) off its line for the THRU range.
desk-hashes: $(IMAGE) $(COMBINED) $(BLOCKS)
	@printf 'bmforth.img  %s\ncombined.img %s\n' \
	  "$$(sha256sum $(IMAGE) | cut -d' ' -f1)" \
	  "$$(sha256sum $(COMBINED) | cut -d' ' -f1)" | tee $(BUILD)/desk-hashes.txt
	@python3 tools/catalog_layout.py | tee -a $(BUILD)/desk-hashes.txt

# QEMU IDE copy: avoids file lock conflict when same data is both floppy and IDE
$(COMBINED_IDE): $(COMBINED)
	cp $(COMBINED) $(COMBINED_IDE)

# Verify kernel size hasn't exceeded KERNEL_PADDED_SIZE + boot sector (BLOCKS_LBA_BASE constraint)
# Current: KERNEL_PADDED_SIZE = 0x1C000 (114688) + 512 boot sector = 115200
check-kernel-size: $(IMAGE)
	@SIZE=$$(stat -c%s $(IMAGE)); \
	 if [ $$SIZE -gt 115200 ]; then \
	   echo "ERROR: Kernel image $$SIZE bytes exceeds 115200 limit!"; \
	   echo "  KERNEL_PADDED_SIZE must be bumped in forth.asm"; \
	   exit 1; \
	 else \
	   echo "Kernel size OK: $$SIZE bytes (limit: 115200)"; \
	 fi

# --- Test Targets ---

# Port base for tests (each test uses a different port)
# Per-worktree default so two checkouts don't share a port range and
# cross-kill each other's QEMU (docs/evidence/finding-harness-pkill-cross-worktree-2026-09-30.md).
# Derived from this worktree's path; step 200 > the +0..+100 offsets the
# recipes use, so adjacent bases never overlap. Override explicitly with
# `make ... TEST_PORT_BASE=NNNN`.
TEST_PORT_BASE ?= $(shell b=$$(printf '%s' "$(CURDIR)" | cksum | cut -d' ' -f1); echo $$(( 2200 + (b % 34) * 200 )))

# Named timeout budgets for the batch-2 recipes (TASK_HARNESS_KILL_BY_PID
# §3b): hard upper bounds in seconds, about 2x the observed recipe time
# with prompt-terminated reads (2026-10-12, docs/TASK_BOUNDED_READS_4D.md):
# smoke 11s, loops 17s, abort 22s, dict-bounds 24s, phys-alloc 31s,
# pci-typing 30s (were 34, 48, 95, 114, 181, 172s).
T_SMOKE       ?= 25
T_LOOPS       ?= 35
T_ABORT       ?= 45
T_DICT_BOUNDS ?= 200
T_PHYS_ALLOC  ?= 60
T_PCI_TYPING  ?= 60
# Batch 2b, about 2x observed (2026-10-03): squote-laydown 567s,
# backstop0 219s, flush 151s; file-stream 28s and integration 21s
# (2026-10-12, prompt-terminated reads; were 161s and 90s).
T_SQUOTE_LAYDOWN   ?= 1200
T_SQUOTE_BACKSTOP0 ?= 480
T_FLUSH            ?= 360
T_FILE_STREAM      ?= 60
T_INTEGRATION      ?= 45

# Run smoke test (no block storage needed)
test-smoke: $(ACTIVE_IMAGE)
	@PIDF=$(BUILD)/test-smoke.pid; $(QEMU_KILL); \
	trap '$(QEMU_KILL)' EXIT INT TERM HUP PIPE; set -e; $(PORTS_FREE) --recipe test-smoke --base $(TEST_PORT_BASE); \
	echo "Running smoke test..."; \
	$(QEMU) -drive file=$(ACTIVE_IMAGE),format=raw,if=floppy \
		-serial tcp:127.0.0.1:$(TEST_PORT_BASE),server=on,wait=off \
		-display none -daemonize -pidfile $$PIDF; \
	sleep 2; \
	timeout --foreground $(T_SMOKE) python3 tests/smoke_test.py $(TEST_PORT_BASE)

# Run BEGIN/WHILE/REPEAT test (no block storage needed)
test-loops: $(ACTIVE_IMAGE)
	@PIDF=$(BUILD)/test-loops.pid; $(QEMU_KILL); \
	trap '$(QEMU_KILL)' EXIT INT TERM HUP PIPE; set -e; $(PORTS_FREE) --recipe test-loops --base $(TEST_PORT_BASE); \
	echo "Running loop control flow test..."; \
	$(QEMU) -drive file=$(ACTIVE_IMAGE),format=raw,if=floppy \
		-serial tcp:127.0.0.1:$$(($(TEST_PORT_BASE)+1)),server=on,wait=off \
		-display none -daemonize -pidfile $$PIDF; \
	sleep 2; \
	timeout --foreground $(T_LOOPS) python3 tests/test_begin_while.py $$(($(TEST_PORT_BASE)+1))

# Run ABORT / ABORT" kernel gate (no block storage needed).
# ABORT" is the substrate the INSTALL allowlist binds its refusal
# to, so this is a kernel-tier gate, not a vocabulary one.
test-abort: $(ACTIVE_IMAGE)
	@PIDF=$(BUILD)/test-abort.pid; $(QEMU_KILL); \
	trap '$(QEMU_KILL)' EXIT INT TERM HUP PIPE; set -e; $(PORTS_FREE) --recipe test-abort --base $(TEST_PORT_BASE); \
	echo "Running ABORT/ABORT\" kernel test..."; \
	$(QEMU) -drive file=$(ACTIVE_IMAGE),format=raw,if=floppy \
		-serial tcp:127.0.0.1:$$(($(TEST_PORT_BASE)+2)),server=on,wait=off \
		-display none -daemonize -pidfile $$PIDF; \
	sleep 2; \
	timeout --foreground $(T_ABORT) python3 tests/test_abort.py $$(($(TEST_PORT_BASE)+2))

# Dictionary bounds gate (no block storage needed). Kernel-tier:
# proves HERE cannot silently cross DICT_START+DICT_SIZE, and that
# interpret mode stays usable as the recovery hatch when it would.
test-dict-bounds: $(ACTIVE_IMAGE)
	@PIDF=$(BUILD)/test-dict-bounds.pid; $(QEMU_KILL); \
	trap '$(QEMU_KILL)' EXIT INT TERM HUP PIPE; set -e; $(PORTS_FREE) --recipe test-dict-bounds --base $(TEST_PORT_BASE); \
	echo "Running dictionary bounds test..."; \
	$(QEMU) -drive file=$(ACTIVE_IMAGE),format=raw,if=floppy \
		-serial tcp:127.0.0.1:$$(($(TEST_PORT_BASE)+97)),server=on,wait=off \
		-display none -daemonize -pidfile $$PIDF; \
	sleep 2; \
	timeout --foreground $(T_DICT_BOUNDS) python3 tests/test_dict_bounds.py $$(($(TEST_PORT_BASE)+97)) $(ACTIVE_IMAGE)

# Physical allocator gate: PHYS-RELEASE/PHYS-AUDIT/owner tags.
# Boot allocations come from embedded AHCI/RTL8168/NTFS vocabs,
# so the plain kernel image suffices (no block storage).
# RTL8168 compiles only on a machine with its card (owner ruling RF13):
# the gate boots the card image (RTL8168's two allocations made), then
# the product image with --no-card (N1-N8: six boot allocations).
test-phys-alloc: $(call FULL_ONLY,$(ACTIVE_IMAGE) $(IMAGE_CARD))
	@$(RUN_MODE) test-phys-alloc --tree forth/dict/ahci.fth --reason 'needs the private vocabularies'; $(RUN_MODE_END); \
	PIDF=$(BUILD)/test-phys-alloc.pid; $(QEMU_KILL); \
	trap '$(QEMU_KILL)' EXIT INT TERM HUP PIPE; set -e; $(PORTS_FREE) --recipe test-phys-alloc --base $(TEST_PORT_BASE); \
	echo "Running physical allocator test..."; \
	$(QEMU) -drive file=$(IMAGE_CARD),format=raw,if=floppy \
		-serial tcp:127.0.0.1:$$(($(TEST_PORT_BASE)+98)),server=on,wait=off \
		-display none -daemonize -pidfile $$PIDF; \
	sleep 2; \
	timeout --foreground $(T_PHYS_ALLOC) python3 tests/test_phys_alloc.py $$(($(TEST_PORT_BASE)+98)) $(IMAGE_CARD); \
	$(QEMU_KILL); \
	$(QEMU) -drive file=$(ACTIVE_IMAGE),format=raw,if=floppy \
		-serial tcp:127.0.0.1:$$(($(TEST_PORT_BASE)+98)),server=on,wait=off \
		-display none -daemonize -pidfile $$PIDF; \
	sleep 2; \
	timeout --foreground $(T_PHYS_ALLOC) python3 tests/test_phys_alloc.py $$(($(TEST_PORT_BASE)+98)) $(ACTIVE_IMAGE) --no-card

# PCI class-code typing gate: PCI-PROGIF@/PCI-FIND-CLASS/
# PCI-FIND-TYPE/FIND-XHCI/PCI-TYPES (docket step 1).
# -device qemu-xhci exists to place the target hardware: class
# 0C/03/30 (1b36:000d), the exact function typed discovery must
# find; i440FX has no USB controller otherwise.  -M pc pins the
# machine type so a future QEMU default flip to q35 cannot
# silently change the bus the suite characterizes.
test-pci-typing: $(ACTIVE_IMAGE)
	@PIDF=$(BUILD)/test-pci-typing.pid; $(QEMU_KILL); \
	trap '$(QEMU_KILL)' EXIT INT TERM HUP PIPE; set -e; $(PORTS_FREE) --recipe test-pci-typing --base $(TEST_PORT_BASE); \
	echo "Running PCI class-code typing test..."; \
	$(QEMU) -M pc -device qemu-xhci \
		-drive file=$(ACTIVE_IMAGE),format=raw,if=floppy \
		-serial tcp:127.0.0.1:$$(($(TEST_PORT_BASE)+96)),server=on,wait=off \
		-display none -daemonize -pidfile $$PIDF; \
	sleep 2; \
	timeout --foreground $(T_PCI_TYPING) python3 tests/test_pci_typing.py $$(($(TEST_PORT_BASE)+96)) $(ACTIVE_IMAGE)

# Run all vocabulary tests (need block storage)
# Loop recipes (batch 2c): one pidfile per fixture,
# $(BUILD)/<target>-<fixture>.pid (TASK_HARNESS_KILL_BY_PID §3a). The
# pre-clean and the trap walk the full *_ALL list, so a leftover from
# any fixture is cleared whichever fixtures the next run selects.
# *_TESTS may be overridden to run a subset; a fixture keeps its port.
VOCAB_TESTS_ALL = test_editor test_x86_asm test_driver_vocabs test_disasm test_port_mapper test_echoport test_catalog_complete
VOCAB_TESTS ?= $(VOCAB_TESTS_ALL)
VOCABS_KILL_ALL = for f in $(VOCAB_TESTS_ALL); do PIDF=$(BUILD)/test-vocabs-$$f.pid; $(QEMU_KILL); done
GUI_TESTS_ALL = test_stub_dispatch test_ui_core test_gui_harvest test_ui_parser test_ui_events test_fe_strip_cr
GUI_TESTS ?= $(GUI_TESTS_ALL)
GUI_KILL_ALL = for f in $(GUI_TESTS_ALL); do PIDF=$(BUILD)/test-gui-$$f.pid; $(QEMU_KILL); done
T_VOCAB_FIXTURE ?= 480
T_GUI_FIXTURE   ?= 300
T_INSTALL       ?= 4200
T_METACOMPILER  ?= 600
# test-meta fixtures 2-6 (scripts start their own QEMUs, pidfiles in
# $(BUILD)/test-meta.d). About 2x the slowest fixture, measured 2026-10-04:
# compile 171s, b6 334s, boot 672s, b6b 220s, does 241s
# (fixture 1, metacompiler: 248s).
T_META_FIXTURE  ?= 1400
# test-meta fixtures: name:port-offset. Fixture 1 (test_metacompiler) is
# started by the recipe; fixtures 2-6 start their own QEMUs. All pidfiles go
# in $(BUILD)/test-meta.d, swept at start, after each fixture, and by the
# trap. META_FIXTURES may name a subset; a fixture keeps its port.
META_FIXTURES_ALL = test_metacompiler:80 test_meta_compile:81 test_meta_b6:82 \
                    test_meta_boot:83 test_meta_b6b:86 test_meta_does:90
META_FIXTURES ?= test_metacompiler test_meta_compile test_meta_b6 \
                 test_meta_boot test_meta_b6b test_meta_does

# MIRROR gate (TASK_MIRROR_FIX): refusals naming every overlap, honest
# failure, readback through the persistent reader, LOOKINGGLASS after a
# reboot, on scratch copies with the ATA writer and on the HP-549 fixture
# with AHCI-RW (SKIPPED without ahci.fth).  It launches its own QEMUs (two
# configurations and a reboot), so it is its own recipe; test-vocabs
# depends on it.
# Interpreter correctness (TASK_INTERPRETER_CORRECTNESS): an undefined
# word aborts and discards the rest of its input, an aborted load rolls
# back, `(` over serial, interpret-mode `."` and `.(`, and the boot stream's
# loud message. Fixture image and a control kernel under build/test-interp.d;
# the script launches QEMU itself.
# Kernel-pad move (TASK_KERNEL_PAD_MOVE): hello, notepad and the file
# browser are block-loaded; each loads and builds its form; an installed
# instance (no memdisk, AHCI) loads nothing from blocks. The script
# launches QEMU itself; the installed case needs ahci.fth (SKIPPED without).
# HAL slice 1 (docs/TASK_HAL_DISPLAY.md): the binding mechanism and the
# display contract on the BIOS image; serial on +4 (unused before).
test-hal: $(COMBINED)
	@QPIDDIR=$(BUILD)/test-hal.d; mkdir -p $$QPIDDIR; $(QEMU_KILL_DIR); \
	trap '$(QEMU_KILL_DIR)' EXIT INT TERM HUP PIPE; set -e; $(PORTS_FREE) --recipe test-hal --base $(TEST_PORT_BASE); \
	echo "Running HAL binding test..."; \
	PORT=$$(($(TEST_PORT_BASE)+4)); \
	QEMU_PIDDIR=$$QPIDDIR timeout --foreground $(T_HAL) python3 tests/test_hal.py $$PORT

# HAL NET-SEND contract (docs/TASK_HAL_NET_SEND.md): ne2k_pci binds it,
# no NIC leaves it unbound. Serial on +12, the dgram netdev on +13/+14
# (unused before).
test-hal-net: $(call FULL_ONLY,$(COMBINED))
	@$(RUN_MODE) test-hal-net --tree forth/dict/ahci.fth --reason 'needs the private vocabularies'; $(RUN_MODE_END); \
	QPIDDIR=$(BUILD)/test-hal-net.d; mkdir -p $$QPIDDIR; $(QEMU_KILL_DIR); \
	trap '$(QEMU_KILL_DIR)' EXIT INT TERM HUP PIPE; set -e; $(PORTS_FREE) --recipe test-hal-net --base $(TEST_PORT_BASE); \
	echo "Running HAL NET-SEND test..."; \
	QEMU_PIDDIR=$$QPIDDIR timeout --foreground $(T_HAL_NET) python3 tests/test_hal_net.py \
		$$(($(TEST_PORT_BASE)+12)) $$(($(TEST_PORT_BASE)+13)) $$(($(TEST_PORT_BASE)+14))

# Per-machine bindings (docs/TASK_HAL_MACHINE.md): HAL-MATCH binds from
# SMBIOS, QEMU told made-up strings (a match, then none); serial on +5.
test-hal-match: $(COMBINED)
	@QPIDDIR=$(BUILD)/test-hal-match.d; mkdir -p $$QPIDDIR; $(QEMU_KILL_DIR); \
	trap '$(QEMU_KILL_DIR)' EXIT INT TERM HUP PIPE; set -e; $(PORTS_FREE) --recipe test-hal-match --base $(TEST_PORT_BASE); \
	echo "Running HAL-MATCH test..."; \
	PORT=$$(($(TEST_PORT_BASE)+5)); \
	QEMU_PIDDIR=$$QPIDDIR timeout --foreground $(T_HAL_MATCH) python3 tests/test_hal_match.py $$PORT

# The private machine entries, dry-run (forthos-vocabularies); SKIPPED
# without them. Serial on +6.
test-hal-match-hp: $(call FULL_ONLY,$(COMBINED))
	@$(RUN_MODE) test-hal-match-hp --private forth/dict/hal-machines.fth tests/test_hal_match_hp.py --tree forth/dict/hal-machines.fth tests/test_hal_match_hp.py; $(RUN_MODE_END); \
	QPIDDIR=$(BUILD)/test-hal-match-hp.d; mkdir -p $$QPIDDIR; $(QEMU_KILL_DIR); \
	trap '$(QEMU_KILL_DIR)' EXIT INT TERM HUP PIPE; set -e; $(PORTS_FREE) --recipe test-hal-match-hp --base $(TEST_PORT_BASE); \
	PORT=$$(($(TEST_PORT_BASE)+6)); \
	QEMU_PIDDIR=$$QPIDDIR timeout --foreground $(T_HAL_MATCH_HP) python3 tests/test_hal_match_hp.py $$PORT

test-pad-move: $(call FULL_ONLY,$(COMBINED))
	@$(RUN_MODE) test-pad-move --tree forth/dict/ahci.fth --reason 'needs the private vocabularies'; $(RUN_MODE_END); \
	QPIDDIR=$(BUILD)/test-pad-move.d; mkdir -p $$QPIDDIR; $(QEMU_KILL_DIR); \
	trap '$(QEMU_KILL_DIR)' EXIT INT TERM HUP PIPE; set -e; $(PORTS_FREE) --recipe test-pad-move --base $(TEST_PORT_BASE); \
	echo "Running kernel-pad move test..."; \
	PORT=$$(($(TEST_PORT_BASE)+69)); \
	PRIVATE_REPO='$(PRIVATE_REPO)' PRIVATE_REPO_ORIGIN='$(origin PRIVATE_REPO)' \
	QEMU_PIDDIR=$$QPIDDIR timeout --foreground $(T_PAD_MOVE) python3 tests/test_pad_move.py $$PORT

test-interp-abort: $(call FULL_ONLY,$(COMBINED))
	@$(RUN_MODE) test-interp-abort --tree forth/dict/ahci.fth --reason 'needs the private vocabularies'; $(RUN_MODE_END); \
	QPIDDIR=$(BUILD)/test-interp.d; mkdir -p $$QPIDDIR; $(QEMU_KILL_DIR); \
	trap '$(QEMU_KILL_DIR)' EXIT INT TERM HUP PIPE; set -e; $(PORTS_FREE) --recipe test-interp-abort --base $(TEST_PORT_BASE); \
	echo "Running interpreter-correctness test..."; \
	PORT=$$(($(TEST_PORT_BASE)+68)); \
	PRIVATE_REPO='$(PRIVATE_REPO)' PRIVATE_REPO_ORIGIN='$(origin PRIVATE_REPO)' \
	QEMU_PIDDIR=$$QPIDDIR timeout --foreground $(T_INTERP_ABORT) python3 tests/test_interp_abort.py $$PORT

test-mirror: $(COMBINED)
	@QPIDDIR=$(BUILD)/test-mirror.d; mkdir -p $$QPIDDIR; $(QEMU_KILL_DIR); \
	trap '$(QEMU_KILL_DIR)' EXIT INT TERM HUP PIPE; set -e; $(PORTS_FREE) --recipe test-mirror --base $(TEST_PORT_BASE); \
	echo "Running MIRROR test..."; \
	PORT=$$(($(TEST_PORT_BASE)+67)); \
	PRIVATE_REPO='$(PRIVATE_REPO)' PRIVATE_REPO_ORIGIN='$(origin PRIVATE_REPO)' \
	QEMU_PIDDIR=$$QPIDDIR timeout --foreground $(T_MIRROR) python3 tests/test_mirror.py $$PORT $(COMBINED)

test-vocabs: $(COMBINED) test-mirror
	@cp $(COMBINED) $(COMBINED_IDE)
	@echo "Running vocabulary tests..."
	@$(VOCABS_KILL_ALL); \
	trap '$(VOCABS_KILL_ALL)' EXIT INT TERM HUP PIPE; set -e; \
	for test in $(VOCAB_TESTS); do \
		I=0; for a in $(VOCAB_TESTS_ALL); do [ $$a = $$test ] && break; I=$$((I+1)); done; \
		PORT=$$(($(TEST_PORT_BASE)+10+I)); \
		$(PORTS_FREE) --recipe test-vocabs --fixture $$test --base $(TEST_PORT_BASE); \
		PIDF=$(BUILD)/test-vocabs-$$test.pid; \
		echo "  $$test (port $$PORT)..."; \
		$(QEMU) -drive file=$(COMBINED),format=raw,if=floppy \
			-drive file=$(COMBINED_IDE),format=raw,if=ide,index=1 \
			-nic model=ne2k_pci \
			-serial tcp:127.0.0.1:$$PORT,server=on,wait=off \
			-display none -daemonize -pidfile $$PIDF; \
		sleep 2; \
		timeout --foreground $(T_VOCAB_FIXTURE) python3 tests/$$test.py $$PORT; \
		$(QEMU_KILL); \
	done

# Run GUI vocabulary tests (paid tier — skipped if files absent)
test-gui: $(call FULL_ONLY,$(COMBINED))
	@$(RUN_MODE) test-gui --tree $(addprefix tests/,$(addsuffix .py,$(GUI_TESTS_ALL))); $(RUN_MODE_END); \
	cp $(COMBINED) $(COMBINED_IDE) || exit 1; \
	$(GUI_KILL_ALL); \
	trap '$(GUI_KILL_ALL)' EXIT INT TERM HUP PIPE; set -e; \
	for test in $(GUI_TESTS); do \
		if [ ! -f tests/$$test.py ]; then continue; fi; \
		I=0; for a in $(GUI_TESTS_ALL); do [ $$a = $$test ] && break; I=$$((I+1)); done; \
		PORT=$$(($(TEST_PORT_BASE)+30+I)); \
		$(PORTS_FREE) --recipe test-gui --fixture $$test --base $(TEST_PORT_BASE); \
		PIDF=$(BUILD)/test-gui-$$test.pid; \
		echo "  $$test (port $$PORT)..."; \
		$(QEMU) -drive file=$(COMBINED),format=raw,if=floppy \
			-drive file=$(COMBINED_IDE),format=raw,if=ide,index=1 \
			-serial tcp:127.0.0.1:$$PORT,server=on,wait=off \
			-display none -daemonize -pidfile $$PIDF; \
		sleep 2; \
		timeout --foreground $(T_GUI_FIXTURE) python3 tests/$$test.py $$PORT; \
		$(QEMU_KILL); \
	done

# LOG-HARNESS: private licensing/telemetry infrastructure. The vocab and
# both test scripts are canonical in the private repo
# (forthos-vocabularies); without them each recipe prints SKIPPED and
# exits 0. Offsets: +45 (test-log-harness), +46/+47/+48 (-nic: serial,
# QEMU's dgram end, the test's peer).
# Named timeout budgets (see docs/TASK_HARNESS_KILL_BY_PID.md §3b):
# a hard upper bound in seconds for the test invocation. Observed
# pass times (2026-10-12, prompt-terminated reads): test-log-harness
# 12s, test-log-harness-nic 15s (were 48s and 66s).
T_LOG_HARNESS     ?= 25
T_LOG_HARNESS_NIC ?= 30

test-log-harness-nic: $(call FULL_ONLY,$(COMBINED))
	@$(RUN_MODE) test-log-harness-nic --private forth/dict/log-harness.fth tests/test_log_harness_nic.py --tree forth/dict/log-harness.fth tests/test_log_harness_nic.py; $(RUN_MODE_END); \
	PIDF=$(BUILD)/test-log-harness-nic.pid; $(QEMU_KILL); \
	PCAP=$(BUILD)/log-harness-nic.pcap; rm -f $$PCAP; \
	trap '$(QEMU_KILL)' EXIT INT TERM HUP PIPE; set -e; $(PORTS_FREE) --recipe test-log-harness-nic --base $(TEST_PORT_BASE); \
	cp $(COMBINED) $(COMBINED_IDE); \
	echo "Running LOG-HARNESS NIC smoke test..."; \
	$(QEMU) -drive file=$(COMBINED),format=raw,if=floppy \
		-drive file=$(COMBINED_IDE),format=raw,if=ide,index=1 \
		-netdev dgram,id=u1,local.type=inet,local.host=127.0.0.1,local.port=$$(($(TEST_PORT_BASE)+47)),remote.type=inet,remote.host=127.0.0.1,remote.port=$$(($(TEST_PORT_BASE)+48)) \
		-device ne2k_pci,netdev=u1,mac=52:54:00:12:34:56 \
		-object filter-dump,id=f1,netdev=u1,file=$$PCAP \
		-serial tcp:127.0.0.1:$$(($(TEST_PORT_BASE)+46)),server=on,wait=off \
		-display none -daemonize -pidfile $$PIDF; \
	sleep 2; \
	timeout --foreground $(T_LOG_HARNESS_NIC) python3 tests/test_log_harness_nic.py \
		$$(($(TEST_PORT_BASE)+46)) $$PCAP $$(($(TEST_PORT_BASE)+48))

test-log-harness: $(call FULL_ONLY,$(COMBINED))
	@$(RUN_MODE) test-log-harness --private forth/dict/log-harness.fth tests/test_log_harness.py --tree forth/dict/log-harness.fth tests/test_log_harness.py; $(RUN_MODE_END); \
	PIDF=$(BUILD)/test-log-harness.pid; $(QEMU_KILL); \
	trap '$(QEMU_KILL)' EXIT INT TERM HUP PIPE; set -e; $(PORTS_FREE) --recipe test-log-harness --base $(TEST_PORT_BASE); \
	cp $(COMBINED) $(COMBINED_IDE); \
	echo "Running LOG-HARNESS smoke test..."; \
	$(QEMU) -drive file=$(COMBINED),format=raw,if=floppy \
		-drive file=$(COMBINED_IDE),format=raw,if=ide,index=1 \
		-serial tcp:127.0.0.1:$$(($(TEST_PORT_BASE)+45)),server=on,wait=off \
		-display none -daemonize -pidfile $$PIDF; \
	sleep 2; \
	timeout --foreground $(T_LOG_HARNESS) python3 tests/test_log_harness.py \
		$$(($(TEST_PORT_BASE)+45))

# LOG-HARNESS block header + LOG-RESTORE gates (60 checks) and the
# disk-validation gates (17). Both scripts are private-owned.
# test_log_validation runs from its ignored public copy (check-sync
# keeps it equal to the private one): its root is its own parent.
# test_log_restore runs in place from $(PRIVATE_REPO): it finds its
# decoder and the HP telemetry file under its own root, and the
# public tree under the working directory. Each launches its QEMUs
# with a pidfile in build/<name>.d; the trap kills by that pidfile.
# Together about 5 minutes (measured 2026-10-11).
T_LOG_RESTORE    ?= 600
T_LOG_VALIDATION ?= 400

test-log-restore: $(call FULL_ONLY,$(COMBINED))
	@$(RUN_MODE) test-log-restore --private forth/dict/log-harness.fth tests/test_log_restore.py --tree forth/dict/log-harness.fth; $(RUN_MODE_END); \
	PIDF=$(BUILD)/log-restore.d/qemu.pid; $(QEMU_KILL); \
	trap '$(QEMU_KILL)' EXIT INT TERM HUP PIPE; set -e; $(PORTS_FREE) --recipe test-log-restore --base $(TEST_PORT_BASE); \
	echo "Running LOG-RESTORE gates..."; \
	timeout --foreground $(T_LOG_RESTORE) python3 $(PRIVATE_REPO)/tests/test_log_restore.py \
		$$(($(TEST_PORT_BASE)+70)) all

# LOG-HARNESS Phase 3b, send-only (private TASK_LOG_PHASE3B_SEND.md):
# LOG-SEND's five frames from an NE2000 pcap, checked against the model.
T_LOG_SEND ?= 300
test-log-send: $(call FULL_ONLY,$(COMBINED))
	@$(RUN_MODE) test-log-send --private forth/dict/log-harness.fth tests/test_log_send.py --tree forth/dict/log-harness.fth; $(RUN_MODE_END); \
	PIDF=$(BUILD)/log-send.d/qemu.pid; $(QEMU_KILL); \
	trap '$(QEMU_KILL)' EXIT INT TERM HUP PIPE; set -e; $(PORTS_FREE) --recipe test-log-send --base $(TEST_PORT_BASE); \
	echo "Running LOG-SEND (Phase 3b) gates..."; \
	timeout --foreground $(T_LOG_SEND) python3 $(PRIVATE_REPO)/tests/test_log_send.py \
		$$(($(TEST_PORT_BASE)+101)) $$(($(TEST_PORT_BASE)+102)) $$(($(TEST_PORT_BASE)+103))

# LIC-OBSERVE, the in-process licensing observer (private
# TASK_PHASE_A_LICENSING_OBSERVER §7): base/off/on runs of one sequence must
# match field by field, and each tier decision leaves one record. The script
# is private and runs in place; it builds its own base image in a mkdtemp.
# T_LIC_OBSERVE: about twice the run, 90 s measured at 33 checks, about 105
# predicted at 41 (TASK_ESP_READER_HELPERS; was 170). Offset +127: serial.
T_LIC_OBSERVE ?= 210
test-lic-observe: $(call FULL_ONLY,$(COMBINED))
	@$(RUN_MODE) test-lic-observe --private tests/test_lic_observe.py --tree forth/dict/log-harness.fth; $(RUN_MODE_END); \
	PIDF=$(BUILD)/lic-observe.d/qemu.pid; $(QEMU_KILL); \
	trap '$(QEMU_KILL)' EXIT INT TERM HUP PIPE; set -e; $(PORTS_FREE) --recipe test-lic-observe --base $(TEST_PORT_BASE); \
	echo "Running LIC-OBSERVE (Phase A) gates..."; \
	timeout --foreground $(T_LIC_OBSERVE) python3 $(PRIVATE_REPO)/tests/test_lic_observe.py \
		$$(($(TEST_PORT_BASE)+127))

# O3, the dev-box import report (private TASK_PHASE_A_LICENSING_OBSERVER,
# section 0): tools/lic_imports/lic_imports.py on synthetic PEs the private
# script builds itself, 14 cases. Host only, no QEMU, about a second.
test-lic-imports:
	@$(RUN_MODE) test-lic-imports --private tests/test_lic_imports.py; $(RUN_MODE_END); \
	echo "Running LIC-IMPORTS (O3) cases..."; \
	python3 $(PRIVATE_REPO)/tests/test_lic_imports.py

# Data-stack floor guard (Bug #35, private TASK_STACK_FLOOR): a . on an
# empty stack, then what DEPTH and .S read; four fresh boots.
T_STACK_FLOOR ?= 120
test-stack-floor: $(COMBINED)
	@PIDF=$(BUILD)/stack-floor.d/qemu.pid; $(QEMU_KILL); \
	trap '$(QEMU_KILL)' EXIT INT TERM HUP PIPE; set -e; $(PORTS_FREE) --recipe test-stack-floor --base $(TEST_PORT_BASE); \
	echo "Running data-stack floor (Bug #35) gates..."; \
	timeout --foreground $(T_STACK_FLOOR) python3 tests/test_stack_floor.py $$(($(TEST_PORT_BASE)+108))

# The console wraps at column 80 onto the next row (private TASK_VGA_WRAP):
# the screen read through the monitor, serial compared byte for byte.
T_VGA_WRAP ?= 150
test-vga-wrap: $(COMBINED)
	@PIDF=$(BUILD)/vga-wrap.d/qemu.pid; $(QEMU_KILL); \
	trap '$(QEMU_KILL)' EXIT INT TERM HUP PIPE; set -e; $(PORTS_FREE) --recipe test-vga-wrap --base $(TEST_PORT_BASE); \
	echo "Running VGA column-80 wrap gates..."; \
	timeout --foreground $(T_VGA_WRAP) python3 tests/test_vga_wrap.py \
		$$(($(TEST_PORT_BASE)+109)) $$(($(TEST_PORT_BASE)+110))

# RELOAD-VOCAB recompiles an edited vocabulary in place (TASK_RELOAD_VOCAB);
# the test had no recipe until the wiring gate checked scripts (private
# TASK_TEST_WIRING_SCRIPTS). Fixture image under build/reload-vocab.d.
T_RELOAD_VOCAB ?= 300
test-reload-vocab: $(COMBINED)
	@PIDF=$(BUILD)/reload-vocab.d/qemu.pid; $(QEMU_KILL); \
	trap '$(QEMU_KILL)' EXIT INT TERM HUP PIPE; set -e; $(PORTS_FREE) --recipe test-reload-vocab --base $(TEST_PORT_BASE); \
	echo "Running RELOAD-VOCAB test..."; \
	PRIVATE_REPO='$(PRIVATE_REPO)' PRIVATE_REPO_ORIGIN='$(origin PRIVATE_REPO)' \
	timeout --foreground $(T_RELOAD_VOCAB) python3 tests/test_reload_vocab.py $$(($(TEST_PORT_BASE)+111))

# RESOLVE-DEPS loads every name on a REQUIRES: line, not only the first
# (private TASK_RESOLVE_DEPS_EVERY_NAME). Fixture image under
# build/resolve-deps.d.
T_RESOLVE_DEPS ?= 300
test-resolve-deps: $(call FULL_ONLY,$(COMBINED))
	@$(RUN_MODE) test-resolve-deps --tree forth/dict/ahci.fth --reason 'needs the private vocabularies'; $(RUN_MODE_END); \
	PIDF=$(BUILD)/resolve-deps.d/qemu.pid; $(QEMU_KILL); \
	trap '$(QEMU_KILL)' EXIT INT TERM HUP PIPE; set -e; $(PORTS_FREE) --recipe test-resolve-deps --base $(TEST_PORT_BASE); \
	echo "Running RESOLVE-DEPS every-name gates..."; \
	timeout --foreground $(T_RESOLVE_DEPS) python3 tests/test_resolve_deps.py $$(($(TEST_PORT_BASE)+112))

T_LOAD_VOCAB ?= 120
test-load-vocab: $(COMBINED)
	@PIDF=$(BUILD)/load-vocab.d/qemu.pid; $(QEMU_KILL); \
	trap '$(QEMU_KILL)' EXIT INT TERM HUP PIPE; set -e; $(PORTS_FREE) --recipe test-load-vocab --base $(TEST_PORT_BASE); \
	echo "Running LOAD-VOCAB search-order and miss gates..."; \
	timeout --foreground $(T_LOAD_VOCAB) python3 tests/test_load_vocab.py $$(($(TEST_PORT_BASE)+106))

# DEP-RESOLVER checks a driver's whole list of vocabularies before anything
# loads (private TASK_DEP_RESOLVER). Fixture image under
# build/dep-resolver.d; five boots, one after another, ports +157 to +161.
T_DEP_RESOLVER ?= 420
test-dep-resolver: $(COMBINED)
	@PIDF=$(BUILD)/dep-resolver.d/qemu.pid; $(QEMU_KILL); \
	trap '$(QEMU_KILL)' EXIT INT TERM HUP PIPE; set -e; $(PORTS_FREE) --recipe test-dep-resolver --base $(TEST_PORT_BASE); \
	echo "Running DEP-RESOLVER gates..."; \
	PRIVATE_REPO='$(PRIVATE_REPO)' PRIVATE_REPO_ORIGIN='$(origin PRIVATE_REPO)' \
	timeout --foreground $(T_DEP_RESOLVER) python3 tests/test_dep_resolver.py $$(($(TEST_PORT_BASE)+157))

T_DLG2FORM ?= 360
test-dlg2form: $(call FULL_ONLY,$(COMBINED))
	@$(RUN_MODE) test-dlg2form --private tools/dlg2form.py tests/test_dlg2form.py; $(RUN_MODE_END); \
	PIDF=$(BUILD)/dlg2form.d/qemu.pid; $(QEMU_KILL); \
	trap '$(QEMU_KILL)' EXIT INT TERM HUP PIPE; set -e; $(PORTS_FREE) --recipe test-dlg2form --base $(TEST_PORT_BASE); \
	echo "Running dlg2form (Windows About box as a FORM) gates..."; \
	timeout --foreground $(T_DLG2FORM) python3 $(PRIVATE_REPO)/tests/test_dlg2form.py \
		$$(($(TEST_PORT_BASE)+104)) $$(($(TEST_PORT_BASE)+105))

# RTL8168's IP-CKSUM against RFC 1071 (private TASK_RTL8168_CKSUM): three
# 20-byte vectors typed into the guest, word level (QEMU has no RTL8168).
T_RTL8168_CKSUM ?= 120
test-rtl8168-cksum: $(call FULL_ONLY,$(COMBINED))
	@$(RUN_MODE) test-rtl8168-cksum --private forth/dict/rtl8168.fth tests/test_rtl8168_cksum.py --tree forth/dict/rtl8168.fth; $(RUN_MODE_END); \
	PIDF=$(BUILD)/rtl8168-cksum.d/qemu.pid; $(QEMU_KILL); \
	trap '$(QEMU_KILL)' EXIT INT TERM HUP PIPE; set -e; $(PORTS_FREE) --recipe test-rtl8168-cksum --base $(TEST_PORT_BASE); \
	echo "Running RTL8168 IP-CKSUM (RFC 1071) gates..."; \
	timeout --foreground $(T_RTL8168_CKSUM) python3 $(PRIVATE_REPO)/tests/test_rtl8168_cksum.py \
		$$(($(TEST_PORT_BASE)+107))

test-log-validation: $(call FULL_ONLY,$(COMBINED))
	@$(RUN_MODE) test-log-validation --private forth/dict/log-harness.fth tests/test_log_validation.py --tree forth/dict/log-harness.fth tests/test_log_validation.py; $(RUN_MODE_END); \
	PIDF=$(BUILD)/log-validation.d/qemu.pid; $(QEMU_KILL); \
	trap '$(QEMU_KILL)' EXIT INT TERM HUP PIPE; set -e; $(PORTS_FREE) --recipe test-log-validation --base $(TEST_PORT_BASE); \
	echo "Running LOG-HARNESS disk validation gates..."; \
	timeout --foreground $(T_LOG_VALIDATION) python3 tests/test_log_validation.py \
		$$(($(TEST_PORT_BASE)+73)) both

# Host only: the decoder's image, header and dump are byte-identical
# to the decoder before the layout refactor (TASK_LOG_LAYOUT_REFACTOR).
test-log-decode-layout:
	@$(RUN_MODE) test-log-decode-layout --private tests/test_log_decode_layout.py; $(RUN_MODE_END); \
	echo "Running LOG decoder layout check..."; \
	python3 $(PRIVATE_REPO)/tests/test_log_decode_layout.py

# Run the INSTALL write-allowlist gate (Piece 1).
# Needs $(COMBINED): INSTALL is block-loaded off the catalog, not
# embedded, so the block store has to be attached.
# The loader device's 0x3310000 lies in the application region's usual
# slot: only valid at >= 52 MB, the writer not loaded in this run;
# test_install.py checks APP-BASE is not placed (private FUTURE-TODO 59, R3).
test-install: $(call FULL_ONLY,$(COMBINED) $(BOOTLOADER) $(VBR) $(IMAGE))
	@$(RUN_MODE) test-install --tree forth/dict/ahci.fth --reason 'needs the private vocabularies'; $(RUN_MODE_END); \
	cp $(COMBINED) $(COMBINED_IDE) || exit 1; \
	PIDF=$(BUILD)/test-install.pid; $(QEMU_KILL); \
	trap '$(QEMU_KILL)' EXIT INT TERM HUP PIPE; set -e; $(PORTS_FREE) --recipe test-install --base $(TEST_PORT_BASE); \
	PORT=$$(($(TEST_PORT_BASE)+3)); \
	echo "Running INSTALL allowlist test..."; \
	$(QEMU) -drive file=$(COMBINED),format=raw,if=floppy \
		-drive file=$(COMBINED_IDE),format=raw,if=ide,index=1 \
		-device loader,file=$(IMAGE),addr=0x3310000,force-raw=on \
		-serial tcp:127.0.0.1:$$PORT,server=on,wait=off \
		-display none -daemonize -pidfile $$PIDF; \
	sleep 2; \
	timeout --foreground $(T_INSTALL) python3 tests/test_install.py $$PORT

# VBR variant boot smoke (test manages its own QEMU; monitor on port+1)
test-vbr: $(VBR) $(KERNEL) $(IMAGE)
	@QPIDDIR=$(BUILD)/test-vbr.d; mkdir -p $$QPIDDIR; $(QEMU_KILL_DIR); \
	trap '$(QEMU_KILL_DIR)' EXIT INT TERM HUP PIPE; set -e; $(PORTS_FREE) --recipe test-vbr --base $(TEST_PORT_BASE); \
	echo "Running VBR variant boot smoke..."; \
	PORT=$$(($(TEST_PORT_BASE)+8)); \
	QEMU_PIDDIR=$$QPIDDIR timeout --foreground $(T_VBR) python3 tests/test_vbr_boot.py $$PORT

# G6 chain harness: live install + 4-leg boot matrix.
# Manages its own QEMU; monitor on port+1, so this target OWNS the
# two-port bracket +95/+96 (4595/4596).
#
# ALLOCATE BY BRACKET, NOT BY OFFSET. A target that spawns a
# monitor claims PORT..PORT+n, so grepping for the literal offset
# undercounts: +90 looks free but test_meta_does brackets 90/91/92.
# There are also two axes, and both must be checked -- Makefile
# allocations AND the `else 45xx` bare-run defaults in tests/,
# which a human debugging by hand will bind. +93 was the first
# choice and is free on the first axis only: 4593 is
# test_nfbuild_diag's default and 4594 is test_cortexm_boot's.
# +95/+96 is free on both. This paragraph is a rule, not a
# promise -- the previous version of this comment asserted that
# sharing +90 with test_meta_does was "safe because they never
# run concurrently," which is a condition nothing enforces.
#
# The grub-net prerequisite is DELIBERATE, not incidental: it
# guarantees build/tftp matches the current build. build-grub-net.sh
# rm -rf's and rebuilds the tree from combined.img, so re-staging is
# deterministic rather than accumulated state; combined.img was
# measured unchanged across test-install (the disk-writing target
# that precedes this one). Dropping the dep would permit a silently
# stale tree, which fails by misattribution -- the exact shape of
# the PXE-freshness incidents this project has already paid for.
# Known gap: nothing asserts WHICH tree booted; make ordering is
# the guarantee. See the docket's carried items.
test-g6: $(call FULL_ONLY,grub-net $(VBR) $(KERNEL))
	@$(RUN_MODE) test-g6 --tree forth/dict/ahci.fth --reason 'needs the private vocabularies'; $(RUN_MODE_END); \
	QPIDDIR=$(BUILD)/test-g6.d; mkdir -p $$QPIDDIR; $(QEMU_KILL_DIR); \
	trap '$(QEMU_KILL_DIR)' EXIT INT TERM HUP PIPE; set -e; $(PORTS_FREE) --recipe test-g6 --base $(TEST_PORT_BASE); \
	echo "Running G6 chain harness..."; \
	PORT=$$(($(TEST_PORT_BASE)+95)); \
	QEMU_PIDDIR=$$QPIDDIR timeout --foreground $(T_G6) python3 tests/test_g6_chain.py $$PORT

# Run full integration test
test-integration: $(COMBINED)
	@cp $(COMBINED) $(COMBINED_IDE)
	@PIDF=$(BUILD)/test-integration.pid; $(QEMU_KILL); \
	trap '$(QEMU_KILL)' EXIT INT TERM HUP PIPE; set -e; $(PORTS_FREE) --recipe test-integration --base $(TEST_PORT_BASE); \
	PORT=$$(($(TEST_PORT_BASE)+20)); \
	echo "Running full integration test..."; \
	$(QEMU) -drive file=$(COMBINED),format=raw,if=floppy \
		-drive file=$(COMBINED_IDE),format=raw,if=ide,index=1 \
		-serial tcp:127.0.0.1:$$PORT,server=on,wait=off \
		-display none -daemonize -pidfile $$PIDF; \
	sleep 2; \
	timeout --foreground $(T_INTEGRATION) python3 tests/test_full_integration.py $$PORT

# Run NE2000 network test (two QEMU instances)
test-network: $(COMBINED)
	@cp $(COMBINED) $(COMBINED_IDE)
	@QPIDDIR=$(BUILD)/test-network.d; mkdir -p $$QPIDDIR; $(QEMU_KILL_DIR); \
	trap '$(QEMU_KILL_DIR)' EXIT INT TERM HUP PIPE; set -e; $(PORTS_FREE) --recipe test-network --base $(TEST_PORT_BASE); \
	echo "Running NE2000 network test..."; \
	QEMU_PIDDIR=$$QPIDDIR timeout --foreground $(T_NETWORK) python3 tests/test_ne2000_network.py $$(($(TEST_PORT_BASE)+40))

# --- Defeated-backstop experiment build ---
# DICT_BACKSTOP=0 via -D so the in-loop string-laydown guard can be
# observed firing (tests/test_squote_laydown.py --backstop0).  The
# override is a build flag, never a source edit: a hand-edited
# equ 0 got committed at 9ae68d5.  Distinct image name; the kernel
# banner announces the defeated backstop at boot.

BACKSTOP0_KERNEL = $(BUILD)/kernel-backstop0.bin
BACKSTOP0_IMAGE = $(BUILD)/bmforth-backstop0.img

$(BACKSTOP0_KERNEL): $(SRC_KERNEL)/forth.asm $(EMBEDDED) | $(BUILD)
	$(NASM) -f bin -DDICT_BACKSTOP=0 -o $@ $<

$(BACKSTOP0_IMAGE): $(BOOTLOADER) $(BACKSTOP0_KERNEL)
	cat $(BOOTLOADER) $(BACKSTOP0_KERNEL) > $@

backstop0: $(BACKSTOP0_IMAGE)
	@echo "Defeated-backstop image: $(BACKSTOP0_IMAGE) ($$(stat -c%s $(BACKSTOP0_IMAGE)) bytes)"

# --- Planted-gap test build (private TASK_DICT_HOLE, ruling DH8) ---
# DICT_HOLE_PLANT / DICT_HOLE_END via -D: the kernel splits its kept map
# into the HP's UEFI low memory (type 1 to 58000h, one reserved page,
# type 1 59000h-88000h, the rest reserved) and fills the page with AAh,
# so QEMU boots the map the dictionary steps over. A build flag, never a
# source edit, and never shipped: only test-dict-hole boots it.
DICT_HOLE_KERNEL = $(BUILD)/kernel-hole.bin
DICT_HOLE_COMBINED = $(BUILD)/combined-hole.img
$(DICT_HOLE_KERNEL): $(SRC_KERNEL)/forth.asm $(EMBEDDED) | $(BUILD)
	$(NASM) -f bin -DDICT_HOLE_PLANT=0x58000 -DDICT_HOLE_END=0x88000 -o $@ $<
$(DICT_HOLE_COMBINED): $(BOOTLOADER) $(DICT_HOLE_KERNEL) $(BUILD)/.catalog.stamp
	cat $(BOOTLOADER) $(DICT_HOLE_KERNEL) $(BLOCKS) > $@
TEST_DICTHOLE_IMG = $(BUILD)/test-dict-hole.img
TEST_DICTHOLE_FTH = tests/forth/runner.fth tests/forth/dict-hole.fth
$(TEST_DICTHOLE_IMG): $(DICT_HOLE_COMBINED) tools/make-test-image.py tools/write-block.py $(TEST_DICTHOLE_FTH)
	@python3 tools/make-test-image.py $(DICT_HOLE_COMBINED) $@ $(TEST_DICTHOLE_FTH)
	@python3 tools/make-test-image.py --verify $(DICT_HOLE_COMBINED) $@
TEST_DICTHOLEB_IMG = $(BUILD)/test-dict-hole-b.img
TEST_DICTHOLEB_FTH = tests/forth/runner.fth tests/forth/dict-hole-b.fth
$(TEST_DICTHOLEB_IMG): $(DICT_HOLE_COMBINED) tools/make-test-image.py tools/write-block.py $(TEST_DICTHOLEB_FTH)
	@python3 tools/make-test-image.py $(DICT_HOLE_COMBINED) $@ $(TEST_DICTHOLEB_FTH)
	@python3 tools/make-test-image.py --verify $(DICT_HOLE_COMBINED) $@

# Block-cache reload gate (Bug #34): a cache HIT must not corrupt
# the neighbouring slot's cached block.  The script stages its own
# blocks into scratch copies of $(COMBINED) and launches QEMU
# itself (it must poke the image BEFORE boot).
test-block-reload: $(COMBINED)
	@QPIDDIR=$(BUILD)/test-block-reload.d; mkdir -p $$QPIDDIR; $(QEMU_KILL_DIR); \
	trap '$(QEMU_KILL_DIR)' EXIT INT TERM HUP PIPE; set -e; $(PORTS_FREE) --recipe test-block-reload --base $(TEST_PORT_BASE); \
	echo "Running block-cache reload test (Bug #34)..."; \
	PORT=$$(($(TEST_PORT_BASE)+95)); \
	QEMU_PIDDIR=$$QPIDDIR timeout --foreground $(T_BLOCK_RELOAD) python3 tests/test_block_reload.py $$PORT $(COMBINED)

# Block-cache eviction gate (TASK_BLK_EVICT_FIX): the LRU replaces the
# least recently used slot, and an eviction flush keeps the victim's slot
# index whether the writer refuses or succeeds.  A fixture writer and the
# ATA writer on scratch copies of $(COMBINED); the script launches QEMU.
test-blk-evict: $(COMBINED)
	@QPIDDIR=$(BUILD)/test-blk-evict.d; mkdir -p $$QPIDDIR; $(QEMU_KILL_DIR); \
	trap '$(QEMU_KILL_DIR)' EXIT INT TERM HUP PIPE; set -e; $(PORTS_FREE) --recipe test-blk-evict --base $(TEST_PORT_BASE); \
	echo "Running block-cache eviction test..."; \
	PORT=$$(($(TEST_PORT_BASE)+66)); \
	QEMU_PIDDIR=$$QPIDDIR timeout --foreground $(T_BLK_EVICT) python3 tests/test_blk_evict.py $$PORT $(COMBINED)

# Kernel BLOCK on a failed ATA read: "BLOCK READ FAIL <n>" and ABORT's
# route, never the old buffer (private TASK_KERNEL_BLOCK_READ_ERROR).
# Floppy + IDE scratch copies of $(COMBINED); the script launches QEMU.
test-block-read-error: $(COMBINED)
	@QPIDDIR=$(BUILD)/test-block-read-error.d; mkdir -p $$QPIDDIR; $(QEMU_KILL_DIR); \
	trap '$(QEMU_KILL_DIR)' EXIT INT TERM HUP PIPE; set -e; $(PORTS_FREE) --recipe test-block-read-error --base $(TEST_PORT_BASE); \
	echo "Running block read-error test..."; \
	PORT=$$(($(TEST_PORT_BASE)+7)); \
	QEMU_PIDDIR=$$QPIDDIR timeout --foreground $(T_BLOCK_READ_ERROR) python3 tests/test_block_read_error.py $$PORT $(COMBINED)

# xHCI vocab gate (docket step 2a): BAR64-MASK + PCI-BAR64@,
# block-loaded from forth/dict/xhci.fth via catalog THRU.  Needs
# block storage (combined image) AND the target device: -M pc
# pinned + -device qemu-xhci, same rationale as test-pci-typing
# (i440FX has no USB controller otherwise; the pin stops a q35
# default flip from silently changing the characterized bus).
# Step 4 fixture (design §4, 2026-09-15): usb-kbd gets id=kbd so the
# monitor can device_del it, and the QEMU HMP monitor is exposed over
# TCP so the suite can `sendkey` (the only way to make QEMU's keyboard
# produce a report) -- the discriminating experiment, not decoration.
# Monitor port: the design named +95, but +95 is test-block-reload's
# (observed above); +93 is unused and one below the serial port.
test-xhci: $(COMBINED)
	@PIDF=$(BUILD)/test-xhci.pid; $(QEMU_KILL); \
	trap '$(QEMU_KILL)' EXIT INT TERM HUP PIPE; set -e; $(PORTS_FREE) --recipe test-xhci --base $(TEST_PORT_BASE); \
	cp $(COMBINED) $(COMBINED_IDE); \
	echo "Running xHCI vocab test..."; \
	$(QEMU) -M pc -device qemu-xhci -device usb-kbd,id=kbd \
		-drive file=$(COMBINED),format=raw,if=floppy \
		-drive file=$(COMBINED_IDE),format=raw,if=ide,index=1 \
		-serial tcp:127.0.0.1:$$(($(TEST_PORT_BASE)+94)),server=on,wait=off \
		-monitor tcp:127.0.0.1:$$(($(TEST_PORT_BASE)+93)),server=on,wait=off \
		-display none -daemonize -pidfile $$PIDF; \
	sleep 2; \
	timeout --foreground $(T_XHCI) python3 -u tests/test_xhci.py $$(($(TEST_PORT_BASE)+94)) $(COMBINED) $$(($(TEST_PORT_BASE)+93))

# PCI-BAR gate, (bz) R2 (private docs/evidence/bz-base-finding-prereg-2026-09-27.md):
# block-loaded pci-bar.fth, instances of a class in scan order.  TWO
# intel-hda functions, so "never chosen implicitly" meets more than one
# instance (the HP has one).  Port +87 was unused.
test-pci-bar: $(COMBINED)
	@PIDF=$(BUILD)/test-pci-bar.pid; $(QEMU_KILL); \
	trap '$(QEMU_KILL)' EXIT INT TERM HUP PIPE; set -e; $(PORTS_FREE) --recipe test-pci-bar --base $(TEST_PORT_BASE); \
	cp $(COMBINED) $(COMBINED_IDE); \
	echo "Running PCI-BAR vocab test..."; \
	$(QEMU) -M pc -device intel-hda -device intel-hda \
		-drive file=$(COMBINED),format=raw,if=floppy \
		-drive file=$(COMBINED_IDE),format=raw,if=ide,index=1 \
		-serial tcp:127.0.0.1:$$(($(TEST_PORT_BASE)+87)),server=on,wait=off \
		-display none -daemonize -pidfile $$PIDF; \
	sleep 2; \
	timeout --foreground $(T_PCI_BAR) python3 -u tests/test_pci_bar.py $$(($(TEST_PORT_BASE)+87)) $(COMBINED)

# FIRSTBOOT wizard gate, docs/TASK_FORTHOS_FIRSTBOOT.md s.8 steps 1-3:
# block-loaded firstboot.fth, screens read through the monitor
# (pmemsave 0xB8000) because the wizard loop owns KEY.  Two fixtures:
# lan (rtl8139 driven, e1000 undriven, AHCI present) and offline (no
# NIC, PIIX IDE only -- the path three of four reference machines
# take).  Ports +88/+89 and +84/+85 were unused.
# Each fixture is ONE shell: a trap kills its QEMU (by pidfile) on any
# exit, INT, TERM or HUP.  SIGKILL cannot be trapped, so each run also
# first kills a QEMU left by a killed previous run (an orphan held the
# monitor port during development, 2026-09-29).
# Per-recipe test-invocation timeouts (seconds). A hung test is killed at its
# budget so the recipe fails in BOUNDED time instead of wedging (a per-recv
# timeout is not a test timeout — see §3b of docs/TASK_HARNESS_KILL_BY_PID.md).
# The hard kill propagates through `set -e` to the trap, which kills the QEMU
# by pidfile: no orphan, no held image lock. Derive each from the recipe's
# observed pass time with headroom; tune here, one greppable place.
# xhci: about 2x observed (2026-10-12): 3m58s, 319/319 with Phase 12,
# every read prompt-terminated. The old 120 s never measured a pass: it
# bounded the settle-and-gap reads (20+ minutes a run), and the cut-off
# read as a Phase 12 hang.
T_XHCI ?= 480
# pci-bar: about 2x observed (2026-10-12): 24s, 16/16, every read
# prompt-terminated (was 223s on settle-and-gap reads, 64 reads at ~3.3s;
# the earlier 90s never measured a pass).
T_PCI_BAR ?= 50

# QEMU_KILL — shared teardown for every daemonized test recipe: kill the PID
# in this recipe's pidfile (never a name pattern, which reaches other trees
# and other sessions — finding-harness-pkill-cross-worktree). Used via a trap
# so it fires on normal exit and on INT/TERM/HUP, plus once before launch to
# pre-clean a pidfile left by a SIGKILL'd previous run (SIGKILL can't be
# trapped). A stale pidfile names a dead PID that may since have been reused
# by an unrelated process, so the PID is killed only if it is a $(QEMU) that
# holds this tree's pidfile open (QEMU keeps it open and locked while alive;
# /proc/PID/fd shows the absolute path, which is unique per tree). Must stay
# free of single quotes: it is expanded inside trap '...'.
# The exe check accepts any qemu-system-* binary (batch 3b: test scripts
# start aarch64/arm QEMUs too); the pidfile-held-open check is what ties the
# PID to this tree and is unchanged.
# Known refusal (not fixed): the guard deletes the pidfile but leaves a real
# QEMU running when $(BUILD) (or QEMU_PIDDIR) is an absolute path, since
# "$(CURDIR)/$$PIDF" is then not the path QEMU holds open.
# See docs/TASK_HARNESS_KILL_BY_PID.md.
QEMU_KILL = if [ -f $$PIDF ]; then QPID=$$(cat $$PIDF 2>/dev/null); \
	case "$$(readlink /proc/$$QPID/exe)" in */qemu-system-*) \
	  if readlink /proc/$$QPID/fd/* 2>/dev/null | grep -qxF "$(CURDIR)/$$PIDF"; \
	  then kill -9 $$QPID 2>/dev/null; fi;; esac; rm -f $$PIDF; fi
# QEMU_KILL_DIR: for recipes whose test SCRIPT starts the QEMU(s) (batch 3b).
# The recipe sets QPIDDIR=$(BUILD)/<target>.d and exports it as QEMU_PIDDIR;
# the script passes -pidfile $QEMU_PIDDIR/<role>.pid for every QEMU it starts
# (tests/qemu_pid.py). Pre-clean and trap run QEMU_KILL over each one.
QEMU_KILL_DIR = for PIDF in $$QPIDDIR/*.pid; do [ -e "$$PIDF" ] || continue; $(QEMU_KILL); done
# Refuse to start on a taken port (TASK_PORT_REFUSAL_4C): every QEMU recipe
# runs this after its pre-clean and before any launch; it reads the ports
# from tools/qemu_ports.json and fails naming the first busy one.
PORTS_FREE ?= python3 tools/ports_free.py
# Budgets for the batch-3b recipes, about 2x observed (2026-10-04): vbr 39s,
# g6 613s, arm64-boot 354s; block-reload 12s (2026-10-12, prompt-terminated
# reads; was 64s). cortexm is provisional: its
# baseline fails before the ARM phase (2/5), so its full time is unknown.
T_VBR ?= 90
# .py step, py-a (about 2x observed 2026-10-04): survey 554s; carrier 6s and
# memdisk 16s (2026-10-12, prompt-terminated reads; were 37s and 122s). network: 439.5s in each of two full runs (2026-10-05,
# after its start_qemu_pair NameError was fixed); 447.6s in each of two runs (2026-10-13, NET-DATA:
# the ATA writer armed on both instances, 56 checks).
T_CARRIER ?= 15
T_MEMDISK ?= 35
T_SURVEY ?= 1100
T_NETWORK ?= 900
T_G6 ?= 1200
T_BLOCK_RELOAD ?= 25
# About 2x measured (2026-10-11): blk-evict 27 s, mirror 30 s, interp-abort
# 44 s, pad-move 17 s. A limit is never raised as a fix.
T_BLK_EVICT ?= 60
T_BLOCK_READ_ERROR ?= 60
T_MIRROR ?= 60
T_INTERP_ABORT ?= 90
T_PAD_MOVE ?= 40
# About 2x measured (2026-10-12): hal 13.7 s (three runs, slices 1 + 2).
T_HAL ?= 30
# About 2x measured: hal-match 17.4 s (2026-10-12, two boots, two runs; 18.8 s 10-13),
# hal-match-hp 12.7 s (2026-10-13, two runs; boots pxelinux -> memdisk, as the stick).
T_HAL_MATCH ?= 35
# About 2x measured: hal-net 9.9 s (2026-10-13, two boots, two runs).
T_HAL_NET ?= 20
T_HAL_MATCH_HP ?= 25
# About 2x measured (2026-10-12): uefi-boot 56.6 s (OVMF + SeaBIOS legs, each
# running HELLO-RUN, notepad's editor, PCI-TYPES and the phase-0 discovery
# words; 50.5 s before discovery, 17.7 s before the apps). 66.8 s (2026-10-13,
# two runs) with the firmware memory and range checks: 135.
T_UEFI_BOOT ?= 135
T_FAT32_READ ?= 240
T_PORT_STOP ?= 180
# About 2x measured (2026-10-12): uefi-netboot 12 s (three runs; grub-net staging included).
T_UEFI_NETBOOT ?= 30
T_ARM64_BOOT ?= 720
T_CORTEXM ?= 600
test-firstboot: $(call FULL_ONLY,$(COMBINED))
	@$(RUN_MODE) test-firstboot --tree forth/dict/ahci.fth --reason 'needs the private vocabularies'; $(RUN_MODE_END); \
	( PIDF=$(BUILD)/firstboot-lan.pid; $(QEMU_KILL); \
	trap '$(QEMU_KILL)' EXIT INT TERM HUP PIPE; \
	$(PORTS_FREE) --recipe test-firstboot --base $(TEST_PORT_BASE) || exit 1; \
	cp $(COMBINED) $(COMBINED_IDE); \
	echo "Running FIRSTBOOT wizard test (lan)..."; \
	$(QEMU) -M pc -nic none -device rtl8139 -device e1000 \
		-device ahci,id=ahci0 -device ne2k_pci \
		-drive file=$(COMBINED),format=raw,if=floppy \
		-drive file=$(COMBINED_IDE),format=raw,if=ide,index=1 \
		-serial tcp:127.0.0.1:$$(($(TEST_PORT_BASE)+88)),server=on,wait=off \
		-monitor tcp:127.0.0.1:$$(($(TEST_PORT_BASE)+89)),server=on,wait=off \
		-display none -daemonize -pidfile $$PIDF || exit 1; \
	sleep 2; \
	python3 tests/test_firstboot.py $$(($(TEST_PORT_BASE)+88)) $(COMBINED) \
		$$(($(TEST_PORT_BASE)+89)) lan $(COMBINED_IDE) ) && \
	( PIDF=$(BUILD)/firstboot-offline.pid; $(QEMU_KILL); \
	trap '$(QEMU_KILL)' EXIT INT TERM HUP PIPE; \
	cp $(COMBINED) $(COMBINED_IDE); \
	echo "Running FIRSTBOOT wizard test (offline)..."; \
	$(QEMU) -M pc -nic none \
		-drive file=$(COMBINED),format=raw,if=floppy \
		-drive file=$(COMBINED_IDE),format=raw,if=ide,index=1 \
		-serial tcp:127.0.0.1:$$(($(TEST_PORT_BASE)+84)),server=on,wait=off \
		-monitor tcp:127.0.0.1:$$(($(TEST_PORT_BASE)+85)),server=on,wait=off \
		-display none -daemonize -pidfile $$PIDF || exit 1; \
	sleep 2; \
	python3 tests/test_firstboot.py $$(($(TEST_PORT_BASE)+84)) $(COMBINED) \
		$$(($(TEST_PORT_BASE)+85)) offline $(COMBINED_IDE) )

# S"/."/ABORT" laydown suite (crafts blocks in buffer memory; no
# block storage image needed, same tier as test-dict-bounds).
test-squote-laydown: $(ACTIVE_IMAGE)
	@PIDF=$(BUILD)/test-squote-laydown.pid; $(QEMU_KILL); \
	trap '$(QEMU_KILL)' EXIT INT TERM HUP PIPE; set -e; $(PORTS_FREE) --recipe test-squote-laydown --base $(TEST_PORT_BASE); \
	PORT=$$(($(TEST_PORT_BASE)+98)); \
	echo "Running S\"-laydown test..."; \
	$(QEMU) -drive file=$(ACTIVE_IMAGE),format=raw,if=floppy \
		-serial tcp:127.0.0.1:$$PORT,server=on,wait=off \
		-display none -daemonize -pidfile $$PIDF; \
	sleep 2; \
	timeout --foreground $(T_SQUOTE_LAYDOWN) python3 tests/test_squote_laydown.py $$PORT $(ACTIVE_IMAGE)

# Same suite against the defeated-backstop image: observes the
# in-loop DICT_LIMIT guard firing (unreachable in normal builds).
test-squote-laydown-backstop0: $(BACKSTOP0_IMAGE)
	@PIDF=$(BUILD)/test-squote-laydown-backstop0.pid; $(QEMU_KILL); \
	trap '$(QEMU_KILL)' EXIT INT TERM HUP PIPE; set -e; $(PORTS_FREE) --recipe test-squote-laydown-backstop0 --base $(TEST_PORT_BASE); \
	PORT=$$(($(TEST_PORT_BASE)+99)); \
	echo "Running S\"-laydown --backstop0 test..."; \
	$(QEMU) -drive file=$(BACKSTOP0_IMAGE),format=raw,if=floppy \
		-serial tcp:127.0.0.1:$$PORT,server=on,wait=off \
		-display none -daemonize -pidfile $$PIDF; \
	sleep 2; \
	timeout --foreground $(T_SQUOTE_BACKSTOP0) python3 tests/test_squote_laydown.py $$PORT $(BACKSTOP0_IMAGE) --backstop0

# --- Debug flush targets ---

DEBUG_KERNEL = $(BUILD)/kernel-debug.bin
DEBUG_IMAGE = $(BUILD)/bmforth-debug.img

$(DEBUG_KERNEL): $(SRC_KERNEL)/forth.asm $(EMBEDDED) | $(BUILD)
	$(NASM) -f bin -DDEBUG_FLUSH -o $@ $<

$(DEBUG_IMAGE): $(BOOTLOADER) $(DEBUG_KERNEL)
	cat $(BOOTLOADER) $(DEBUG_KERNEL) > $@

DEBUG_COMBINED = $(BUILD)/combined-debug.img
DEBUG_COMBINED_IDE = $(BUILD)/combined-debug-ide.img

test-flush: $(DEBUG_IMAGE) $(BUILD)/.catalog.stamp
	@cat $(DEBUG_IMAGE) $(BLOCKS) > $(DEBUG_COMBINED)
	@cp $(DEBUG_COMBINED) $(DEBUG_COMBINED_IDE)
	@PIDF=$(BUILD)/test-flush.pid; $(QEMU_KILL); \
	trap '$(QEMU_KILL)' EXIT INT TERM HUP PIPE; set -e; $(PORTS_FREE) --recipe test-flush --base $(TEST_PORT_BASE); \
	PORT=$$(($(TEST_PORT_BASE)+50)); \
	echo "Running flush stress test..."; \
	$(QEMU) -drive file=$(DEBUG_COMBINED),format=raw,if=floppy \
		-drive file=$(DEBUG_COMBINED_IDE),format=raw,if=ide,index=1 \
		-serial tcp:127.0.0.1:$$PORT,server=on,wait=off \
		-display none -daemonize -pidfile $$PIDF; \
	sleep 2; \
	timeout --foreground $(T_FLUSH) python3 tests/test_flush_stress.py $$PORT

# Lint Forth source (vocabulary files + kernel assembly)
lint:
	@python3 tools/lint-forth.py forth/dict/*.fth
	@python3 tools/lint-forth.py --asm $(SRC_KERNEL)/forth.asm

# Run ARM64 boot test (cross-compile + QEMU raspi3b)
# In make test (private TASK_TWO_OVER: it carries TARGET-ARM64's 2OVER
# check). Skipped, not passed, without the private vocabularies or
# qemu-system-aarch64.
test-arm64-boot: $(call FULL_ONLY,$(COMBINED))
	@$(RUN_MODE) test-arm64-boot --private forth/dict/meta-compiler.fth forth/dict/arm64-asm.fth forth/dict/target-arm64.fth --tree forth/dict/meta-compiler.fth forth/dict/arm64-asm.fth forth/dict/target-arm64.fth; $(RUN_MODE_END); \
	if ! command -v qemu-system-aarch64 >/dev/null 2>&1; then \
		echo "SKIPPED (environment: qemu-system-aarch64 absent): test-arm64-boot"; \
		exit 0; \
	fi; \
	cp $(COMBINED) $(COMBINED_IDE); \
	QPIDDIR=$(BUILD)/test-arm64-boot.d; mkdir -p $$QPIDDIR; $(QEMU_KILL_DIR); \
	trap '$(QEMU_KILL_DIR)' EXIT INT TERM HUP PIPE; set -e; $(PORTS_FREE) --recipe test-arm64-boot --base $(TEST_PORT_BASE); \
	echo "Running ARM64 boot test..."; \
	PORT=$$(($(TEST_PORT_BASE)+50)); \
	QEMU_PIDDIR=$$QPIDDIR timeout --foreground $(T_ARM64_BOOT) python3 tests/test_arm64_boot.py $$PORT

# test-meta-b6b: test-meta's one fixture that boots a META-COMPILE-X86-BOOT
# kernel, in make test because it carries TARGET-X86's 2OVER check
# (private TASK_TWO_OVER). test-meta (all six, about 30 min) stays outside
# the sweep. Skipped, not passed, without the private script or
# vocabularies.
test-meta-b6b: $(call FULL_ONLY,$(COMBINED))
	@$(RUN_MODE) test-meta-b6b --private tests/test_meta_b6b.py forth/dict/meta-compiler.fth forth/dict/target-x86.fth --tree tests/test_meta_b6b.py forth/dict/meta-compiler.fth forth/dict/target-x86.fth; $(RUN_MODE_END); \
	$(MAKE) --no-print-directory test-meta META_FIXTURES=test_meta_b6b

# A public clone's make test skips, never drops (private
# TASK_PUBLIC_CLONE_SUITE): a clone of HEAD in a mktemp directory, no
# private repo beside it, host only. PUBLIC_CLONE_PATCH (a `git diff HEAD`
# file) is applied to the clone first: the green gate before a commit.
PUBLIC_CLONE_PATCH ?=
test-public-clone:
	@echo "Running public-clone test..."
	@python3 tests/test_public_clone.py $(PUBLIC_CLONE_PATCH)

# Run Cortex-M33 boot test (cross-compile + QEMU mps2-an505)
test-cortexm: $(COMBINED)
	@cp $(COMBINED) $(COMBINED_IDE)
	@QPIDDIR=$(BUILD)/test-cortexm.d; mkdir -p $$QPIDDIR; $(QEMU_KILL_DIR); \
	trap '$(QEMU_KILL_DIR)' EXIT INT TERM HUP PIPE; set -e; $(PORTS_FREE) --recipe test-cortexm --base $(TEST_PORT_BASE); \
	echo "Running Cortex-M33 boot test..."; \
	PORT=$$(($(TEST_PORT_BASE)+60)); \
	QEMU_PIDDIR=$$QPIDDIR timeout --foreground $(T_CORTEXM) python3 tests/test_cortexm_boot.py $$PORT

# Run AHCI write test (ICH9-AHCI + scratch disk)
# Timeout budget: about 2x the observed 129s (2026-10-04).
T_AHCI_WRITE ?= 260
# No "vocab absent" check: without ahci.fth the image build fails first, which is the intended loud failure.
AHCI_SCRATCH = $(BUILD)/ahci-scratch.img
$(AHCI_SCRATCH): | $(BUILD)
	dd if=/dev/zero of=$(AHCI_SCRATCH) bs=512 count=2048 2>/dev/null

test-ahci-write: $(COMBINED) $(AHCI_SCRATCH)
	@if [ ! -f tests/test_ahci_write.py ]; then \
		echo "SKIPPED: test-ahci-write: private test absent (tests/test_ahci_write.py)"; \
		exit 0; \
	fi; \
	PIDF=$(BUILD)/test-ahci-write.pid; $(QEMU_KILL); \
	trap '$(QEMU_KILL)' EXIT INT TERM HUP PIPE; set -e; $(PORTS_FREE) --recipe test-ahci-write --base $(TEST_PORT_BASE); \
	cp $(COMBINED) $(COMBINED_IDE); \
	echo "Running AHCI write test..."; \
	PORT=$$(($(TEST_PORT_BASE)+75)); \
	$(QEMU) \
		-drive file=$(COMBINED),format=raw,if=floppy \
		-drive file=$(COMBINED_IDE),format=raw,if=ide,index=1 \
		-drive file=$(AHCI_SCRATCH),format=raw,if=none,id=sata0 \
		-device ich9-ahci,id=ahci0 \
		-device ide-hd,drive=sata0,bus=ahci0.0 \
		-serial tcp:127.0.0.1:$$PORT,server=on,wait=off \
		-display none -daemonize -pidfile $$PIDF; \
	sleep 3; \
	timeout --foreground $(T_AHCI_WRITE) python3 tests/test_ahci_write.py $$PORT

# Run pipeline integration test (offline; private TASK_PIPELINE_SKIPS).
# The test is private, run from PRIVATE_REPO; the translator is built
# first (the public copy, as test-pipeline-e2e). SKIPPED in public mode;
# PRIVATE_REPO set and the test absent fails.
test-pipeline:
	@echo "Running pipeline integration test..."
	@$(RUN_MODE) test-pipeline --private tests/test_pipeline_integration.py; $(RUN_MODE_END); \
	if [ -f tools/translator/Makefile ]; then \
		$(MAKE) -s -C tools/translator >/dev/null || exit 1; \
	fi; \
	PRIVATE_REPO='$(PRIVATE_REPO)' PRIVATE_REPO_ORIGIN='$(origin PRIVATE_REPO)' \
	python3 $(PRIVATE_REPO)/tests/test_pipeline_integration.py

# UBT translator's own suite (24 binaries, ~300 checks, ~12 s).  Not
# in `test:` -- its output grammar (`TEST: name PASS`) is not the
# sweep's (`PASS: name`), and the headline is one grammar counted once
# from one log.  Nightly target; the schedule is HELD until the PE32+
# path has a red for the offset-00 case (see test_make_wiring.py).
# tools/translator/ is gitignored here and tracked in
# forthos-vocabularies: a public clone names this capability but does
# not ship it, and says so instead of failing on a missing directory.
# UBT end to end (private TASK_PIPELINE_E2E_REWRITE): translate i8042prt.sys,
# catalog the vocabulary in a fixture image under build/pipeline-e2e.d, find
# it with CATALOG-FIND, load it, call a translated port word. SKIPPED in
# public mode (tests/run_mode.py); in private mode the translator absent,
# or the binary absent or not its sha256, fails.
T_PIPELINE_E2E ?= 300
# The translated driver: ReactOS 0.4.15 x86's i8042prt.sys, kept out of
# every repo (private tools/translator/tests/data/README-i8042prt.md).
I8042PRT_SHA256 = 031ba298a2ded32a6d664afa46e8be2919d28b83bc1badf14d0e17aeddb16515
test-pipeline-e2e: $(call FULL_ONLY,$(COMBINED))
	@$(RUN_MODE) test-pipeline-e2e --private tests/test_pipeline_e2e.py --tree tools/translator/Makefile; $(RUN_MODE_END); \
	f=tools/translator/tests/data/i8042prt.sys; \
	if [ "$$(sha256sum $$f 2>/dev/null | cut -d' ' -f1)" != $(I8042PRT_SHA256) ]; then \
		echo "FAIL: private mode: $$f absent or not sha256 $(I8042PRT_SHA256):"; \
		echo "  the i8042prt.sys of the ReactOS 0.4.15 x86 build (FileVersion 42.4.15), in no repo;"; \
		echo "  see tools/translator/tests/data/README-i8042prt.md (private repo)"; \
		exit 1; \
	fi; \
	$(MAKE) -s -C tools/translator >/dev/null; \
	PIDF=$(BUILD)/pipeline-e2e.d/qemu.pid; $(QEMU_KILL); \
	trap '$(QEMU_KILL)' EXIT INT TERM HUP PIPE; set -e; $(PORTS_FREE) --recipe test-pipeline-e2e --base $(TEST_PORT_BASE); \
	echo "Running UBT end-to-end (translated vocabulary from blocks) gates..."; \
	timeout --foreground $(T_PIPELINE_E2E) python3 $(PRIVATE_REPO)/tests/test_pipeline_e2e.py $$(($(TEST_PORT_BASE)+113))

# The net console flushes on LF, not on the caller's DL (private
# TASK_NET_FLUSH_LF). No NIC: the TX pointers aim at RAM the test allots.
T_NET_FLUSH_LF ?= 120
test-net-flush-lf: $(COMBINED)
	@PIDF=$(BUILD)/net-flush-lf.d/qemu.pid; $(QEMU_KILL); \
	trap '$(QEMU_KILL)' EXIT INT TERM HUP PIPE; set -e; $(PORTS_FREE) --recipe test-net-flush-lf --base $(TEST_PORT_BASE); \
	echo "Running net console LF flush gates..."; \
	timeout --foreground $(T_NET_FLUSH_LF) python3 tests/test_net_flush_lf.py $$(($(TEST_PORT_BASE)+114))

# test-console-band: the console as window 0 (private TASK_CONSOLE_BAND,
# DESIGN_WINDOW_FOCUS step 1). CON-REGION bounds the scroll, MORE, PAGE and
# backspace to a band; the WINDOW vocabulary's table and accessors. The
# screen is read back at FB-BASE on a BIOS boot.
T_CONSOLE_BAND ?= 120
test-console-band: $(COMBINED)
	@PIDF=$(BUILD)/console-band.d/qemu.pid; $(QEMU_KILL); \
	trap '$(QEMU_KILL)' EXIT INT TERM HUP PIPE; set -e; $(PORTS_FREE) --recipe test-console-band --base $(TEST_PORT_BASE); \
	echo "Running console band gates..."; \
	timeout --foreground $(T_CONSOLE_BAND) python3 tests/test_console_band.py $$(($(TEST_PORT_BASE)+115))

# test-window-focus: Ctrl+W moves the keys and the cursor between windows
# (private TASK_WINDOW_FOCUS, DESIGN_WINDOW_FOCUS step 2): the kernel's
# FOCUS-HOOK, FOCUS-SWITCH and FOCUS-BUSY, WINDOW's key handlers, a form in
# a window, NOTEPAD's editor. Keys over serial and PS/2 (monitor sendkey).
T_WINDOW_FOCUS ?= 240
test-window-focus: $(COMBINED)
	@PIDF=$(BUILD)/window-focus.d/qemu.pid; $(QEMU_KILL); \
	trap '$(QEMU_KILL)' EXIT INT TERM HUP PIPE; set -e; $(PORTS_FREE) --recipe test-window-focus --base $(TEST_PORT_BASE); \
	echo "Running window focus gates..."; \
	timeout --foreground $(T_WINDOW_FOCUS) python3 tests/test_window_focus.py $$(($(TEST_PORT_BASE)+118)) $$(($(TEST_PORT_BASE)+119))

# test-free-boot: the free image (make free; EMBED_VOCABS_FREE embeds
# NOTEPAD) boots to ok, every embedded line resolves, NOTEPAD is loaded
# (private TASK_WINDOW_FOCUS). No other test boots it.
T_FREE_BOOT ?= 120
test-free-boot: $(IMAGE_FREE)
	@PIDF=$(BUILD)/free-boot.d/qemu.pid; $(QEMU_KILL); \
	trap '$(QEMU_KILL)' EXIT INT TERM HUP PIPE; set -e; $(PORTS_FREE) --recipe test-free-boot --base $(TEST_PORT_BASE); \
	echo "Running free image boot gates..."; \
	timeout --foreground $(T_FREE_BOOT) python3 tests/test_free_boot.py $$(($(TEST_PORT_BASE)+120)) $(IMAGE_FREE)

# test-search-order: ALSO and USING on a full search order refuse with
# SEARCH ORDER FULL instead of dropping the top entry (private
# TASK_ALSO_FULL, part a).
T_SEARCH_ORDER ?= 120
test-search-order: $(COMBINED)
	@PIDF=$(BUILD)/search-order.d/qemu.pid; $(QEMU_KILL); \
	trap '$(QEMU_KILL)' EXIT INT TERM HUP PIPE; set -e; $(PORTS_FREE) --recipe test-search-order --base $(TEST_PORT_BASE); \
	echo "Running search order gates..."; \
	timeout --foreground $(T_SEARCH_ORDER) python3 tests/test_search_order.py $$(($(TEST_PORT_BASE)+121))

# test-abort-routes: ABORT and a fired ABORT" go through abort_common (a
# load they stop rolls back; the embedded stream says EMBED ABORTED), and a
# Ctrl+C read by KEY leaves the console's next line alone (private
# TASK_ABORT_ROUTES).
T_ABORT_ROUTES ?= 300
test-abort-routes: $(call FULL_ONLY,$(COMBINED))
	@$(RUN_MODE) test-abort-routes --tree forth/dict/ahci.fth --reason 'needs the private vocabularies'; $(RUN_MODE_END); \
	PIDF=$(BUILD)/abort-routes.d/qemu.pid; $(QEMU_KILL); \
	trap '$(QEMU_KILL)' EXIT INT TERM HUP PIPE; set -e; $(PORTS_FREE) --recipe test-abort-routes --base $(TEST_PORT_BASE); \
	echo "Running abort route gates..."; \
	timeout --foreground $(T_ABORT_ROUTES) python3 tests/test_abort_routes.py $$(($(TEST_PORT_BASE)+122))

# test-vocab-dedup: LOAD-VOCAB of a vocabulary already present adds
# nothing; dictionary headers counted by pmemsave (docs/TASK_VOCAB_DEDUP.md).
T_VOCAB_DEDUP ?= 300
test-vocab-dedup: $(COMBINED) $(call FULL_ONLY,$(IMAGE_CARD) $(IMAGE_UNGUARDED))
	@PIDF=$(BUILD)/vocab-dedup.d/qemu.pid; $(QEMU_KILL); \
	trap '$(QEMU_KILL)' EXIT INT TERM HUP PIPE; set -e; $(PORTS_FREE) --recipe test-vocab-dedup --base $(TEST_PORT_BASE); \
	echo "Running vocab dedup gates..."; \
	PRIVATE_REPO='$(PRIVATE_REPO)' PRIVATE_REPO_ORIGIN='$(origin PRIVATE_REPO)' \
	timeout --foreground $(T_VOCAB_DEDUP) python3 tests/test_vocab_dedup.py $$(($(TEST_PORT_BASE)+123))

# test-phys-refuse: AHCI, RTL8168 and NTFS refuse a DMA buffer PHYS-ALLOC
# refused (0) instead of using address 0; low memory is the witness
# (private TASK_PHYS_CEILING). The free kernel, the drivers from blocks.
T_PHYS_REFUSE ?= 300
test-phys-refuse: $(IMAGE_FREE) $(COMBINED)
	@PIDF=$(BUILD)/phys-refuse.d/qemu.pid; $(QEMU_KILL); \
	trap '$(QEMU_KILL)' EXIT INT TERM HUP PIPE; set -e; $(PORTS_FREE) --recipe test-phys-refuse --base $(TEST_PORT_BASE); \
	echo "Running DMA buffer refusal gates..."; \
	PRIVATE_REPO='$(PRIVATE_REPO)' PRIVATE_REPO_ORIGIN='$(origin PRIVATE_REPO)' \
	timeout --foreground $(T_PHYS_REFUSE) python3 tests/test_phys_refuse.py $$(($(TEST_PORT_BASE)+124))

# test-window-forms: a form per window, kept in the window's own area,
# Ctrl+W around the windows with a key handler (private TASK_WINDOW_STEP3A).
# Its own fixture catalog under build/window-forms.d.
T_WINDOW_FORMS ?= 300
test-window-forms: $(COMBINED)
	@PIDF=$(BUILD)/window-forms.d/qemu.pid; $(QEMU_KILL); \
	trap '$(QEMU_KILL)' EXIT INT TERM HUP PIPE; set -e; $(PORTS_FREE) --recipe test-window-forms --base $(TEST_PORT_BASE); \
	echo "Running window form gates..."; \
	timeout --foreground $(T_WINDOW_FORMS) python3 tests/test_window_forms.py $$(($(TEST_PORT_BASE)+125))

# test-mouse-ui: the mouse in forms. PS2-MOUSE's MOUSE-INIT, the kernel's
# click latch and MOUSE-KEY, MOUSE-UI's pointer, hit-testing and clicks,
# driven by PS/2 packets from the monitor's mouse_move and mouse_button.
T_MOUSE_UI ?= 240
test-mouse-ui: $(COMBINED)
	@PIDF=$(BUILD)/mouse-ui.d/qemu.pid; $(QEMU_KILL); \
	trap '$(QEMU_KILL)' EXIT INT TERM HUP PIPE; set -e; $(PORTS_FREE) --recipe test-mouse-ui --base $(TEST_PORT_BASE); \
	echo "Running mouse gates..."; \
	timeout --foreground $(T_MOUSE_UI) python3 tests/test_mouse_ui.py $$(($(TEST_PORT_BASE)+140)) $$(($(TEST_PORT_BASE)+141))

# test-read-flags: a failed AHCI read is reported, not taken as data, by
# GPT-PARTS, AHCI's BLOCK, SEND-RUN and FB-OPEN-FILE (private
# TASK_READ_FLAGS). The tracked fixture from PRIVATE_REPO, hash-checked,
# behind blkdebug; SKIPPED in public mode.
T_READ_FLAGS ?= 300
test-read-flags: $(COMBINED)
	@PIDF=$(BUILD)/read-flags.d/qemu.pid; $(QEMU_KILL); \
	trap '$(QEMU_KILL)' EXIT INT TERM HUP PIPE; set -e; $(PORTS_FREE) --recipe test-read-flags --base $(TEST_PORT_BASE); \
	echo "Running read failure flag gates..."; \
	PRIVATE_REPO='$(PRIVATE_REPO)' PRIVATE_REPO_ORIGIN='$(origin PRIVATE_REPO)' \
	timeout --foreground $(T_READ_FLAGS) python3 tests/test_read_flags.py $$(($(TEST_PORT_BASE)+126))

# test-double-cell: 2DROP 2DUP 2SWAP 2OVER against Forth-83 13.2, and
# RL-VAR's recorded name (private TASK_TWO_OVER). 2ROT 2@ 2! are optional
# and absent: reported, not counted.
T_DOUBLE_CELL ?= 120
test-double-cell: $(COMBINED)
	@PIDF=$(BUILD)/double-cell.d/qemu.pid; $(QEMU_KILL); \
	trap '$(QEMU_KILL)' EXIT INT TERM HUP PIPE; set -e; $(PORTS_FREE) --recipe test-double-cell --base $(TEST_PORT_BASE); \
	echo "Running double-cell word gates..."; \
	timeout --foreground $(T_DOUBLE_CELL) python3 tests/test_double_cell.py $$(($(TEST_PORT_BASE)+116))

# test-forth83: the FORTH83 checks that need the host (private
# TASK_FORTH83_VOCAB): UM/MOD's abort, SPACES and SEE output, TIB at the
# prompt, a MIRROR image across a reboot. The other 33 run in the machine
# (test-forth, tests/forth/forth83.fth). Carries see1_RED (XFAIL).
T_FORTH83 ?= 240
test-forth83: $(COMBINED)
	@PIDF=$(BUILD)/forth83.d/qemu.pid; $(QEMU_KILL); \
	trap '$(QEMU_KILL)' EXIT INT TERM HUP PIPE; set -e; $(PORTS_FREE) --recipe test-forth83 --base $(TEST_PORT_BASE); \
	echo "Running FORTH83 gates..."; \
	PRIVATE_REPO='$(PRIVATE_REPO)' PRIVATE_REPO_ORIGIN='$(origin PRIVATE_REPO)' \
	timeout --foreground $(T_FORTH83) python3 tests/test_forth83.py $$(($(TEST_PORT_BASE)+117))

# test-forth: the in-machine runner (TASK_FORTH_TEST_RUNNER). Boots a copy
# of build/test.img, types the start line the build wrote beside it, waits
# for every suite in tests/forth/expected.txt (or a FAIL/ABORT, or the
# timeout), kills its QEMU by PID and compares the RESULT lines.
T_FORTH ?= 180
test-forth: $(TEST_IMG)
	@PIDF=$(BUILD)/forth.d/qemu.pid; $(QEMU_KILL); \
	trap '$(QEMU_KILL)' EXIT INT TERM HUP PIPE; set -e; $(PORTS_FREE) --recipe test-forth --base $(TEST_PORT_BASE); \
	echo "Running in-machine Forth suites..."; \
	timeout --foreground $(T_FORTH) python3 tests/forth_launch.py $(TEST_IMG) $(COMBINED) tests/forth/expected.txt $$(($(TEST_PORT_BASE)+135)) 150

# test-pubvocab (private TASK_X64_FIRST_LEAF 69d, owner ruling S1): the
# suites of the public vocabularies SHA256, RTC and MACHINE, an image of
# their own, so a public clone runs them. CPUINFO's suite joined it in
# private TASK_CPU_FEATURES (slice 1). Each file's PRELOAD line reads
# its vocabulary in; the image holds nothing else, so no other suite's
# ROOM line moves.
TEST_PUBVOCAB_IMG = $(BUILD)/test-pubvocab.img
TEST_PUBVOCAB_FTH = tests/forth/runner.fth tests/forth/sha256.fth tests/forth/rtc.fth tests/forth/machine.fth tests/forth/card-guard.fth tests/forth/cpuinfo.fth tests/forth/cipher.fth
$(TEST_PUBVOCAB_IMG): $(COMBINED) tools/make-test-image.py tools/write-block.py $(TEST_PUBVOCAB_FTH)
	@python3 tools/make-test-image.py --card $(COMBINED) $@ $(TEST_PUBVOCAB_FTH)
	@python3 tools/make-test-image.py --verify $(COMBINED) $@
# The image is built with --card, and booted twice more with the card's one
# line typed on the machine's keyboard (the launcher's --keys): Enter
# released after 100 ms, and held 2 s. A key's release must not reach a
# case: RUN-CARD waits for the keyboard to go quiet first.
T_PUBVOCAB ?= 120
test-pubvocab: $(TEST_PUBVOCAB_IMG)
	@PIDF=$(BUILD)/test-pubvocab.d/qemu.pid; $(QEMU_KILL); \
	trap '$(QEMU_KILL)' EXIT INT TERM HUP PIPE; set -e; $(PORTS_FREE) --recipe test-pubvocab --base $(TEST_PORT_BASE); \
	echo "Running in-machine suites, the public vocabularies SHA256, RTC, MACHINE, CPUINFO..."; \
	timeout --foreground $(T_PUBVOCAB) sh -c 'bad=0; \
	python3 tests/forth_launch.py $(TEST_PUBVOCAB_IMG) $(COMBINED) tests/forth/pubvocab-expected.txt $$(($(TEST_PORT_BASE)+147)) 40 || bad=1; \
	python3 tests/forth_launch.py $(TEST_PUBVOCAB_IMG) $(COMBINED) tests/forth/pubvocab-expected.txt $$(($(TEST_PORT_BASE)+147)) 40 --start $(TEST_PUBVOCAB_IMG).card --keys 100 || bad=1; \
	python3 tests/forth_launch.py $(TEST_PUBVOCAB_IMG) $(COMBINED) tests/forth/pubvocab-expected.txt $$(($(TEST_PORT_BASE)+147)) 40 --start $(TEST_PUBVOCAB_IMG).card --keys 2000 || bad=1; \
	if [ $$bad = 0 ]; then echo "test-pubvocab: PASS (3 boots)"; else echo "test-pubvocab: FAIL"; fi; exit $$bad'

# test-forth-net: suite HAL-NET, the binding layer's receive contract
# (NET-RECV, bound by NE2K-NET-BIND), an image of its own, so no suite of
# test-forth's image moves its ROOM line. The launcher's --net gives the
# machine one NE2000 on QEMU's own network, whose gateway answers ARP.
TEST_FORTH_NET_IMG = $(BUILD)/test-forth-net.img
TEST_FORTH_NET_FTH = tests/forth/runner.fth tests/forth/hal-net.fth
$(TEST_FORTH_NET_IMG): $(COMBINED) tools/make-test-image.py tools/write-block.py $(TEST_FORTH_NET_FTH)
	@python3 tools/make-test-image.py $(COMBINED) $@ $(TEST_FORTH_NET_FTH)
	@python3 tools/make-test-image.py --verify $(COMBINED) $@
T_FORTH_NET ?= 120
test-forth-net: $(TEST_FORTH_NET_IMG)
	@PIDF=$(BUILD)/test-forth-net.d/qemu.pid; $(QEMU_KILL); \
	trap '$(QEMU_KILL)' EXIT INT TERM HUP PIPE; set -e; $(PORTS_FREE) --recipe test-forth-net --base $(TEST_PORT_BASE); \
	echo "Running in-machine suite HAL-NET..."; \
	timeout --foreground $(T_FORTH_NET) python3 tests/forth_launch.py $(TEST_FORTH_NET_IMG) $(COMBINED) tests/forth/hal-net-expected.txt $$(($(TEST_PORT_BASE)+150)) 60 --net

# test-forth-gfx: the pixel words' suites (private TASK_VECTOR_GRAPHICS),
# each image its own, so no suite of another image moves its ROOM line.
# Suite VGA-GFX: VGA-GRAPHICS sets a mode on QEMU's Bochs card, and
# VGA-CLEAR and VGA-HLINE are read back from the card's memory.
TEST_FORTH_VGA_IMG = $(BUILD)/test-forth-vga.img
TEST_FORTH_VGA_FTH = tests/forth/runner.fth tests/forth/vga-graphics.fth
$(TEST_FORTH_VGA_IMG): $(COMBINED) tools/make-test-image.py tools/write-block.py $(TEST_FORTH_VGA_FTH)
	@python3 tools/make-test-image.py $(COMBINED) $@ $(TEST_FORTH_VGA_FTH)
	@python3 tools/make-test-image.py --verify $(COMBINED) $@
# Suite HAL-GFX: the binding layer's pixel contract (GFX-PIXEL and the
# rest, bound by GFX-FB-BIND to a back-buffer in RAM), an image of its
# own, booted as a BIOS vbe boot (the launcher's --vbe: pxelinux and
# memdisk, as test-vbe-boot's V leg), where FB-ADDR names a framebuffer.
# Suite UI-LOOK, the image's last (private TASK_UI_LOOK): the shared screen
# parts' graphics look draws a form's button and checkbox where a click
# finds them, and LOOK-OFF gives the text back. The UEFI image below ends
# with the same suite; the text boot's image, FB-WC-NOFB's, with suite
# UI-LOOK-TEXT: without a framebuffer LOOK-ON is false.
TEST_FORTH_GFX_IMG = $(BUILD)/test-forth-gfx.img
TEST_FORTH_GFX_FTH = tests/forth/runner.fth tests/forth/fb-wc-boot.fth tests/forth/hal-gfx.fth tests/forth/gfx-bind-wc.fth tests/forth/ui-look.fth
$(TEST_FORTH_GFX_IMG): $(COMBINED) tools/make-test-image.py tools/write-block.py $(TEST_FORTH_GFX_FTH)
	@python3 tools/make-test-image.py $(COMBINED) $@ $(TEST_FORTH_GFX_FTH)
	@python3 tools/make-test-image.py --verify $(COMBINED) $@
# Suite VECTOR: the drawing words (vector.fth: LINE, RECT, CIRCLE,
# POLYLINE and the rest) on that contract, an image of its own, booted
# the same way; every pixel is read back from GFX-FB's back-buffer.
TEST_FORTH_VEC_IMG = $(BUILD)/test-forth-vec.img
TEST_FORTH_VEC_FTH = tests/forth/runner.fth tests/forth/vector.fth
$(TEST_FORTH_VEC_IMG): $(COMBINED) tools/make-test-image.py tools/write-block.py $(TEST_FORTH_VEC_FTH)
	@python3 tools/make-test-image.py $(COMBINED) $@ $(TEST_FORTH_VEC_FTH)
	@python3 tools/make-test-image.py --verify $(COMBINED) $@
# The UEFI leg (private TASK_VECTOR_GRAPHICS slice 1b): one image, booted
# under OVMF through GRUB and multiboot2 (the launcher's --uefi), where the
# kernel reports the firmware's framebuffer in FB-ADDR. Suite HAL-GFX-UEFI
# holds HAL-GFX's cases for a console panel at 0 0 and hides the panel;
# suite VECTOR, the same file as on the BIOS leg, then draws where it was;
# suite GFX-CON shows it again.
TEST_FORTH_GFX_UEFI_IMG = $(BUILD)/test-forth-gfx-uefi.img
TEST_FORTH_GFX_UEFI_FTH = tests/forth/runner.fth tests/forth/fb-wc-boot.fth tests/forth/hal-gfx-uefi.fth tests/forth/vector.fth tests/forth/gfx-con.fth tests/forth/gfx-bind-wc.fth tests/forth/ui-look.fth
$(TEST_FORTH_GFX_UEFI_IMG): $(COMBINED) tools/make-test-image.py tools/write-block.py $(TEST_FORTH_GFX_UEFI_FTH)
	@python3 tools/make-test-image.py $(COMBINED) $@ $(TEST_FORTH_GFX_UEFI_FTH)
	@python3 tools/make-test-image.py --verify $(COMBINED) $@
# The framebuffer mapped write-combining (private TASK_FB_WC; kernel words
# FB-WC, FB-WC-OFF, FB-WC-BOOT; fbwc.fth names the tables' entries).
# Suite HAL-FB-WC turns it on and leaves it on, the pixel
# suites of the leg run with it on, and suite FB-WC-END turns it off: one
# image on a UEFI boot, one on a BIOS vbe boot. Suite FB-WC-NOFB is the
# refusal on a BIOS text boot. The BIOS boots name a processor that has
# MTRRs and the PAT (the launcher's --cpu). The UEFI and vbe boots carry
# nowc (the launcher's --nowc): HAL-FB-WC wants paging off at its start
# (owner ruling WE3).
TEST_FORTH_FBWC_UEFI_IMG = $(BUILD)/test-forth-fbwc-uefi.img
TEST_FORTH_FBWC_UEFI_FTH = tests/forth/runner.fth tests/forth/hal-fb-wc.fth tests/forth/hal-gfx-uefi.fth tests/forth/vector.fth tests/forth/gfx-con.fth tests/forth/fb-wc-end.fth tests/forth/gfx-bind-wc.fth
$(TEST_FORTH_FBWC_UEFI_IMG): $(COMBINED) tools/make-test-image.py tools/write-block.py $(TEST_FORTH_FBWC_UEFI_FTH)
	@python3 tools/make-test-image.py $(COMBINED) $@ $(TEST_FORTH_FBWC_UEFI_FTH)
	@python3 tools/make-test-image.py --verify $(COMBINED) $@
TEST_FORTH_FBWC_IMG = $(BUILD)/test-forth-fbwc.img
TEST_FORTH_FBWC_FTH = tests/forth/runner.fth tests/forth/hal-fb-wc.fth tests/forth/hal-gfx.fth tests/forth/vector.fth tests/forth/fb-wc-end.fth tests/forth/gfx-bind-wc.fth
$(TEST_FORTH_FBWC_IMG): $(COMBINED) tools/make-test-image.py tools/write-block.py $(TEST_FORTH_FBWC_FTH)
	@python3 tools/make-test-image.py $(COMBINED) $@ $(TEST_FORTH_FBWC_FTH)
	@python3 tools/make-test-image.py --verify $(COMBINED) $@
TEST_FORTH_FBWC_NOFB_IMG = $(BUILD)/test-forth-fbwc-nofb.img
TEST_FORTH_FBWC_NOFB_FTH = tests/forth/runner.fth tests/forth/fb-wc-nofb.fth tests/forth/ui-look-text.fth
$(TEST_FORTH_FBWC_NOFB_IMG): $(COMBINED) tools/make-test-image.py tools/write-block.py $(TEST_FORTH_FBWC_NOFB_FTH)
	@python3 tools/make-test-image.py $(COMBINED) $@ $(TEST_FORTH_FBWC_NOFB_FTH)
	@python3 tools/make-test-image.py --verify $(COMBINED) $@
T_FORTH_GFX ?= 420
test-forth-gfx: $(TEST_FORTH_VGA_IMG) $(TEST_FORTH_GFX_IMG) $(TEST_FORTH_VEC_IMG) $(TEST_FORTH_GFX_UEFI_IMG) $(TEST_FORTH_FBWC_UEFI_IMG) $(TEST_FORTH_FBWC_IMG) $(TEST_FORTH_FBWC_NOFB_IMG)
	@PIDF=$(BUILD)/test-forth-gfx.d/qemu.pid; $(QEMU_KILL); \
	trap '$(QEMU_KILL)' EXIT INT TERM HUP PIPE; set -e; $(PORTS_FREE) --recipe test-forth-gfx --base $(TEST_PORT_BASE); \
	echo "Running in-machine suites VGA-GFX, HAL-GFX and VECTOR on a BIOS vbe boot each, HAL-GFX-UEFI, VECTOR and GFX-CON on a UEFI boot, the write-combining suites on a UEFI, a BIOS vbe and a BIOS text boot, and the graphics look's suite on one boot of each kind..."; \
	timeout --foreground $(T_FORTH_GFX) sh -c 'bad=0; \
	python3 tests/forth_launch.py $(TEST_FORTH_VGA_IMG) $(COMBINED) tests/forth/vga-graphics-expected.txt $$(($(TEST_PORT_BASE)+152)) 60 || bad=1; \
	python3 tests/forth_launch.py $(TEST_FORTH_GFX_IMG) $(COMBINED) tests/forth/hal-gfx-expected.txt $$(($(TEST_PORT_BASE)+152)) 120 --vbe || bad=1; \
	python3 tests/forth_launch.py $(TEST_FORTH_VEC_IMG) $(COMBINED) tests/forth/vector-expected.txt $$(($(TEST_PORT_BASE)+152)) 120 --vbe || bad=1; \
	python3 tests/forth_launch.py $(TEST_FORTH_GFX_UEFI_IMG) $(COMBINED) tests/forth/gfx-uefi-expected.txt $$(($(TEST_PORT_BASE)+152)) 120 --uefi || bad=1; \
	python3 tests/forth_launch.py $(TEST_FORTH_FBWC_UEFI_IMG) $(COMBINED) tests/forth/fbwc-uefi-expected.txt $$(($(TEST_PORT_BASE)+152)) 120 --uefi --nowc || bad=1; \
	python3 tests/forth_launch.py $(TEST_FORTH_FBWC_IMG) $(COMBINED) tests/forth/fbwc-expected.txt $$(($(TEST_PORT_BASE)+152)) 180 --vbe --cpu qemu64 --nowc || bad=1; \
	python3 tests/forth_launch.py $(TEST_FORTH_FBWC_NOFB_IMG) $(COMBINED) tests/forth/fbwc-nofb-expected.txt $$(($(TEST_PORT_BASE)+152)) 60 --cpu qemu64 || bad=1; \
	if [ $$bad = 0 ]; then echo "test-forth-gfx: PASS (7 boots)"; else echo "test-forth-gfx: FAIL"; fi; exit $$bad'
.PHONY: test-forth-gfx

# Suite E820 (private TASK_X64_FIRST_LEAF 67, owner 2026-12-10, D4): the
# memory map vbe_stub reads, kept at kernel_start; one image booted at -m 256,
# 64, 48 and 8. Each boot's start line first defines E820-WANT, figure (b),
# the length of the type-1 entry at 100000h SeaBIOS gives at that size, and
# E820-ALL, figure (a), every type-1 byte below 4 GiB (measured 2026-12-10):
# 256, 64 and 48 PASS 8, (b) FEE0000, 3EE0000 and 2EE0000; 8 ends at E7,
# "RAM too small for memory map": the UEFI boot module's row,
# 400000h-7FFFFFh, which stays fixed, hits the reserved entry at 7E0000
# (rulings U1, U2: RAM-USABLE checks each fixed row and answers (a)). The
# rows above 8 MB are placed, not checked (private FUTURE-TODO 59, owner
# rulings P1, R5, R5a), so 48 passes; 8 is the largest whole -m that refuses
# (at 9 the entry at 100000h ends at 8E0000). E0 prints the kept map (D1a).
TEST_E820_IMG = $(BUILD)/test-e820.img
TEST_E820_FTH = tests/forth/runner.fth tests/forth/e820.fth
$(TEST_E820_IMG): $(COMBINED) tools/make-test-image.py tools/write-block.py $(TEST_E820_FTH)
	@python3 tools/make-test-image.py $(COMBINED) $@ $(TEST_E820_FTH)
	@python3 tools/make-test-image.py --verify $(COMBINED) $@
# The same recipe boots the placed-region allocator's suites (private
# FUTURE-TODO 59, owner rulings P3, P5, R4a, A1-A4): REGION at -m 256
# (b, a, c, the twin fixed, first fit clear of it, REGION?; ends at
# R10, "TV region taken"); REGION-24 at -m 24, its first start line
# loading FILE-BROWSER, whose NTFS maps (1400000h) do not fit: "RAM too
# small for MAP-BASE", largest gap FE0000; then the table filled, the
# ninth "region table full" (ends at F9).
TEST_REGION_IMG = $(BUILD)/test-region.img
TEST_REGION_FTH = tests/forth/runner.fth tests/forth/region.fth
$(TEST_REGION_IMG): $(COMBINED) tools/make-test-image.py tools/write-block.py $(TEST_REGION_FTH)
	@python3 tools/make-test-image.py $(COMBINED) $@ $(TEST_REGION_FTH)
	@python3 tools/make-test-image.py --verify $(COMBINED) $@
TEST_REGION24_IMG = $(BUILD)/test-region-24.img
TEST_REGION24_FTH = tests/forth/runner.fth tests/forth/region-24.fth
$(TEST_REGION24_IMG): $(COMBINED) tools/make-test-image.py tools/write-block.py $(TEST_REGION24_FTH)
	@python3 tools/make-test-image.py $(COMBINED) $@ $(TEST_REGION24_FTH)
	@python3 tools/make-test-image.py --verify $(COMBINED) $@
# The dictionary's ceiling on a pxelinux + memdisk boot (private
# TASK_DICT_CEILING, rulings FC12, FC13): suite DICT-CEIL, its start line
# giving this boot's figure, 9E000 (27Bh KB of base memory).
TEST_DICTCEIL_IMG = $(BUILD)/test-dict-ceil.img
TEST_DICTCEIL_FTH = tests/forth/runner.fth tests/forth/dict-ceil.fth
$(TEST_DICTCEIL_IMG): $(COMBINED) tools/make-test-image.py tools/write-block.py $(TEST_DICTCEIL_FTH)
	@python3 tools/make-test-image.py $(COMBINED) $@ $(TEST_DICTCEIL_FTH)
	@python3 tools/make-test-image.py --verify $(COMBINED) $@
T_E820 ?= 120
E820_START = printf 'HEX %s CONSTANT E820-WANT %s CONSTANT E820-ALL DECIMAL\n' $(2) $(3) > $(BUILD)/test-e820-$(1).start; cat $(TEST_E820_IMG).start >> $(BUILD)/test-e820-$(1).start
test-e820: $(TEST_E820_IMG) $(TEST_REGION_IMG) $(TEST_REGION24_IMG) $(TEST_DICTCEIL_IMG)
	@PIDF=$(BUILD)/test-e820.d/qemu.pid; $(QEMU_KILL); \
	trap '$(QEMU_KILL)' EXIT INT TERM HUP PIPE; set -e; $(PORTS_FREE) --recipe test-e820 --base $(TEST_PORT_BASE); \
	echo "Running suite E820 at -m 256, 64, 48 and 4, REGION at 256, REGION-24 at 24, DICT-CEIL on a pxelinux + memdisk boot..."; \
	printf 'HEX 9E000 CONSTANT CEIL-WANT DECIMAL\n' > $(BUILD)/test-dict-ceil.start; cat $(TEST_DICTCEIL_IMG).start >> $(BUILD)/test-dict-ceil.start; \
	$(call E820_START,256,FEE0000,FF7FC00); $(call E820_START,64,3EE0000,3F7FC00); $(call E820_START,48,2EE0000,2F7FC00); $(call E820_START,4,2E0000,37FC00); \
	printf 'S" FILE-BROWSER" LOAD-VOCAB\n' > $(BUILD)/test-region-24.start; cat $(TEST_REGION24_IMG).start >> $(BUILD)/test-region-24.start; \
	timeout --foreground $(T_E820) sh -c 'bad=0; \
	python3 tests/forth_launch.py $(TEST_E820_IMG) $(COMBINED) tests/forth/e820-expected.txt $$(($(TEST_PORT_BASE)+144)) 40 --mem 256 --start $(BUILD)/test-e820-256.start || bad=1; \
	python3 tests/forth_launch.py $(TEST_E820_IMG) $(COMBINED) tests/forth/e820-expected.txt $$(($(TEST_PORT_BASE)+144)) 40 --mem 64 --start $(BUILD)/test-e820-64.start || bad=1; \
	python3 tests/forth_launch.py $(TEST_E820_IMG) $(COMBINED) tests/forth/e820-expected.txt $$(($(TEST_PORT_BASE)+144)) 40 --mem 48 --start $(BUILD)/test-e820-48.start || bad=1; \
	python3 tests/forth_launch.py $(TEST_E820_IMG) $(COMBINED) tests/forth/e820-4-expected.txt $$(($(TEST_PORT_BASE)+144)) 40 --mem 4 --start $(BUILD)/test-e820-4.start || bad=1; \
	python3 tests/forth_launch.py $(TEST_REGION_IMG) $(COMBINED) tests/forth/region-expected.txt $$(($(TEST_PORT_BASE)+144)) 40 --mem 256 || bad=1; \
	python3 tests/forth_launch.py $(TEST_REGION24_IMG) $(COMBINED) tests/forth/region-24-expected.txt $$(($(TEST_PORT_BASE)+144)) 40 --mem 24 --start $(BUILD)/test-region-24.start || bad=1; \
	python3 tests/forth_launch.py $(TEST_DICTCEIL_IMG) $(COMBINED) tests/forth/dict-ceil-expected.txt $$(($(TEST_PORT_BASE)+144)) 60 --vbe --start $(BUILD)/test-dict-ceil.start || bad=1; \
	if [ $$bad = 0 ]; then echo "test-e820: PASS (7 boots)"; else echo "test-e820: FAIL"; fi; exit $$bad'
.PHONY: test-e820

# Slice 1 NTFS volume (private TASK_READ_AND_REBUILD_FORMS): resident,
# two-run, sparse, preallocated and flagged files, and ReactOS notepad.
# Defined before test-ntfs-read: make expands a prerequisite list as it
# reads it, so a variable defined later is empty there. Built without root
# (mkntfs + ntfscp on a plain file, no mount); the script reads every file
# back against files.txt and fails closed. Private: the builder and the
# expected values live in $(PRIVATE_REPO)/tests/fixtures/ntfs-read/.
NTFS_READ_DIR = $(PRIVATE_REPO)/tests/fixtures/ntfs-read
NTFS_READ_IMG = $(BUILD)/ntfs-read.img
# Every file make-volume.sh reads or runs, so a change to any of them
# rebuilds the volume (until 2026-11-16 only the script and files.txt were
# listed: a changed make-folders.py or folders.txt left a stale volume).
# The fixture files; forms/ by wildcard (make-forms.py's expected output);
# the private host tools make-volume.sh and make-forms.py run.
NTFS_READ_DEPS = $(addprefix $(NTFS_READ_DIR)/,make-volume.sh files.txt \
	make-folders.py folders.txt split-index.py resources-notepad.txt resources-input.txt \
	make-forms.py forms.txt forms-mui.txt) $(wildcard $(NTFS_READ_DIR)/forms/*) \
	$(PRIVATE_REPO)/tools/dlg2form.py $(PRIVATE_REPO)/tools/menu2form.py
$(NTFS_READ_IMG): $(NTFS_READ_DEPS) | $(BUILD)
	bash $(NTFS_READ_DIR)/make-volume.sh $@ $(CORPUS_ROOT)
ntfs-read-volume: $(NTFS_READ_IMG)

# The recipes that build and run the private test images are in the private
# repo's mk/private-a.mk (read here) and mk/private-b.mk (read where the
# stamps are, below), only when both files are there: the wildcard test
# gives no error and reads nothing when they are not. Without them each of
# those tests skips by its run-mode guard, and a private build file asked
# for by name stops with one line.
PRIVATE_MK := $(wildcard $(PRIVATE_REPO)/mk/private-a.mk $(PRIVATE_REPO)/mk/private-b.mk)
ifeq ($(words $(PRIVATE_MK)),2)
include $(PRIVATE_REPO)/mk/private-a.mk
else
PRIVATE_TESTS = test-ntfs-read test-x64 test-x64b test-x64c test-x64t test-x64bt test-x64ct test-x64mt test-x64h test-x64s test-x64n test-x64sm test-x64hm test-x64hn test-x64lz test-x64bz test-x64xw test-x64rn test-x64ln test-ide test-office test-cd test-dict-hole
$(PRIVATE_TESTS):
	@$(RUN_MODE) $@ --private mk/private-a.mk mk/private-b.mk; $(RUN_MODE_END); exit 1
PRIVATE_NEEDS = @echo "$@ needs the private vocabularies (PRIVATE_REPO not found)"; exit 1
$(BUILD)/x64% $(BUILD)/xc-% $(BUILD)/xl-% $(BUILD)/leaf-% $(BUILD)/prog-% $(BUILD)/test-x64%:
	$(PRIVATE_NEEDS)
$(BUILD)/test-ntfs.img $(BUILD)/hostx.exe $(BUILD)/mem-rows.fth $(BUILD)/ovl-spill.img:
	$(PRIVATE_NEEDS)
endif

# In-machine URW-FONTS (private TASK_UNICORN_WRITER fonts): the private
# suites tests/forth/urw-fonts.fth, urw-canvas.fth, urw-samples.fth,
# urw-doc.fth (Phase 3's document model), urw-layout.fth (Phase 4's
# typesetter), urw-edit.fth (Phase 5's editor), urw-file.fth,
# urw-txt.fth and urw-rtf.fth (Phase 6's files), urw-net.fth and
# urw-ntfs.fth (Phase 6 stage D: the network sink, through a capture seam,
# and the NTFS source), own test image; its SETUP line
# puts FONTS-LOAD on the start line. Private: skips whole in a public clone
# (run_mode), whose free tier pulls in nothing.
# URW-NTFS reads build/urw-files.img on AHCI: built from committed private
# files only, no corpus, by $(PRIVATE_REPO)/tests/fixtures/urw-files/
# make-volume.sh (host tools: dd, python3, gdisk's sgdisk, ntfs-3g's
# mkntfs, ntfscp, ntfscat and ntfsinfo, and libntfs-3g.so.89).
URW_FILES_DIR = $(PRIVATE_REPO)/tests/fixtures/urw-files
URW_FILES_IMG = $(BUILD)/urw-files.img
$(URW_FILES_IMG): $(URW_FILES_DIR)/make-volume.sh $(PRIVATE_REPO)/tests/rtf/demo.rtf $(PRIVATE_REPO)/tests/rtf/ref/letter.rtf | $(BUILD)
	bash $(URW_FILES_DIR)/make-volume.sh $@
TEST_URW_FONTS_IMG = $(BUILD)/test-urw-fonts.img
URW_FONTS_FTH = $(PRIVATE_REPO)/tests/forth/urw-fonts.fth $(PRIVATE_REPO)/tests/forth/urw-canvas.fth $(PRIVATE_REPO)/tests/forth/urw-samples.fth $(PRIVATE_REPO)/tests/forth/urw-doc.fth $(PRIVATE_REPO)/tests/forth/urw-layout.fth $(PRIVATE_REPO)/tests/forth/urw-edit.fth $(PRIVATE_REPO)/tests/forth/urw-file.fth $(PRIVATE_REPO)/tests/forth/urw-txt.fth $(PRIVATE_REPO)/tests/forth/urw-rtf.fth $(PRIVATE_REPO)/tests/forth/urw-net.fth $(PRIVATE_REPO)/tests/forth/urw-ntfs.fth $(PRIVATE_REPO)/tests/forth/urw-find.fth $(PRIVATE_REPO)/tests/forth/urw-spell.fth $(PRIVATE_REPO)/tests/forth/urwriter.fth
$(TEST_URW_FONTS_IMG): $(COMBINED) tools/make-test-image.py tools/write-block.py tests/forth/runner.fth $(URW_FONTS_FTH)
	@python3 tools/make-test-image.py $(COMBINED) $@ tests/forth/runner.fth $(URW_FONTS_FTH)
	@python3 tools/make-test-image.py --verify $(COMBINED) $@
# REGION-APP (private FUTURE-TODO 59, owner rulings R1, P4, P5): the same
# recipe boots one small image three times, its first start line loading
# the writer and S3a: at -m 256 URWRITER then XL-BLOCK and the other order,
# usual slots both ways (APP-BASE 2800000, XL-WIN 2400000); at -m 40
# URWRITER alone, APP-BASE by first fit at 800000. FONTS-LOAD runs on that
# line too: it reads blocks, so not from the suite's own (as URW-FONTS' SETUP).
TEST_REGION_APP_IMG = $(BUILD)/test-region-app.img
TEST_REGION_APP_FTH = tests/forth/runner.fth $(PRIVATE_REPO)/tests/forth/region-app.fth
$(TEST_REGION_APP_IMG): $(COMBINED) tools/make-test-image.py tools/write-block.py $(TEST_REGION_APP_FTH)
	@python3 tools/make-test-image.py $(COMBINED) $@ $(TEST_REGION_APP_FTH)
	@python3 tools/make-test-image.py --verify $(COMBINED) $@
REGION_APP_START = { printf '%s\n' $(3); printf 'HEX %s CONSTANT APP-WANT %s CONSTANT XL-WANT DECIMAL\n' $(2); cat $(TEST_REGION_APP_IMG).start; } > $(BUILD)/test-region-app-$(1).start
REGION_APP_RUN = timeout --foreground $(T_FORTH) python3 tests/forth_launch.py $(TEST_REGION_APP_IMG) $(COMBINED) $(PRIVATE_REPO)/tests/forth/region-app-expected.txt $$(($(TEST_PORT_BASE)+137)) 150 --mem $(2) --start $(BUILD)/test-region-app-$(1).start
test-urw-fonts: $(call FULL_ONLY,$(TEST_URW_FONTS_IMG) $(URW_FILES_IMG) $(TEST_REGION_APP_IMG))
	@$(RUN_MODE) test-urw-fonts --private tests/forth/urw-fonts.fth; $(RUN_MODE_END); \
	PIDF=$(BUILD)/test-urw-fonts.d/qemu.pid; $(QEMU_KILL); \
	trap '$(QEMU_KILL)' EXIT INT TERM HUP PIPE; set -e; $(PORTS_FREE) --recipe test-urw-fonts --base $(TEST_PORT_BASE); \
	echo "Running in-machine URW-FONTS suite..."; \
	timeout --foreground $(T_FORTH) python3 tests/forth_launch.py $(TEST_URW_FONTS_IMG) $(COMBINED) $(PRIVATE_REPO)/tests/forth/urw-fonts-expected.txt $$(($(TEST_PORT_BASE)+137)) 150 --sata $(URW_FILES_IMG); \
	echo "Running REGION-APP at -m 256 (both load orders) and -m 40..."; \
	$(call REGION_APP_START,wx,2800000 2400000,'S" URWRITER" LOAD-VOCAB S" XL-BLOCK" LOAD-VOCAB ALSO URW-FONTS FONTS-LOAD PREVIOUS'); \
	$(call REGION_APP_START,xw,2800000 2400000,'S" XL-BLOCK" LOAD-VOCAB S" URWRITER" LOAD-VOCAB ALSO URW-FONTS FONTS-LOAD PREVIOUS'); \
	$(call REGION_APP_START,40,800000 0,'S" URWRITER" LOAD-VOCAB ALSO URW-FONTS FONTS-LOAD PREVIOUS'); \
	$(call REGION_APP_RUN,wx,256); $(call REGION_APP_RUN,xw,256); $(call REGION_APP_RUN,40,40)

# test-translator runs check-sync first: its suite reads copies of private files
# (tools/translator/ is ignored here), so a stale copy fails by name (owner
# 2026-12-06).
test-translator:
	@$(RUN_MODE) test-translator --tree tools/translator/Makefile; $(RUN_MODE_END); \
	$(MAKE) --no-print-directory check-sync PRIVATE_REPO=$(PRIVATE_REPO) || exit 1; \
	echo "Running UBT translator test suite..."; \
	$(MAKE) -k -C tools/translator test PRIVATE_REPO=$(abspath $(PRIVATE_REPO))

# Offline GRUB cfg gates: drift, converter pin, scan fatality
# UEFI-2 red (docs/evidence/uefi-2-prereg-2026-09-28.md): at `ok`, QEMU's
# `info registers` must show the GDT inside the kernel image, CS=0x08,
# DS/ES/SS=0x10.  Floppy bmforth.img + IDE combined.img (amendment e).
test-uefi2-gdt: $(IMAGE) $(COMBINED)
	@echo "Running UEFI-2 own-GDT red..."
	@$(PORTS_FREE) --recipe test-uefi2-gdt --base $(TEST_PORT_BASE)
	@python3 tests/test_uefi2_gdt.py $(IMAGE) $(COMBINED) $$(($(TEST_PORT_BASE)+77)) $$(($(TEST_PORT_BASE)+78))

# CARRIER-0b host-safety gate (carrier-0b-write-vector-2026-09-29.md): a cell-0
# boot must NOT write blocks to a fixed disk by default. Floppy (cell-0) + a
# scratch IDE disk with a sentinel; a SAVE-BUFFERS must leave it intact.
test-carrier-write-safe: $(IMAGE)
	@QPIDDIR=$(BUILD)/test-carrier-write-safe.d; mkdir -p $$QPIDDIR; $(QEMU_KILL_DIR); \
	trap '$(QEMU_KILL_DIR)' EXIT INT TERM HUP PIPE; set -e; $(PORTS_FREE) --recipe test-carrier-write-safe --base $(TEST_PORT_BASE); \
	echo "Running CARRIER-0b write-safety gate..."; \
	QEMU_PIDDIR=$$QPIDDIR timeout --foreground $(T_CARRIER) python3 tests/test_carrier_write_safe.py $$(($(TEST_PORT_BASE)+79))

# M1 of the UEFI stages (uefi-1-prereg-2026-09-28.md): the HP's BIOS boot
# chain in QEMU -- pxelinux -> memdisk -> combined.img -- reaches ok,
# reads blocks from RAM and refuses writes loudly (M4b, bc06026).  It
# was never wired and no reason was recorded; ~2 min.  Port 4483 is its
# own; it prints SKIP and exits 0 if pxelinux/memdisk are not installed.
test-memdisk: $(COMBINED)
	@QPIDDIR=$(BUILD)/test-memdisk.d; mkdir -p $$QPIDDIR; $(QEMU_KILL_DIR); \
	trap '$(QEMU_KILL_DIR)' EXIT INT TERM HUP PIPE; set -e; $(PORTS_FREE) --recipe test-memdisk --base $(TEST_PORT_BASE); \
	echo "Running memdisk boot test (pxelinux -> memdisk)..."; \
	PRIVATE_REPO='$(PRIVATE_REPO)' PRIVATE_REPO_ORIGIN='$(origin PRIVATE_REPO)' \
	QEMU_PIDDIR=$$QPIDDIR timeout --foreground $(T_MEMDISK) python3 tests/test_memdisk_blk_writer.py $$(($(TEST_PORT_BASE)+65))

# UEFI-1 red (docs/evidence/uefi-1-prereg-2026-09-28.md): a rootless replica
# of the make-uefi-usb.sh stick booted under OVMF (no CSM) must reach the
# Forth banner + ok on serial.  Registered red: prints XFAIL and exits 0
# until UEFI-3; XPASS exits 1.  Serial goes to a file, no TCP port.
# UEFI-3/4 gate (docs/TASK_UEFI_3_4.md): the stick replica under OVMF (no CSM,
# multiboot2 kernel + module, framebuffer) and SeaBIOS (legacy, memdisk);
# serial on +74, monitor (screen dump) on +76.
test-uefi-boot: $(call FULL_ONLY,$(COMBINED))
	@$(RUN_MODE) test-uefi-boot --tree forth/dict/ahci.fth --reason 'needs the private vocabularies'; $(RUN_MODE_END); \
	QPIDDIR=$(BUILD)/test-uefi-boot.d; mkdir -p $$QPIDDIR; $(QEMU_KILL_DIR); \
	trap '$(QEMU_KILL_DIR)' EXIT INT TERM HUP PIPE; set -e; $(PORTS_FREE) --recipe test-uefi-boot --base $(TEST_PORT_BASE); \
	echo "Running UEFI boot gate (OVMF, no CSM, multiboot2)..."; \
	QEMU_PIDDIR=$$QPIDDIR timeout --foreground $(T_UEFI_BOOT) python3 -u tests/test_uefi_boot.py $$(($(TEST_PORT_BASE)+74)) $$(($(TEST_PORT_BASE)+76)) $(COMBINED)

# FAT32 read gate (private TASK_KERNEL_PAD_HEADROOM): FAT32 loaded from
# blocks reads a pinned FAT32 ESP on q35 AHCI and refuses a FAT16 one, under
# OVMF and SeaBIOS/memdisk; serial on +133 (unused before).
test-fat32-read: $(call FULL_ONLY,$(COMBINED))
	@$(RUN_MODE) test-fat32-read --tree forth/dict/fat32.fth --reason 'needs the private vocabularies'; $(RUN_MODE_END); \
	QPIDDIR=$(BUILD)/test-fat32-read.d; mkdir -p $$QPIDDIR; $(QEMU_KILL_DIR); \
	trap '$(QEMU_KILL_DIR)' EXIT INT TERM HUP PIPE; set -e; $(PORTS_FREE) --recipe test-fat32-read --base $(TEST_PORT_BASE); \
	echo "Running FAT32 read gate (FAT32 and FAT16 ESPs, OVMF and SeaBIOS)..."; \
	QEMU_PIDDIR=$$QPIDDIR timeout --foreground $(T_FAT32_READ) python3 -u tests/test_fat32_read.py $$(($(TEST_PORT_BASE)+133)) $(COMBINED)

# PORT-STOP delay gate (private TASK_AHCI_PORTSTOP_DELAY): PORT-STOP waits
# one 1 MS-DELAY after CR clears, the timing iron ran before the Forth-83
# LEAVE; counted against a stretched MS-DELAY; serial on +134 (unused before).
test-port-stop: $(call FULL_ONLY,$(COMBINED))
	@$(RUN_MODE) test-port-stop --tree forth/dict/ahci.fth --reason 'needs the private vocabularies'; $(RUN_MODE_END); \
	QPIDDIR=$(BUILD)/test-port-stop.d; mkdir -p $$QPIDDIR; $(QEMU_KILL_DIR); \
	trap '$(QEMU_KILL_DIR)' EXIT INT TERM HUP PIPE; set -e; $(PORTS_FREE) --recipe test-port-stop --base $(TEST_PORT_BASE); \
	echo "Running PORT-STOP delay gate (one 1 MS-DELAY after CR clears)..."; \
	QEMU_PIDDIR=$$QPIDDIR timeout --foreground $(T_PORT_STOP) python3 -u tests/test_port_stop.py $$(($(TEST_PORT_BASE)+134)) $(COMBINED)

# UEFI network boot gate (docs/TASK_UEFI_3_4.md): OVMF boots the staged GRUB
# tree over QEMU's own DHCP/TFTP; serial on +71 (unused before).  Never
# touches the live PXE server.
test-uefi-netboot: $(call FULL_ONLY,grub-net)
	@$(RUN_MODE) test-uefi-netboot --tree forth/dict/ahci.fth --reason 'needs the private vocabularies'; $(RUN_MODE_END); \
	QPIDDIR=$(BUILD)/test-uefi-netboot.d; mkdir -p $$QPIDDIR; $(QEMU_KILL_DIR); \
	trap '$(QEMU_KILL_DIR)' EXIT INT TERM HUP PIPE; set -e; $(PORTS_FREE) --recipe test-uefi-netboot --base $(TEST_PORT_BASE); \
	echo "Running UEFI network boot gate (OVMF, TFTP)..."; \
	QEMU_PIDDIR=$$QPIDDIR timeout --foreground $(T_UEFI_NETBOOT) python3 -u tests/test_uefi_netboot.py $$(($(TEST_PORT_BASE)+71))

test-grub-cfg:
	@echo "Running GRUB cfg gates..."
	@python3 tests/test_grub_cfg.py

# HP capture boot-path detection (private TASK_TFTP_TRANSFER_LOGGING):
# a TFTP fetch counts as PXE evidence only from the HP's address.
# Host-only: canned journal, temp conf files; no QEMU, no /etc.
test-capture-boot-path:
	@echo "Running capture boot-path gates..."
	@python3 tests/test_capture_boot_path.py

# PXE menu label (private TASK_PXE_PUSH_LABEL): both push scripts on
# scratch roots (TFTP_ROOT under the test's mktemp dir, SUDO empty),
# never /srv/tftp; no QEMU.
test-pxe-label: $(COMBINED) grub-net
	@echo "Running PXE label test..."
	@python3 tests/test_pxe_label.py

# Doc drift gate: docs someone types from must match their artifact
test-doc-drift:
	@echo "Running doc drift gates..."
	@PRIVATE_REPO='$(PRIVATE_REPO)' PRIVATE_REPO_ORIGIN='$(origin PRIVATE_REPO)' python3 tests/test_doc_drift.py

# Makefile wiring gate: every test-* target wired into test: or
# exempted with a true reason (two orphans + one silently-broken
# suite earned this; see tests/test_make_wiring.py docstring)
test-make-wiring:
	@echo "Running Makefile wiring gate..."
	@PRIVATE_REPO='$(PRIVATE_REPO)' PRIVATE_REPO_ORIGIN='$(origin PRIVATE_REPO)' python3 tests/test_make_wiring.py

# QEMU port inventory drift check (TASK_PORT_REFUSAL_4C §3): the ports every
# recipe and its scripts listen on, regenerated from the Makefile and
# tests/*.py, must equal the committed tools/qemu_ports.json, and no serial
# or monitor may use tcp::PORT (every interface). Regenerate with
#   python3 tools/port_inventory.py > tools/qemu_ports.json
test-port-inventory:
	@echo "Running QEMU port inventory check..."
	@python3 tools/port_inventory.py --check tools/qemu_ports.json

# Every kill trap must include PIPE: under `make ... 2>&1 | grep`, a dead
# pipe reader turns the recipe shell's next write into SIGPIPE, and without
# PIPE in the list the shell dies before its trap runs, orphaning its QEMUs
# (docs/TASK_TEST_META_ORPHAN_RACE.md; 0/31 before the fix, 2026-10-10).
test-kill-traps:
	@echo "Running kill-trap PIPE check..."
	@python3 tools/check_kill_traps.py Makefile $(PRIVATE_MK)

# UBT LLM validation (single-binary, requires NVIDIA_API_KEY)
# The driver corpus is read from CORPUS_ROOT and never copied into this repo.
CORPUS_ROOT ?= $(HOME)/corpus
# Every generated test input depends on exactly what carries its inputs
# (private TASK_X64_FIRST_LEAF 16f, 17a, revised by the owner 2026-12-03;
# tests/test_make_wiring.py checks it). A recipe's list, address or mode
# lives in a variable here, written to a stamp, $(STAMPS)/<name>.stamp, at
# parse time and only when its content differs, so the file depends on the
# stamp and an unrelated Makefile edit rebuilds nothing. ($(file ...) reads
# and writes without a fork; a FORCE rule, as embed-vocabs.list's, would
# leave make -q saying "out of date" for ever. Even make -n writes a stamp
# whose value changed.) The pattern-rule inputs (xl-flagforms-N,
# xl-flagstores-x, x64-ref-*) carry theirs in their own name; the flag forms
# and the store's split lines also carry a cut, stamped below. Each file also
# lists the corpus files it reads. Listed here, after every list and
# CORPUS_ROOT are known (make expands a prerequisite list as it reads it).
STAMPS = $(BUILD)/stamps
$(if $(wildcard $(STAMPS)/.),,$(shell mkdir -p $(STAMPS)))
# $(call stamp,name,value): the stamp's path, its file rewritten only when
# value differs from what it holds (equal when each contains the other).
# What it holds is stripped like value: make 4.3's $(file <) keeps the
# file's trailing newline in some parses, depending on string lengths,
# and the stamp was then rewritten unchanged (private TASK_X64_FIRST_LEAF
# 20i, the wiring gate's open failure).
stamp = $(eval STAMP_OLD := $$(strip $$(file <$(STAMPS)/$(1).stamp)))$(if $(and $(findstring x$(strip $(2))x,x$(STAMP_OLD)x),$(findstring x$(STAMP_OLD)x,x$(strip $(2))x)),,$(file >$(STAMPS)/$(1).stamp,$(strip $(2))))$(STAMPS)/$(1).stamp
REACTOS_NOTEPAD = $(CORPUS_ROOT)/reactos_0.4.15_notepad/notepad.exe
HP_NOTEPAD = $(CORPUS_ROOT)/hp_19045_notepad/notepad.exe
# The private recipes' function addresses, cuts, stamps and corpus files:
# the private repo's mk/private-b.mk, read here on the same test as
# mk/private-a.mk above.
ifeq ($(words $(PRIVATE_MK)),2)
include $(PRIVATE_REPO)/mk/private-b.mk
endif
$(TEST_IMG): $(call stamp,test.img,$(TEST_FTH))
$(TEST_E820_IMG): $(call stamp,test-e820.img,$(TEST_E820_FTH))
$(TEST_PUBVOCAB_IMG): $(call stamp,test-pubvocab.img,$(TEST_PUBVOCAB_FTH))
$(TEST_FORTH_NET_IMG): $(call stamp,test-forth-net.img,$(TEST_FORTH_NET_FTH))
$(TEST_FORTH_VGA_IMG): $(call stamp,test-forth-vga.img,$(TEST_FORTH_VGA_FTH))
$(TEST_FORTH_GFX_IMG): $(call stamp,test-forth-gfx.img,$(TEST_FORTH_GFX_FTH))
$(TEST_FORTH_VEC_IMG): $(call stamp,test-forth-vec.img,$(TEST_FORTH_VEC_FTH))
$(TEST_FORTH_GFX_UEFI_IMG): $(call stamp,test-forth-gfx-uefi.img,$(TEST_FORTH_GFX_UEFI_FTH))
$(TEST_FORTH_FBWC_UEFI_IMG): $(call stamp,test-forth-fbwc-uefi.img,$(TEST_FORTH_FBWC_UEFI_FTH))
$(TEST_FORTH_FBWC_IMG): $(call stamp,test-forth-fbwc.img,$(TEST_FORTH_FBWC_FTH))
$(TEST_FORTH_FBWC_NOFB_IMG): $(call stamp,test-forth-fbwc-nofb.img,$(TEST_FORTH_FBWC_NOFB_FTH))
$(TEST_REGION_IMG): $(call stamp,test-region.img,$(TEST_REGION_FTH))
$(TEST_REGION24_IMG): $(call stamp,test-region-24.img,$(TEST_REGION24_FTH))
$(TEST_URW_FONTS_IMG): $(call stamp,test-urw-fonts.img,$(URW_FONTS_FTH))
$(TEST_REGION_APP_IMG): $(call stamp,test-region-app.img,$(TEST_REGION_APP_FTH))
# The corpus files make-volume.sh reads (its $$CORPUS/ lines).
$(NTFS_READ_IMG): $(REACTOS_NOTEPAD) $(HP_NOTEPAD) \
	$(addprefix $(CORPUS_ROOT)/,dell_26100_system32/notepad.exe \
	hp_19045_input/en-US/input.dll.mui hp_19045_input/input.dll \
	hp_19045_wordpad/en-US/wordpad.exe.mui hp_19045_notepad/en-US/notepad.exe.mui)
ubt-llm-validate:
	@echo "Running UBT LLM validation on i8042prt.sys..."
	@cd tools/ubt-llm && python3 ubt_llm_validate.py \
		--binary $(CORPUS_ROOT)/hp_i3/i8042prt.sys

ubt-llm-validate-prefilter:
	@echo "Running UBT LLM validation with prefilter on i8042prt.sys..."
	@cd tools/ubt-llm && python3 ubt_llm_validate.py \
		--binary $(CORPUS_ROOT)/hp_i3/i8042prt.sys --prefilter

test-file-stream: $(IMAGE)
	@PIDF=$(BUILD)/test-file-stream.pid; $(QEMU_KILL); \
	trap '$(QEMU_KILL)' EXIT INT TERM HUP PIPE; set -e; $(PORTS_FREE) --recipe test-file-stream --base $(TEST_PORT_BASE); \
	PORT=$$(($(TEST_PORT_BASE)+55)); \
	echo "=== FILE-STREAM helpers (port $$PORT) ==="; \
	$(QEMU) -drive file=build/bmforth.img,format=raw,if=floppy \
		-serial tcp:127.0.0.1:$$PORT,server=on,wait=off \
		-display none -daemonize -pidfile $$PIDF; \
	sleep 2; \
	timeout --foreground $(T_FILE_STREAM) python3 tests/test_file_stream_helpers.py $$PORT

# DISK-SURVEY placement gate: adversarial GPT layouts.
# The test authors each disk with sgdisk and launches its
# own QEMU per layout, so no QEMU is started here.
# Public mode skips it through run_mode (surveyor.fth is
# private); sgdisk unavailable FAILs (a host tool, not a mode).
# The $(COMBINED) prerequisite is only demandable on the full
# tier: on the free tier surveyor.fth does not exist, so make
# would fail resolving embedded.bin before the skip guard below
# ever gets to run.
ifeq ($(BUILD_TIER),full)
SURVEY_DEPS = $(COMBINED)
else
SURVEY_DEPS =
endif

test-survey: $(SURVEY_DEPS)
	@$(RUN_MODE) test-survey --tree forth/dict/surveyor.fth --reason 'needs the private vocabularies'; $(RUN_MODE_END); \
	QPIDDIR=$(BUILD)/test-survey.d; mkdir -p $$QPIDDIR; $(QEMU_KILL_DIR); \
	trap '$(QEMU_KILL_DIR)' EXIT INT TERM HUP PIPE; set -e; $(PORTS_FREE) --recipe test-survey --base $(TEST_PORT_BASE); \
	PORT=$$(($(TEST_PORT_BASE)+100)); \
	echo "=== DISK-SURVEY layouts (ports $$PORT-$$((PORT+5))) ==="; \
	if ! command -v sgdisk >/dev/null 2>&1; then \
		echo "FAIL: test-survey needs sgdisk (not installed)"; \
		exit 1; \
	fi; \
	QEMU_PIDDIR=$$QPIDDIR timeout --foreground $(T_SURVEY) python3 tests/test_survey_layouts.py $$PORT

# Run metacompiler tests (5 files, x86 self-hosting verification)
# NOT included in 'make test' — slow, boots multiple QEMU instances.
# Each fixture prints "DICT MARGIN <fixture>: peak HERE ..., N bytes below
# <ceiling>" at the end of its host phase (tests/meta_margin.py; reported,
# not a check).  Measured 2026-10-10 (stream 89,679 B, boot HERE 0x5C7F4):
# smallest margin 39,204 B (test_meta_boot), 39,228 in four fixtures,
# 66,388 in test_metacompiler.  test-meta, not the stream size, is the
# dictionary's tightest consumer: dictionary added at boot raises its peak
# one-for-one, while the stream alone does not move it (a stream filling
# the 0x1C000 pad left the peak unchanged).  Embedded code costs 0.7-2.4
# dictionary bytes per stream byte; an ALLOT buffer is bounded only by
# this margin.  After RELOAD-VOCAB (same day; stream 92,925 B, 2,879 B of
# pad left): smallest margin 35,468 B (test_meta_boot), 35,492 in four,
# 62,652 in test_metacompiler.
test-meta: $(COMBINED)
	@cp $(COMBINED) $(COMBINED_IDE)
	@echo "Running metacompiler tests..."
	@QPIDDIR=$(BUILD)/test-meta.d; mkdir -p $$QPIDDIR; $(QEMU_KILL_DIR); \
	trap '$(QEMU_KILL_DIR)' EXIT INT TERM HUP PIPE; set -e; \
	export QEMU_PIDDIR=$$QPIDDIR; \
	for spec in $(META_FIXTURES_ALL); do \
		name=$${spec%:*}; off=$${spec#*:}; \
		case " $(META_FIXTURES) " in *" $$name "*) ;; *) continue;; esac; \
		PORT=$$(($(TEST_PORT_BASE)+$$off)); \
		$(PORTS_FREE) --recipe test-meta --fixture $$name --base $(TEST_PORT_BASE); \
		echo "  $$name (port $$PORT)..."; \
		if [ $$name = test_metacompiler ]; then \
			$(QEMU) -drive file=$(COMBINED),format=raw,if=floppy \
				-drive file=$(COMBINED_IDE),format=raw,if=ide,index=1 \
				-serial tcp:127.0.0.1:$$PORT,server=on,wait=off \
				-display none -daemonize -pidfile $$QPIDDIR/metacompiler.pid; \
			sleep 2; \
			timeout --foreground $(T_METACOMPILER) python3 tests/$$name.py $$PORT; \
		else \
			timeout --foreground $(T_META_FIXTURE) python3 tests/$$name.py $$PORT; \
		fi; \
		$(QEMU_KILL_DIR); \
	done
	@echo "Metacompiler tests complete!"

# net-receive.py save-and-update (private TASK_UNICORN_WRITER): a sender's
# FLAG_REPLACE overwrites <outdir>/<name> and keeps one <name>.bak; partial,
# no-EOF and unsafe-name saves never touch the good file.  Host-only.
# nasm pinned to 2.16.01 (private TASK_UNICORN_WRITER rule 5): make -n
# with fake nasm binaries; host-only.
test-nasm-pin:
	@echo "Running nasm pin gates..."
	@python3 tests/test_nasm_pin.py

test-net-receive-replace:
	@echo "Running net-receive save-and-update tests..."
	@python3 tests/test_net_receive_replace.py

# BIOS VBE opt-in at boot (private TASK_UNICORN_WRITER Phase 1; the kernel
# and boot-sector halves are public): boot.asm far-calls forth.asm's
# vbe_stub, which sets a 32-bpp LFB mode only when memdisk's command line
# says `vbe`.  Floppy, memdisk, memdisk + vbe; QEMU's info pci and
# screendump are the authorities.  Serial +127, monitor +128.
T_VBE_BOOT ?= 300
test-vbe-boot: $(IMAGE) $(COMBINED)
	@QPIDDIR=$(BUILD)/test-vbe-boot.d; mkdir -p $$QPIDDIR; $(QEMU_KILL_DIR); \
	trap '$(QEMU_KILL_DIR)' EXIT INT TERM HUP PIPE; set -e; $(PORTS_FREE) --recipe test-vbe-boot --base $(TEST_PORT_BASE); \
	echo "Running BIOS VBE opt-in boot test..."; \
	QEMU_PIDDIR=$$QPIDDIR timeout --foreground $(T_VBE_BOOT) python3 tests/test_vbe_boot.py \
		$$(($(TEST_PORT_BASE)+127)) $$(($(TEST_PORT_BASE)+128))

# VBE cells on the boot paths that never call vbe_stub (private
# TASK_UNICORN_WRITER Phase 1, owner 2026-11-02): vbr.bin on SeaBIOS and
# multiboot2 under OVMF + GRUB EFI.  The cells are poisoned at
# kernel_start through QEMU's gdb stub (a Unix socket under build/) and
# must read 0 at the prompt.  Serial +131, monitor +132.
T_VBE_NOSTUB ?= 300
test-vbe-nostub: $(VBR) $(KERNEL) $(COMBINED)
	@QPIDDIR=$(BUILD)/test-vbe-nostub.d; mkdir -p $$QPIDDIR; $(QEMU_KILL_DIR); \
	trap '$(QEMU_KILL_DIR)' EXIT INT TERM HUP PIPE; set -e; $(PORTS_FREE) --recipe test-vbe-nostub --base $(TEST_PORT_BASE); \
	echo "Running VBE no-stub boot paths test..."; \
	QEMU_PIDDIR=$$QPIDDIR timeout --foreground $(T_VBE_NOSTUB) python3 tests/test_vbe_nostub.py \
		$$(($(TEST_PORT_BASE)+131)) $$(($(TEST_PORT_BASE)+132))

# URW-CANVAS (private TASK_UNICORN_WRITER Phase 1): GRUB netboot, menu
# entry "ForthOS - URWriter (graphics)", the canvas words and CANVAS-DEMO
# checked on QEMU's screendump.  Serial +129, monitor +130.
T_URW_CANVAS ?= 300
test-urw-canvas: $(call FULL_ONLY,$(COMBINED))
	@$(RUN_MODE) test-urw-canvas --private forth/dict/urw-canvas.fth tests/test_urw_canvas.py; $(RUN_MODE_END); \
	QPIDDIR=$(BUILD)/test-urw-canvas.d; mkdir -p $$QPIDDIR; $(QEMU_KILL_DIR); \
	trap '$(QEMU_KILL_DIR)' EXIT INT TERM HUP PIPE; set -e; $(PORTS_FREE) --recipe test-urw-canvas --base $(TEST_PORT_BASE); \
	echo "Running URW-CANVAS (GRUB URWriter label) gates..."; \
	QEMU_PIDDIR=$$QPIDDIR timeout --foreground $(T_URW_CANVAS) python3 $(PRIVATE_REPO)/tests/test_urw_canvas.py \
		$$(($(TEST_PORT_BASE)+129)) $$(($(TEST_PORT_BASE)+130))

# URW-MOUSE (private): the mouse in the writer.  Part A, a text boot with
# the canvas and no screen: clicks on the menus, the caret, a drag; part B,
# GRUB entry 2 (VBE): the arrow on QEMU's screendump, put back from the
# back-buffer, never over the console panel.  Serial +142, monitor +143.
T_URW_MOUSE ?= 900
test-urw-mouse: $(call FULL_ONLY,$(COMBINED))
	@$(RUN_MODE) test-urw-mouse --private forth/dict/urw-mouse.fth tests/test_urw_mouse.py; $(RUN_MODE_END); \
	QPIDDIR=$(BUILD)/test-urw-mouse.d; mkdir -p $$QPIDDIR; $(QEMU_KILL_DIR); \
	trap '$(QEMU_KILL_DIR)' EXIT INT TERM HUP PIPE; set -e; $(PORTS_FREE) --recipe test-urw-mouse --base $(TEST_PORT_BASE); \
	echo "Running URW-MOUSE (the mouse in the writer) gates..."; \
	QEMU_PIDDIR=$$QPIDDIR timeout --foreground $(T_URW_MOUSE) python3 $(PRIVATE_REPO)/tests/test_urw_mouse.py \
		$$(($(TEST_PORT_BASE)+142)) $$(($(TEST_PORT_BASE)+143))

# Run all tests (lint first, then functional tests)
# Reachability audit 2026-09-21 (docs/evidence/make-target-reachability-2026-09-21.md):
# test-translator was NOT in this list.  The UBT suite -- 25 suites, 115
# tests -- was invisible from the project's own test entry point while
# passing whenever it was invoked by hand.  Wired in by owner ruling.
# test-pipeline and check-sync were owed the same way and are wired with it.
#
# EXEMPT from this list, with reasons (same document):
#   QEMU trips (test-network, test-arm64-boot, test-cortexm, test-meta,
#     test-flush, test-ahci-write, test-squote-laydown-backstop0, run*) --
#     emulator trips, and QEMU is not a truth source.  test-network runs
#     again since 2026-10-05 but fails 6/52 (block data on B is the
#     previous block's); see finding-test-network-six-reds-after-crash-fix.
#   Outward-facing or destructive (pxe-*, write-block, write-catalog, iso,
#     combined, backstop0, blocks, free) -- these write boot media or push
#     to a network host and must never run automatically.
#   ubt-llm-validate, ubt-llm-validate-prefilter -- ADVISORY TOOLS, not
#     checks (owner ruling 2026-09-21).  A suite must be deterministic and
#     offline; a model adds network and cost to the class Ghidra was already
#     exempted from.  Its output carries no denominator and cannot be
#     re-taken, where every instrument here prints what it examined and
#     returns the same answer twice.  And it is the thirty-second rule's
#     family: where one side does not decide the same way twice, agreement
#     cannot be told from coincidence.  It runs on demand, a person reads
#     its output as evidence, and it never gates a build.  If it must ever
#     gate something, the gate goes on a deterministic artefact derived from
#     it and pinned -- the treatment the Ghidra oracle already has.
test: lint check-coverage test-smoke test-loops test-abort test-dict-bounds test-phys-alloc test-pci-typing test-xhci test-pci-bar test-firstboot test-block-reload test-blk-evict test-block-read-error test-squote-laydown test-install test-log-harness test-log-harness-nic test-log-restore test-log-validation test-log-decode-layout test-log-send test-lic-observe test-lic-imports test-dlg2form test-rtl8168-cksum test-stack-floor test-vga-wrap test-reload-vocab test-load-vocab test-resolve-deps test-dep-resolver test-vbr test-grub-cfg test-capture-boot-path test-pxe-label test-nasm-pin test-net-receive-replace test-vbe-boot test-vbe-nostub test-urw-canvas test-uefi-boot test-fat32-read test-port-stop test-uefi-netboot test-uefi2-gdt test-carrier-write-safe test-memdisk test-doc-drift test-make-wiring test-port-inventory test-kill-traps test-g6 test-mirror test-interp-abort test-pad-move test-hal test-hal-net test-hal-match test-hal-match-hp test-network test-vocabs test-gui test-integration test-file-stream test-survey test-translator test-pipeline test-pipeline-e2e test-net-flush-lf test-console-band test-free-boot test-search-order test-abort-routes test-vocab-dedup test-phys-refuse test-window-forms test-mouse-ui test-urw-mouse test-read-flags test-double-cell test-forth83 test-forth test-e820 test-ntfs-read test-x64 test-x64b test-x64c test-x64t test-x64bt test-x64ct test-x64mt test-x64h test-x64s test-x64n test-x64sm test-x64hm test-x64hn test-x64lz test-x64bz test-x64xw test-x64rn test-x64ln test-ide test-office test-cd test-dict-hole test-pubvocab test-forth-net test-forth-gfx test-urw-fonts test-public-clone test-sync-copies test-check-sync check-sync
	@echo "All tests passed!"

# test-timed: run every target on the test: line in order, one make per
# target, and write build/test-timing.tsv (seconds, exit, target) so the
# full-run cap (ARCHITECTURE-FIVE-STEPS R6) is set from measurement.
# Reads the list from the test: line itself; keeps going past failures
# like make -k, and exits 1 if any target failed.
# make -n test-timed still runs the loop (its line holds $(MAKE)), with
# every target dry-run: it writes a table of zeros, nothing else.
test-timed:
	@mkdir -p $(BUILD); OUT=$(BUILD)/test-timing.tsv; : > $$OUT; RC=0; \
	T0=$$(date +%s); \
	for t in $$(sed -n 's/^test: //p' Makefile); do \
		S=$$(date +%s); $(MAKE) --no-print-directory $$t; E=$$?; \
		[ $$E -eq 0 ] || RC=1; \
		printf '%s\t%s\t%s\n' $$(( $$(date +%s) - S )) $$E $$t >> $$OUT; \
	done; \
	printf '%s\t%s\t%s\n' $$(( $$(date +%s) - T0 )) $$RC TOTAL >> $$OUT; \
	echo "Timing: $$OUT"; sort -rn $$OUT | head -15; exit $$RC

# test-snapshot: the full run from throwaway clones of both repos at
# fixed commits (default HEAD; SNAP_PUB= / SNAP_PRIV= name others), in
# $TMPDIR/forthos-snapshot, so the real trees stay free to edit and
# build (ARCHITECTURE-FIVE-STEPS R6). SNAP_TARGETS= runs a subset, marked
# SUBSET in the result. CLONES clones run side by side,
# each its share of the test: line one target at a time. Writes only
# build/test-snapshot.txt here; fails on any skipped target. Default 12
# clones (owner 2026-12-13: two twelve-lane runs took 490 s each, ten
# 546 s; ten was the owner's of 2026-12-06; test-network alone, 448 s,
# is the longest lane), R6 cap 10 minutes (owner 2026-11-15).
CLONES ?= 12
test-snapshot:
	@python3 tools/test_snapshot.py --private-repo $(PRIVATE_REPO) --clones $(CLONES) \
		$(if $(SNAP_PUB),--public $(SNAP_PUB)) $(if $(SNAP_PRIV),--private $(SNAP_PRIV)) \
		$(if $(SNAP_TARGETS),--targets '$(SNAP_TARGETS)')

# Create ISO (requires xorriso)
iso: $(ACTIVE_IMAGE)
	mkdir -p $(BUILD)/iso
	cp $(ACTIVE_IMAGE) $(BUILD)/iso/bmforth.img
	xorriso -as mkisofs -b bmforth.img -no-emul-boot -o $(BUILD)/bmforth.iso $(BUILD)/iso/

# Check syntax only (no output)
check: lint
	$(NASM) -f bin -o /dev/null $(SRC_BOOT)/boot.asm
	$(NASM) -f bin -o /dev/null $(SRC_BOOT)/vbr.asm
	$(NASM) -f bin -o /dev/null $(SRC_KERNEL)/forth.asm
	@echo "Syntax check passed."

# NTFS test image (lives outside build/ to survive make clean)
$(NTFS_TEST): tools/make-ntfs-test-image.sh
	mkdir -p test-data
	sudo bash $< $@
	sudo chown $$USER $@

# Clean build artifacts
clean:
	rm -rf $(BUILD)

# Show help
help:
	@echo "Bare-Metal Forth Build System"
	@echo "============================="
	@echo ""
	@echo "Targets:"
	@echo "  all            - Build disk image (default)"
	@echo "  run            - Run in QEMU (text mode)"
	@echo "  run-gui        - Run in QEMU with graphics"
	@echo "  run-serial     - Run with serial output"
	@echo "  debug          - Run with GDB server"
	@echo "  blocks         - Create blank 1MB block storage disk"
	@echo "  run-blocks     - Run with block storage attached (text mode)"
	@echo "  run-blocks-gui - Run with block storage attached (graphics)"
	@echo "  write-block    - Write source file into a block (BLK=n SRC=file)"
	@echo "  check          - Syntax check only"
	@echo "  iso            - Create bootable ISO"
	@echo "  free           - Build free-tier image (public vocabs only)"
	@echo "  run-free       - Run free-tier image in QEMU (text mode)"
	@echo "  check-sync     - Verify every private file's copy matches private repo"
	@echo "  clean          - Remove build artifacts"
	@echo "  help           - Show this help"
	@echo ""
	@echo "Block Storage:"
	@echo "  make blocks                          # Create blank disk"
	@echo "  make write-block BLK=0 SRC=file.fth  # Write source to block 0"
	@echo "  make run-blocks                      # Boot with blocks disk"
	@echo ""
	@echo "Requirements:"
	@echo "  - nasm (Netwide Assembler)"
	@echo "  - qemu-system-i386 (for testing)"
	@echo "  - python3 (for write-block utility)"

# --- PXE Dev Workflow ---

.PHONY: pxe-setup pxe-push pxe-status

pxe-setup:
	@echo "Setting up PXE boot server..."
	@bash tools/pxe/setup-tftp.sh
	@bash tools/pxe/setup-dnsmasq.sh
	@bash tools/pxe/install-pxelinux-cfg.sh
	@echo ""
	@echo "PXE setup complete. Run 'make pxe-push' to deploy an image."

pxe-push: $(COMBINED) check-kernel-size
	@bash tools/pxe/push.sh

pxe-status:
	@bash tools/pxe/test-pxe.sh

# Stage the GRUB-PXE netboot tree (side-by-side with pxelinux)
grub-net: $(COMBINED) tools/pxe/grub.cfg
	@bash tools/pxe/build-grub-net.sh

# Push staged GRUB tree to /srv/tftp (side-by-side; no cutover)
pxe-push-grub: grub-net
	@bash tools/pxe/push-grub.sh

.PHONY: all run run-gui run-serial debug check clean help iso blocks run-blocks run-blocks-gui write-block write-catalog combined usb-image check-coverage desk-hashes check-kernel-size test test-blk-evict test-block-read-error test-mirror test-interp-abort test-pad-move test-smoke test-loops test-vocabs test-gui test-integration test-flush test-network test-ahci-write test-file-stream test-log-harness test-log-harness-nic test-log-restore test-log-validation test-log-decode-layout test-log-send test-lic-observe test-lic-imports test-dlg2form test-rtl8168-cksum test-stack-floor test-vga-wrap test-reload-vocab test-load-vocab test-resolve-deps test-dep-resolver test-pipeline-e2e test-net-flush-lf test-console-band test-window-focus test-free-boot test-search-order test-abort-routes test-vocab-dedup test-phys-refuse test-window-forms test-mouse-ui test-urw-mouse test-read-flags test-double-cell test-forth83 test-meta-b6b pxe-setup pxe-push pxe-status grub-net pxe-push-grub free run-free check-sync test-check-sync test-sync-copies test-grub-cfg test-capture-boot-path test-pxe-label test-nasm-pin test-net-receive-replace test-vbe-boot test-vbe-nostub test-urw-canvas test-g6 test-uefi-netboot test-hal test-hal-net test-hal-match test-hal-match-hp
