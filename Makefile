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
EMBED_VOCABS = forth/dict/hardware.fth forth/dict/hal.fth forth/dict/port-mapper.fth forth/dict/echoport.fth forth/dict/pci-enum.fth forth/dict/catalog-resolver.fth forth/dict/ahci.fth forth/dict/rtl8168.fth forth/dict/ntfs.fth forth/dict/auto-detect.fth forth/dict/ui-core.fth forth/dict/ui-parser.fth forth/dict/ui-events.fth forth/dict/gui-harvest.fth forth/dict/ps2-keyboard.fth forth/dict/file-editor-core.fth forth/dict/file-editor-disk.fth
EMBEDDED = $(BUILD)/embedded.bin

# Free-tier vocabularies (public-tracked only, no paid/gitignored content)
# Excludes: file-editor-disk (NTFS/AHCI), file-stream (NTFS/AHCI/RTL8168),
#   file-browser (NTFS). NOTEPAD works RAM-only via file-editor-core vectors.
EMBED_VOCABS_FREE = forth/dict/hardware.fth forth/dict/hal.fth forth/dict/port-mapper.fth forth/dict/echoport.fth \
    forth/dict/pci-enum.fth forth/dict/catalog-resolver.fth forth/dict/ps2-keyboard.fth \
    forth/dict/ui-core.fth forth/dict/ui-parser.fth forth/dict/ui-events.fth \
    forth/dict/gui-harvest.fth forth/dict/file-editor-core.fth forth/dict/notepad-form.fth \
    forth/dict/notepad.fth forth/dict/hello-form.fth forth/dict/hello-app.fth \
    forth/dict/settings-form.fth forth/dict/settings.fth \
    forth/dict/file-browser-form.fth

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

$(EMBEDDED): $(EMBED_VOCABS) tools/embed-vocabs.py $(BUILD)/embed-vocabs.list | $(BUILD)
	python3 tools/embed-vocabs.py $@ $(EMBED_VOCABS)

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

$(EMBEDDED_FREE): $(EMBED_VOCABS_FREE) tools/embed-vocabs.py $(BUILD)/embed-vocabs-free.list | $(BUILD)
	python3 tools/embed-vocabs.py $@ $(EMBED_VOCABS_FREE)

$(KERNEL_FREE): $(SRC_KERNEL)/forth.asm $(EMBEDDED_FREE) | $(BUILD)
	$(NASM) -f bin -dEMBED_FILE='"build/embedded-free.bin"' -o $@ $<

$(IMAGE_FREE): $(BOOTLOADER) $(KERNEL_FREE) tools/boot_gate.py
	@echo "Creating free-tier disk image..."
	cat $(BOOTLOADER) $(KERNEL_FREE) > $@
	@echo "Free-tier image: $@ ($$(stat -c%s $@) bytes)"
	@python3 tools/boot_gate.py $@ || { rm -f $@; exit 1; }

free: $(IMAGE_FREE)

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
PAID_VOCABS = ahci rtl8168 ntfs auto-detect fat32 surveyor file-editor-disk log-harness lic-observe cd-atapi hal-machines atapi-ahci urw-canvas urw-fonts urw-doc urw-layout urw-edit urw-file urw-txt urw-rtf urw-net urw-ntfs urw-find urw-spell urwriter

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
# with the kernel the image stays under 4 MB, the UEFI module-move cap (forth.asm MB2_MOVE_TO; 3983 max)
BLOCKS_COUNT = 3968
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
	        $(if $(URN1),--raw URN1=$(URN1))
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
$(BLOCKS): $(VOCAB_SOURCES) tools/write-catalog.py tools/make_font_blocks.py $(VBR) $(URF1) $(URS1) $(URN1)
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
write-catalog: $(BLOCKS) $(VBR) $(URF1) $(URS1) $(URN1)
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
TEST_FTH = $(wildcard tests/forth/runner.fth tests/forth/state-core.fth tests/forth/forth83.fth tests/forth/ui-clip.fth tests/forth/ui-check.fth tests/forth/key-nav.fth tests/forth/mem-map.fth tests/forth/runner-skip.fth)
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
T_DICT_BOUNDS ?= 50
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
test-phys-alloc: $(call FULL_ONLY,$(ACTIVE_IMAGE))
	@$(RUN_MODE) test-phys-alloc --tree forth/dict/ahci.fth --reason 'needs the private vocabularies'; $(RUN_MODE_END); \
	PIDF=$(BUILD)/test-phys-alloc.pid; $(QEMU_KILL); \
	trap '$(QEMU_KILL)' EXIT INT TERM HUP PIPE; set -e; $(PORTS_FREE) --recipe test-phys-alloc --base $(TEST_PORT_BASE); \
	echo "Running physical allocator test..."; \
	$(QEMU) -drive file=$(ACTIVE_IMAGE),format=raw,if=floppy \
		-serial tcp:127.0.0.1:$$(($(TEST_PORT_BASE)+98)),server=on,wait=off \
		-display none -daemonize -pidfile $$PIDF; \
	sleep 2; \
	timeout --foreground $(T_PHYS_ALLOC) python3 tests/test_phys_alloc.py $$(($(TEST_PORT_BASE)+98)) $(ACTIVE_IMAGE)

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

# PCI-BAR gate, (bz) R2 (docs/evidence/bz-base-finding-prereg-2026-09-27.md):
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
		-device ahci,id=ahci0 \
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

$(DEBUG_KERNEL): $(SRC_KERNEL)/forth.asm | $(BUILD)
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
test-vocab-dedup: $(COMBINED)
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
# their own, so a public clone runs them. Each file's PRELOAD line reads
# its vocabulary in; the image holds nothing else, so no other suite's
# ROOM line moves.
TEST_PUBVOCAB_IMG = $(BUILD)/test-pubvocab.img
TEST_PUBVOCAB_FTH = tests/forth/runner.fth tests/forth/sha256.fth tests/forth/rtc.fth tests/forth/machine.fth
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
	echo "Running in-machine suites, the public vocabularies SHA256, RTC, MACHINE..."; \
	timeout --foreground $(T_PUBVOCAB) sh -c 'bad=0; \
	python3 tests/forth_launch.py $(TEST_PUBVOCAB_IMG) $(COMBINED) tests/forth/pubvocab-expected.txt $$(($(TEST_PORT_BASE)+147)) 40 || bad=1; \
	python3 tests/forth_launch.py $(TEST_PUBVOCAB_IMG) $(COMBINED) tests/forth/pubvocab-expected.txt $$(($(TEST_PORT_BASE)+147)) 40 --start $(TEST_PUBVOCAB_IMG).card --keys 100 || bad=1; \
	python3 tests/forth_launch.py $(TEST_PUBVOCAB_IMG) $(COMBINED) tests/forth/pubvocab-expected.txt $$(($(TEST_PORT_BASE)+147)) 40 --start $(TEST_PUBVOCAB_IMG).card --keys 2000 || bad=1; \
	if [ $$bad = 0 ]; then echo "test-pubvocab: PASS (3 boots)"; else echo "test-pubvocab: FAIL"; fi; exit $$bad'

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
T_E820 ?= 120
E820_START = printf 'HEX %s CONSTANT E820-WANT %s CONSTANT E820-ALL DECIMAL\n' $(2) $(3) > $(BUILD)/test-e820-$(1).start; cat $(TEST_E820_IMG).start >> $(BUILD)/test-e820-$(1).start
test-e820: $(TEST_E820_IMG) $(TEST_REGION_IMG) $(TEST_REGION24_IMG)
	@PIDF=$(BUILD)/test-e820.d/qemu.pid; $(QEMU_KILL); \
	trap '$(QEMU_KILL)' EXIT INT TERM HUP PIPE; set -e; $(PORTS_FREE) --recipe test-e820 --base $(TEST_PORT_BASE); \
	echo "Running suite E820 at -m 256, 64, 48 and 8, REGION at 256, REGION-24 at 24..."; \
	$(call E820_START,256,FEE0000,FF7FC00); $(call E820_START,64,3EE0000,3F7FC00); $(call E820_START,48,2EE0000,2F7FC00); $(call E820_START,8,6E0000,77FC00); \
	printf 'S" FILE-BROWSER" LOAD-VOCAB\n' > $(BUILD)/test-region-24.start; cat $(TEST_REGION24_IMG).start >> $(BUILD)/test-region-24.start; \
	timeout --foreground $(T_E820) sh -c 'bad=0; \
	python3 tests/forth_launch.py $(TEST_E820_IMG) $(COMBINED) tests/forth/e820-expected.txt $$(($(TEST_PORT_BASE)+144)) 40 --mem 256 --start $(BUILD)/test-e820-256.start || bad=1; \
	python3 tests/forth_launch.py $(TEST_E820_IMG) $(COMBINED) tests/forth/e820-expected.txt $$(($(TEST_PORT_BASE)+144)) 40 --mem 64 --start $(BUILD)/test-e820-64.start || bad=1; \
	python3 tests/forth_launch.py $(TEST_E820_IMG) $(COMBINED) tests/forth/e820-expected.txt $$(($(TEST_PORT_BASE)+144)) 40 --mem 48 --start $(BUILD)/test-e820-48.start || bad=1; \
	python3 tests/forth_launch.py $(TEST_E820_IMG) $(COMBINED) tests/forth/e820-8-expected.txt $$(($(TEST_PORT_BASE)+144)) 40 --mem 8 --start $(BUILD)/test-e820-8.start || bad=1; \
	python3 tests/forth_launch.py $(TEST_REGION_IMG) $(COMBINED) tests/forth/region-expected.txt $$(($(TEST_PORT_BASE)+144)) 40 --mem 256 || bad=1; \
	python3 tests/forth_launch.py $(TEST_REGION24_IMG) $(COMBINED) tests/forth/region-24-expected.txt $$(($(TEST_PORT_BASE)+144)) 40 --mem 24 --start $(BUILD)/test-region-24.start || bad=1; \
	if [ $$bad = 0 ]; then echo "test-e820: PASS (6 boots)"; else echo "test-e820: FAIL"; fi; exit $$bad'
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

# In-machine NTFS reading (private TASK_READ_AND_REBUILD_FORMS slice 1):
# the private suite $(PRIVATE_REPO)/tests/forth/ntfs-read.fth on its own
# test image, with build/ntfs-read.img on AHCI. Private: skips whole in a
# public clone (run_mode), whose free tier pulls in no prerequisite.
# After it, xl-native.fth, build/mem-rows.fth and xl-block-cases.fth (private
# TASK_S3A_FIRST_TRANSLATED_LEAF): the S3a program block. Stage 3:
# build/leaf-407c67.fth, between the rows and the cases. Since TASK_S3B's
# catalog step the runtime is the product vocabulary XL-BLOCK, loaded by
# xl-native.fth's PRELOAD on the start line; xl-native.fth holds XL-NATIVE,
# its trampoline and its checked list, in test blocks only.
# Last, xl-block64.fth and xl-block64-cases.fth (private TASK_X64_FIRST_LEAF
# section 7): XL-BLOCK64, the 64-bit register file and program block, in
# test blocks only until stage 5's proof, and its cases on a synthetic PE32+
# image built in memory (nothing added to the volume).
TEST_NTFS_IMG = $(BUILD)/test-ntfs.img
LEAF_FTH = $(BUILD)/leaf-407c67.fth
XC_FTH = $(BUILD)/xc-notepad.fth
PROG_FTH = $(BUILD)/prog-401d33.fth
PROG2_FTH = $(BUILD)/prog-401d14.fth
PROG3_FTH = $(BUILD)/prog-401648.fth
PROG4_FTH = $(BUILD)/prog-40429c.fth
# Every flag formula -t prog can emit and 26 translated functions that store
# and read them (-t flagforms, private TASK_S3B section 13), in five parts,
# each opening its own suite so the runner reclaims it before the next
# (all at once do not fit), checked in the machine against the processor's
# own flags by the private suites xl-flags*-cases.fth.
FLAGS_FORMS = $(foreach p,4 2 1,$(BUILD)/xl-flagforms-$(p).fth $(BUILD)/xl-flagshifts-$(p).fth)
FLAGS_FTH = $(foreach p,4 2 1,$(BUILD)/xl-flagforms-$(p).fth $(BUILD)/xl-flagshifts-$(p).fth) $(BUILD)/xl-flagstores-a.fth $(BUILD)/xl-flagstores-b.fth
# test-ntfs-read's image is closed to new translated functions (owner
# 2026-12-02): its floor, XL-40429C's case Z0, is 8,192 B free where that
# suite starts. Another 32-bit function to run in the machine: ask the owner
# about moving these suites to an image of their own first.
NTFS_READ_FTH = $(PRIVATE_REPO)/tests/forth/ntfs-read.fth $(PRIVATE_REPO)/tests/forth/xl-native.fth $(BUILD)/mem-rows.fth $(LEAF_FTH) $(PRIVATE_REPO)/tests/forth/xl-block-cases.fth $(XC_FTH) $(PRIVATE_REPO)/tests/forth/xl-win32-cases.fth $(PROG_FTH) $(PRIVATE_REPO)/tests/forth/xl-401d33-cases.fth $(PROG2_FTH) $(PRIVATE_REPO)/tests/forth/xl-401d14-cases.fth $(PRIVATE_REPO)/tests/forth/xl-flags-cases.fth $(BUILD)/xl-flagforms-4.fth $(PRIVATE_REPO)/tests/forth/xl-flags-4-cases.fth $(BUILD)/xl-flagshifts-4.fth $(PRIVATE_REPO)/tests/forth/xl-flags-4b-cases.fth $(BUILD)/xl-flagforms-2.fth $(PRIVATE_REPO)/tests/forth/xl-flags-2-cases.fth $(BUILD)/xl-flagshifts-2.fth $(PRIVATE_REPO)/tests/forth/xl-flags-2b-cases.fth $(BUILD)/xl-flagforms-1.fth $(PRIVATE_REPO)/tests/forth/xl-flags-1-cases.fth $(BUILD)/xl-flagshifts-1.fth $(PRIVATE_REPO)/tests/forth/xl-flags-1b-cases.fth $(BUILD)/xl-flagstores-a.fth $(PRIVATE_REPO)/tests/forth/xl-flags-sa-cases.fth $(BUILD)/xl-flagstores-b.fth $(PRIVATE_REPO)/tests/forth/xl-flags-sb-cases.fth $(PROG3_FTH) $(PRIVATE_REPO)/tests/forth/xl-401648-cases.fth $(PROG4_FTH) $(PRIVATE_REPO)/tests/forth/xl-40429c-cases.fth
# test-x64 (private TASK_X64_FIRST_LEAF section 8; owner 2026-12-02, a
# one-time exception to the rule against new targets that boot QEMU, made
# because test-ntfs-read's image had about 4 KB of dictionary left where its
# last suites start): the 64-bit suites in an image of their own, XL-BLOCK64
# moved here from test-ntfs-read; the last suite, X64-FLOOR, is the floor.
# XL-ARITH64 (section 8d): the reference's arith lines (build/x64-ref-arith.fth,
# build-time only, opening the suite) run through xl-x64-check.fth's words.
# XL-FLAGS64 (section 8e): every width-64 flag formula (-t flagforms -f 8,
# opening the suite) against the reference's flags lines, through XF.
# XL-FSTORE64 (section 8i): our own functions (tools/x64ref/store.asm, a PE32+
# image built by NASM), run natively by x64ref (store) and translated by
# -t prog64 (build/x64-store-prog.fth); the image written into the stage and
# mapped by build/x64-ref-image.fth, which opens the suite.
# Import calls (section 13b): tests/forth/xl-win64.fth (XQIMP, the call table's
# words) after xl-block64.fth, before any translated program; the store image's
# call table, build/xc-store64.fth, made at build time from x64store.exe's import
# and delay-load tables by the private tools/xl_calltable.py, before the checker.
# XL-1400206F0 (section 13c): the HP's notepad's 0x1400206F0, which calls
# SetLastError through its import slot: xl-6f0-check.fth opens the suite and
# maps the file from the volume; its -t prog64 Forth (build/x64-6f0-prog.fth);
# its call table (build/xc-hp64.fth); the host model's lines
# (build/x64-ref-6f0.fth, which bind the table first); then the cases.
# XL-140022220 (section 16c): the HP's notepad's 0x140022220, an indirect call
# through the call guard to the function in its table, with two callees, each a
# program of its own (build/x64-22220-prog.fth, the registrations appended);
# the call table and the guard's list (build/xc-hp64.fth); the host model's
# lines (build/x64-ref-22220.fth, which bind both first); then the cases.
# The integer forms of set e (section 26, owner 2026-12-04), after XL-DELL-MCPYS:
# xl-int64-check.fth's words, then each family's reference lines (x64ref, pinned,
# opening the family's suite) and its cases: XL-MUL64 (family b, imul and mul),
# XL-REXB64 (family a, sil and dil under a REX prefix), XL-BIT64 (family c,
# bt, bts and btr), XL-CEXT64 (family d, cbw cwde cdqe cwd cdq cqo; no proof
# function).
# Each family's proof function joins XL-DELL-MCPYS (X64_MCPYS_PROGS, its host
# model's lines after the gcall lines): 0x140011ABC (family b), 0x140009910
# (family a), 0x140006420 (family c).
# XL-14000175C (section 9d): the HP's notepad's 0x14000175C, the first 64-bit
# function from a real program run and checked: xl-leaf64-check.fth opens the
# suite and maps the file from the volume; its -t prog64 Forth
# (build/x64-leaf-prog.fth, build-time only); the host model's lines
# (build/x64-ref-leaf.fth) run it; then the cases.
# Split in two images (owner 2026-12-05; section 24's proposal, no case changed):
# test-x64 runs the first eight suites (XL-BLOCK64 to XL-HEAP64B), test-x64b the
# rest (XL-14000175C to XL-CEXT64, the Dell's among them), each ending with
# X64-FLOOR. Both open with x64.fth, xl-block64.fth and xl-win64.fth; test-x64b
# also loads xl-x64-check.fth, the one other file outside a suite before its
# first suite, which xl-int64-check.fth's words use.
# Split again (private TASK_X64_FIRST_LEAF 64a, owner 2026-12-09, no case
# changed): XL-DELL-MCPYS moves from test-x64b to test-x64c, which opens with
# x64.fth, xl-block64.fth and xl-win64.fth only (the suite defines its own GR
# and uses nothing of xl-x64-check.fth's) and ends with its own X64-FLOOR.
# Its first suite, XL-NOX64CHK64 (xl-nox64chk.fth), guards that absence.
# XL-COOKIE64 (the HP's cases, then the Dell's, in one suite) stays in test-x64b.
# The atomics (private TASK_X64_FIRST_LEAF 43, owner 2026-12-06): XL-ATOM64 in
# test-x64, before X64-FLOOR: x64ref atomimg maps atom.asm (an image of our own
# bytes) and opens the suite; -t prog64's program for each of its functions
# (build/x64-atom-prog.fth, owner 2026-12-06: the suite runs the translator's
# own output); xl-atom64-check.fth's words; x64ref atom's lines; the cases. The six proof functions join XL-HP-FREE (0x140001C38, 0x1400220F0,
# 0x1400240FC: X64_HFREE_PROGS) and XL-DELL-MCPYS (0x140006D00, 0x140025F50,
# 0x140001BC8: X64_MCPYS_PROGS), their lines (x64ref parts 1c38 220f0 240fc,
# 6d00 25f50 1bc8, the shared simple harness's) after each suite's simple
# imports' cases, then their cases.
# The stack limit read (private TASK_X64_FIRST_LEAF 47, owner 2026-12-06, ruling
# 1 on 4c and its correction): XL-PROBE64 in test-x64, after XL-ATOM64: x64ref
# stklimimg maps stklim.asm (our own image) and opens the suite; -t prog64's
# program for its q0 and q1 (build/x64-stklim-prog.fth); xl-probe64-check.fth's
# words; x64ref stklim's lines (q0 and q1 run natively, the GS base at a
# stand-in); the cases. The notepads' probes join XL-HP-FREE (0x1400251B0:
# X64_HFREE_PROGS) and XL-DELL-MCPYS (0x140027440: X64_MCPYS_PROGS), their
# lines (x64ref parts 251b0 and 27440, the shared simple harness's) after the
# atomics' cases, then their cases.
# XL-OVL64 (private TASK_X64_FIRST_LEAF 66), read after XL-UNITS64.
X64_OVL_FTH = $(BUILD)/x64-ovl-unitsimg.fth $(PRIVATE_REPO)/tests/forth/xl-ovl64.fth $(PRIVATE_REPO)/tests/forth/xl-ovl64-check.fth $(BUILD)/x64-ovl-units-u.fth $(PRIVATE_REPO)/tests/forth/xl-ovl64-cases.fth $(BUILD)/x64-ovl-vroomimg.fth $(BUILD)/x64-ovl-vroom-u.fth $(PRIVATE_REPO)/tests/forth/xl-ovl64-vroom.fth $(BUILD)/x64-ovl-ovlimg.fth $(BUILD)/x64-ovl-ovl-u.fth $(PRIVATE_REPO)/tests/forth/xl-ovl64-ovl.fth
# XL-MEM64's files (private TASK_X64_FIRST_LEAF 69r, owner rulings M2b, N2-N4):
# test-x64 reads them between X64A_HEAD and X64A_TAIL, as before; test-x64t
# reads the head and the tail only, and test-x64mt, XL-MEM64's own twin
# image, reads them after xl-x64-g.fth alone (the group counts, taken out of
# xl-x64-check.fth, which every other image reads just after it): XL-MEM64
# there has the room xl-x64-check.fth takes. XL-SLIMCHK64 (xl-slimchk.fth),
# its first suite after the twin's own, guards that absence.
X64_MEM_FTH = $(BUILD)/x64-ref-image2.fth $(BUILD)/x64-store2-prog.fth $(BUILD)/xc-store64.fth $(PRIVATE_REPO)/tests/forth/xl-mem64-check.fth $(PRIVATE_REPO)/tests/forth/xl-xsa64.fth $(BUILD)/x64-ref-mem.fth $(PRIVATE_REPO)/tests/forth/xl-mem64-cases.fth
X64A_HEAD = $(PRIVATE_REPO)/tests/forth/x64.fth $(PRIVATE_REPO)/tests/forth/xl-block64.fth $(PRIVATE_REPO)/tests/forth/xl-win64.fth $(PRIVATE_REPO)/tests/forth/xl-block64-cases.fth $(PRIVATE_REPO)/tests/forth/xl-x64-g.fth $(PRIVATE_REPO)/tests/forth/xl-x64-check.fth $(BUILD)/x64-ref-arith.fth $(PRIVATE_REPO)/tests/forth/xl-arith64-cases.fth $(BUILD)/xl-flagforms64.fth $(PRIVATE_REPO)/tests/forth/xl-flags64-check.fth $(BUILD)/x64-ref-flags.fth $(PRIVATE_REPO)/tests/forth/xl-flags64-cases.fth $(BUILD)/x64-ref-image.fth $(BUILD)/x64-store-prog.fth $(BUILD)/xc-store64.fth $(PRIVATE_REPO)/tests/forth/xl-fstore64-check.fth $(PRIVATE_REPO)/tests/forth/xl-xsa64.fth $(BUILD)/x64-ref-store-hi.fth $(PRIVATE_REPO)/tests/forth/xl-fstore64-cases.fth $(BUILD)/x64-ref-image3.fth $(BUILD)/x64-store0-prog.fth $(BUILD)/xc-store64.fth $(PRIVATE_REPO)/tests/forth/xl-fstore64-check.fth $(PRIVATE_REPO)/tests/forth/xl-xsa64.fth $(BUILD)/x64-ref-store-lo.fth $(PRIVATE_REPO)/tests/forth/xl-fstore64b-cases.fth
X64A_TAIL = $(BUILD)/x64-ref-image4.fth $(BUILD)/x64-heap-prog.fth $(BUILD)/xc-heap64.fth $(PRIVATE_REPO)/tests/forth/xl-heap64-check.fth $(PRIVATE_REPO)/tests/forth/xl-xsa64.fth $(PRIVATE_REPO)/tests/forth/xl-hsa64.fth $(BUILD)/x64-ref-heap.fth $(PRIVATE_REPO)/tests/forth/xl-heap64-cases.fth $(BUILD)/x64-ref-image5.fth $(BUILD)/x64-heap2-prog.fth $(BUILD)/xc-heap64.fth $(PRIVATE_REPO)/tests/forth/xl-heap64-check.fth $(PRIVATE_REPO)/tests/forth/xl-heap64b-cases.fth $(BUILD)/x64-ref-atomimg.fth $(BUILD)/x64-atom-prog.fth $(PRIVATE_REPO)/tests/forth/xl-atom64-check.fth $(BUILD)/x64-ref-atom.fth $(PRIVATE_REPO)/tests/forth/xl-atom64-cases.fth $(BUILD)/x64-ref-stklimimg.fth $(BUILD)/x64-stklim-prog.fth $(PRIVATE_REPO)/tests/forth/xl-probe64-check.fth $(BUILD)/x64-ref-stklim.fth $(PRIVATE_REPO)/tests/forth/xl-probe64-cases.fth $(BUILD)/x64-ref-sseimg.fth $(BUILD)/x64-sse-prog.fth $(BUILD)/xc-sse64.fth $(PRIVATE_REPO)/tests/forth/xl-sse64-check.fth $(BUILD)/x64-ref-sse.fth $(PRIVATE_REPO)/tests/forth/xl-sse64-cases.fth $(BUILD)/x64-ref-divimg.fth $(BUILD)/x64-divsh-prog.fth $(PRIVATE_REPO)/tests/forth/xl-div64-check.fth $(BUILD)/x64-ref-div.fth $(PRIVATE_REPO)/tests/forth/xl-div64-cases.fth $(BUILD)/x64-ref-fenceimg.fth $(BUILD)/x64-fence-prog.fth $(PRIVATE_REPO)/tests/forth/xl-fence64-check.fth $(BUILD)/x64-ref-fence.fth $(PRIVATE_REPO)/tests/forth/xl-fence64-cases.fth $(BUILD)/x64-ref-ssemvimg.fth $(BUILD)/x64-ssemv-prog.fth $(PRIVATE_REPO)/tests/forth/xl-ssemv64-check.fth $(BUILD)/x64-ref-ssemv.fth $(PRIVATE_REPO)/tests/forth/xl-ssemv64-cases.fth $(BUILD)/x64-ref-retpsimg.fth $(BUILD)/x64-retps-prog.fth $(PRIVATE_REPO)/tests/forth/xl-retps64-check.fth $(BUILD)/x64-ref-retps.fth $(PRIVATE_REPO)/tests/forth/xl-retps64-cases.fth $(BUILD)/x64-ref-repsimg.fth $(BUILD)/x64-reps-prog.fth $(PRIVATE_REPO)/tests/forth/xl-reps64-check.fth $(BUILD)/x64-ref-reps.fth $(PRIVATE_REPO)/tests/forth/xl-reps64-cases.fth $(BUILD)/x64-ref-repsfimg.fth $(BUILD)/x64-repsf-prog.fth $(PRIVATE_REPO)/tests/forth/xl-repsf64-check.fth $(BUILD)/x64-ref-repsf.fth $(BUILD)/x64-ref-ldx.fth $(BUILD)/x64-ref-stx.fth $(PRIVATE_REPO)/tests/forth/xl-repsf64-cases.fth $(BUILD)/x64-ref-xmmsaveimg.fth $(BUILD)/x64-xmmsave-prog.fth $(PRIVATE_REPO)/tests/forth/xl-xmmsave64-check.fth $(BUILD)/x64-ref-xmmsave.fth $(PRIVATE_REPO)/tests/forth/xl-xmmsave64-cases.fth $(BUILD)/x64-ref-jccaimg.fth $(BUILD)/x64-jcca-prog.fth $(PRIVATE_REPO)/tests/forth/xl-jcca64-check.fth $(BUILD)/x64-ref-jcca.fth $(PRIVATE_REPO)/tests/forth/xl-jcca64-cases.fth $(BUILD)/x64-ref-xmmimpimg.fth $(BUILD)/x64-xmmimp-prog.fth $(BUILD)/xc-xmmimp64.fth $(PRIVATE_REPO)/tests/forth/xl-xmmimp64-check.fth $(PRIVATE_REPO)/tests/forth/xl-xmmimp64-cases.fth $(BUILD)/x64-ref-xjunkimg.fth $(BUILD)/x64-xjunk-prog.fth $(BUILD)/xc-xjunk64.fth $(PRIVATE_REPO)/tests/forth/xl-xjunk64-check.fth $(PRIVATE_REPO)/tests/forth/xl-xjunk64-cases.fth $(BUILD)/x64-ref-vroomimg.fth $(BUILD)/x64-vroom-prog.fth $(PRIVATE_REPO)/tests/forth/xl-vroom64-check.fth $(PRIVATE_REPO)/tests/forth/xl-vroom64-cases.fth $(PRIVATE_REPO)/tests/forth/xl-vroomfull64.fth $(BUILD)/x64-ref-unitsimg.fth $(BUILD)/x64-units-prog.fth $(BUILD)/x64-units-units.fth $(PRIVATE_REPO)/tests/forth/xl-units64-check.fth $(PRIVATE_REPO)/tests/forth/xl-units64-cases.fth $(X64_OVL_FTH) $(BUILD)/x64-ref-gdispimg.fth $(PRIVATE_REPO)/tests/forth/xl-iterm64.fth $(BUILD)/x64-gdisp-prog.fth $(BUILD)/xc-gdisp64.fth $(PRIVATE_REPO)/tests/forth/xl-gdisp64-check.fth $(PRIVATE_REPO)/tests/forth/xl-xsa64.fth $(BUILD)/x64-ref-gdisp.fth $(PRIVATE_REPO)/tests/forth/xl-gdisp64-cases.fth $(PRIVATE_REPO)/tests/forth/xl-gdisp64-end.fth $(BUILD)/x64-ref-fjoinimg.fth $(BUILD)/x64-fjoin-prog.fth $(BUILD)/xc-fjoin64.fth $(PRIVATE_REPO)/tests/forth/xl-fjoin64-check.fth $(PRIVATE_REPO)/tests/forth/xl-xsa64.fth $(BUILD)/x64-ref-fjoin.fth $(PRIVATE_REPO)/tests/forth/xl-fjoin64-cases.fth $(PRIVATE_REPO)/tests/forth/xl-fjoin64-end.fth $(BUILD)/x64-ref-tebimg.fth $(PRIVATE_REPO)/tests/forth/xl-teb64.fth $(BUILD)/x64-teb-prog.fth $(PRIVATE_REPO)/tests/forth/xl-teb64-check.fth $(BUILD)/x64-ref-teb.fth $(PRIVATE_REPO)/tests/forth/xl-teb64-cases.fth $(PRIVATE_REPO)/tests/forth/xl-teb64-end.fth $(PRIVATE_REPO)/tests/forth/xl-teboff64.fth $(PRIVATE_REPO)/tests/forth/xl-cpuid64.fth $(BUILD)/x64-ref-cpuidimg.fth $(BUILD)/x64-cpuid-prog.fth $(PRIVATE_REPO)/tests/forth/xl-cpuid64-check.fth $(PRIVATE_REPO)/tests/forth/xl-cpuid64-cases.fth $(PRIVATE_REPO)/tests/forth/x64-floor.fth
X64A_FTH = $(X64A_HEAD) $(X64_MEM_FTH) $(X64A_TAIL)
X64M_FTH = $(PRIVATE_REPO)/tests/forth/x64.fth $(PRIVATE_REPO)/tests/forth/xl-block64.fth $(PRIVATE_REPO)/tests/forth/xl-win64.fth $(PRIVATE_REPO)/tests/forth/xl-slimchk.fth $(PRIVATE_REPO)/tests/forth/xl-x64-g.fth $(X64_MEM_FTH) $(PRIVATE_REPO)/tests/forth/x64-floor.fth
X64B_FTH = $(PRIVATE_REPO)/tests/forth/x64.fth $(PRIVATE_REPO)/tests/forth/xl-block64.fth $(PRIVATE_REPO)/tests/forth/xl-win64.fth $(PRIVATE_REPO)/tests/forth/xl-x64-g.fth $(PRIVATE_REPO)/tests/forth/xl-x64-check.fth $(PRIVATE_REPO)/tests/forth/xl-nocpuid64.fth $(PRIVATE_REPO)/tests/forth/xl-leaf64-check.fth $(BUILD)/x64-leaf-prog.fth $(BUILD)/x64-ref-leaf.fth $(PRIVATE_REPO)/tests/forth/xl-leaf64-cases.fth $(PRIVATE_REPO)/tests/forth/xl-a10-check.fth $(BUILD)/x64-a10-prog.fth $(BUILD)/x64-ref-a10.fth $(PRIVATE_REPO)/tests/forth/xl-a10-cases.fth $(PRIVATE_REPO)/tests/forth/xl-6f0-check.fth $(BUILD)/x64-6f0-prog.fth $(BUILD)/xc-hp64.fth $(BUILD)/x64-ref-6f0.fth $(PRIVATE_REPO)/tests/forth/xl-6f0-cases.fth $(PRIVATE_REPO)/tests/forth/xl-22220-check.fth $(BUILD)/x64-22220-prog.fth $(BUILD)/xc-hp64.fth $(BUILD)/x64-ref-22220.fth $(PRIVATE_REPO)/tests/forth/xl-22220-cases.fth $(PRIVATE_REPO)/tests/forth/xl-22a8-check.fth $(BUILD)/x64-22a8-prog.fth $(BUILD)/xc-hp64.fth $(BUILD)/x64-ref-22a8.fth $(PRIVATE_REPO)/tests/forth/xl-22a8-cases.fth $(PRIVATE_REPO)/tests/forth/xl-hfree-check.fth $(BUILD)/x64-hfree-prog.fth $(BUILD)/xc-hp64.fth $(BUILD)/x64-ref-hfree.fth $(PRIVATE_REPO)/tests/forth/xl-simple-check.fth $(BUILD)/x64-shp-prog.fth $(BUILD)/x64-ref-shp.fth $(PRIVATE_REPO)/tests/forth/xl-shp-cases.fth $(BUILD)/x64-ref-1c38.fth $(BUILD)/x64-ref-220f0.fth $(BUILD)/x64-ref-240fc.fth $(PRIVATE_REPO)/tests/forth/xl-atomhp-cases.fth $(BUILD)/x64-ref-251b0.fth $(PRIVATE_REPO)/tests/forth/xl-probehp-cases.fth $(BUILD)/x64-ref-24838.fth $(PRIVATE_REPO)/tests/forth/xl-ssehp-cases.fth $(BUILD)/x64-ref-4644.fth $(PRIVATE_REPO)/tests/forth/xl-swaphp-cases.fth $(PRIVATE_REPO)/tests/forth/xl-hfree-cases.fth $(PRIVATE_REPO)/tests/forth/xl-int64-check.fth $(BUILD)/x64-ref-mul.fth $(PRIVATE_REPO)/tests/forth/xl-mul64-cases.fth $(BUILD)/x64-ref-rexb.fth $(PRIVATE_REPO)/tests/forth/xl-rexb64-cases.fth $(BUILD)/x64-ref-bit.fth $(PRIVATE_REPO)/tests/forth/xl-bit64-cases.fth $(BUILD)/x64-ref-cext.fth $(PRIVATE_REPO)/tests/forth/xl-cext64-cases.fth $(PRIVATE_REPO)/tests/forth/xl-ck-check.fth $(BUILD)/x64-25090-prog.fth $(BUILD)/xc-hp64.fth $(BUILD)/x64-ref-25090.fth $(PRIVATE_REPO)/tests/forth/xl-25090-cases.fth $(BUILD)/x64-27314-prog.fth $(BUILD)/xc-dell64.fth $(BUILD)/x64-ref-27314.fth $(PRIVATE_REPO)/tests/forth/xl-27314-cases.fth $(PRIVATE_REPO)/tests/forth/x64-floor.fth $(PRIVATE_REPO)/tests/forth/xl-cpguard64.fth $(PRIVATE_REPO)/tests/forth/xl-cpuid64.fth
X64C_FTH = $(PRIVATE_REPO)/tests/forth/x64.fth $(PRIVATE_REPO)/tests/forth/xl-block64.fth $(PRIVATE_REPO)/tests/forth/xl-win64.fth $(PRIVATE_REPO)/tests/forth/xl-nox64chk.fth $(PRIVATE_REPO)/tests/forth/xl-mcpys-check.fth $(BUILD)/x64-mcpys-prog.fth $(BUILD)/xc-dell64.fth $(BUILD)/x64-ref-mcpys.fth $(BUILD)/x64-ref-gcall.fth $(BUILD)/x64-ref-11abc.fth $(BUILD)/x64-ref-9910.fth $(BUILD)/x64-ref-6420.fth $(PRIVATE_REPO)/tests/forth/xl-simple-check.fth $(BUILD)/x64-sdell-prog.fth $(BUILD)/x64-ref-sdell.fth $(PRIVATE_REPO)/tests/forth/xl-sdell-cases.fth $(BUILD)/x64-ref-6d00.fth $(BUILD)/x64-ref-25f50.fth $(BUILD)/x64-ref-1bc8.fth $(PRIVATE_REPO)/tests/forth/xl-atomdell-cases.fth $(BUILD)/x64-ref-27440.fth $(PRIVATE_REPO)/tests/forth/xl-probedell-cases.fth $(BUILD)/x64-ref-87e0.fth $(PRIVATE_REPO)/tests/forth/xl-swapdell-cases.fth $(PRIVATE_REPO)/tests/forth/xl-mcpys-cases.fth $(PRIVATE_REPO)/tests/forth/x64-floor.fth
TEST_X64_IMG = $(BUILD)/test-x64.img
# The overlay's spill disk (private TASK_X64_FIRST_LEAF 68, FUTURE-TODO 58):
# 1 MiB of zeros, test-x64's second SATA disk (port 1). The spill range is
# blocks 0-38Eh on it (LBA E1h-7FEh, under ahci.fth's BLK-CEIL-LBA 800h);
# the launcher runs from a copy, so every run starts blank (ruling S1).
OVL_SPILL_IMG = $(BUILD)/ovl-spill.img
$(OVL_SPILL_IMG):
	@mkdir -p $(BUILD)
	head -c 1048576 /dev/zero > $@
TEST_X64B_IMG = $(BUILD)/test-x64b.img
TEST_X64C_IMG = $(BUILD)/test-x64c.img
# Each generated file a test image loads is checked first by
# tools/letter-hex.awk: no number whose first digit is a letter (owner ruling
# 2026-12-03, private TASK_X64_FIRST_LEAF 13a).
# The memory map's rows, made from docs/ARCHITECTURE.md at build time: the
# program block's window is checked against the one table, never a copy.
$(BUILD)/mem-rows.fth: docs/ARCHITECTURE.md tools/mem-rows.py | $(BUILD)
	python3 tools/mem-rows.py docs/ARCHITECTURE.md > $@.tmp && mv $@.tmp $@
# The translated function under test (stage 3, owner 2026-12-01): the
# translator's own output for ReactOS notepad's 0x407c67, made here at build
# time, never a committed copy; defined into XL-BLOCK. The translator under
# tools/translator/ (private, copied in) is rebuilt when its sources change;
# notepad is read from the corpus, never copied into a repository.
TRANSLATOR_BIN = tools/translator/bin/translator
$(TRANSLATOR_BIN): $(wildcard tools/translator/src/*/*.c tools/translator/include/*.h) tools/translator/Makefile
	$(MAKE) -s -C tools/translator >/dev/null
$(LEAF_FTH): $(TRANSLATOR_BIN) | $(BUILD)
	{ echo 'ONLY FORTH DEFINITIONS ALSO XL-BLOCK DEFINITIONS'; \
	  $(TRANSLATOR_BIN) $(CORPUS_ROOT)/reactos_0.4.15_notepad/notepad.exe $(LEAF_ARGS) && \
	  echo 'ONLY FORTH DEFINITIONS'; } > $@.tmp && mv $@.tmp $@
# The call table of ReactOS notepad (private TASK_S3B stage 4): one row per
# import slot, made here at build time from the corpus file by the private
# tools/xl_calltable.py (Phase A's import parser, the observer's names.txt,
# XL-WIN32's MAP lines), bound to the file's CRC-32; never a committed copy.
$(XC_FTH): $(PRIVATE_REPO)/tools/xl_calltable.py $(PRIVATE_REPO)/tools/lic_imports/lic_imports.py $(PRIVATE_REPO)/tools/lic_imports/names.txt $(PRIVATE_REPO)/forth/dict/xl-win32.fth | $(BUILD)
	python3 $(PRIVATE_REPO)/tools/xl_calltable.py $(CORPUS_ROOT)/reactos_0.4.15_notepad/notepad.exe $(PRIVATE_REPO)/tools/lic_imports/names.txt $(PRIVATE_REPO)/forth/dict/xl-win32.fth > $@.tmp && mv $@.tmp $@
# S3b's first proof (private TASK_S3B stage 5): ReactOS notepad's 0x401d33,
# HasFileExtension, translated here at build time by -t prog, defined into
# XL-BLOCK, never a committed copy (ruling 8).
$(PROG_FTH): $(TRANSLATOR_BIN) | $(BUILD)
	{ echo 'ONLY FORTH DEFINITIONS ALSO XL-BLOCK DEFINITIONS'; \
	  $(TRANSLATOR_BIN) $(CORPUS_ROOT)/reactos_0.4.15_notepad/notepad.exe $(PROG_ARGS) && \
	  echo 'ONLY FORTH DEFINITIONS'; } > $@.tmp && mv $@.tmp $@
# 0x401d14, the file-exists check (private TASK_S3B section 10), the same way.
$(PROG2_FTH): $(TRANSLATOR_BIN) | $(BUILD)
	{ echo 'ONLY FORTH DEFINITIONS ALSO XL-BLOCK DEFINITIONS'; \
	  $(TRANSLATOR_BIN) $(CORPUS_ROOT)/reactos_0.4.15_notepad/notepad.exe $(PROG2_ARGS) && \
	  echo 'ONLY FORTH DEFINITIONS'; } > $@.tmp && mv $@.tmp $@
# 0x401648, StringCchPrintfW (private TASK_S3B section 14a), the same way.
$(PROG3_FTH): $(TRANSLATOR_BIN) | $(BUILD)
	{ echo 'ONLY FORTH DEFINITIONS ALSO XL-BLOCK DEFINITIONS'; \
	  $(TRANSLATOR_BIN) $(CORPUS_ROOT)/reactos_0.4.15_notepad/notepad.exe $(PROG3_ARGS) && \
	  echo 'ONLY FORTH DEFINITIONS'; } > $@.tmp && mv $@.tmp $@
# 0x40429c, DIALOG_Printing_DialogProc (private TASK_S3B section 14b), the same way.
$(PROG4_FTH): $(TRANSLATOR_BIN) | $(BUILD)
	{ echo 'ONLY FORTH DEFINITIONS ALSO XL-BLOCK DEFINITIONS'; \
	  $(TRANSLATOR_BIN) $(CORPUS_ROOT)/reactos_0.4.15_notepad/notepad.exe $(PROG4_ARGS) && \
	  echo 'ONLY FORTH DEFINITIONS'; } > $@.tmp && mv $@.tmp $@
# Each part defines into FORTH (the runner reclaims only FORTH) and opens its
# suite; the private cases file after it holds the cases and END-SUITE.
# Each width's formulas are two suites (private TASK_X64_FIRST_LEAF 18c: one
# suite was under the runner's 8,192 B margin): xl-flagforms-N (XL-FLAGSN,
# kinds below FLAG_KIND_CUT) and xl-flagshifts-N (XL-FLAGSNB, the shifts), both
# written by one pass of tools/flag-cut.awk over one run of the translator.
$(BUILD)/xl-flagforms-%.fth $(BUILD)/xl-flagshifts-%.fth: $(TRANSLATOR_BIN) tools/flag-cut.awk | $(BUILD)
	{ echo 'ONLY FORTH DEFINITIONS ALSO XL-BLOCK'; echo 'SUITE XL-FLAGS$*'; \
	  $(TRANSLATOR_BIN) -t flagforms -f $*; } > $(BUILD)/xl-flagforms-$*.all
	awk -v cut=$(FLAG_KIND_CUT) -v lo=$(BUILD)/xl-flagforms-$*.tmp \
	  -v hi=$(BUILD)/xl-flagshifts-$*.tmp -f tools/flag-cut.awk $(BUILD)/xl-flagforms-$*.all
	mv $(BUILD)/xl-flagforms-$*.tmp $(BUILD)/xl-flagforms-$*.fth
	mv $(BUILD)/xl-flagshifts-$*.tmp $(BUILD)/xl-flagshifts-$*.fth
$(BUILD)/xl-flagstores-%.fth: $(TRANSLATOR_BIN) | $(BUILD)
	{ echo 'ONLY FORTH DEFINITIONS ALSO XL-BLOCK'; \
	  echo 'SUITE XL-FSTORE-$(shell echo $* | tr a-z A-Z)'; \
	  $(TRANSLATOR_BIN) -t flagforms -f $*; } > $@.tmp && mv $@.tmp $@
$(TEST_NTFS_IMG): $(COMBINED) tools/make-test-image.py tools/write-block.py tools/letter-hex.awk tests/forth/runner.fth $(NTFS_READ_FTH)
	@awk -f tools/letter-hex.awk $(filter $(BUILD)/%,$(NTFS_READ_FTH))
	@python3 tools/make-test-image.py $(COMBINED) $@ tests/forth/runner.fth $(NTFS_READ_FTH)
	@python3 tools/make-test-image.py --verify $(COMBINED) $@
test-ntfs-read: $(call FULL_ONLY,$(TEST_NTFS_IMG) $(NTFS_READ_IMG))
	@$(RUN_MODE) test-ntfs-read --private tests/forth/ntfs-read.fth; $(RUN_MODE_END); \
	PIDF=$(BUILD)/test-ntfs.d/qemu.pid; $(QEMU_KILL); \
	trap '$(QEMU_KILL)' EXIT INT TERM HUP PIPE; set -e; $(PORTS_FREE) --recipe test-ntfs-read --base $(TEST_PORT_BASE); \
	echo "Running in-machine NTFS reading suite..."; \
	timeout --foreground $(T_FORTH) python3 tests/forth_launch.py $(TEST_NTFS_IMG) $(COMBINED) $(PRIVATE_REPO)/tests/forth/ntfs-read-expected.txt $$(($(TEST_PORT_BASE)+136)) 150 --sata $(NTFS_READ_IMG)
# The reference from the development box's own processor (private
# TASK_X64_FIRST_LEAF section 8c): our own stubs (stubs.asm), run here at
# build time, x86-64 hosts only; the checks (check.c) run before it is used.
# Nothing from any machine's program files runs natively.
X64REF_SRC = $(PRIVATE_REPO)/tools/x64ref
X64REF_DIR = $(BUILD)/x64ref
$(X64REF_DIR)/x64ref: $(X64REF_SRC)/x64ref.c $(X64REF_SRC)/x64ref.h $(X64REF_SRC)/check.c $(X64REF_SRC)/stubs.asm | $(BUILD)
	@test "$$(uname -m)" = x86_64 || { echo "x64ref: an x86-64 development box only (private TASK_X64_FIRST_LEAF section 8)"; exit 1; }
	@mkdir -p $(X64REF_DIR)
	$(NASM) -f elf64 -o $(X64REF_DIR)/stubs.o $(X64REF_SRC)/stubs.asm
	$(CC) -O2 -Wall -Wextra -Werror -std=c11 -D_POSIX_C_SOURCE=200809L -I$(X64REF_SRC) -o $(X64REF_DIR)/check $(X64REF_SRC)/check.c $(X64REF_SRC)/x64ref.c $(X64REF_DIR)/stubs.o
	$(X64REF_DIR)/check
	$(CC) -O2 -Wall -Wextra -Werror -std=c11 -D_POSIX_C_SOURCE=200809L -DX64REF_MAIN -I$(X64REF_SRC) -o $@.tmp $(X64REF_SRC)/x64ref.c $(X64REF_DIR)/stubs.o && mv $@.tmp $@
# A part of the reference (arith, flags), checked against its pinned sha256
# before use: another hash is a finding (owner 2026-12-02): stop and report
# it, never re-pin. arith opens XL-ARITH64; flags runs inside XL-FLAGS64.
# Its lines hold numbers and the checker words, all in FORTH, so only FORTH
# is searched (XL-BLOCK has a word XF of its own: the fault check).
$(BUILD)/x64store.exe: $(X64REF_SRC)/store.asm | $(BUILD)
	$(NASM) -f bin -o $@ $<
# The image (its bytes into the stage, then XL-MAP64) and the processor's
# results for store.asm's functions, and (mem, 17d) slots 75-77's and the mapped
# memset and memcpy words' own lines from x64ref's model, each checked against
# its pin; the raw
# output is kept beside the file.
$(BUILD)/x64-ref-image.fth $(BUILD)/x64-ref-store.fth $(BUILD)/x64-ref-mem.fth: $(BUILD)/x64-ref-%.fth: $(X64REF_DIR)/x64ref $(BUILD)/x64store.exe $(X64REF_SRC)/x64ref.sha256
	$(X64REF_DIR)/x64ref $* $(BUILD)/x64store.exe > $@.raw
	@want=$$(awk '$$2 == "$*" { print $$1 }' $(X64REF_SRC)/x64ref.sha256); got=$$(sha256sum < $@.raw | cut -c1-64); \
	if [ "$$want" != "$$got" ]; then echo "x64ref: the $* reference's sha256 $$got is not its pin $$want: a finding (private TASK_X64_FIRST_LEAF section 8): stop and report it, do not re-pin"; exit 1; fi
	{ if [ "$*" = image ]; then echo 'ONLY FORTH DEFINITIONS ALSO XL-BLOCK ALSO XL-BLOCK64 HEX'; echo 'SUITE XL-FSTORE64'; \
	  else echo 'ONLY FORTH DEFINITIONS HEX'; fi; cat $@.raw; echo 'HEX'; } > $@.tmp && mv $@.tmp $@
# XL-MEM64 (17d) maps the same image again, in a suite of its own.
$(BUILD)/x64-ref-image2.fth: $(BUILD)/x64-ref-image.fth
	sed 's/^SUITE XL-FSTORE64$$/SUITE XL-MEM64/' $< > $@.tmp && grep -qx 'SUITE XL-MEM64' $@.tmp && mv $@.tmp $@
# XL-FSTORE64B (18c): store.asm's slots below X64_STORE_CUT, the same image
# mapped again; their x64ref lines split from the pinned whole by one pass of
# tools/store-cut.awk at the same cut, so programs and lines agree.
$(BUILD)/x64-ref-image3.fth: $(BUILD)/x64-ref-image.fth
	sed 's/^SUITE XL-FSTORE64$$/SUITE XL-FSTORE64B/' $< > $@.tmp && grep -qx 'SUITE XL-FSTORE64B' $@.tmp && mv $@.tmp $@
$(BUILD)/x64-ref-store-hi.fth $(BUILD)/x64-ref-store-lo.fth &: $(BUILD)/x64-ref-store.fth tools/store-cut.awk
	awk -v cut=$(X64_STORE_CUT) -v lo=$(BUILD)/x64-ref-store-lo.tmp -v hi=$(BUILD)/x64-ref-store-hi.tmp \
	  -f tools/store-cut.awk $(BUILD)/x64-ref-store.fth
	mv $(BUILD)/x64-ref-store-lo.tmp $(BUILD)/x64-ref-store-lo.fth
	mv $(BUILD)/x64-ref-store-hi.tmp $(BUILD)/x64-ref-store-hi.fth
# The 75 slots of store.asm (73-74, 16b: pointers as assembled), 40h each from 140001000, from 64 on at 140005000 (27-30,
# private TASK_X64_FIRST_LEAF 9b: r8-r15 in every role; 31-38, 11c: writes to
# memory, a write to .text, a loop that never ends; 39-45, 12b: calls; 46-50,
# 13b: calls to imports of our own; 51-53, 14a: tail jumps through import slots; 54-58, 14b: rotates; 59-60, 14c: licensing-shaped names at and over the record's room; 61-72,
# 15a: the call guard's plumbing and its callers). 61 (the dispatch, jmp rax)
# and 64 (a target left untranslated on purpose) are not translated. Each
# program's registration for indirect calls (XQREG) is appended here, after
# the translator's text, which it leaves as it is. Slots 75-79 (17d: memset,
# memcpy, SetLastError, GetLastError; 78 and 79 their faults) are
# x64-store2-prog.fth, XL-MEM64's, a suite of its own: XL-FSTORE64's programs
# leave its cases too little of the dictionary for five more. 18c: XL-FSTORE64
# itself was under the runner's 8,192 B margin; slots below X64_STORE_CUT are
# x64-store0-prog.fth, XL-FSTORE64B's. Those two files (FXBIND) open with FXT,
# the table XSA runs a line's slot from, and bind each program into it by its
# slot, here from the same list, so no hand-kept list can disagree with it.
# x64-store2-prog.fth (XL-MEM64, not split) is as it was: its check file
# keeps its own FXT and FX! lines.
# FX_DEF(cells): FXT, the table XSA runs a line's slot from, and FX!, which
# binds a program into it; an index outside the table fails by name (the
# index and the table's size) instead of writing past FXT's end (private
# TASK_X64_FIRST_LEAF 20g; owner 2026-12-03: slot 16 once bound one past a
# 70h-cell FXT and every later word was unfound). The heap's table is 80h.
FX_DEF = echo 'HEX $(1) CONSTANT FXN  CREATE FXT FXN CELLS ALLOT'; \
	  echo 'FXT FXN CELLS 0 FILL'; \
	  echo ': FX! ( xt i -- ) DUP 0< OVER FXN < 0= OR IF CR'; \
	  echo '  ." FX!: index " DUP . ." is past FXT, " FXN .'; \
	  echo '  ." cells" CR -1 ABORT" FX!: FXT too small" THEN'; \
	  echo '  CELLS FXT + ! ; DECIMAL'
$(BUILD)/x64-store-prog.fth: SLOTS = $(X64_STORE_SLOTS)
$(BUILD)/x64-store0-prog.fth: SLOTS = $(X64_STORE0_SLOTS)
$(BUILD)/x64-store-prog.fth $(BUILD)/x64-store0-prog.fth: FXBIND = 1
$(BUILD)/x64-store2-prog.fth: SLOTS = $(X64_STORE2_SLOTS)
$(BUILD)/x64-store-prog.fth $(BUILD)/x64-store0-prog.fth $(BUILD)/x64-store2-prog.fth: $(TRANSLATOR_BIN) $(BUILD)/x64store.exe
	{ echo 'ONLY FORTH DEFINITIONS ALSO XL-BLOCK ALSO XL-BLOCK64'; \
	  if [ -n "$(FXBIND)" ]; then $(call FX_DEF,50); fi; \
	  for i in $(SLOTS); do \
	    if [ $$i -lt 64 ]; then a=$$(printf '%X' $$((0x140001000 + i * 0x40))); \
	    else a=$$(printf '%X' $$((0x140005000 + (i - 64) * 0x40))); fi; \
	    $(TRANSLATOR_BIN) $(BUILD)/x64store.exe -t prog64 -f 0x$$a || exit 1; \
	    echo "XQT-$${a#1} XQN-$${a#1} XQREG"; \
	    if [ -n "$(FXBIND)" ]; then echo "' X64-$$a $$i FX!"; fi; done; } > $@.tmp && mv $@.tmp $@
# XL-HEAP64 (private TASK_X64_FIRST_LEAF 20; owner 2026-12-03, the heap's
# rulings): heapstore.asm, an image of our own apart from store.asm, assembled
# here; its bytes into the stage and mapped (x64ref image, pinned as
# heapimage) in a suite of its own; slots X64_HEAP_SLOTS (0-9, run natively
# too) translated, each registered (XQREG) and bound into FXT at 60h + its
# slot (group D0h + slot, XSA's FXT index); its call table from its own import
# table, as the store image's; x64ref's heap part (slots 0-9 run natively on
# the host model, pinned as heap). XL-HEAP64B maps the same image again for
# the refusals, slots X64_HEAP2_SLOTS (10-20, the machine only). Two suites
# because merging them changes cases (H2's count in each, L1's map), not for
# room: as one suite 39,836 B stayed free (private TASK_X64_FIRST_LEAF 20e).
$(BUILD)/x64heap.exe: $(X64REF_SRC)/heapstore.asm | $(BUILD)
	$(NASM) -f bin -o $@ $<
$(BUILD)/x64-ref-heap.fth $(BUILD)/x64-ref-image4.fth: $(X64REF_DIR)/x64ref $(BUILD)/x64heap.exe $(X64REF_SRC)/x64ref.sha256
	@part=$$(case $@ in *image4*) echo image;; *) echo heap;; esac); pin=$$(case $@ in *image4*) echo heapimage;; *) echo heap;; esac); \
	$(X64REF_DIR)/x64ref $$part $(BUILD)/x64heap.exe > $@.raw || exit 1; \
	want=$$(awk -v p=$$pin '$$2 == p { print $$1 }' $(X64REF_SRC)/x64ref.sha256); got=$$(sha256sum < $@.raw | cut -c1-64); \
	if [ "$$want" != "$$got" ]; then echo "x64ref: the $$pin reference's sha256 $$got is not its pin $$want: a finding (private TASK_X64_FIRST_LEAF section 8): stop and report it, do not re-pin"; exit 1; fi; \
	{ if [ $$part = image ]; then echo 'ONLY FORTH DEFINITIONS ALSO XL-BLOCK ALSO XL-BLOCK64 HEX'; echo 'SUITE XL-HEAP64'; \
	  else echo 'ONLY FORTH DEFINITIONS HEX'; fi; cat $@.raw; echo 'HEX'; } > $@.tmp && mv $@.tmp $@
$(BUILD)/x64-ref-image5.fth: $(BUILD)/x64-ref-image4.fth
	sed 's/^SUITE XL-HEAP64$$/SUITE XL-HEAP64B/' $< > $@.tmp && grep -qx 'SUITE XL-HEAP64B' $@.tmp && mv $@.tmp $@
$(BUILD)/x64-heap-prog.fth: SLOTS = $(X64_HEAP_SLOTS)
$(BUILD)/x64-heap2-prog.fth: SLOTS = $(X64_HEAP2_SLOTS)
$(BUILD)/x64-heap-prog.fth $(BUILD)/x64-heap2-prog.fth: $(TRANSLATOR_BIN) $(BUILD)/x64heap.exe
	{ echo 'ONLY FORTH DEFINITIONS ALSO XL-BLOCK ALSO XL-BLOCK64'; \
	  $(call FX_DEF,80); \
	  for i in $(SLOTS); do a=$$(printf '%X' $$((0x140001000 + i * 0x100))); \
	    $(TRANSLATOR_BIN) $(BUILD)/x64heap.exe -t prog64 -f 0x$$a || exit 1; \
	    echo "XQT-$${a#1} XQN-$${a#1} XQREG"; echo "' X64-$$a $$((96 + i)) FX!"; done; } > $@.tmp && mv $@.tmp $@
$(BUILD)/xc-heap64.fth: $(BUILD)/x64heap.exe $(PRIVATE_REPO)/tools/xl_calltable.py $(PRIVATE_REPO)/tools/lic_imports/lic_imports.py $(PRIVATE_REPO)/tools/lic_imports/names.txt $(BUILD)/xl-win64-rows.txt | $(BUILD)
	python3 $(PRIVATE_REPO)/tools/xl_calltable.py $(BUILD)/x64heap.exe $(PRIVATE_REPO)/tools/lic_imports/names.txt $(BUILD)/xl-win64-rows.txt > $@.tmp && mv $@.tmp $@
# XL-GDISP64 (private TASK_X64_FIRST_LEAF 69b, FUTURE-TODO 56; owner rulings
# P1-P6, 2026-12-11): indirect calls into translated functions. gdisp.asm, an
# image of our own (slots 80h apart from 140001000), assembled here; its bytes
# into the stage and mapped (x64ref image, pinned as gdispimage, opens the
# suite); slots X64_GDISP_SLOTS translated, each registered (XQREG) and bound
# into FXT at 50h + its slot (XSA's group C0h + slot). jt (9) is registered
# before its root jr (8), so a call to jt through the guard finds jt's own
# program (P1). Slots 0 (the dispatch, jmp rax), 11 (not on the guard's
# list), 13 (left out on purpose: fault 18) and 19 (refused) are not
# translated. Its call table from its own import table (msvcrt.dll's
# _initterm, mapped by XW64-ITERM); x64ref's gdisp part runs slots 5-10 on
# the processor (pinned as gdisp). _initterm's words (xl-iterm64.fth) load
# inside the suite, so END-SUITE gives their room back.
X64_GDISP_SLOTS = 1 2 3 4 5 6 7 9 8 10 12 14 15 16 17 18
$(BUILD)/x64gdisp.exe: $(PRIVATE_REPO)/tools/translator/tests/gdisp.asm | $(BUILD)
	$(NASM) -f bin -o $@ $<
$(BUILD)/x64-ref-gdisp.fth $(BUILD)/x64-ref-gdispimg.fth: $(X64REF_DIR)/x64ref $(BUILD)/x64gdisp.exe $(X64REF_SRC)/x64ref.sha256
	@part=$$(case $@ in *gdispimg*) echo image;; *) echo gdisp;; esac); pin=$$(case $@ in *gdispimg*) echo gdispimage;; *) echo gdisp;; esac); \
	$(X64REF_DIR)/x64ref $$part $(BUILD)/x64gdisp.exe > $@.raw || exit 1; \
	want=$$(awk -v p=$$pin '$$2 == p { print $$1 }' $(X64REF_SRC)/x64ref.sha256); got=$$(sha256sum < $@.raw | cut -c1-64); \
	if [ "$$want" != "$$got" ]; then echo "x64ref: the $$pin reference's sha256 $$got is not its pin $$want: a finding (private TASK_X64_FIRST_LEAF section 8): stop and report it, do not re-pin"; exit 1; fi; \
	{ if [ $$part = image ]; then echo 'ONLY FORTH DEFINITIONS ALSO XL-BLOCK ALSO XL-BLOCK64 HEX'; echo 'SUITE XL-GDISP64'; \
	  else echo 'ONLY FORTH DEFINITIONS HEX'; fi; cat $@.raw; echo 'HEX'; } > $@.tmp && mv $@.tmp $@
$(BUILD)/x64-gdisp-prog.fth: $(TRANSLATOR_BIN) $(BUILD)/x64gdisp.exe
	{ echo 'ONLY FORTH DEFINITIONS ALSO XL-BLOCK ALSO XL-BLOCK64'; \
	  $(call FX_DEF,70); \
	  for i in $(X64_GDISP_SLOTS); do a=$$(printf '%X' $$((0x140001000 + i * 0x80))); \
	    $(TRANSLATOR_BIN) $(BUILD)/x64gdisp.exe -t prog64 -f 0x$$a || exit 1; \
	    echo "XQT-$${a#1} XQN-$${a#1} XQREG"; echo "' X64-$$a $$((80 + i)) FX!"; done; } > $@.tmp && mv $@.tmp $@
$(BUILD)/xc-gdisp64.fth: $(BUILD)/x64gdisp.exe $(PRIVATE_REPO)/tools/xl_calltable.py $(PRIVATE_REPO)/tools/lic_imports/lic_imports.py $(PRIVATE_REPO)/tools/lic_imports/names.txt $(BUILD)/xl-win64-rows.txt | $(BUILD)
	python3 $(PRIVATE_REPO)/tools/xl_calltable.py $(BUILD)/x64gdisp.exe $(PRIVATE_REPO)/tools/lic_imports/names.txt $(BUILD)/xl-win64-rows.txt > $@.tmp && mv $@.tmp $@
# XL-FJOIN64 (private TASK_X64_FIRST_LEAF 69b-P4; owner rulings P4, H1, H2,
# 2026-12-11): flags from like sources at a join. fjoin.asm, an image of our
# own (slots 80h apart from 140001000), assembled here; its bytes into the
# stage and mapped (x64ref image, pinned as fjoinimage, opens the suite);
# slots X64_FJOIN_SLOTS translated, each registered (XQREG) and bound into
# FXT at 50h + its slot (XSA's group C0h + slot). Slots X64_FJOIN_REFUSED
# are asked for too, and each must be refused at its join ("flags from
# different sources at a join"), else the build stops: their callers (4-6)
# reach them through the guard, fault 18. Its call table from its own import
# table (KERNEL32.dll's GetLastError, never called; the guard's list);
# x64ref's fjoin part runs slots 11 and 12 on the processor (pinned as fjoin).
X64_FJOIN_SLOTS = 4 5 6 11 12
X64_FJOIN_REFUSED = 1 2 3
$(BUILD)/x64fjoin.exe: $(PRIVATE_REPO)/tools/translator/tests/fjoin.asm | $(BUILD)
	$(NASM) -f bin -o $@ $<
$(BUILD)/x64-ref-fjoin.fth $(BUILD)/x64-ref-fjoinimg.fth: $(X64REF_DIR)/x64ref $(BUILD)/x64fjoin.exe $(X64REF_SRC)/x64ref.sha256
	@part=$$(case $@ in *fjoinimg*) echo image;; *) echo fjoin;; esac); pin=$$(case $@ in *fjoinimg*) echo fjoinimage;; *) echo fjoin;; esac); \
	$(X64REF_DIR)/x64ref $$part $(BUILD)/x64fjoin.exe > $@.raw || exit 1; \
	want=$$(awk -v p=$$pin '$$2 == p { print $$1 }' $(X64REF_SRC)/x64ref.sha256); got=$$(sha256sum < $@.raw | cut -c1-64); \
	if [ "$$want" != "$$got" ]; then echo "x64ref: the $$pin reference's sha256 $$got is not its pin $$want: a finding (private TASK_X64_FIRST_LEAF section 8): stop and report it, do not re-pin"; exit 1; fi; \
	{ if [ $$part = image ]; then echo 'ONLY FORTH DEFINITIONS ALSO XL-BLOCK ALSO XL-BLOCK64 HEX'; echo 'SUITE XL-FJOIN64'; \
	  else echo 'ONLY FORTH DEFINITIONS HEX'; fi; cat $@.raw; echo 'HEX'; } > $@.tmp && mv $@.tmp $@
$(BUILD)/x64-fjoin-prog.fth: $(TRANSLATOR_BIN) $(BUILD)/x64fjoin.exe
	@for i in $(X64_FJOIN_REFUSED); do a=$$(printf '%X' $$((0x140001000 + i * 0x80))); \
	  if $(TRANSLATOR_BIN) $(BUILD)/x64fjoin.exe -t prog64 -f 0x$$a > /dev/null 2> $@.why; then \
	    echo "x64fjoin.exe: 0x$$a translated; XL-FJOIN64 needs it refused at its join"; exit 1; fi; \
	  grep -q 'flags from different sources at a join' $@.why || { cat $@.why; exit 1; }; done; rm -f $@.why
	{ echo 'ONLY FORTH DEFINITIONS ALSO XL-BLOCK ALSO XL-BLOCK64'; \
	  $(call FX_DEF,70); \
	  for i in $(X64_FJOIN_SLOTS); do a=$$(printf '%X' $$((0x140001000 + i * 0x80))); \
	    $(TRANSLATOR_BIN) $(BUILD)/x64fjoin.exe -t prog64 -f 0x$$a || exit 1; \
	    echo "XQT-$${a#1} XQN-$${a#1} XQREG"; echo "' X64-$$a $$((80 + i)) FX!"; done; } > $@.tmp && mv $@.tmp $@
$(BUILD)/xc-fjoin64.fth: $(BUILD)/x64fjoin.exe $(PRIVATE_REPO)/tools/xl_calltable.py $(PRIVATE_REPO)/tools/lic_imports/lic_imports.py $(PRIVATE_REPO)/tools/lic_imports/names.txt $(BUILD)/xl-win64-rows.txt | $(BUILD)
	python3 $(PRIVATE_REPO)/tools/xl_calltable.py $(BUILD)/x64fjoin.exe $(PRIVATE_REPO)/tools/lic_imports/names.txt $(BUILD)/xl-win64-rows.txt > $@.tmp && mv $@.tmp $@
# XL-TEB64 (private TASK_X64_FIRST_LEAF 69c; owner rulings K1-K6,
# 2026-12-11): the thread record page. teb.asm, an image of our own,
# assembled here; its bytes into the stage and mapped (x64ref image, pinned
# as tebimage, opens the suite); xl-teb64.fth (the page: XL-TEB, faults 37h
# and 38h) read in inside the suite only; t1-t5 (X64_TEB_PROGS) translated,
# each registered (XQREG) and bound into FXT slots 0-4; x64ref's teb part
# runs t1 and t2 on the processor, the GS base at a stand-in record (pinned
# as teb), after the ownbytes check.
X64_TEB_PROGS = 140001000 140001040 140001080 1400010C0 140001100
$(BUILD)/x64teb.exe: $(PRIVATE_REPO)/tools/translator/tests/teb.asm | $(BUILD)
	$(NASM) -f bin -o $@ $<
$(BUILD)/x64-ref-teb.fth $(BUILD)/x64-ref-tebimg.fth: $(X64REF_DIR)/x64ref $(BUILD)/x64teb.exe $(BUILD)/x64-ownbytes.txt $(X64REF_SRC)/x64ref.sha256
	@part=$$(case $@ in *tebimg*) echo image;; *) echo teb;; esac); pin=$$(case $@ in *tebimg*) echo tebimage;; *) echo teb;; esac); \
	$(X64REF_DIR)/x64ref $$part $(BUILD)/x64teb.exe > $@.raw || exit 1; \
	want=$$(awk -v p=$$pin '$$2 == p { print $$1 }' $(X64REF_SRC)/x64ref.sha256); got=$$(sha256sum < $@.raw | cut -c1-64); \
	if [ "$$want" != "$$got" ]; then echo "x64ref: the $$pin reference's sha256 $$got is not its pin $$want: a finding (private TASK_X64_FIRST_LEAF section 8): stop and report it, do not re-pin"; exit 1; fi; \
	{ if [ $$part = image ]; then echo 'ONLY FORTH DEFINITIONS ALSO XL-BLOCK ALSO XL-BLOCK64 HEX'; echo 'SUITE XL-TEB64'; \
	  else echo 'ONLY FORTH DEFINITIONS HEX'; fi; cat $@.raw; echo 'HEX'; } > $@.tmp && mv $@.tmp $@
$(BUILD)/x64-teb-prog.fth: $(TRANSLATOR_BIN) $(BUILD)/x64teb.exe
	{ echo 'ONLY FORTH DEFINITIONS ALSO XL-BLOCK ALSO XL-BLOCK64'; \
	  $(call FX_DEF,5); i=0; \
	  for a in $(X64_TEB_PROGS); do \
	    $(TRANSLATOR_BIN) $(BUILD)/x64teb.exe -t prog64 -f 0x$$a || exit 1; \
	    echo "XQT-$${a#1} XQN-$${a#1} XQREG"; echo "' X64-$$a $$i FX!"; i=$$((i + 1)); done; } > $@.tmp && mv $@.tmp $@
# 0x1400206F0 of the HP's notepad (private TASK_X64_FIRST_LEAF 13c), -t prog64
# on the corpus file at build time, as 0x140023A10's below; and the file's call
# table, as the store image's.
# 0x140022220 of the HP's notepad and the two callees its proof puts in its
# table, 0x140023A10 and 0x140023930 (private TASK_X64_FIRST_LEAF 16c, 16e), each a
# program of its own, -t prog64 on the corpus file at build time; each
# program's XQREG line appended here, after the translator's text.
# It depends on what it carries (16f, 17a): its stamp, below.
# X64_22220_PROGS names its list once.
X64_22220_PROGS = 140022220 140023A10 140023930
$(BUILD)/x64-22220-prog.fth: $(TRANSLATOR_BIN) | $(BUILD)
	{ echo 'ONLY FORTH DEFINITIONS ALSO XL-BLOCK ALSO XL-BLOCK64'; \
	  for a in $(X64_22220_PROGS); do \
	    $(TRANSLATOR_BIN) $(CORPUS_ROOT)/hp_19045_notepad/notepad.exe -t prog64 -f 0x$$a || exit 1; \
	    echo "XQT-$${a#1} XQN-$${a#1} XQREG"; done; } > $@.tmp && mv $@.tmp $@
$(BUILD)/x64-6f0-prog.fth: $(TRANSLATOR_BIN) | $(BUILD)
	{ echo 'ONLY FORTH DEFINITIONS ALSO XL-BLOCK ALSO XL-BLOCK64'; \
	  $(TRANSLATOR_BIN) $(CORPUS_ROOT)/hp_19045_notepad/notepad.exe $(X64_6F0_ARGS) || exit 1; } > $@.tmp && mv $@.tmp $@
# 0x1400022A8 of the HP's notepad (private TASK_X64_FIRST_LEAF 18a, the owner's
# approval 2026-12-03): -t prog64 on the corpus file, as 0x1400206F0's; its
# host model's lines from x64ref's part 22a8 on the same file, pinned as the
# others are (x64ref.sha256); the suite XL-1400022A8.
$(BUILD)/x64-22a8-prog.fth: $(TRANSLATOR_BIN) | $(BUILD)
	{ echo 'ONLY FORTH DEFINITIONS ALSO XL-BLOCK ALSO XL-BLOCK64'; \
	  $(TRANSLATOR_BIN) $(CORPUS_ROOT)/hp_19045_notepad/notepad.exe $(X64_22A8_ARGS) || exit 1; } > $@.tmp && mv $@.tmp $@
$(BUILD)/x64-ref-22a8.fth: $(X64REF_DIR)/x64ref $(X64REF_SRC)/x64ref.sha256
	$(X64REF_DIR)/x64ref 22a8 $(CORPUS_ROOT)/hp_19045_notepad/notepad.exe > $@.raw
	@want=$$(awk '$$2 == "22a8" { print $$1 }' $(X64REF_SRC)/x64ref.sha256); got=$$(sha256sum < $@.raw | cut -c1-64); \
	if [ "$$want" != "$$got" ]; then echo "x64ref: the 22a8 reference's sha256 $$got is not its pin $$want: a finding (private TASK_X64_FIRST_LEAF section 8): stop and report it, do not re-pin"; exit 1; fi
	{ echo 'ONLY FORTH DEFINITIONS HEX'; cat $@.raw; echo 'HEX'; } > $@.tmp && mv $@.tmp $@
# The exception handler's cookie check, HP 0x140025090 and Dell 0x140027314
# (private TASK_X64_FIRST_LEAF 30, step 3; owner 2026-12-05, ruling 4): -t
# prog64 on each corpus file; their host model's lines from x64ref's parts
# 25090 and 27314 on the same files, pinned as the others are (x64ref.sha256);
# the suite XL-COOKIE64, the HP's then the Dell's, in test-x64b.
$(BUILD)/x64-25090-prog.fth: $(TRANSLATOR_BIN) | $(BUILD)
	{ echo 'ONLY FORTH DEFINITIONS ALSO XL-BLOCK ALSO XL-BLOCK64'; \
	  $(TRANSLATOR_BIN) $(CORPUS_ROOT)/hp_19045_notepad/notepad.exe $(X64_25090_ARGS) || exit 1; } > $@.tmp && mv $@.tmp $@
$(BUILD)/x64-27314-prog.fth: $(TRANSLATOR_BIN) | $(BUILD)
	{ echo 'ONLY FORTH DEFINITIONS ALSO XL-BLOCK ALSO XL-BLOCK64'; \
	  $(TRANSLATOR_BIN) $(DELL_NOTEPAD) $(X64_27314_ARGS) || exit 1; } > $@.tmp && mv $@.tmp $@
$(BUILD)/x64-ref-25090.fth: $(X64REF_DIR)/x64ref $(X64REF_SRC)/x64ref.sha256
	$(X64REF_DIR)/x64ref 25090 $(CORPUS_ROOT)/hp_19045_notepad/notepad.exe > $@.raw
	@want=$$(awk '$$2 == "25090" { print $$1 }' $(X64REF_SRC)/x64ref.sha256); got=$$(sha256sum < $@.raw | cut -c1-64); \
	if [ "$$want" != "$$got" ]; then echo "x64ref: the 25090 reference's sha256 $$got is not its pin $$want: a finding (private TASK_X64_FIRST_LEAF section 8): stop and report it, do not re-pin"; exit 1; fi
	{ echo 'ONLY FORTH DEFINITIONS HEX'; cat $@.raw; echo 'HEX'; } > $@.tmp && mv $@.tmp $@
$(BUILD)/x64-ref-27314.fth: $(X64REF_DIR)/x64ref $(X64REF_SRC)/x64ref.sha256
	$(X64REF_DIR)/x64ref 27314 $(DELL_NOTEPAD) > $@.raw
	@want=$$(awk '$$2 == "27314" { print $$1 }' $(X64REF_SRC)/x64ref.sha256); got=$$(sha256sum < $@.raw | cut -c1-64); \
	if [ "$$want" != "$$got" ]; then echo "x64ref: the 27314 reference's sha256 $$got is not its pin $$want: a finding (private TASK_X64_FIRST_LEAF section 8): stop and report it, do not re-pin"; exit 1; fi
	{ echo 'ONLY FORTH DEFINITIONS HEX'; cat $@.raw; echo 'HEX'; } > $@.tmp && mv $@.tmp $@
# The simple imports (private TASK_X64_FIRST_LEAF 32; owner 2026-12-06):
# _o_malloc, _o_free, _o__callnewh, memmove, wcscmp, wcsnlen. Each notepad's
# thunks of four of them, operator new and wcsnlen's caller, by -t prog64 on
# the corpus file, not registered (nothing calls them through the guard);
# their host model's lines from x64ref's parts shp and sdell, pinned; run in
# XL-HP-FREE and XL-DELL-MCPYS, which map the two files already. Last, each
# operator delete (TASK_X64_FIRST_LEAF 34): a tail jump to _o_free's thunk.
X64_SHP_PROGS = 1400247E8 140010208 140024B90 140024AB8 14002522B 140025207 1400247DC
X64_SDELL_PROGS = 1400025EC 14001EBB8 1400029A0 1400028C8 1400274B8 140027494 1400025E0
$(BUILD)/x64-shp-prog.fth: $(TRANSLATOR_BIN) | $(BUILD)
	{ echo 'ONLY FORTH DEFINITIONS ALSO XL-BLOCK ALSO XL-BLOCK64'; \
	  for a in $(X64_SHP_PROGS); do \
	    $(TRANSLATOR_BIN) $(HP_NOTEPAD) -t prog64 -f 0x$$a || exit 1; done; } > $@.tmp && mv $@.tmp $@
$(BUILD)/x64-sdell-prog.fth: $(TRANSLATOR_BIN) | $(BUILD)
	{ echo 'ONLY FORTH DEFINITIONS ALSO XL-BLOCK ALSO XL-BLOCK64'; \
	  for a in $(X64_SDELL_PROGS); do \
	    $(TRANSLATOR_BIN) $(DELL_NOTEPAD) -t prog64 -f 0x$$a || exit 1; done; } > $@.tmp && mv $@.tmp $@
$(BUILD)/x64-ref-shp.fth: $(X64REF_DIR)/x64ref $(X64REF_SRC)/x64ref.sha256
	$(X64REF_DIR)/x64ref shp $(HP_NOTEPAD) > $@.raw
	@want=$$(awk '$$2 == "shp" { print $$1 }' $(X64REF_SRC)/x64ref.sha256); got=$$(sha256sum < $@.raw | cut -c1-64); \
	if [ "$$want" != "$$got" ]; then echo "x64ref: the shp reference's sha256 $$got is not its pin $$want: a finding (private TASK_X64_FIRST_LEAF section 8): stop and report it, do not re-pin"; exit 1; fi
	{ echo 'ONLY FORTH DEFINITIONS HEX'; cat $@.raw; echo 'HEX'; } > $@.tmp && mv $@.tmp $@
$(BUILD)/x64-ref-sdell.fth: $(X64REF_DIR)/x64ref $(X64REF_SRC)/x64ref.sha256
	$(X64REF_DIR)/x64ref sdell $(DELL_NOTEPAD) > $@.raw
	@want=$$(awk '$$2 == "sdell" { print $$1 }' $(X64REF_SRC)/x64ref.sha256); got=$$(sha256sum < $@.raw | cut -c1-64); \
	if [ "$$want" != "$$got" ]; then echo "x64ref: the sdell reference's sha256 $$got is not its pin $$want: a finding (private TASK_X64_FIRST_LEAF section 8): stop and report it, do not re-pin"; exit 1; fi
	{ echo 'ONLY FORTH DEFINITIONS HEX'; cat $@.raw; echo 'HEX'; } > $@.tmp && mv $@.tmp $@
# The atomics' proofs (private TASK_X64_FIRST_LEAF 43): x64ref's parts 1c38 220f0
# 240fc on the HP's notepad and 6d00 25f50 1bc8 on the Dell's, each checked
# against its pin.
$(BUILD)/x64-ref-1c38.fth $(BUILD)/x64-ref-220f0.fth $(BUILD)/x64-ref-240fc.fth: $(BUILD)/x64-ref-%.fth: $(X64REF_DIR)/x64ref $(X64REF_SRC)/x64ref.sha256
	$(X64REF_DIR)/x64ref $* $(HP_NOTEPAD) > $@.raw
	@want=$$(awk '$$2 == "$*" { print $$1 }' $(X64REF_SRC)/x64ref.sha256); got=$$(sha256sum < $@.raw | cut -c1-64); \
	if [ "$$want" != "$$got" ]; then echo "x64ref: the $* reference's sha256 $$got is not its pin $$want: a finding (private TASK_X64_FIRST_LEAF section 8): stop and report it, do not re-pin"; exit 1; fi
	{ echo 'ONLY FORTH DEFINITIONS HEX'; cat $@.raw; echo 'HEX'; } > $@.tmp && mv $@.tmp $@
$(BUILD)/x64-ref-6d00.fth $(BUILD)/x64-ref-25f50.fth $(BUILD)/x64-ref-1bc8.fth: $(BUILD)/x64-ref-%.fth: $(X64REF_DIR)/x64ref $(X64REF_SRC)/x64ref.sha256
	$(X64REF_DIR)/x64ref $* $(DELL_NOTEPAD) > $@.raw
	@want=$$(awk '$$2 == "$*" { print $$1 }' $(X64REF_SRC)/x64ref.sha256); got=$$(sha256sum < $@.raw | cut -c1-64); \
	if [ "$$want" != "$$got" ]; then echo "x64ref: the $* reference's sha256 $$got is not its pin $$want: a finding (private TASK_X64_FIRST_LEAF section 8): stop and report it, do not re-pin"; exit 1; fi
	{ echo 'ONLY FORTH DEFINITIONS HEX'; cat $@.raw; echo 'HEX'; } > $@.tmp && mv $@.tmp $@
# The atomics' reference (43): atom.asm, our own bytes, assembled; x64ref
# atomimg (its bytes into the stage, then mapped; opens XL-ATOM64) and atom
# (each accepted form on the processor), each checked against its pin.
$(BUILD)/x64atom.exe: $(PRIVATE_REPO)/tools/translator/tests/atom.asm | $(BUILD)
	$(NASM) -f bin -o $@ $<
# atom.asm's functions through -t prog64, each registered and in FXT: slot k
# for 0x140001000 + 10h k (on the writable cell), 0A + k for 0x140001100 + 10h k
# (on the read-only one).
X64_ATOM_SLOTS = 0 1 2 3 4 5 6 7 8 9
$(BUILD)/x64-atom-prog.fth: $(TRANSLATOR_BIN) $(BUILD)/x64atom.exe
	{ echo 'ONLY FORTH DEFINITIONS ALSO XL-BLOCK ALSO XL-BLOCK64'; \
	  $(call FX_DEF,14); \
	  for i in $(X64_ATOM_SLOTS); do for r in 0 1; do a=$$(printf '%X' $$((0x140001000 + r * 0x100 + i * 0x10))); \
	    $(TRANSLATOR_BIN) $(BUILD)/x64atom.exe -t prog64 -f 0x$$a || exit 1; \
	    echo "XQT-$${a#1} XQN-$${a#1} XQREG"; echo "' X64-$$a $$((r * 10 + i)) FX!"; done; done; } > $@.tmp && mv $@.tmp $@
$(BUILD)/x64-ref-atomimg.fth $(BUILD)/x64-ref-atom.fth: $(BUILD)/x64-ref-%.fth: $(X64REF_DIR)/x64ref $(BUILD)/x64atom.exe $(X64REF_SRC)/x64ref.sha256
	$(X64REF_DIR)/x64ref $* $(BUILD)/x64atom.exe > $@.raw
	@want=$$(awk '$$2 == "$*" { print $$1 }' $(X64REF_SRC)/x64ref.sha256); got=$$(sha256sum < $@.raw | cut -c1-64); \
	if [ "$$want" != "$$got" ]; then echo "x64ref: the $* reference's sha256 $$got is not its pin $$want: a finding (private TASK_X64_FIRST_LEAF section 8): stop and report it, do not re-pin"; exit 1; fi
	{ if [ "$*" = atomimg ]; then echo 'ONLY FORTH DEFINITIONS ALSO XL-BLOCK ALSO XL-BLOCK64 HEX'; echo 'SUITE XL-ATOM64'; \
	  else echo 'ONLY FORTH DEFINITIONS HEX'; fi; cat $@.raw; echo 'HEX'; } > $@.tmp && mv $@.tmp $@
# The stack limit read's reference (47): stklim.asm, our own image, assembled;
# x64ref stklimimg (its bytes into the stage, then mapped; opens XL-PROBE64)
# and stklim (q0 and q1 on the processor), each checked against its pin, after
# the ownbytes check: x64ref refuses any image of our own, or stubs.o, that
# holds either notepad's probe (x64ref holds their sha256 alone).
X64_OWN_IMAGES = $(BUILD)/x64store.exe $(BUILD)/x64heap.exe $(BUILD)/x64atom.exe $(BUILD)/x64stklim.exe $(BUILD)/x64sse.exe $(BUILD)/x64divsh.exe $(BUILD)/x64fence.exe $(BUILD)/x64ssemv.exe $(BUILD)/x64retps.exe $(BUILD)/x64reps.exe $(BUILD)/x64repsf.exe $(BUILD)/x64cpuid.exe $(BUILD)/x64xmmsave.exe $(BUILD)/x64jcca.exe $(BUILD)/x64xmmimp.exe $(BUILD)/x64xjunk.exe $(BUILD)/x64vroom.exe $(BUILD)/x64units.exe $(BUILD)/x64ovl.exe $(BUILD)/x64gdisp.exe $(BUILD)/x64fjoin.exe $(BUILD)/x64teb.exe
$(BUILD)/x64-ownbytes.txt: $(X64REF_DIR)/x64ref $(X64_OWN_IMAGES)
	for f in $(X64_OWN_IMAGES) $(X64REF_DIR)/stubs.o; do $(X64REF_DIR)/x64ref ownbytes $$f || exit 1; done > $@.tmp && mv $@.tmp $@
$(BUILD)/x64stklim.exe: $(PRIVATE_REPO)/tools/translator/tests/stklim.asm | $(BUILD)
	$(NASM) -f bin -o $@ $<
# stklim.asm's q0 (FXT slot 0) and q1 (slot 1) through -t prog64, each registered.
X64_STKLIM_PROGS = 140001000 140001040
$(BUILD)/x64-stklim-prog.fth: $(TRANSLATOR_BIN) $(BUILD)/x64stklim.exe
	{ echo 'ONLY FORTH DEFINITIONS ALSO XL-BLOCK ALSO XL-BLOCK64'; \
	  $(call FX_DEF,2); i=0; \
	  for a in $(X64_STKLIM_PROGS); do \
	    $(TRANSLATOR_BIN) $(BUILD)/x64stklim.exe -t prog64 -f 0x$$a || exit 1; \
	    echo "XQT-$${a#1} XQN-$${a#1} XQREG"; echo "' X64-$$a $$i FX!"; i=$$((i + 1)); done; } > $@.tmp && mv $@.tmp $@
$(BUILD)/x64-ref-stklimimg.fth $(BUILD)/x64-ref-stklim.fth: $(BUILD)/x64-ref-%.fth: $(X64REF_DIR)/x64ref $(BUILD)/x64stklim.exe $(BUILD)/x64-ownbytes.txt $(X64REF_SRC)/x64ref.sha256
	$(X64REF_DIR)/x64ref $* $(BUILD)/x64stklim.exe > $@.raw
	@want=$$(awk '$$2 == "$*" { print $$1 }' $(X64REF_SRC)/x64ref.sha256); got=$$(sha256sum < $@.raw | cut -c1-64); \
	if [ "$$want" != "$$got" ]; then echo "x64ref: the $* reference's sha256 $$got is not its pin $$want: a finding (private TASK_X64_FIRST_LEAF section 8): stop and report it, do not re-pin"; exit 1; fi
	{ if [ "$*" = stklimimg ]; then echo 'ONLY FORTH DEFINITIONS ALSO XL-BLOCK ALSO XL-BLOCK64 HEX'; echo 'SUITE XL-PROBE64'; \
	  else echo 'ONLY FORTH DEFINITIONS HEX'; fi; cat $@.raw; echo 'HEX'; } > $@.tmp && mv $@.tmp $@
# SSE, the first slice (52): sse.asm, our own image, assembled; -t prog64's
# program for s0-s8 (FXT slots 0-8), each registered; its call table
# (OwnTakeF's row takes a float); x64ref sseimg (its bytes into the stage,
# then mapped; opens XL-SSE64) and sse (s0-s5 on the processor), each checked
# against its pin, after the ownbytes check.
$(BUILD)/x64sse.exe: $(PRIVATE_REPO)/tools/translator/tests/sse.asm | $(BUILD)
	$(NASM) -f bin -o $@ $<
X64_SSE_PROGS = 140001000 140001040 140001080 1400010C0 140001100 140001140 140001180 1400011C0 140001200
$(BUILD)/x64-sse-prog.fth: $(TRANSLATOR_BIN) $(BUILD)/x64sse.exe
	{ echo 'ONLY FORTH DEFINITIONS ALSO XL-BLOCK ALSO XL-BLOCK64'; \
	  $(call FX_DEF,9); i=0; \
	  for a in $(X64_SSE_PROGS); do \
	    $(TRANSLATOR_BIN) $(BUILD)/x64sse.exe -t prog64 -f 0x$$a || exit 1; \
	    echo "XQT-$${a#1} XQN-$${a#1} XQREG"; echo "' X64-$$a $$i FX!"; i=$$((i + 1)); done; } > $@.tmp && mv $@.tmp $@
$(BUILD)/xc-sse64.fth: $(BUILD)/x64sse.exe $(PRIVATE_REPO)/tools/xl_calltable.py $(PRIVATE_REPO)/tools/lic_imports/lic_imports.py $(PRIVATE_REPO)/tools/lic_imports/names.txt $(BUILD)/xl-win64-rows.txt | $(BUILD)
	python3 $(PRIVATE_REPO)/tools/xl_calltable.py $(BUILD)/x64sse.exe $(PRIVATE_REPO)/tools/lic_imports/names.txt $(BUILD)/xl-win64-rows.txt > $@.tmp && mv $@.tmp $@
$(BUILD)/x64-ref-sseimg.fth $(BUILD)/x64-ref-sse.fth: $(BUILD)/x64-ref-%.fth: $(X64REF_DIR)/x64ref $(BUILD)/x64sse.exe $(BUILD)/x64-ownbytes.txt $(X64REF_SRC)/x64ref.sha256
	$(X64REF_DIR)/x64ref $* $(BUILD)/x64sse.exe > $@.raw
	@want=$$(awk '$$2 == "$*" { print $$1 }' $(X64REF_SRC)/x64ref.sha256); got=$$(sha256sum < $@.raw | cut -c1-64); \
	if [ "$$want" != "$$got" ]; then echo "x64ref: the $* reference's sha256 $$got is not its pin $$want: a finding (private TASK_X64_FIRST_LEAF section 8): stop and report it, do not re-pin"; exit 1; fi
	{ if [ "$*" = sseimg ]; then echo 'ONLY FORTH DEFINITIONS ALSO XL-BLOCK ALSO XL-BLOCK64 HEX'; echo 'SUITE XL-SSE64'; \
	  else echo 'ONLY FORTH DEFINITIONS HEX'; fi; cat $@.raw; echo 'HEX'; } > $@.tmp && mv $@.tmp $@
# Shifts by cl, div and idiv (53): divsh.asm, our own image, assembled; -t
# prog64's program for p0-p36 (FXT slots 0-24h), each registered; x64ref divimg
# (its bytes into the stage, then mapped; opens XL-DIV64) and div (p0-p36 on
# the processor, #DE as fault 26h), each checked against its pin, after the
# ownbytes check.
$(BUILD)/x64divsh.exe: $(PRIVATE_REPO)/tools/translator/tests/divsh.asm | $(BUILD)
	$(NASM) -f bin -o $@ $<
X64_DIVSH_PROGS = 140001000 140001040 140001080 1400010C0 140001100 140001140 140001180 1400011C0 140001200 140001240 140001280 1400012C0 140001300 140001340 140001380 1400013C0 140001400 140001440 140001480 1400014C0 140001500 140001540 140001580 1400015C0 140001600 140001640 140001680 1400016C0 140001700 140001740 140001780 1400017C0 140001800 140001840 140001880 1400018C0 140001900
$(BUILD)/x64-divsh-prog.fth: $(TRANSLATOR_BIN) $(BUILD)/x64divsh.exe
	{ echo 'ONLY FORTH DEFINITIONS ALSO XL-BLOCK ALSO XL-BLOCK64'; \
	  $(call FX_DEF,25); i=0; \
	  for a in $(X64_DIVSH_PROGS); do \
	    $(TRANSLATOR_BIN) $(BUILD)/x64divsh.exe -t prog64 -f 0x$$a || exit 1; \
	    echo "XQT-$${a#1} XQN-$${a#1} XQREG"; echo "' X64-$$a $$i FX!"; i=$$((i + 1)); done; } > $@.tmp && mv $@.tmp $@
$(BUILD)/x64-ref-divimg.fth $(BUILD)/x64-ref-div.fth: $(BUILD)/x64-ref-%.fth: $(X64REF_DIR)/x64ref $(BUILD)/x64divsh.exe $(BUILD)/x64-ownbytes.txt $(X64REF_SRC)/x64ref.sha256
	$(X64REF_DIR)/x64ref $* $(BUILD)/x64divsh.exe > $@.raw
	@want=$$(awk '$$2 == "$*" { print $$1 }' $(X64REF_SRC)/x64ref.sha256); got=$$(sha256sum < $@.raw | cut -c1-64); \
	if [ "$$want" != "$$got" ]; then echo "x64ref: the $* reference's sha256 $$got is not its pin $$want: a finding (private TASK_X64_FIRST_LEAF section 8): stop and report it, do not re-pin"; exit 1; fi
	{ if [ "$*" = divimg ]; then echo 'ONLY FORTH DEFINITIONS ALSO XL-BLOCK ALSO XL-BLOCK64 HEX'; echo 'SUITE XL-DIV64'; \
	  else echo 'ONLY FORTH DEFINITIONS HEX'; fi; cat $@.raw; echo 'HEX'; } > $@.tmp && mv $@.tmp $@
# lfence and prefetchw as no-ops (54): fence.asm, our own image, assembled;
# -t prog64's program for q0-q5 (FXT slots 0-5), each registered; x64ref
# fenceimg (its bytes into the stage, then mapped; opens XL-FENCE64) and fence
# (q0-q5 on the processor: prefetchw at 0, unmapped and non-canonical
# addresses, no fault), each checked against its pin, after the ownbytes check.
$(BUILD)/x64fence.exe: $(PRIVATE_REPO)/tools/translator/tests/fence.asm | $(BUILD)
	$(NASM) -f bin -o $@ $<
X64_FENCE_PROGS = 140001000 140001040 140001080 1400010C0 140001100 140001140
$(BUILD)/x64-fence-prog.fth: $(TRANSLATOR_BIN) $(BUILD)/x64fence.exe
	{ echo 'ONLY FORTH DEFINITIONS ALSO XL-BLOCK ALSO XL-BLOCK64'; \
	  $(call FX_DEF,6); i=0; \
	  for a in $(X64_FENCE_PROGS); do \
	    $(TRANSLATOR_BIN) $(BUILD)/x64fence.exe -t prog64 -f 0x$$a || exit 1; \
	    echo "XQT-$${a#1} XQN-$${a#1} XQREG"; echo "' X64-$$a $$i FX!"; i=$$((i + 1)); done; } > $@.tmp && mv $@.tmp $@
$(BUILD)/x64-ref-fenceimg.fth $(BUILD)/x64-ref-fence.fth: $(BUILD)/x64-ref-%.fth: $(X64REF_DIR)/x64ref $(BUILD)/x64fence.exe $(BUILD)/x64-ownbytes.txt $(X64REF_SRC)/x64ref.sha256
	$(X64REF_DIR)/x64ref $* $(BUILD)/x64fence.exe > $@.raw
	@want=$$(awk '$$2 == "$*" { print $$1 }' $(X64REF_SRC)/x64ref.sha256); got=$$(sha256sum < $@.raw | cut -c1-64); \
	if [ "$$want" != "$$got" ]; then echo "x64ref: the $* reference's sha256 $$got is not its pin $$want: a finding (private TASK_X64_FIRST_LEAF section 8): stop and report it, do not re-pin"; exit 1; fi
	{ if [ "$*" = fenceimg ]; then echo 'ONLY FORTH DEFINITIONS ALSO XL-BLOCK ALSO XL-BLOCK64 HEX'; echo 'SUITE XL-FENCE64'; \
	  else echo 'ONLY FORTH DEFINITIONS HEX'; fi; cat $@.raw; echo 'HEX'; } > $@.tmp && mv $@.tmp $@
# SSE register moves, movlhps, movntps, the prefetch hints, sfence and mfence
# (55): ssemv.asm, our own image, assembled; -t prog64's program for m0-m7
# (FXT slots 0-7), each registered; x64ref ssemvimg (its bytes into the stage,
# then mapped; opens XL-SSEMV64) and ssemv (m0-m7 on the processor: movntps not
# aligned faults 24h, the hints never fault), each checked against its pin,
# after the ownbytes check.
$(BUILD)/x64ssemv.exe: $(PRIVATE_REPO)/tools/translator/tests/ssemv.asm | $(BUILD)
	$(NASM) -f bin -o $@ $<
X64_SSEMV_PROGS = 140001000 140001040 140001080 1400010C0 140001100 140001140 140001180 1400011C0
$(BUILD)/x64-ssemv-prog.fth: $(TRANSLATOR_BIN) $(BUILD)/x64ssemv.exe
	{ echo 'ONLY FORTH DEFINITIONS ALSO XL-BLOCK ALSO XL-BLOCK64'; \
	  $(call FX_DEF,8); i=0; \
	  for a in $(X64_SSEMV_PROGS); do \
	    $(TRANSLATOR_BIN) $(BUILD)/x64ssemv.exe -t prog64 -f 0x$$a || exit 1; \
	    echo "XQT-$${a#1} XQN-$${a#1} XQREG"; echo "' X64-$$a $$i FX!"; i=$$((i + 1)); done; } > $@.tmp && mv $@.tmp $@
$(BUILD)/x64-ref-ssemvimg.fth $(BUILD)/x64-ref-ssemv.fth: $(BUILD)/x64-ref-%.fth: $(X64REF_DIR)/x64ref $(BUILD)/x64ssemv.exe $(BUILD)/x64-ownbytes.txt $(X64REF_SRC)/x64ref.sha256
	$(X64REF_DIR)/x64ref $* $(BUILD)/x64ssemv.exe > $@.raw
	@want=$$(awk '$$2 == "$*" { print $$1 }' $(X64REF_SRC)/x64ref.sha256); got=$$(sha256sum < $@.raw | cut -c1-64); \
	if [ "$$want" != "$$got" ]; then echo "x64ref: the $* reference's sha256 $$got is not its pin $$want: a finding (private TASK_X64_FIRST_LEAF section 8): stop and report it, do not re-pin"; exit 1; fi
	{ if [ "$*" = ssemvimg ]; then echo 'ONLY FORTH DEFINITIONS ALSO XL-BLOCK ALSO XL-BLOCK64 HEX'; echo 'SUITE XL-SSEMV64'; \
	  else echo 'ONLY FORTH DEFINITIONS HEX'; fi; cat $@.raw; echo 'HEX'; } > $@.tmp && mv $@.tmp $@
# ret 0 and psrldq between registers (57): retps.asm, our own image,
# assembled; -t prog64's program for m0-m7 (FXT slots 0-7), each registered;
# x64ref retpsimg (its bytes into the stage, then mapped; opens XL-RETPS64)
# and retps (m0-m7 on the processor: psrldq by 0, 1, 8, 15, 16 and 80h),
# each checked against its pin, after the ownbytes check.
$(BUILD)/x64retps.exe: $(PRIVATE_REPO)/tools/translator/tests/retps.asm | $(BUILD)
	$(NASM) -f bin -o $@ $<
X64_RETPS_PROGS = 140001000 140001040 140001080 1400010C0 140001100 140001140 140001180 1400011C0
$(BUILD)/x64-retps-prog.fth: $(TRANSLATOR_BIN) $(BUILD)/x64retps.exe
	{ echo 'ONLY FORTH DEFINITIONS ALSO XL-BLOCK ALSO XL-BLOCK64'; \
	  $(call FX_DEF,8); i=0; \
	  for a in $(X64_RETPS_PROGS); do \
	    $(TRANSLATOR_BIN) $(BUILD)/x64retps.exe -t prog64 -f 0x$$a || exit 1; \
	    echo "XQT-$${a#1} XQN-$${a#1} XQREG"; echo "' X64-$$a $$i FX!"; i=$$((i + 1)); done; } > $@.tmp && mv $@.tmp $@
$(BUILD)/x64-ref-retpsimg.fth $(BUILD)/x64-ref-retps.fth: $(BUILD)/x64-ref-%.fth: $(X64REF_DIR)/x64ref $(BUILD)/x64retps.exe $(BUILD)/x64-ownbytes.txt $(X64REF_SRC)/x64ref.sha256
	$(X64REF_DIR)/x64ref $* $(BUILD)/x64retps.exe > $@.raw
	@want=$$(awk '$$2 == "$*" { print $$1 }' $(X64REF_SRC)/x64ref.sha256); got=$$(sha256sum < $@.raw | cut -c1-64); \
	if [ "$$want" != "$$got" ]; then echo "x64ref: the $* reference's sha256 $$got is not its pin $$want: a finding (private TASK_X64_FIRST_LEAF section 8): stop and report it, do not re-pin"; exit 1; fi
	{ if [ "$*" = retpsimg ]; then echo 'ONLY FORTH DEFINITIONS ALSO XL-BLOCK ALSO XL-BLOCK64 HEX'; echo 'SUITE XL-RETPS64'; \
	  else echo 'ONLY FORTH DEFINITIONS HEX'; fi; cat $@.raw; echo 'HEX'; } > $@.tmp && mv $@.tmp $@
# rep stos and rep movs (58): reps.asm, our own image, assembled; -t
# prog64's program for m0-m9 (FXT slots 0-9), each registered; x64ref
# repsimg (its bytes into the stage, then mapped; opens XL-REPS64) and reps
# (m0-m9 on the processor: each element size, two overlaps by one byte, two
# faults at the first element), each checked against its pin, after the
# ownbytes check.
$(BUILD)/x64reps.exe: $(PRIVATE_REPO)/tools/translator/tests/reps.asm | $(BUILD)
	$(NASM) -f bin -o $@ $<
X64_REPS_PROGS = 140001000 140001040 140001080 1400010C0 140001100 140001140 140001180 1400011C0 140001200 140001240
$(BUILD)/x64-reps-prog.fth: $(TRANSLATOR_BIN) $(BUILD)/x64reps.exe
	{ echo 'ONLY FORTH DEFINITIONS ALSO XL-BLOCK ALSO XL-BLOCK64'; \
	  $(call FX_DEF,0A); i=0; \
	  for a in $(X64_REPS_PROGS); do \
	    $(TRANSLATOR_BIN) $(BUILD)/x64reps.exe -t prog64 -f 0x$$a || exit 1; \
	    echo "XQT-$${a#1} XQN-$${a#1} XQREG"; echo "' X64-$$a $$i FX!"; i=$$((i + 1)); done; } > $@.tmp && mv $@.tmp $@
$(BUILD)/x64-ref-repsimg.fth $(BUILD)/x64-ref-reps.fth: $(BUILD)/x64-ref-%.fth: $(X64REF_DIR)/x64ref $(BUILD)/x64reps.exe $(BUILD)/x64-ownbytes.txt $(X64REF_SRC)/x64ref.sha256
	$(X64REF_DIR)/x64ref $* $(BUILD)/x64reps.exe > $@.raw
	@want=$$(awk '$$2 == "$*" { print $$1 }' $(X64REF_SRC)/x64ref.sha256); got=$$(sha256sum < $@.raw | cut -c1-64); \
	if [ "$$want" != "$$got" ]; then echo "x64ref: the $* reference's sha256 $$got is not its pin $$want: a finding (private TASK_X64_FIRST_LEAF section 8): stop and report it, do not re-pin"; exit 1; fi
	{ if [ "$*" = repsimg ]; then echo 'ONLY FORTH DEFINITIONS ALSO XL-BLOCK ALSO XL-BLOCK64 HEX'; echo 'SUITE XL-REPS64'; \
	  else echo 'ONLY FORTH DEFINITIONS HEX'; fi; cat $@.raw; echo 'HEX'; } > $@.tmp && mv $@.tmp $@
# rep stos and rep movs that fault part way (58c): repsf.asm, our own image
# (reps.asm's m0, m3, m4, m7 and a writable last page), assembled; -t
# prog64's program for f0-f3 (FXT slots 0-3), each registered; x64ref
# repsfimg (opens XL-REPSF64) and repsf (each line faulting at the window's
# top on the processor), ldx (an 8-byte read across it, option A) and stx
# (an 8-byte store into a read-only page), each
# checked against its pin, after ownbytes.
$(BUILD)/x64repsf.exe: $(PRIVATE_REPO)/tools/translator/tests/repsf.asm | $(BUILD)
	$(NASM) -f bin -o $@ $<
X64_REPSF_PROGS = 140001000 140001040 140001080 1400010C0
$(BUILD)/x64-repsf-prog.fth: $(TRANSLATOR_BIN) $(BUILD)/x64repsf.exe
	{ echo 'ONLY FORTH DEFINITIONS ALSO XL-BLOCK ALSO XL-BLOCK64'; \
	  $(call FX_DEF,4); i=0; \
	  for a in $(X64_REPSF_PROGS); do \
	    $(TRANSLATOR_BIN) $(BUILD)/x64repsf.exe -t prog64 -f 0x$$a || exit 1; \
	    echo "XQT-$${a#1} XQN-$${a#1} XQREG"; echo "' X64-$$a $$i FX!"; i=$$((i + 1)); done; } > $@.tmp && mv $@.tmp $@
$(BUILD)/x64-ref-repsfimg.fth $(BUILD)/x64-ref-repsf.fth $(BUILD)/x64-ref-ldx.fth $(BUILD)/x64-ref-stx.fth: $(BUILD)/x64-ref-%.fth: $(X64REF_DIR)/x64ref $(BUILD)/x64repsf.exe $(BUILD)/x64-ownbytes.txt $(X64REF_SRC)/x64ref.sha256
	$(X64REF_DIR)/x64ref $* $(BUILD)/x64repsf.exe > $@.raw
	@want=$$(awk '$$2 == "$*" { print $$1 }' $(X64REF_SRC)/x64ref.sha256); got=$$(sha256sum < $@.raw | cut -c1-64); \
	if [ "$$want" != "$$got" ]; then echo "x64ref: the $* reference's sha256 $$got is not its pin $$want: a finding (private TASK_X64_FIRST_LEAF section 8): stop and report it, do not re-pin"; exit 1; fi
	{ if [ "$*" = repsfimg ]; then echo 'ONLY FORTH DEFINITIONS ALSO XL-BLOCK ALSO XL-BLOCK64 HEX'; echo 'SUITE XL-REPSF64'; \
	  else echo 'ONLY FORTH DEFINITIONS HEX'; fi; cat $@.raw; echo 'HEX'; } > $@.tmp && mv $@.tmp $@
# cpuid and xgetbv under the two profiles (59): cpuid.asm, our own image,
# assembled; -t prog64's programs for c0, c1, c4 and c5 (FXT slots 0-3), each
# registered; x64ref cpuidimg (its bytes into the stage, then mapped; opens
# XL-CPUID64), checked against its pin, after ownbytes.  No native lines: the
# reference for HOST is the machine's own CPUID word, in the machine.
$(BUILD)/x64cpuid.exe: $(PRIVATE_REPO)/tools/translator/tests/cpuid.asm | $(BUILD)
	$(NASM) -f bin -o $@ $<
X64_CPUID_PROGS = 140001000 140001080 140001200 140001280
$(BUILD)/x64-cpuid-prog.fth: $(TRANSLATOR_BIN) $(BUILD)/x64cpuid.exe
	{ echo 'ONLY FORTH DEFINITIONS ALSO XL-BLOCK ALSO XL-BLOCK64'; \
	  $(call FX_DEF,4); i=0; \
	  for a in $(X64_CPUID_PROGS); do \
	    $(TRANSLATOR_BIN) $(BUILD)/x64cpuid.exe -t prog64 -f 0x$$a || exit 1; \
	    echo "XQT-$${a#1} XQN-$${a#1} XQREG"; echo "' X64-$$a $$i FX!"; i=$$((i + 1)); done; } > $@.tmp && mv $@.tmp $@
$(BUILD)/x64-ref-cpuidimg.fth: $(X64REF_DIR)/x64ref $(BUILD)/x64cpuid.exe $(BUILD)/x64-ownbytes.txt $(X64REF_SRC)/x64ref.sha256
	$(X64REF_DIR)/x64ref cpuidimg $(BUILD)/x64cpuid.exe > $@.raw
	@want=$$(awk '$$2 == "cpuidimg" { print $$1 }' $(X64REF_SRC)/x64ref.sha256); got=$$(sha256sum < $@.raw | cut -c1-64); \
	if [ "$$want" != "$$got" ]; then echo "x64ref: the cpuidimg reference's sha256 $$got is not its pin $$want: a finding (private TASK_X64_FIRST_LEAF section 8): stop and report it, do not re-pin"; exit 1; fi
	{ echo 'ONLY FORTH DEFINITIONS ALSO XL-BLOCK ALSO XL-BLOCK64 HEX'; echo 'SUITE XL-CPUID64'; \
	  cat $@.raw; echo 'HEX'; } > $@.tmp && mv $@.tmp $@
# xmm0-xmm3 saved at entry and reloaded, passed through (60): xmmsave.asm,
# our own image, assembled; -t prog64's program for s0-s3 (FXT slots 0-3),
# each registered; x64ref xmmsaveimg (its bytes into the stage, then mapped;
# opens XL-XMMSAVE64) and xmmsave (s0-s3 on the processor: s3, n6, the slot
# not aligned to 16, fault 24h), each checked against its pin, after
# ownbytes.  Read before xl-cpuid64.fth, so no cpuid hook runs at its map.
$(BUILD)/x64xmmsave.exe: $(PRIVATE_REPO)/tools/translator/tests/xmmsave.asm | $(BUILD)
	$(NASM) -f bin -o $@ $<
X64_XMMSAVE_PROGS = 140001000 140001040 140001080 1400010C0
$(BUILD)/x64-xmmsave-prog.fth: $(TRANSLATOR_BIN) $(BUILD)/x64xmmsave.exe
	{ echo 'ONLY FORTH DEFINITIONS ALSO XL-BLOCK ALSO XL-BLOCK64'; \
	  $(call FX_DEF,4); i=0; \
	  for a in $(X64_XMMSAVE_PROGS); do \
	    $(TRANSLATOR_BIN) $(BUILD)/x64xmmsave.exe -t prog64 -f 0x$$a || exit 1; \
	    echo "XQT-$${a#1} XQN-$${a#1} XQREG"; echo "' X64-$$a $$i FX!"; i=$$((i + 1)); done; } > $@.tmp && mv $@.tmp $@
$(BUILD)/x64-ref-xmmsaveimg.fth $(BUILD)/x64-ref-xmmsave.fth: $(BUILD)/x64-ref-%.fth: $(X64REF_DIR)/x64ref $(BUILD)/x64xmmsave.exe $(BUILD)/x64-ownbytes.txt $(X64REF_SRC)/x64ref.sha256
	$(X64REF_DIR)/x64ref $* $(BUILD)/x64xmmsave.exe > $@.raw
	@want=$$(awk '$$2 == "$*" { print $$1 }' $(X64REF_SRC)/x64ref.sha256); got=$$(sha256sum < $@.raw | cut -c1-64); \
	if [ "$$want" != "$$got" ]; then echo "x64ref: the $* reference's sha256 $$got is not its pin $$want: a finding (private TASK_X64_FIRST_LEAF section 8): stop and report it, do not re-pin"; exit 1; fi
	{ if [ "$*" = xmmsaveimg ]; then echo 'ONLY FORTH DEFINITIONS ALSO XL-BLOCK ALSO XL-BLOCK64 HEX'; echo 'SUITE XL-XMMSAVE64'; \
	  else echo 'ONLY FORTH DEFINITIONS HEX'; fi; cat $@.raw; echo 'HEX'; } > $@.tmp && mv $@.tmp $@
# Join A, a jcc's target joined to the branching function (61): jcca.asm,
# our own image, assembled; -t prog64's program for j0 (FXT slot 0), its
# jcc's target j0t joined to it, registered; x64ref jccaimg (its bytes into
# the stage, then mapped; opens XL-JCCA64) and jcca (j0 on the processor,
# r8 10h, 40h and 1000h), each checked against its pin, after ownbytes.
# Read before xl-cpuid64.fth, so no cpuid hook runs at its map.
$(BUILD)/x64jcca.exe: $(PRIVATE_REPO)/tools/translator/tests/jcca.asm | $(BUILD)
	$(NASM) -f bin -o $@ $<
X64_JCCA_PROGS = 140001000
$(BUILD)/x64-jcca-prog.fth: $(TRANSLATOR_BIN) $(BUILD)/x64jcca.exe
	{ echo 'ONLY FORTH DEFINITIONS ALSO XL-BLOCK ALSO XL-BLOCK64'; \
	  $(call FX_DEF,1); i=0; \
	  for a in $(X64_JCCA_PROGS); do \
	    $(TRANSLATOR_BIN) $(BUILD)/x64jcca.exe -t prog64 -f 0x$$a || exit 1; \
	    echo "XQT-$${a#1} XQN-$${a#1} XQREG"; echo "' X64-$$a $$i FX!"; i=$$((i + 1)); done; } > $@.tmp && mv $@.tmp $@
$(BUILD)/x64-ref-jccaimg.fth $(BUILD)/x64-ref-jcca.fth: $(BUILD)/x64-ref-%.fth: $(X64REF_DIR)/x64ref $(BUILD)/x64jcca.exe $(BUILD)/x64-ownbytes.txt $(X64REF_SRC)/x64ref.sha256
	$(X64REF_DIR)/x64ref $* $(BUILD)/x64jcca.exe > $@.raw
	@want=$$(awk '$$2 == "$*" { print $$1 }' $(X64REF_SRC)/x64ref.sha256); got=$$(sha256sum < $@.raw | cut -c1-64); \
	if [ "$$want" != "$$got" ]; then echo "x64ref: the $* reference's sha256 $$got is not its pin $$want: a finding (private TASK_X64_FIRST_LEAF section 8): stop and report it, do not re-pin"; exit 1; fi
	{ if [ "$*" = jccaimg ]; then echo 'ONLY FORTH DEFINITIONS ALSO XL-BLOCK ALSO XL-BLOCK64 HEX'; echo 'SUITE XL-JCCA64'; \
	  else echo 'ONLY FORTH DEFINITIONS HEX'; fi; cat $@.raw; echo 'HEX'; } > $@.tmp && mv $@.tmp $@
# Import calls read no xmm register in the webs (62): xmmimp.asm, our own
# image, assembled; -t prog64's programs for m0 and m1 (FXT slots 0 and 1),
# registered; its call table (own.dll's rows); x64ref xmmimpimg (its bytes
# into the stage, then mapped; opens XL-XMMIMP64), against its pin, after
# ownbytes. Nothing of it runs on the processor (its functions call
# imports). Read before xl-cpuid64.fth, so no cpuid hook runs at its map.
$(BUILD)/x64xmmimp.exe: $(PRIVATE_REPO)/tools/translator/tests/xmmimp.asm | $(BUILD)
	$(NASM) -f bin -o $@ $<
X64_XMMIMP_PROGS = 140001000 140001040
$(BUILD)/x64-xmmimp-prog.fth: $(TRANSLATOR_BIN) $(BUILD)/x64xmmimp.exe
	{ echo 'ONLY FORTH DEFINITIONS ALSO XL-BLOCK ALSO XL-BLOCK64'; \
	  $(call FX_DEF,2); i=0; \
	  for a in $(X64_XMMIMP_PROGS); do \
	    $(TRANSLATOR_BIN) $(BUILD)/x64xmmimp.exe -t prog64 -f 0x$$a || exit 1; \
	    echo "XQT-$${a#1} XQN-$${a#1} XQREG"; echo "' X64-$$a $$i FX!"; i=$$((i + 1)); done; } > $@.tmp && mv $@.tmp $@
$(BUILD)/xc-xmmimp64.fth: $(BUILD)/x64xmmimp.exe $(PRIVATE_REPO)/tools/xl_calltable.py $(PRIVATE_REPO)/tools/lic_imports/lic_imports.py $(PRIVATE_REPO)/tools/lic_imports/names.txt $(BUILD)/xl-win64-rows.txt | $(BUILD)
	python3 $(PRIVATE_REPO)/tools/xl_calltable.py $(BUILD)/x64xmmimp.exe $(PRIVATE_REPO)/tools/lic_imports/names.txt $(BUILD)/xl-win64-rows.txt > $@.tmp && mv $@.tmp $@
$(BUILD)/x64-ref-xmmimpimg.fth: $(BUILD)/x64-ref-%.fth: $(X64REF_DIR)/x64ref $(BUILD)/x64xmmimp.exe $(BUILD)/x64-ownbytes.txt $(X64REF_SRC)/x64ref.sha256
	$(X64REF_DIR)/x64ref $* $(BUILD)/x64xmmimp.exe > $@.raw
	@want=$$(awk '$$2 == "$*" { print $$1 }' $(X64REF_SRC)/x64ref.sha256); got=$$(sha256sum < $@.raw | cut -c1-64); \
	if [ "$$want" != "$$got" ]; then echo "x64ref: the $* reference's sha256 $$got is not its pin $$want: a finding (private TASK_X64_FIRST_LEAF section 8): stop and report it, do not re-pin"; exit 1; fi
	{ echo 'ONLY FORTH DEFINITIONS ALSO XL-BLOCK ALSO XL-BLOCK64 HEX'; echo 'SUITE XL-XMMIMP64'; \
	  cat $@.raw; echo 'HEX'; } > $@.tmp && mv $@.tmp $@
# XW64-MAPPED junks xmm0-xmm5 (63): xjunk.asm, our own image, assembled;
# -t prog64's program for j0 (FXT slot 0), registered; its call table
# (own.dll's rows); x64ref xjunkimg (its bytes into the stage, then mapped;
# opens XL-XJUNK64), against its pin, after ownbytes. Nothing of it runs on
# the processor (j0 calls an import). Read before xl-cpuid64.fth.
$(BUILD)/x64xjunk.exe: $(PRIVATE_REPO)/tools/translator/tests/xjunk.asm | $(BUILD)
	$(NASM) -f bin -o $@ $<
X64_XJUNK_PROGS = 140001000
$(BUILD)/x64-xjunk-prog.fth: $(TRANSLATOR_BIN) $(BUILD)/x64xjunk.exe
	{ echo 'ONLY FORTH DEFINITIONS ALSO XL-BLOCK ALSO XL-BLOCK64'; \
	  $(call FX_DEF,1); i=0; \
	  for a in $(X64_XJUNK_PROGS); do \
	    $(TRANSLATOR_BIN) $(BUILD)/x64xjunk.exe -t prog64 -f 0x$$a || exit 1; \
	    echo "XQT-$${a#1} XQN-$${a#1} XQREG"; echo "' X64-$$a $$i FX!"; i=$$((i + 1)); done; } > $@.tmp && mv $@.tmp $@
$(BUILD)/xc-xjunk64.fth: $(BUILD)/x64xjunk.exe $(PRIVATE_REPO)/tools/xl_calltable.py $(PRIVATE_REPO)/tools/lic_imports/lic_imports.py $(PRIVATE_REPO)/tools/lic_imports/names.txt $(BUILD)/xl-win64-rows.txt | $(BUILD)
	python3 $(PRIVATE_REPO)/tools/xl_calltable.py $(BUILD)/x64xjunk.exe $(PRIVATE_REPO)/tools/lic_imports/names.txt $(BUILD)/xl-win64-rows.txt > $@.tmp && mv $@.tmp $@
$(BUILD)/x64-ref-xjunkimg.fth: $(BUILD)/x64-ref-%.fth: $(X64REF_DIR)/x64ref $(BUILD)/x64xjunk.exe $(BUILD)/x64-ownbytes.txt $(X64REF_SRC)/x64ref.sha256
	$(X64REF_DIR)/x64ref $* $(BUILD)/x64xjunk.exe > $@.raw
	@want=$$(awk '$$2 == "$*" { print $$1 }' $(X64REF_SRC)/x64ref.sha256); got=$$(sha256sum < $@.raw | cut -c1-64); \
	if [ "$$want" != "$$got" ]; then echo "x64ref: the $* reference's sha256 $$got is not its pin $$want: a finding (private TASK_X64_FIRST_LEAF section 8): stop and report it, do not re-pin"; exit 1; fi
	{ echo 'ONLY FORTH DEFINITIONS ALSO XL-BLOCK ALSO XL-BLOCK64 HEX'; echo 'SUITE XL-XJUNK64'; \
	  cat $@.raw; echo 'HEX'; } > $@.tmp && mv $@.tmp $@
# VROOM slice 1 (64): vroom.asm, our own image, assembled; -t prog64's
# programs for f0, f1, f2 (FXT slots 0-2), each registered: every call
# between them goes through the guard's dispatch pointer, so crosses
# programs. No imports, so no call table file (the check binds an empty
# one). x64ref vroomimg (its bytes into the stage, then mapped; opens
# XL-VROOM64), against its pin, after ownbytes. Nothing of it runs on the
# processor. Read before xl-cpuid64.fth. Then XL-VROOMFULL64 (xl-vroomfull64.fth):
# a full directory, its own suite.
$(BUILD)/x64vroom.exe: $(PRIVATE_REPO)/tools/translator/tests/vroom.asm | $(BUILD)
	$(NASM) -f bin -o $@ $<
X64_VROOM_PROGS = 140001000 140001080 140001100
$(BUILD)/x64-vroom-prog.fth: $(TRANSLATOR_BIN) $(BUILD)/x64vroom.exe
	{ echo 'ONLY FORTH DEFINITIONS ALSO XL-BLOCK ALSO XL-BLOCK64'; \
	  $(call FX_DEF,3); i=0; \
	  for a in $(X64_VROOM_PROGS); do \
	    $(TRANSLATOR_BIN) $(BUILD)/x64vroom.exe -t prog64 -f 0x$$a || exit 1; \
	    echo "XQT-$${a#1} XQN-$${a#1} XQREG"; echo "' X64-$$a $$i FX!"; i=$$((i + 1)); done; } > $@.tmp && mv $@.tmp $@
$(BUILD)/x64-ref-vroomimg.fth: $(BUILD)/x64-ref-%.fth: $(X64REF_DIR)/x64ref $(BUILD)/x64vroom.exe $(BUILD)/x64-ownbytes.txt $(X64REF_SRC)/x64ref.sha256
	$(X64REF_DIR)/x64ref $* $(BUILD)/x64vroom.exe > $@.raw
	@want=$$(awk '$$2 == "$*" { print $$1 }' $(X64REF_SRC)/x64ref.sha256); got=$$(sha256sum < $@.raw | cut -c1-64); \
	if [ "$$want" != "$$got" ]; then echo "x64ref: the $* reference's sha256 $$got is not its pin $$want: a finding (private TASK_X64_FIRST_LEAF section 8): stop and report it, do not re-pin"; exit 1; fi
	{ echo 'ONLY FORTH DEFINITIONS ALSO XL-BLOCK ALSO XL-BLOCK64 HEX'; echo 'SUITE XL-VROOM64'; \
	  cat $@.raw; echo 'HEX'; } > $@.tmp && mv $@.tmp $@
# VROOM slice 2 (65): units.asm, our own image, assembled; -t prog64's
# programs for u0 and u4 (FXT slots 0-1, each registered); -t units64's
# units for u0, u2 and u4 in one list (each unit once, each registered as
# a unit; u2's call to u3, refused, a stub with its reason). x64ref
# unitsimg (opens XL-UNITS64), against its pin, after ownbytes. Nothing of
# it runs on the processor. Read after xl-vroomfull64.fth.
$(BUILD)/x64units.exe: $(PRIVATE_REPO)/tools/translator/tests/units.asm | $(BUILD)
	$(NASM) -f bin -o $@ $<
X64_UNITS_PROGS = 140001000 140001200
X64_UNITS_UNITS = 0x140001000,0x140001100,0x140001200
$(BUILD)/x64-units-prog.fth: $(TRANSLATOR_BIN) $(BUILD)/x64units.exe
	{ echo 'ONLY FORTH DEFINITIONS ALSO XL-BLOCK ALSO XL-BLOCK64'; \
	  $(call FX_DEF,2); i=0; \
	  for a in $(X64_UNITS_PROGS); do \
	    $(TRANSLATOR_BIN) $(BUILD)/x64units.exe -t prog64 -f 0x$$a || exit 1; \
	    echo "XQT-$${a#1} XQN-$${a#1} XQREG"; echo "' X64-$$a $$i FX!"; i=$$((i + 1)); done; } > $@.tmp && mv $@.tmp $@
$(BUILD)/x64-units-units.fth: $(TRANSLATOR_BIN) $(BUILD)/x64units.exe
	{ echo 'ONLY FORTH DEFINITIONS ALSO XL-BLOCK ALSO XL-BLOCK64'; \
	  $(TRANSLATOR_BIN) $(BUILD)/x64units.exe -t units64 -f $(X64_UNITS_UNITS) || exit 1; } > $@.tmp && mv $@.tmp $@
$(BUILD)/x64-ref-unitsimg.fth: $(BUILD)/x64-ref-%.fth: $(X64REF_DIR)/x64ref $(BUILD)/x64units.exe $(BUILD)/x64-ownbytes.txt $(X64REF_SRC)/x64ref.sha256
	$(X64REF_DIR)/x64ref $* $(BUILD)/x64units.exe > $@.raw
	@want=$$(awk '$$2 == "$*" { print $$1 }' $(X64REF_SRC)/x64ref.sha256); got=$$(sha256sum < $@.raw | cut -c1-64); \
	if [ "$$want" != "$$got" ]; then echo "x64ref: the $* reference's sha256 $$got is not its pin $$want: a finding (private TASK_X64_FIRST_LEAF section 8): stop and report it, do not re-pin"; exit 1; fi
	{ echo 'ONLY FORTH DEFINITIONS ALSO XL-BLOCK ALSO XL-BLOCK64 HEX'; echo 'SUITE XL-UNITS64'; \
	  cat $@.raw; echo 'HEX'; } > $@.tmp && mv $@.tmp $@
# VROOM slice 3 (66): ovl.asm, our own image, assembled. XL-OVL64 stages
# units.asm, vroom.asm and ovl.asm in turn, each by its x64ref part against
# its pin (units' opens the suite), each followed by its units file under
# the overlay: its opening word, then -t units64 of the listed entries. Not
# in the twin images, nor in their expected files (owner 2026-12-09, Z4).
$(BUILD)/x64ovl.exe: $(PRIVATE_REPO)/tools/translator/tests/ovl.asm | $(BUILD)
	$(NASM) -f bin -o $@ $<
X64_OVL_IMGS = $(BUILD)/x64-ovl-unitsimg.fth $(BUILD)/x64-ovl-vroomimg.fth $(BUILD)/x64-ovl-ovlimg.fth
$(X64_OVL_IMGS): $(BUILD)/x64-ovl-%img.fth: $(X64REF_DIR)/x64ref $(BUILD)/x64%.exe $(BUILD)/x64-ownbytes.txt $(X64REF_SRC)/x64ref.sha256
	$(X64REF_DIR)/x64ref $*img $(BUILD)/x64$*.exe > $@.raw
	@want=$$(awk '$$2 == "$*img" { print $$1 }' $(X64REF_SRC)/x64ref.sha256); got=$$(sha256sum < $@.raw | cut -c1-64); \
	if [ "$$want" != "$$got" ]; then echo "x64ref: the $*img reference's sha256 $$got is not its pin $$want: a finding (private TASK_X64_FIRST_LEAF section 8): stop and report it, do not re-pin"; exit 1; fi
	{ echo 'ONLY FORTH DEFINITIONS ALSO XL-BLOCK ALSO XL-BLOCK64 HEX'; if [ $* = units ]; then echo 'SUITE XL-OVL64'; fi; \
	  cat $@.raw; echo 'HEX'; } > $@.tmp && mv $@.tmp $@
X64_OVL_U_units = OV-AGAIN $(X64_UNITS_UNITS)
X64_OVL_U_vroom = OV-VAGAIN 0x140001000,0x140001080,0x140001100
X64_OVL_U_ovl = OV-AGAIN 0x140001000
$(BUILD)/x64-ovl-units-u.fth $(BUILD)/x64-ovl-vroom-u.fth $(BUILD)/x64-ovl-ovl-u.fth: $(BUILD)/x64-ovl-%-u.fth: $(TRANSLATOR_BIN) $(BUILD)/x64%.exe
	{ echo 'ONLY FORTH DEFINITIONS ALSO XL-BLOCK ALSO XL-BLOCK64'; echo '$(firstword $(X64_OVL_U_$*))'; \
	  $(TRANSLATOR_BIN) $(BUILD)/x64$*.exe -t units64 -f $(word 2,$(X64_OVL_U_$*)) || exit 1; } > $@.tmp && mv $@.tmp $@
# The notepads' probes (47): x64ref's part 251b0 on the HP's notepad and 27440
# on the Dell's, each checked against its pin.
$(BUILD)/x64-ref-251b0.fth: $(X64REF_DIR)/x64ref $(X64REF_SRC)/x64ref.sha256
	$(X64REF_DIR)/x64ref 251b0 $(HP_NOTEPAD) > $@.raw
	@want=$$(awk '$$2 == "251b0" { print $$1 }' $(X64REF_SRC)/x64ref.sha256); got=$$(sha256sum < $@.raw | cut -c1-64); \
	if [ "$$want" != "$$got" ]; then echo "x64ref: the 251b0 reference's sha256 $$got is not its pin $$want: a finding (private TASK_X64_FIRST_LEAF section 8): stop and report it, do not re-pin"; exit 1; fi
	{ echo 'ONLY FORTH DEFINITIONS HEX'; cat $@.raw; echo 'HEX'; } > $@.tmp && mv $@.tmp $@
$(BUILD)/x64-ref-27440.fth: $(X64REF_DIR)/x64ref $(X64REF_SRC)/x64ref.sha256
	$(X64REF_DIR)/x64ref 27440 $(DELL_NOTEPAD) > $@.raw
	@want=$$(awk '$$2 == "27440" { print $$1 }' $(X64REF_SRC)/x64ref.sha256); got=$$(sha256sum < $@.raw | cut -c1-64); \
	if [ "$$want" != "$$got" ]; then echo "x64ref: the 27440 reference's sha256 $$got is not its pin $$want: a finding (private TASK_X64_FIRST_LEAF section 8): stop and report it, do not re-pin"; exit 1; fi
	{ echo 'ONLY FORTH DEFINITIONS HEX'; cat $@.raw; echo 'HEX'; } > $@.tmp && mv $@.tmp $@
# The first SSE slice's real run (private TASK_X64_FIRST_LEAF 52, owner
# 2026-12-07, ruling 3): 0x140024838 of the HP's notepad joins XL-HP-FREE
# (X64_HFREE_PROGS); x64ref's part 24838 on the same file, checked against
# its pin, after the probe's cases, then its cases (xl-ssehp-cases.fth).
$(BUILD)/x64-ref-24838.fth: $(X64REF_DIR)/x64ref $(X64REF_SRC)/x64ref.sha256
	$(X64REF_DIR)/x64ref 24838 $(HP_NOTEPAD) > $@.raw
	@want=$$(awk '$$2 == "24838" { print $$1 }' $(X64REF_SRC)/x64ref.sha256); got=$$(sha256sum < $@.raw | cut -c1-64); \
	if [ "$$want" != "$$got" ]; then echo "x64ref: the 24838 reference's sha256 $$got is not its pin $$want: a finding (private TASK_X64_FIRST_LEAF section 8): stop and report it, do not re-pin"; exit 1; fi
	{ echo 'ONLY FORTH DEFINITIONS HEX'; cat $@.raw; echo 'HEX'; } > $@.tmp && mv $@.tmp $@
# A translated function run to its return (private TASK_X64_FIRST_LEAF 52,
# owner 2026-12-07): 0x140004644 of the HP's notepad joins XL-HP-FREE
# (X64_HFREE_PROGS) and its twin 0x1400087E0 of the Dell's XL-DELL-MCPYS
# (X64_MCPYS_PROGS); x64ref's parts 4644 and 87e0, each on its file and
# checked against its pin, after each suite's earlier lines, then their
# cases (xl-swaphp-cases.fth, xl-swapdell-cases.fth).
$(BUILD)/x64-ref-4644.fth: $(X64REF_DIR)/x64ref $(X64REF_SRC)/x64ref.sha256
	$(X64REF_DIR)/x64ref 4644 $(HP_NOTEPAD) > $@.raw
	@want=$$(awk '$$2 == "4644" { print $$1 }' $(X64REF_SRC)/x64ref.sha256); got=$$(sha256sum < $@.raw | cut -c1-64); \
	if [ "$$want" != "$$got" ]; then echo "x64ref: the 4644 reference's sha256 $$got is not its pin $$want: a finding (private TASK_X64_FIRST_LEAF section 8): stop and report it, do not re-pin"; exit 1; fi
	{ echo 'ONLY FORTH DEFINITIONS HEX'; cat $@.raw; echo 'HEX'; } > $@.tmp && mv $@.tmp $@
$(BUILD)/x64-ref-87e0.fth: $(X64REF_DIR)/x64ref $(X64REF_SRC)/x64ref.sha256
	$(X64REF_DIR)/x64ref 87e0 $(DELL_NOTEPAD) > $@.raw
	@want=$$(awk '$$2 == "87e0" { print $$1 }' $(X64REF_SRC)/x64ref.sha256); got=$$(sha256sum < $@.raw | cut -c1-64); \
	if [ "$$want" != "$$got" ]; then echo "x64ref: the 87e0 reference's sha256 $$got is not its pin $$want: a finding (private TASK_X64_FIRST_LEAF section 8): stop and report it, do not re-pin"; exit 1; fi
	{ echo 'ONLY FORTH DEFINITIONS HEX'; cat $@.raw; echo 'HEX'; } > $@.tmp && mv $@.tmp $@
# 0x14002078C and 0x14002075C of the HP's notepad (private TASK_X64_FIRST_LEAF
# 20h, the owner's approval 2026-12-03): each frees the block *pp points at
# (HeapFree on the process heap; LocalFree) and clears *pp. -t prog64 on the
# corpus file, each registered; their host model's lines from x64ref's part
# hfree on the same file, pinned; the suite XL-HP-FREE.
X64_HFREE_PROGS = 14002078C 14002075C 140001C38 1400220F0 1400240FC 1400251B0 140024838 140004644
$(BUILD)/x64-hfree-prog.fth: $(TRANSLATOR_BIN) | $(BUILD)
	{ echo 'ONLY FORTH DEFINITIONS ALSO XL-BLOCK ALSO XL-BLOCK64'; \
	  for a in $(X64_HFREE_PROGS); do \
	    $(TRANSLATOR_BIN) $(CORPUS_ROOT)/hp_19045_notepad/notepad.exe -t prog64 -f 0x$$a || exit 1; \
	    echo "XQT-$${a#1} XQN-$${a#1} XQREG"; done; } > $@.tmp && mv $@.tmp $@
$(BUILD)/x64-ref-hfree.fth: $(X64REF_DIR)/x64ref $(X64REF_SRC)/x64ref.sha256
	$(X64REF_DIR)/x64ref hfree $(CORPUS_ROOT)/hp_19045_notepad/notepad.exe > $@.raw
	@want=$$(awk '$$2 == "hfree" { print $$1 }' $(X64REF_SRC)/x64ref.sha256); got=$$(sha256sum < $@.raw | cut -c1-64); \
	if [ "$$want" != "$$got" ]; then echo "x64ref: the hfree reference's sha256 $$got is not its pin $$want: a finding (private TASK_X64_FIRST_LEAF section 8): stop and report it, do not re-pin"; exit 1; fi
	{ echo 'ONLY FORTH DEFINITIONS HEX'; cat $@.raw; echo 'HEX'; } > $@.tmp && mv $@.tmp $@
# 0x1400096FC of the Dell's notepad, memcpy_s (private TASK_X64_FIRST_LEAF
# 21c, the owner's approval 2026-12-04): -t prog64 on the corpus file,
# registered; its host model's lines from x64ref's part mcpys on the same
# file, pinned; its call table from the same rows as the HP's; the suite
# XL-DELL-MCPYS. The file is on the volume as \Windows\System32\notepad.exe.
# The guarded call (24, owner 2026-12-04, queued step 3 and its correction):
# 0x140025A40 (a call to a chain of thunks ending in a jmp through the
# dispatch pointer), its callee 0x140006D20 and the thunk 0x140028010 (the
# tail form) registered in the same suite; their host model's lines from
# x64ref's part gcall on the same file, pinned.
DELL_NOTEPAD = $(CORPUS_ROOT)/dell_26100_system32/notepad.exe
X64_MCPYS_PROGS = 1400096FC 140025A40 140006D20 140028010 140011ABC 140009910 140006420 140006D00 140025F50 140001BC8 140027440 1400087E0
$(BUILD)/x64-mcpys-prog.fth: $(TRANSLATOR_BIN) | $(BUILD)
	{ echo 'ONLY FORTH DEFINITIONS ALSO XL-BLOCK ALSO XL-BLOCK64'; \
	  for a in $(X64_MCPYS_PROGS); do \
	    $(TRANSLATOR_BIN) $(DELL_NOTEPAD) -t prog64 -f 0x$$a || exit 1; \
	    echo "XQT-$${a#1} XQN-$${a#1} XQREG"; done; } > $@.tmp && mv $@.tmp $@
$(BUILD)/x64-ref-mcpys.fth: $(X64REF_DIR)/x64ref $(X64REF_SRC)/x64ref.sha256
	$(X64REF_DIR)/x64ref mcpys $(DELL_NOTEPAD) > $@.raw
	@want=$$(awk '$$2 == "mcpys" { print $$1 }' $(X64REF_SRC)/x64ref.sha256); got=$$(sha256sum < $@.raw | cut -c1-64); \
	if [ "$$want" != "$$got" ]; then echo "x64ref: the mcpys reference's sha256 $$got is not its pin $$want: a finding (private TASK_X64_FIRST_LEAF section 8): stop and report it, do not re-pin"; exit 1; fi
	{ echo 'ONLY FORTH DEFINITIONS HEX'; cat $@.raw; echo 'HEX'; } > $@.tmp && mv $@.tmp $@
$(BUILD)/x64-ref-gcall.fth: $(X64REF_DIR)/x64ref $(X64REF_SRC)/x64ref.sha256
	$(X64REF_DIR)/x64ref gcall $(DELL_NOTEPAD) > $@.raw
	@want=$$(awk '$$2 == "gcall" { print $$1 }' $(X64REF_SRC)/x64ref.sha256); got=$$(sha256sum < $@.raw | cut -c1-64); \
	if [ "$$want" != "$$got" ]; then echo "x64ref: the gcall reference's sha256 $$got is not its pin $$want: a finding (private TASK_X64_FIRST_LEAF section 8): stop and report it, do not re-pin"; exit 1; fi
	{ echo 'ONLY FORTH DEFINITIONS HEX'; cat $@.raw; echo 'HEX'; } > $@.tmp && mv $@.tmp $@
$(BUILD)/x64-ref-11abc.fth: $(X64REF_DIR)/x64ref $(X64REF_SRC)/x64ref.sha256
	$(X64REF_DIR)/x64ref 11abc $(DELL_NOTEPAD) > $@.raw
	@want=$$(awk '$$2 == "11abc" { print $$1 }' $(X64REF_SRC)/x64ref.sha256); got=$$(sha256sum < $@.raw | cut -c1-64); \
	if [ "$$want" != "$$got" ]; then echo "x64ref: the 11abc reference's sha256 $$got is not its pin $$want: a finding (private TASK_X64_FIRST_LEAF section 8): stop and report it, do not re-pin"; exit 1; fi
	{ echo 'ONLY FORTH DEFINITIONS HEX'; cat $@.raw; echo 'HEX'; } > $@.tmp && mv $@.tmp $@
$(BUILD)/x64-ref-9910.fth: $(X64REF_DIR)/x64ref $(X64REF_SRC)/x64ref.sha256
	$(X64REF_DIR)/x64ref 9910 $(DELL_NOTEPAD) > $@.raw
	@want=$$(awk '$$2 == "9910" { print $$1 }' $(X64REF_SRC)/x64ref.sha256); got=$$(sha256sum < $@.raw | cut -c1-64); \
	if [ "$$want" != "$$got" ]; then echo "x64ref: the 9910 reference's sha256 $$got is not its pin $$want: a finding (private TASK_X64_FIRST_LEAF section 8): stop and report it, do not re-pin"; exit 1; fi
	{ echo 'ONLY FORTH DEFINITIONS HEX'; cat $@.raw; echo 'HEX'; } > $@.tmp && mv $@.tmp $@
$(BUILD)/x64-ref-6420.fth: $(X64REF_DIR)/x64ref $(X64REF_SRC)/x64ref.sha256
	$(X64REF_DIR)/x64ref 6420 $(DELL_NOTEPAD) > $@.raw
	@want=$$(awk '$$2 == "6420" { print $$1 }' $(X64REF_SRC)/x64ref.sha256); got=$$(sha256sum < $@.raw | cut -c1-64); \
	if [ "$$want" != "$$got" ]; then echo "x64ref: the 6420 reference's sha256 $$got is not its pin $$want: a finding (private TASK_X64_FIRST_LEAF section 8): stop and report it, do not re-pin"; exit 1; fi
	{ echo 'ONLY FORTH DEFINITIONS HEX'; cat $@.raw; echo 'HEX'; } > $@.tmp && mv $@.tmp $@
$(BUILD)/xc-dell64.fth: $(PRIVATE_REPO)/tools/xl_calltable.py $(PRIVATE_REPO)/tools/lic_imports/lic_imports.py $(PRIVATE_REPO)/tools/lic_imports/names.txt $(BUILD)/xl-win64-rows.txt | $(BUILD)
	python3 $(PRIVATE_REPO)/tools/xl_calltable.py $(DELL_NOTEPAD) $(PRIVATE_REPO)/tools/lic_imports/names.txt $(BUILD)/xl-win64-rows.txt > $@.tmp && mv $@.tmp $@
# The rows the call-table maker reads (private TASK_X64_FIRST_LEAF 20):
# xl-win64.fth's MAP64 comments and xl-win64-rows.txt's (rows longer than a
# block line, never loaded into the machine), as one file.
$(BUILD)/xl-win64-rows.txt: $(PRIVATE_REPO)/tests/forth/xl-win64.fth $(PRIVATE_REPO)/tests/forth/xl-win64-rows.txt | $(BUILD)
	cat $^ > $@.tmp && mv $@.tmp $@
$(BUILD)/xc-hp64.fth: $(PRIVATE_REPO)/tools/xl_calltable.py $(PRIVATE_REPO)/tools/lic_imports/lic_imports.py $(PRIVATE_REPO)/tools/lic_imports/names.txt $(BUILD)/xl-win64-rows.txt | $(BUILD)
	python3 $(PRIVATE_REPO)/tools/xl_calltable.py $(CORPUS_ROOT)/hp_19045_notepad/notepad.exe $(PRIVATE_REPO)/tools/lic_imports/names.txt $(BUILD)/xl-win64-rows.txt > $@.tmp && mv $@.tmp $@
# The store image's call table (private TASK_X64_FIRST_LEAF 13b): one row per
# import and delay-load slot, by name, from xl-win64.fth's MAP64 lines and
# names.txt, bound to the file's CRC-32.
$(BUILD)/xc-store64.fth: $(BUILD)/x64store.exe $(PRIVATE_REPO)/tools/xl_calltable.py $(PRIVATE_REPO)/tools/lic_imports/lic_imports.py $(PRIVATE_REPO)/tools/lic_imports/names.txt $(BUILD)/xl-win64-rows.txt | $(BUILD)
	python3 $(PRIVATE_REPO)/tools/xl_calltable.py $(BUILD)/x64store.exe $(PRIVATE_REPO)/tools/lic_imports/names.txt $(BUILD)/xl-win64-rows.txt > $@.tmp && mv $@.tmp $@
# 0x14000175C of the HP's notepad (private TASK_X64_FIRST_LEAF 9d), -t prog64
# on the corpus file at build time: build-time only, never committed, never
# run natively anywhere; the machine maps the same file from the volume.
# XL-140023A10 (private TASK_X64_FIRST_LEAF 12c): the HP's 0x140023A10 and its
# call tree, direct calls, -t prog64 on the corpus file: build-time only.
$(BUILD)/x64-a10-prog.fth: $(TRANSLATOR_BIN) | $(BUILD)
	{ echo 'ONLY FORTH DEFINITIONS ALSO XL-BLOCK ALSO XL-BLOCK64'; \
	  $(TRANSLATOR_BIN) $(CORPUS_ROOT)/hp_19045_notepad/notepad.exe $(X64_A10_ARGS) || exit 1; } > $@.tmp && mv $@.tmp $@
$(BUILD)/x64-leaf-prog.fth: $(TRANSLATOR_BIN) | $(BUILD)
	{ echo 'ONLY FORTH DEFINITIONS ALSO XL-BLOCK ALSO XL-BLOCK64'; \
	  $(TRANSLATOR_BIN) $(CORPUS_ROOT)/hp_19045_notepad/notepad.exe $(X64_LEAF_ARGS) || exit 1; } > $@.tmp && mv $@.tmp $@
$(BUILD)/xl-flagforms64.fth: $(TRANSLATOR_BIN) | $(BUILD)
	{ echo 'ONLY FORTH DEFINITIONS ALSO XL-BLOCK ALSO XL-BLOCK64'; echo 'SUITE XL-FLAGS64'; \
	  $(TRANSLATOR_BIN) $(FLAGFORMS64_ARGS); } > $@.tmp && mv $@.tmp $@
$(BUILD)/x64-ref-%.fth: $(X64REF_DIR)/x64ref $(X64REF_SRC)/x64ref.sha256
	$(X64REF_DIR)/x64ref $* > $@.raw
	@want=$$(awk '$$2 == "$*" { print $$1 }' $(X64REF_SRC)/x64ref.sha256); got=$$(sha256sum < $@.raw | cut -c1-64); \
	if [ "$$want" != "$$got" ]; then echo "x64ref: the $* reference's sha256 $$got is not its pin $$want: a finding (private TASK_X64_FIRST_LEAF section 8): stop and report it, do not re-pin"; rm -f $@.raw; exit 1; fi
	{ echo 'ONLY FORTH DEFINITIONS HEX'; \
	  if [ "$*" = arith ]; then echo 'SUITE XL-ARITH64'; fi; \
	  if [ "$*" = mul ]; then echo 'SUITE XL-MUL64'; fi; \
	  if [ "$*" = rexb ]; then echo 'SUITE XL-REXB64'; fi; \
	  if [ "$*" = bit ]; then echo 'SUITE XL-BIT64'; fi; \
	  if [ "$*" = cext ]; then echo 'SUITE XL-CEXT64'; fi; cat $@.raw; echo 'HEX'; } > $@.tmp && rm -f $@.raw && mv $@.tmp $@
$(TEST_X64_IMG): $(COMBINED) tools/make-test-image.py tools/write-block.py tools/letter-hex.awk tests/forth/runner.fth $(X64A_FTH)
	@awk -f tools/letter-hex.awk $(filter $(BUILD)/%,$(X64A_FTH))
	@python3 tools/make-test-image.py $(COMBINED) $@ tests/forth/runner.fth $(X64A_FTH)
	@python3 tools/make-test-image.py --verify $(COMBINED) $@
$(TEST_X64B_IMG): $(COMBINED) tools/make-test-image.py tools/write-block.py tools/letter-hex.awk tests/forth/runner.fth $(X64B_FTH)
	@awk -f tools/letter-hex.awk $(filter $(BUILD)/%,$(X64B_FTH))
	@python3 tools/make-test-image.py $(COMBINED) $@ tests/forth/runner.fth $(X64B_FTH)
	@python3 tools/make-test-image.py --verify $(COMBINED) $@
$(TEST_X64C_IMG): $(COMBINED) tools/make-test-image.py tools/write-block.py tools/letter-hex.awk tests/forth/runner.fth $(X64C_FTH)
	@awk -f tools/letter-hex.awk $(filter $(BUILD)/%,$(X64C_FTH))
	@python3 tools/make-test-image.py $(COMBINED) $@ tests/forth/runner.fth $(X64C_FTH)
	@python3 tools/make-test-image.py --verify $(COMBINED) $@
test-x64: $(call FULL_ONLY,$(TEST_X64_IMG) $(NTFS_READ_IMG) $(OVL_SPILL_IMG))
	@$(RUN_MODE) test-x64 --private tests/forth/x64.fth; $(RUN_MODE_END); \
	PIDF=$(BUILD)/test-x64.d/qemu.pid; $(QEMU_KILL); \
	trap '$(QEMU_KILL)' EXIT INT TERM HUP PIPE; set -e; $(PORTS_FREE) --recipe test-x64 --base $(TEST_PORT_BASE); \
	echo "Running in-machine 64-bit suites..."; \
	timeout --foreground $(T_FORTH) python3 tests/forth_launch.py $(TEST_X64_IMG) $(COMBINED) $(PRIVATE_REPO)/tests/forth/x64-expected.txt $$(($(TEST_PORT_BASE)+138)) 150 --sata $(NTFS_READ_IMG) --sata $(OVL_SPILL_IMG)
# test-x64b reads for 300 s under its own limit (private TASK_X64_FIRST_LEAF 32:
# the simple imports' cases took it from 109 s to 157 s; 43: the atomics' 24
# proof cases, each through the simple harness's whole-image checksum, from
# 166.7 s to 251.3 s).
T_X64B ?= 320
test-x64b: $(call FULL_ONLY,$(TEST_X64B_IMG) $(NTFS_READ_IMG))
	@$(RUN_MODE) test-x64b --private tests/forth/x64.fth; $(RUN_MODE_END); \
	PIDF=$(BUILD)/test-x64b.d/qemu.pid; $(QEMU_KILL); \
	trap '$(QEMU_KILL)' EXIT INT TERM HUP PIPE; set -e; $(PORTS_FREE) --recipe test-x64b --base $(TEST_PORT_BASE); \
	echo "Running in-machine 64-bit suites, second image..."; \
	timeout --foreground $(T_X64B) python3 tests/forth_launch.py $(TEST_X64B_IMG) $(COMBINED) $(PRIVATE_REPO)/tests/forth/x64b-expected.txt $$(($(TEST_PORT_BASE)+139)) 300 --sata $(NTFS_READ_IMG)
# test-x64c (64a): XL-DELL-MCPYS and its own X64-FLOOR.
T_X64C ?= 320
test-x64c: $(call FULL_ONLY,$(TEST_X64C_IMG) $(NTFS_READ_IMG))
	@$(RUN_MODE) test-x64c --private tests/forth/x64.fth; $(RUN_MODE_END); \
	PIDF=$(BUILD)/test-x64c.d/qemu.pid; $(QEMU_KILL); \
	trap '$(QEMU_KILL)' EXIT INT TERM HUP PIPE; set -e; $(PORTS_FREE) --recipe test-x64c --base $(TEST_PORT_BASE); \
	echo "Running in-machine 64-bit suites, third image..."; \
	timeout --foreground $(T_X64C) python3 tests/forth_launch.py $(TEST_X64C_IMG) $(COMBINED) $(PRIVATE_REPO)/tests/forth/x64c-expected.txt $$(($(TEST_PORT_BASE)+141)) 300 --sata $(NTFS_READ_IMG)

# The twin images (private TASK_X64_FIRST_LEAF 65, owner ruling 3 on slice
# 2): test-x64t, test-x64bt and test-x64ct read the files of test-x64, x64b
# and x64c (test-x64t without XL-MEM64's, which test-x64mt reads: 69r), with xl-twin-on.fth after xl-win64.fth, each program file followed
# by its units file (-t units64 for each of its entries), and XL-TWIN64 last.
# From xl-twin-on.fth every outermost run of a program whose entry has a unit
# runs whole and as units from one state and the two are compared. Before the
# last cases file of each of our own images, its sweep: every function
# -t unitmap64 calls complete, as a program and as units, registered and then
# run at END-SUITE from rcx rdx r8 r9 all 0 (XL-SMAX 1000h). test-x64bt also times
# 140022220's program whole and as units (xl-twin-22220.fth). Expected: each
# regular image's RESULT lines plus XL-TWIN64's. Both kinds of file pass
# through tools/x64_twin_shrink.py: a block word whose body is the same text
# as one already defined is left out and its references name that one (the
# larger suites cannot hold both copies).
X64_DELL_PROGS = $(BUILD)/x64-27314-prog.fth $(BUILD)/x64-sdell-prog.fth $(BUILD)/x64-mcpys-prog.fth
$(BUILD)/x64-%-tun.fth: $(BUILD)/x64-%-prog.fth $(TRANSLATOR_BIN) tools/x64_twin_shrink.py
	@img=$$(grep -o -m1 'from [A-Za-z0-9_]*\.exe' $< | cut -c6-); \
	case $$img in notepad.exe) img=$(if $(filter $(X64_DELL_PROGS),$<),$(DELL_NOTEPAD),$(HP_NOTEPAD));; \
	  *) img=$(BUILD)/$$img;; esac; \
	fs=$$(sed -n 's/^: X64-\([0-9A-F]*\) .*/0x\1/p' $< | paste -sd,); \
	{ echo 'ONLY FORTH DEFINITIONS ALSO XL-BLOCK ALSO XL-BLOCK64'; \
	  $(TRANSLATOR_BIN) $$img -t units64 -f $$fs || exit 1; } > $@.raw && \
	python3 tools/x64_twin_shrink.py $(if $(filter %-22220-tun.fth,$@),,--no-entry) $@.tmp $@.raw $< && rm -f $@.raw && mv $@.tmp $@
$(BUILD)/x64-sw-%.fth: $(BUILD)/x64%.exe $(TRANSLATOR_BIN) tools/x64_twin_shrink.py
	@fs=$$($(TRANSLATOR_BIN) $< -t unitmap64 | sed -n 's/^\([0-9A-F]*\) complete$$/\1/p'); \
	{ echo 'ONLY FORTH DEFINITIONS ALSO XL-BLOCK ALSO XL-BLOCK64'; \
	  for a in $$fs; do $(TRANSLATOR_BIN) $< -t prog64 -f 0x$$a || exit 1; done; \
	  $(TRANSLATOR_BIN) $< -t units64 -f $$(echo $$fs | sed 's/\([0-9A-F][0-9A-F]*\)/0x\1/g; s/ /,/g') || exit 1; \
	  echo 'HEX : XQ-SW1 ( -- )'; for a in $$fs; do echo "  XQT-$${a#1} XQN-$${a#1} XQREG"; done; \
	  for a in $$fs; do echo "  $${a#1} XQT-$${a#1} XQN-$${a#1} XQ-SWR"; done; echo ';'; \
	  echo "' XQ-SW1 XQ-SWX !"; } > $@.raw && \
	python3 tools/x64_twin_shrink.py --sweep $@.tmp $@.raw && rm -f $@.raw && mv $@.tmp $@
X64T_BEFORE = xl-mem64-cases.fth:store xl-heap64b-cases.fth:heap xl-atom64-cases.fth:atom \
  xl-probe64-cases.fth:stklim xl-sse64-cases.fth:sse xl-div64-cases.fth:divsh \
  xl-fence64-cases.fth:fence xl-ssemv64-cases.fth:ssemv xl-retps64-cases.fth:retps \
  xl-reps64-cases.fth:reps xl-repsf64-cases.fth:repsf xl-xmmsave64-cases.fth:xmmsave \
  xl-jcca64-cases.fth:jcca xl-xmmimp64-cases.fth:xmmimp xl-xjunk64-cases.fth:xjunk \
  xl-vroom64-cases.fth:vroom xl-units64-cases.fth:units xl-gdisp64-end.fth:gdisp xl-fjoin64-end.fth:fjoin xl-teb64-end.fth:teb \
  xl-cpuid64-cases.fth:cpuid \
  xl-22220-cases.fth:$(PRIVATE_REPO)/tests/forth/xl-twin-22220.fth
# xl-cpguard64.fth ends test-x64b by an abort, so XL-TWIN64 is read before it there.
X64_TWINON = $(PRIVATE_REPO)/tests/forth/xl-twin-on.fth $(PRIVATE_REPO)/tests/forth/xl-twcmp64.fth
X64_TWIN = $(foreach f,$(1),$(if $(filter %/xl-cpguard64.fth,$(f)),$(PRIVATE_REPO)/tests/forth/xl-twin64.fth) $(foreach p,$(filter $(notdir $(f)):%,$(X64T_BEFORE)),$(if $(findstring /,$(p)),$(patsubst $(notdir $(f)):%,%,$(p)),$(BUILD)/x64-sw-$(patsubst $(notdir $(f)):%,%,$(p)).fth)) $(f) $(if $(filter %-prog.fth,$(f)),$(f:-prog.fth=-tun.fth)) $(if $(filter %/xl-win64.fth,$(f)),$(X64_TWINON))) $(if $(filter %/xl-cpguard64.fth,$(1)),,$(PRIVATE_REPO)/tests/forth/xl-twin64.fth)
X64_TWINALL = $(foreach f,$(1),$(f) $(if $(filter %/xl-twcmp64.fth,$(f)),$(PRIVATE_REPO)/tests/forth/xl-twin-all.fth))
X64T_FTH = $(call X64_TWINALL,$(call X64_TWIN,$(filter-out $(X64_OVL_FTH),$(X64A_HEAD) $(X64A_TAIL))))
X64MT_FTH = $(call X64_TWINALL,$(call X64_TWIN,$(X64M_FTH)))
X64BT_FTH = $(call X64_TWIN,$(X64B_FTH))
X64CT_FTH = $(call X64_TWIN,$(X64C_FTH))
TEST_X64T_IMG = $(BUILD)/test-x64t.img
TEST_X64BT_IMG = $(BUILD)/test-x64bt.img
TEST_X64CT_IMG = $(BUILD)/test-x64ct.img
TEST_X64MT_IMG = $(BUILD)/test-x64mt.img
# The abort run (private TASK_X64_FIRST_LEAF 69r, owner rulings N1d, O1):
# test-x64mt's second boot, a small image of its own. Its first typed line
# reads teb's image, xl-teb64.fth (the thread record page on) and the planted
# suite (XL-TEBPLANT64), which ends in a real abort; its second reads XL-TEBABORT64, the one
# RESULT matched: the marker says the abort hook ran, and a read in the page
# is fault 1 again. build/test-x64ab.start is make-test-image.py --start-at's.
X64AB_FTH = $(PRIVATE_REPO)/tests/forth/x64.fth $(PRIVATE_REPO)/tests/forth/xl-block64.fth $(PRIVATE_REPO)/tests/forth/xl-win64.fth $(PRIVATE_REPO)/tests/forth/xl-tebab-m.fth $(BUILD)/x64-ab-tebimg.fth $(PRIVATE_REPO)/tests/forth/xl-teb64.fth $(PRIVATE_REPO)/tests/forth/xl-tebab-a.fth $(PRIVATE_REPO)/tests/forth/xl-tebab-b.fth
TEST_X64AB_IMG = $(BUILD)/test-x64ab.img
$(TEST_X64T_IMG): $(COMBINED) tools/make-test-image.py tools/write-block.py tools/letter-hex.awk tests/forth/runner.fth $(X64T_FTH)
	@awk -f tools/letter-hex.awk $(filter $(BUILD)/%,$(X64T_FTH))
	@python3 tools/make-test-image.py $(COMBINED) $@ tests/forth/runner.fth $(X64T_FTH)
	@python3 tools/make-test-image.py --verify $(COMBINED) $@
$(TEST_X64BT_IMG): $(COMBINED) tools/make-test-image.py tools/write-block.py tools/letter-hex.awk tests/forth/runner.fth $(X64BT_FTH)
	@awk -f tools/letter-hex.awk $(filter $(BUILD)/%,$(X64BT_FTH))
	@python3 tools/make-test-image.py $(COMBINED) $@ tests/forth/runner.fth $(X64BT_FTH)
	@python3 tools/make-test-image.py --verify $(COMBINED) $@
$(TEST_X64CT_IMG): $(COMBINED) tools/make-test-image.py tools/write-block.py tools/letter-hex.awk tests/forth/runner.fth $(X64CT_FTH)
	@awk -f tools/letter-hex.awk $(filter $(BUILD)/%,$(X64CT_FTH))
	@python3 tools/make-test-image.py $(COMBINED) $@ tests/forth/runner.fth $(X64CT_FTH)
	@python3 tools/make-test-image.py --verify $(COMBINED) $@
# The planted suite's own name (owner ruling P1): teb's image file with its
# SUITE line renamed, so the first line's "RESULT XL-TEBPLANT64 ABORT" is
# never read as XL-TEB64's. Exactly one line must change, else the build stops.
$(BUILD)/x64-ab-tebimg.fth: $(BUILD)/x64-ref-tebimg.fth
	@[ "$$(grep -c '^SUITE XL-TEB64$$' $<)" = 1 ] || { echo "x64-ab-tebimg: $< does not hold exactly one line SUITE XL-TEB64"; exit 1; }
	@sed 's/^SUITE XL-TEB64$$/SUITE XL-TEBPLANT64/' $< > $@.tmp && mv $@.tmp $@
$(TEST_X64AB_IMG): $(COMBINED) tools/make-test-image.py tools/write-block.py tools/letter-hex.awk tests/forth/runner.fth $(X64AB_FTH)
	@awk -f tools/letter-hex.awk $(filter $(BUILD)/%,$(X64AB_FTH))
	@python3 tools/make-test-image.py $(COMBINED) $@ tests/forth/runner.fth $(X64AB_FTH)
	@python3 tools/make-test-image.py --verify $(COMBINED) $@
$(BUILD)/test-x64ab.start: $(TEST_X64AB_IMG) tools/make-test-image.py
	@python3 tools/make-test-image.py --start-at '\ xl-tebab-b.fth ' $(COMBINED) $(TEST_X64AB_IMG) $@
$(TEST_X64MT_IMG): $(COMBINED) tools/make-test-image.py tools/write-block.py tools/letter-hex.awk tests/forth/runner.fth $(X64MT_FTH)
	@awk -f tools/letter-hex.awk $(filter $(BUILD)/%,$(X64MT_FTH))
	@python3 tools/make-test-image.py $(COMBINED) $@ tests/forth/runner.fth $(X64MT_FTH)
	@python3 tools/make-test-image.py --verify $(COMBINED) $@
$(BUILD)/x64%-twin-expected.txt: $(PRIVATE_REPO)/tests/forth/x64%-expected.txt Makefile
	{ cat $<; echo 'XL-TWCMP64 PASS 10'; echo 'XL-TWIN64 PASS 2'; } > $@.tmp && mv $@.tmp $@
$(BUILD)/x64-twin-expected.txt: $(PRIVATE_REPO)/tests/forth/x64-expected.txt Makefile
	{ grep -v '^XL-OVL64 \|^XL-MEM64 ' $<; echo 'XL-TWCMP64 PASS 10'; echo 'XL-TWIN64 PASS 2'; } > $@.tmp && mv $@.tmp $@
T_X64T ?= 400
test-x64t: $(call FULL_ONLY,$(TEST_X64T_IMG) $(NTFS_READ_IMG) $(BUILD)/x64-twin-expected.txt)
	@$(RUN_MODE) test-x64t --private tests/forth/x64.fth; $(RUN_MODE_END); \
	PIDF=$(BUILD)/test-x64t.d/qemu.pid; $(QEMU_KILL); \
	trap '$(QEMU_KILL)' EXIT INT TERM HUP PIPE; set -e; $(PORTS_FREE) --recipe test-x64t --base $(TEST_PORT_BASE); \
	echo "Running in-machine 64-bit suites, twin of the first image..."; \
	timeout --foreground $(T_X64T) python3 tests/forth_launch.py $(TEST_X64T_IMG) $(COMBINED) $(BUILD)/x64-twin-expected.txt $$(($(TEST_PORT_BASE)+140)) 380 --sata $(NTFS_READ_IMG)
T_X64BT ?= 640
test-x64bt: $(call FULL_ONLY,$(TEST_X64BT_IMG) $(NTFS_READ_IMG) $(BUILD)/x64b-twin-expected.txt)
	@$(RUN_MODE) test-x64bt --private tests/forth/x64.fth; $(RUN_MODE_END); \
	PIDF=$(BUILD)/test-x64bt.d/qemu.pid; $(QEMU_KILL); \
	trap '$(QEMU_KILL)' EXIT INT TERM HUP PIPE; set -e; $(PORTS_FREE) --recipe test-x64bt --base $(TEST_PORT_BASE); \
	echo "Running in-machine 64-bit suites, twin of the second image..."; \
	timeout --foreground $(T_X64BT) python3 tests/forth_launch.py $(TEST_X64BT_IMG) $(COMBINED) $(BUILD)/x64b-twin-expected.txt $$(($(TEST_PORT_BASE)+142)) 620 --sata $(NTFS_READ_IMG)
T_X64CT ?= 640
test-x64ct: $(call FULL_ONLY,$(TEST_X64CT_IMG) $(NTFS_READ_IMG) $(BUILD)/x64c-twin-expected.txt)
	@$(RUN_MODE) test-x64ct --private tests/forth/x64.fth; $(RUN_MODE_END); \
	PIDF=$(BUILD)/test-x64ct.d/qemu.pid; $(QEMU_KILL); \
	trap '$(QEMU_KILL)' EXIT INT TERM HUP PIPE; set -e; $(PORTS_FREE) --recipe test-x64ct --base $(TEST_PORT_BASE); \
	echo "Running in-machine 64-bit suites, twin of the third image..."; \
	timeout --foreground $(T_X64CT) python3 tests/forth_launch.py $(TEST_X64CT_IMG) $(COMBINED) $(BUILD)/x64c-twin-expected.txt $$(($(TEST_PORT_BASE)+143)) 620 --sata $(NTFS_READ_IMG)
# test-x64mt (69r): XL-MEM64 and store's sweep, out of test-x64t.
# Then the abort run on its own small image (N1d, O1; X64AB_FTH above).
T_X64MT ?= 120
test-x64mt: $(call FULL_ONLY,$(TEST_X64MT_IMG) $(NTFS_READ_IMG) $(BUILD)/x64m-twin-expected.txt $(BUILD)/test-x64ab.start)
	@$(RUN_MODE) test-x64mt --private tests/forth/x64.fth; $(RUN_MODE_END); \
	PIDF=$(BUILD)/test-x64mt.d/qemu.pid; $(QEMU_KILL); \
	trap '$(QEMU_KILL)' EXIT INT TERM HUP PIPE; set -e; $(PORTS_FREE) --recipe test-x64mt --base $(TEST_PORT_BASE); \
	echo "Running in-machine 64-bit suites, XL-MEM64's own twin image..."; \
	timeout --foreground $(T_X64MT) python3 tests/forth_launch.py $(TEST_X64MT_IMG) $(COMBINED) $(BUILD)/x64m-twin-expected.txt $$(($(TEST_PORT_BASE)+145)) 100 --sata $(NTFS_READ_IMG); \
	echo "Running the abort run: a real abort with the thread record page on, then XL-TEBABORT64..."; \
	PIDF=$(BUILD)/test-x64ab.d/qemu.pid; $(QEMU_KILL); \
	timeout --foreground 60 python3 tests/forth_launch.py $(TEST_X64AB_IMG) $(COMBINED) $(PRIVATE_REPO)/tests/forth/x64ab-expected.txt $$(($(TEST_PORT_BASE)+145)) 40 --start $(BUILD)/test-x64ab.start --sata $(NTFS_READ_IMG)

# test-x64h (private TASK_X64_FIRST_LEAF 69d; owner rulings C5-C7, R1-R11,
# R7a): the imports on the success path of the HP's HOSTNAME.EXE, an image of
# its own. SHA256, RTC and MACHINE (forth/dict) are read in here only, so
# their suites are this image's (tests/forth/sha256.fth, rtc.fth, machine.fth).
# xl-host64.fth holds the models, outside the suites. Each of the three
# suites is opened by a file that stages the program's bytes and maps them
# (X64H_STAGE: the file as cells, low byte first, the zero cells left out),
# then reads _initterm's row (xl-iterm64.fth) and the call table. The HP
# copy's table carries its per-program rows as a grant list with the file's
# sha256 and size (xl_calltable.py's fourth argument); the machine grants
# them only to a staged file of that sha256 and size. XL-HOSTX64 stages
# build/hostx.exe, the HP's copy with byte 78 changed (the T of its DOS
# text, to U): the HP copy's table does not bind, its own table (the shared
# rows alone) does, and the grant is refused. XL-ORD64 (69e) stages our own
# library image based at 180000000. xl-teb64.fth (69e, owner ruling V3) is
# read outside the suites: in this image alone the thread record page is on
# for good (XL-TEB!, said by xl-host64.fth); XL-TEBON64 checks it after the
# other suites have ended. The launcher's --raw (69e, owner ruling V7)
# compares the serial line's bytes between the whole run's two marker lines
# with the nine bytes of hostrun64-out.bin. The corpus file is listed as a
# prerequisite below, with the other corpus files, once CORPUS_ROOT is known.
X64_HOST_PROGS = 140001E84 140001478
# 69e (owner rulings V1, V2): the whole program, from its entry, the last
# suite, XL-HOSTRUN64. Its units file turns the overlay on (the whole does
# not fit the dictionary), then holds -t units64 of the entry (140001C10) and
# the three functions reached only by pointer, through _initterm's tables and
# the unhandled-exception filter's slot.
X64_HOST_UNITS = 0x140001C10,0x140001910,0x140001CB0,0x1400019F0
X64H_FTH = $(PRIVATE_REPO)/tests/forth/x64.fth $(PRIVATE_REPO)/tests/forth/xl-block64.fth $(PRIVATE_REPO)/tests/forth/xl-win64.fth tests/forth/sha256.fth tests/forth/rtc.fth tests/forth/machine.fth $(PRIVATE_REPO)/tests/forth/xl-teb64.fth $(PRIVATE_REPO)/tests/forth/xl-host64.fth \
	$(BUILD)/x64-hostimg.fth $(PRIVATE_REPO)/tests/forth/xl-iterm64.fth $(BUILD)/xc-host64.fth $(PRIVATE_REPO)/tests/forth/xl-host64-check.fth $(PRIVATE_REPO)/tests/forth/xl-host64-cases.fth \
	$(BUILD)/x64-hostfnimg.fth $(PRIVATE_REPO)/tests/forth/xl-iterm64.fth $(BUILD)/xc-host64.fth $(PRIVATE_REPO)/tests/forth/xl-host64-check.fth $(BUILD)/x64-host-prog.fth $(PRIVATE_REPO)/tests/forth/xl-hostfn64-cases.fth \
	$(BUILD)/x64-hostximg.fth $(PRIVATE_REPO)/tests/forth/xl-iterm64.fth $(BUILD)/xc-host64.fth $(PRIVATE_REPO)/tests/forth/xl-hostx64-mid.fth $(BUILD)/xc-hostx64.fth $(PRIVATE_REPO)/tests/forth/xl-hostx64-cases.fth \
	$(BUILD)/x64-ordimg.fth $(BUILD)/xc-dll180.fth $(PRIVATE_REPO)/tests/forth/xl-ord64-cases.fth \
	$(PRIVATE_REPO)/tests/forth/xl-tebon64-cases.fth \
	$(BUILD)/x64-hostrunimg.fth $(PRIVATE_REPO)/tests/forth/xl-iterm64.fth $(BUILD)/xc-host64.fth $(PRIVATE_REPO)/tests/forth/xl-host64-check.fth $(PRIVATE_REPO)/tests/forth/xl-ovl64.fth $(BUILD)/x64-host-units.fth $(PRIVATE_REPO)/tests/forth/xl-hostrun64-cases.fth \
	$(BUILD)/x64-hostrefimg.fth $(BUILD)/x64-hostref.fth $(PRIVATE_REPO)/tests/forth/xl-iterm64.fth $(BUILD)/xc-host64.fth $(PRIVATE_REPO)/tests/forth/xl-host64-check.fth $(PRIVATE_REPO)/tests/forth/xl-ovl64.fth $(BUILD)/x64-host-units.fth $(PRIVATE_REPO)/tests/forth/xl-hostref64-cases.fth
TEST_X64H_IMG = $(BUILD)/test-x64h.img
# $(call X64H_STAGE,FILE,SUITE): the suite's first file.
define X64H_STAGE
{ echo 'ONLY FORTH DEFINITIONS ALSO XL-BLOCK ALSO XL-BLOCK64 HEX'; echo 'SUITE $(2)'; \
  echo 'XL-CLAIM DROP XL-OK64 VARIABLE FS-MAP'; echo ': SI ( v off -- ) XL-STAGE + ! ;'; \
  n=$$(printf '%X' $$(stat -c %s $(1))); echo "XL-STAGE 0$$n ERASE"; \
  od -An -v -tx4 -w4 $(1) | awk '$$1 != "00000000" { t = "0" toupper($$1) " 0" sprintf("%X", (NR - 1) * 4) " SI"; \
    if (l == "") l = t; else if (length(l) + length(t) + 1 > 63) { print l; l = t } else l = l " " t } END { if (l != "") print l }'; \
  echo "0$$n XL-FSZ ! XL-MAP64 FS-MAP !"; echo 'HEX'; } > $@.tmp && mv $@.tmp $@
endef
$(BUILD)/hostx.exe: | $(BUILD)
	@[ "$$(od -An -tx1 -j78 -N1 $(CORPUS_ROOT)/hp_19045_hostname/HOSTNAME.EXE | tr -d ' ')" = 54 ] || { echo "hostx: byte 78 of $(CORPUS_ROOT)/hp_19045_hostname/HOSTNAME.EXE is not 54h (the T of its DOS text)"; exit 1; }
	cp $(CORPUS_ROOT)/hp_19045_hostname/HOSTNAME.EXE $@.tmp && printf 'U' | dd of=$@.tmp bs=1 seek=78 conv=notrunc status=none && mv $@.tmp $@
$(BUILD)/x64-hostimg.fth: Makefile | $(BUILD)
	$(call X64H_STAGE,$(CORPUS_ROOT)/hp_19045_hostname/HOSTNAME.EXE,XL-HOST64)
$(BUILD)/x64-hostfnimg.fth: Makefile | $(BUILD)
	$(call X64H_STAGE,$(CORPUS_ROOT)/hp_19045_hostname/HOSTNAME.EXE,XL-HOSTFN64)
$(BUILD)/x64-hostrunimg.fth: Makefile | $(BUILD)
	$(call X64H_STAGE,$(CORPUS_ROOT)/hp_19045_hostname/HOSTNAME.EXE,XL-HOSTRUN64)
$(BUILD)/x64-hostrefimg.fth: Makefile | $(BUILD)
	$(call X64H_STAGE,$(CORPUS_ROOT)/hp_19045_hostname/HOSTNAME.EXE,XL-HOSTREF64)
# The seventh suite's reference bytes (private 69f): HREF, their count HREF-N.
$(BUILD)/x64-hostref.fth: $(PRIVATE_REPO)/tests/forth/hostname-ref.txt Makefile | $(BUILD)
	@{ echo 'HEX CREATE HREF'; od -An -v -tx1 -w8 $< | awk '{ l = ""; for (i = 1; i <= NF; i++) l = l "0" toupper($$i) " C, "; print l }'; \
	  printf '0%X CONSTANT HREF-N\n' $$(stat -c %s $<); } > $@.tmp && mv $@.tmp $@
$(BUILD)/x64-host-units.fth: $(TRANSLATOR_BIN)
	{ echo 'ONLY FORTH DEFINITIONS ALSO XL-BLOCK ALSO XL-BLOCK64 HEX'; echo 'RAM-USABLE OV-ON'; \
	  $(TRANSLATOR_BIN) $(CORPUS_ROOT)/hp_19045_hostname/HOSTNAME.EXE -t units64 -f $(X64_HOST_UNITS) || exit 1; } > $@.tmp && mv $@.tmp $@
$(BUILD)/x64-hostximg.fth: $(BUILD)/hostx.exe Makefile
	$(call X64H_STAGE,$<,XL-HOSTX64)
# 69e, T2 (owner ruling V6a): XL-ORD64's image, our own, a library based at
# 180000000 with one import by name and one by ordinal; its call table, the
# shared rows alone.
$(BUILD)/x64dll180.exe: $(PRIVATE_REPO)/tools/translator/tests/dll180.asm | $(BUILD)
	$(NASM) -f bin -o $@ $<
$(BUILD)/x64-ordimg.fth: $(BUILD)/x64dll180.exe Makefile
	$(call X64H_STAGE,$<,XL-ORD64)
$(BUILD)/xc-dll180.fth: $(BUILD)/x64dll180.exe $(PRIVATE_REPO)/tools/xl_calltable.py $(PRIVATE_REPO)/tools/lic_imports/lic_imports.py $(PRIVATE_REPO)/tools/lic_imports/names.txt $(BUILD)/xl-win64-rows.txt | $(BUILD)
	python3 $(PRIVATE_REPO)/tools/xl_calltable.py $(BUILD)/x64dll180.exe $(PRIVATE_REPO)/tools/lic_imports/names.txt $(BUILD)/xl-win64-rows.txt > $@.tmp && mv $@.tmp $@
$(BUILD)/xc-host64.fth: $(PRIVATE_REPO)/tools/xl_calltable.py $(PRIVATE_REPO)/tools/lic_imports/lic_imports.py $(PRIVATE_REPO)/tools/lic_imports/names.txt $(BUILD)/xl-win64-rows.txt $(PRIVATE_REPO)/tests/forth/xl-host64-rows.txt | $(BUILD)
	python3 $(PRIVATE_REPO)/tools/xl_calltable.py $(CORPUS_ROOT)/hp_19045_hostname/HOSTNAME.EXE $(PRIVATE_REPO)/tools/lic_imports/names.txt $(BUILD)/xl-win64-rows.txt $(PRIVATE_REPO)/tests/forth/xl-host64-rows.txt > $@.tmp && mv $@.tmp $@
$(BUILD)/xc-hostx64.fth: $(BUILD)/hostx.exe $(PRIVATE_REPO)/tools/xl_calltable.py $(PRIVATE_REPO)/tools/lic_imports/lic_imports.py $(PRIVATE_REPO)/tools/lic_imports/names.txt $(BUILD)/xl-win64-rows.txt | $(BUILD)
	python3 $(PRIVATE_REPO)/tools/xl_calltable.py $(BUILD)/hostx.exe $(PRIVATE_REPO)/tools/lic_imports/names.txt $(BUILD)/xl-win64-rows.txt > $@.tmp && mv $@.tmp $@
$(BUILD)/x64-host-prog.fth: $(TRANSLATOR_BIN)
	{ echo 'ONLY FORTH DEFINITIONS ALSO XL-BLOCK ALSO XL-BLOCK64'; \
	  for a in $(X64_HOST_PROGS); do \
	    $(TRANSLATOR_BIN) $(CORPUS_ROOT)/hp_19045_hostname/HOSTNAME.EXE -t prog64 -f 0x$$a || exit 1; \
	    echo "XQT-$${a#1} XQN-$${a#1} XQREG"; done; } > $@.tmp && mv $@.tmp $@
$(TEST_X64H_IMG): $(COMBINED) tools/make-test-image.py tools/write-block.py tools/letter-hex.awk tests/forth/runner.fth $(X64H_FTH)
	@awk -f tools/letter-hex.awk $(filter $(BUILD)/%,$(X64H_FTH))
	@python3 tools/make-test-image.py --card $(COMBINED) $@ tests/forth/runner.fth $(X64H_FTH)
	@python3 tools/make-test-image.py --verify $(COMBINED) $@
# 69e: the whole run's three runs take the image from about 13 s to about
# 21 s; the limits keep their ratio to the run (40 and 60 s before).
T_X64H ?= 90
test-x64h: $(call FULL_ONLY,$(TEST_X64H_IMG) $(NTFS_READ_IMG))
	@$(RUN_MODE) test-x64h --private tests/forth/x64.fth; $(RUN_MODE_END); \
	PIDF=$(BUILD)/test-x64h.d/qemu.pid; $(QEMU_KILL); \
	trap '$(QEMU_KILL)' EXIT INT TERM HUP PIPE; set -e; $(PORTS_FREE) --recipe test-x64h --base $(TEST_PORT_BASE); \
	echo "Running in-machine 64-bit suites, HOSTNAME.EXE's imports..."; \
	timeout --foreground $(T_X64H) python3 tests/forth_launch.py $(TEST_X64H_IMG) $(COMBINED) $(PRIVATE_REPO)/tests/forth/x64h-expected.txt $$(($(TEST_PORT_BASE)+146)) 70 --sata $(NTFS_READ_IMG) --raw PROGRAM-OUT-BEGIN PROGRAM-OUT-END $(PRIVATE_REPO)/tests/forth/hostrun64-out.bin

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
	@python3 tests/test_make_wiring.py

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
	@python3 tools/check_kill_traps.py Makefile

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
LEAF_ARGS = -t leaf -f 0x407c67
PROG_ARGS = -t prog -f 0x401d33
PROG2_ARGS = -t prog -f 0x401d14
PROG3_ARGS = -t prog -f 0x401648
PROG4_ARGS = -t prog -f 0x40429c
X64_6F0_ARGS = -t prog64 -f 0x1400206F0
X64_22A8_ARGS = -t prog64 -f 0x1400022A8
X64_25090_ARGS = -t prog64 -f 0x140025090
X64_27314_ARGS = -t prog64 -f 0x140027314
X64_A10_ARGS = -t prog64 -f 0x140023A10
X64_LEAF_ARGS = -t prog64 -f 0x14000175C
FLAGFORMS64_ARGS = -t flagforms -f 8
# 18c: one cut splits store.asm's slots between XL-FSTORE64 (at or above)
# and XL-FSTORE64B (below), the programs here and the x64ref lines by
# tools/store-cut.awk; one cut splits each width's flag formulas by kind.
X64_STORE_CUT = 31
FLAG_KIND_CUT = 6
X64_STORE_ALL = $(filter-out 61 64,$(shell seq 0 74))
X64_STORE_LOW = $(shell seq 0 $$(($(X64_STORE_CUT) - 1)))
X64_STORE_SLOTS = $(filter-out $(X64_STORE_LOW),$(X64_STORE_ALL))
X64_STORE0_SLOTS = $(filter $(X64_STORE_LOW),$(X64_STORE_ALL))
X64_STORE2_SLOTS = 75 76 77 78 79
X64_HEAP_SLOTS = $(shell seq 0 9)
X64_HEAP2_SLOTS = $(shell seq 10 20)
STAMPS = $(BUILD)/stamps
$(if $(wildcard $(STAMPS)/.),,$(shell mkdir -p $(STAMPS)))
# $(call stamp,name,value): the stamp's path, its file rewritten only when
# value differs from what it holds (equal when each contains the other).
# What it holds is stripped like value: make 4.3's $(file <) keeps the
# file's trailing newline in some parses, depending on string lengths,
# and the stamp was then rewritten unchanged (private TASK_X64_FIRST_LEAF
# 20i, the wiring gate's open failure).
stamp = $(eval STAMP_OLD := $$(strip $$(file <$(STAMPS)/$(1).stamp)))$(if $(and $(findstring x$(strip $(2))x,x$(STAMP_OLD)x),$(findstring x$(STAMP_OLD)x,x$(strip $(2))x)),,$(file >$(STAMPS)/$(1).stamp,$(strip $(2))))$(STAMPS)/$(1).stamp
$(LEAF_FTH): $(call stamp,leaf-407c67.fth,$(LEAF_ARGS))
$(PROG_FTH): $(call stamp,prog-401d33.fth,$(PROG_ARGS))
$(PROG2_FTH): $(call stamp,prog-401d14.fth,$(PROG2_ARGS))
$(PROG3_FTH): $(call stamp,prog-401648.fth,$(PROG3_ARGS))
$(PROG4_FTH): $(call stamp,prog-40429c.fth,$(PROG4_ARGS))
$(BUILD)/x64-6f0-prog.fth: $(call stamp,x64-6f0-prog.fth,$(X64_6F0_ARGS))
$(BUILD)/x64-22a8-prog.fth: $(call stamp,x64-22a8-prog.fth,$(X64_22A8_ARGS))
$(BUILD)/x64-25090-prog.fth: $(call stamp,x64-25090-prog.fth,$(X64_25090_ARGS))
$(BUILD)/x64-27314-prog.fth: $(call stamp,x64-27314-prog.fth,$(X64_27314_ARGS))
$(BUILD)/x64-shp-prog.fth: $(call stamp,x64-shp-prog.fth,$(X64_SHP_PROGS))
$(BUILD)/x64-sdell-prog.fth: $(call stamp,x64-sdell-prog.fth,$(X64_SDELL_PROGS))
$(BUILD)/x64-a10-prog.fth: $(call stamp,x64-a10-prog.fth,$(X64_A10_ARGS))
$(BUILD)/x64-leaf-prog.fth: $(call stamp,x64-leaf-prog.fth,$(X64_LEAF_ARGS))
$(BUILD)/x64-22220-prog.fth: $(call stamp,x64-22220-prog.fth,$(X64_22220_PROGS))
$(BUILD)/x64-hfree-prog.fth: $(call stamp,x64-hfree-prog.fth,$(X64_HFREE_PROGS))
$(BUILD)/x64-mcpys-prog.fth: $(call stamp,x64-mcpys-prog.fth,$(X64_MCPYS_PROGS))
$(BUILD)/x64-store-prog.fth: $(call stamp,x64-store-prog.fth,$(X64_STORE_SLOTS))
$(BUILD)/x64-store2-prog.fth: $(call stamp,x64-store2-prog.fth,$(X64_STORE2_SLOTS))
$(BUILD)/x64-store0-prog.fth: $(call stamp,x64-store0-prog.fth,$(X64_STORE0_SLOTS))
$(BUILD)/x64-heap-prog.fth: $(call stamp,x64-heap-prog.fth,$(X64_HEAP_SLOTS))
$(BUILD)/x64-heap2-prog.fth: $(call stamp,x64-heap2-prog.fth,$(X64_HEAP2_SLOTS))
$(BUILD)/x64-atom-prog.fth: $(call stamp,x64-atom-prog.fth,$(X64_ATOM_SLOTS))
$(BUILD)/x64-stklim-prog.fth: $(call stamp,x64-stklim-prog.fth,$(X64_STKLIM_PROGS))
$(BUILD)/x64-sse-prog.fth: $(call stamp,x64-sse-prog.fth,$(X64_SSE_PROGS))
$(BUILD)/x64-divsh-prog.fth: $(call stamp,x64-divsh-prog.fth,$(X64_DIVSH_PROGS))
$(BUILD)/x64-fence-prog.fth: $(call stamp,x64-fence-prog.fth,$(X64_FENCE_PROGS))
$(BUILD)/x64-ssemv-prog.fth: $(call stamp,x64-ssemv-prog.fth,$(X64_SSEMV_PROGS))
$(BUILD)/x64-retps-prog.fth: $(call stamp,x64-retps-prog.fth,$(X64_RETPS_PROGS))
$(BUILD)/x64-reps-prog.fth: $(call stamp,x64-reps-prog.fth,$(X64_REPS_PROGS))
$(BUILD)/x64-repsf-prog.fth: $(call stamp,x64-repsf-prog.fth,$(X64_REPSF_PROGS))
$(BUILD)/x64-cpuid-prog.fth: $(call stamp,x64-cpuid-prog.fth,$(X64_CPUID_PROGS))
$(BUILD)/x64-gdisp-prog.fth: $(call stamp,x64-gdisp-prog.fth,$(X64_GDISP_SLOTS))
$(BUILD)/x64-fjoin-prog.fth: $(call stamp,x64-fjoin-prog.fth,$(X64_FJOIN_SLOTS) $(X64_FJOIN_REFUSED))
$(BUILD)/x64-teb-prog.fth: $(call stamp,x64-teb-prog.fth,$(X64_TEB_PROGS))
$(BUILD)/x64-host-prog.fth: $(call stamp,x64-host-prog.fth,$(X64_HOST_PROGS))
$(BUILD)/x64-host-units.fth: $(call stamp,x64-host-units.fth,$(X64_HOST_UNITS))
$(BUILD)/x64-xmmsave-prog.fth: $(call stamp,x64-xmmsave-prog.fth,$(X64_XMMSAVE_PROGS))
$(BUILD)/x64-jcca-prog.fth: $(call stamp,x64-jcca-prog.fth,$(X64_JCCA_PROGS))
$(BUILD)/x64-xmmimp-prog.fth: $(call stamp,x64-xmmimp-prog.fth,$(X64_XMMIMP_PROGS))
$(BUILD)/x64-xjunk-prog.fth: $(call stamp,x64-xjunk-prog.fth,$(X64_XJUNK_PROGS))
$(BUILD)/x64-vroom-prog.fth: $(call stamp,x64-vroom-prog.fth,$(X64_VROOM_PROGS))
$(BUILD)/x64-units-prog.fth: $(call stamp,x64-units-prog.fth,$(X64_UNITS_PROGS))
$(BUILD)/x64-units-units.fth: $(call stamp,x64-units-units.fth,$(X64_UNITS_UNITS))
$(BUILD)/x64-ovl-units-u.fth: $(call stamp,x64-ovl-units-u.fth,$(X64_OVL_U_units))
$(BUILD)/x64-ovl-vroom-u.fth: $(call stamp,x64-ovl-vroom-u.fth,$(X64_OVL_U_vroom))
$(BUILD)/x64-ovl-ovl-u.fth: $(call stamp,x64-ovl-ovl-u.fth,$(X64_OVL_U_ovl))
$(BUILD)/x64-ref-store-hi.fth $(BUILD)/x64-ref-store-lo.fth: $(call stamp,x64-ref-store-cut,$(X64_STORE_CUT))
$(FLAGS_FORMS): $(call stamp,flag-kind-cut,$(FLAG_KIND_CUT))
$(BUILD)/xl-flagforms64.fth: $(call stamp,xl-flagforms64.fth,$(FLAGFORMS64_ARGS))
$(TEST_IMG): $(call stamp,test.img,$(TEST_FTH))
$(TEST_E820_IMG): $(call stamp,test-e820.img,$(TEST_E820_FTH))
$(TEST_PUBVOCAB_IMG): $(call stamp,test-pubvocab.img,$(TEST_PUBVOCAB_FTH))
$(TEST_REGION_IMG): $(call stamp,test-region.img,$(TEST_REGION_FTH))
$(TEST_REGION24_IMG): $(call stamp,test-region-24.img,$(TEST_REGION24_FTH))
$(TEST_NTFS_IMG): $(call stamp,test-ntfs.img,$(NTFS_READ_FTH))
$(TEST_X64_IMG): $(call stamp,test-x64.img,$(X64A_FTH))
$(TEST_X64B_IMG): $(call stamp,test-x64b.img,$(X64B_FTH))
$(TEST_X64C_IMG): $(call stamp,test-x64c.img,$(X64C_FTH))
$(TEST_URW_FONTS_IMG): $(call stamp,test-urw-fonts.img,$(URW_FONTS_FTH))
$(TEST_REGION_APP_IMG): $(call stamp,test-region-app.img,$(TEST_REGION_APP_FTH))
REACTOS_NOTEPAD = $(CORPUS_ROOT)/reactos_0.4.15_notepad/notepad.exe
HP_NOTEPAD = $(CORPUS_ROOT)/hp_19045_notepad/notepad.exe
$(LEAF_FTH) $(XC_FTH) $(PROG_FTH) $(PROG2_FTH) $(PROG3_FTH) $(PROG4_FTH): $(REACTOS_NOTEPAD)
$(addprefix $(BUILD)/,x64-22220-prog.fth x64-6f0-prog.fth x64-a10-prog.fth \
	x64-leaf-prog.fth x64-22a8-prog.fth x64-ref-22a8.fth xc-hp64.fth \
	x64-hfree-prog.fth x64-ref-hfree.fth x64-25090-prog.fth x64-ref-25090.fth x64-shp-prog.fth \
	x64-ref-shp.fth x64-ref-1c38.fth x64-ref-220f0.fth x64-ref-240fc.fth x64-ref-251b0.fth x64-ref-24838.fth x64-ref-4644.fth): $(HP_NOTEPAD)
$(addprefix $(BUILD)/,hostx.exe x64-hostimg.fth x64-hostfnimg.fth x64-hostrunimg.fth x64-hostrefimg.fth xc-host64.fth x64-host-prog.fth x64-host-units.fth): $(CORPUS_ROOT)/hp_19045_hostname/HOSTNAME.EXE
$(addprefix $(BUILD)/,x64-mcpys-prog.fth x64-ref-mcpys.fth x64-ref-gcall.fth x64-ref-11abc.fth x64-ref-9910.fth x64-ref-6420.fth xc-dell64.fth x64-27314-prog.fth x64-ref-27314.fth \
	x64-sdell-prog.fth x64-ref-sdell.fth x64-ref-6d00.fth x64-ref-25f50.fth x64-ref-1bc8.fth x64-ref-27440.fth x64-ref-87e0.fth): $(DELL_NOTEPAD)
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
test: lint check-coverage test-smoke test-loops test-abort test-dict-bounds test-phys-alloc test-pci-typing test-xhci test-pci-bar test-firstboot test-block-reload test-blk-evict test-block-read-error test-squote-laydown test-install test-log-harness test-log-harness-nic test-log-restore test-log-validation test-log-decode-layout test-log-send test-lic-observe test-lic-imports test-dlg2form test-rtl8168-cksum test-stack-floor test-vga-wrap test-reload-vocab test-load-vocab test-resolve-deps test-vbr test-grub-cfg test-capture-boot-path test-pxe-label test-nasm-pin test-net-receive-replace test-vbe-boot test-vbe-nostub test-urw-canvas test-uefi-boot test-fat32-read test-port-stop test-uefi-netboot test-uefi2-gdt test-carrier-write-safe test-memdisk test-doc-drift test-make-wiring test-port-inventory test-kill-traps test-g6 test-mirror test-interp-abort test-pad-move test-hal test-hal-net test-hal-match test-hal-match-hp test-network test-vocabs test-gui test-integration test-file-stream test-survey test-translator test-pipeline test-pipeline-e2e test-net-flush-lf test-console-band test-free-boot test-search-order test-abort-routes test-vocab-dedup test-phys-refuse test-window-forms test-read-flags test-double-cell test-forth83 test-forth test-e820 test-ntfs-read test-x64 test-x64b test-x64c test-x64t test-x64bt test-x64ct test-x64mt test-x64h test-pubvocab test-urw-fonts test-public-clone test-sync-copies test-check-sync check-sync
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
# build/test-snapshot.txt here; fails on any skipped target. Default 10
# clones (owner 2026-12-06: the ten-lane trial took 482 s, eight 548 s;
# test-network alone, 448 s, is now the longest lane), R6 cap 10 minutes
# (owner 2026-11-15).
CLONES ?= 10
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

.PHONY: all run run-gui run-serial debug check clean help iso blocks run-blocks run-blocks-gui write-block write-catalog combined usb-image check-coverage desk-hashes check-kernel-size test test-blk-evict test-block-read-error test-mirror test-interp-abort test-pad-move test-smoke test-loops test-vocabs test-gui test-integration test-flush test-network test-ahci-write test-file-stream test-log-harness test-log-harness-nic test-log-restore test-log-validation test-log-decode-layout test-log-send test-lic-observe test-lic-imports test-dlg2form test-rtl8168-cksum test-stack-floor test-vga-wrap test-reload-vocab test-load-vocab test-resolve-deps test-pipeline-e2e test-net-flush-lf test-console-band test-window-focus test-free-boot test-search-order test-abort-routes test-vocab-dedup test-phys-refuse test-window-forms test-read-flags test-double-cell test-forth83 test-meta-b6b pxe-setup pxe-push pxe-status grub-net pxe-push-grub free run-free check-sync test-check-sync test-sync-copies test-grub-cfg test-capture-boot-path test-pxe-label test-nasm-pin test-net-receive-replace test-vbe-boot test-vbe-nostub test-urw-canvas test-g6 test-uefi-netboot test-hal test-hal-net test-hal-match test-hal-match-hp
