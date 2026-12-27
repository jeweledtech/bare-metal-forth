#!/usr/bin/env python3
"""
write-catalog.py — Build a vocabulary catalog block and write all .fth files to a block disk.

Scans a directory of .fth vocabulary files, computes block layout, writes a
catalog block (block 1), and writes each vocabulary to its assigned blocks.
Block 0 is reserved for boot info.

Block layout:
    Block 0:  (reserved)
    Block 1:  Vocabulary catalog
    Block 2+: Vocabulary files in alphabetical order

Catalog format (block 1):
    \\ VOCAB-CATALOG
    HARDWARE 2
    SERIAL-16550 5
    ...

Each line is: <VOCAB-NAME> <START-BLOCK>

The vocabulary name is extracted from the CATALOG: line in each .fth file.
If no CATALOG: line exists, the name is derived from the filename.

A vocabulary may have a contract, NAME.json beside NAME.fth:
    {"vocabulary": "NAME", "words": {"WORD": "( stack -- effect )", ...}}
Nothing is written unless the source defines each of those words with
that stack comment.

A line that is only a \\ comment stays in the file and is left out of
the blocks, but for the CATALOG: and REQUIRES: lines, which the
machine reads.

Usage:
    python3 tools/write-catalog.py <disk-image> <vocab-dir>

Examples:
    python3 tools/write-catalog.py build/blocks.img forth/dict/
"""

import sys
import os
import json
import re
import subprocess

# Import block utilities from write-block.py
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from importlib.machinery import SourceFileLoader
write_block_mod = SourceFileLoader("write_block",
    os.path.join(os.path.dirname(os.path.abspath(__file__)), "write-block.py")).load_module()
lint_mod = SourceFileLoader("lint_forth",
    os.path.join(os.path.dirname(os.path.abspath(__file__)), "lint-forth.py")).load_module()

source_to_blocks = write_block_mod.source_to_blocks
source_to_block = write_block_mod.source_to_block
blocks_needed = write_block_mod.blocks_needed
BLOCK_SIZE = write_block_mod.BLOCK_SIZE


def extract_vocab_name(source_text, filename):
    """Extract vocabulary name from CATALOG: header or derive from filename."""
    match = re.search(r'\\?\s*CATALOG:\s*(\S+)', source_text)
    if match:
        return match.group(1)
    # Derive from filename: hardware.fth -> HARDWARE
    base = os.path.splitext(os.path.basename(filename))[0]
    return base.upper().replace('_', '-')


# The comment lines LOAD-VOCAB and the dependency check read from a block.
KEPT_COMMENT = re.compile(r'\s*\\ (CATALOG|REQUIRES):')


def catalog_lines(source):
    """The lines of a source that go into its blocks, each with its line
    number in the file: all but those that are only a \\ comment."""
    return [(ln, n) for n, ln in enumerate(source.splitlines(), 1)
            if ln.split()[:1] != ['\\'] or KEPT_COMMENT.match(ln)]


def scan_vocabs(vocab_dir):
    """Scan directory for .fth files and return vocab info list."""
    vocabs = []

    for fname in sorted(os.listdir(vocab_dir)):
        if not fname.endswith('.fth'):
            continue
        filepath = os.path.join(vocab_dir, fname)
        with open(filepath, 'r') as f:
            source = f.read()

        name = extract_vocab_name(source, fname)
        lines = catalog_lines(source)
        text = '\n'.join(ln for ln, _ in lines)

        vocabs.append({
            'name': name,
            'filename': fname,
            'filepath': filepath,
            'source': source,
            'lines': lines,
            'text': text,
            'blocks_needed': blocks_needed(text),
        })

    return vocabs


LINES_PER_BLOCK = 16  # 16 lines of 64 chars per block
CATALOG_DATA_LINES = LINES_PER_BLOCK - 1  # line 0 is header

# Two-store model (TASK M4c): catalog-packed blocks are the CODE store;
# the reserved ranges below are the mutable DATA store, written at runtime
# through the kernel block-write vector. The packer must never place
# vocabulary source inside them — on disk-boot topologies a runtime save
# would otherwise clobber packed source (blocks share one medium).
SETTINGS_RESERVED = range(192, 208)   # 16 blocks: settings + headroom
SET_BLK = 199                         # settings.fth SET-BLK constant
TELEMETRY_RESERVED = range(208, 216)  # 8 blocks: log-harness ring persistence
LOG_BLK = 208                         # log-harness.fth LOG-BLOCK-FIRST constant
MIRROR_RESERVED = range(216, 536)     # 320 blocks: one MIRROR image (header +
                                      # the largest dictionary, 0x30000-0x7F800 =
                                      # 318 blocks, + 1 spare); TASK_MIRROR_FIX
MIRROR_BLK = 216                      # mirror.fth MIRROR-BLK constant
FONT_RESERVED = range(536, 538)       # 2 blocks: the UEFI console font, read-only
                                      # (forth.asm FONT_BLK; tools/make_font_blocks.py)
HP_WRITE_CEILING = 910                # blocks 0-910 writable on HP (LBA < 2048)


def load_raw_payloads(specs):
    """Parse --raw NAME=path specs into catalog-placeable payloads.

    A raw payload is a BINARY blob that gets a catalog entry and a
    block slot, but is never interpreted -- the same shape as the
    *-form.fth data blocks, which are found by CATALOG-FIND and read
    by FORM-LOAD rather than THRU'd.

    It must NOT go through source_to_block(): that path opens in text
    mode, encodes ascii/errors='replace' (every byte >127 becomes
    '?'), splits on splitlines() (which breaks on \\r \\x0b \\x0c \\x1c
    \\x1d \\x1e \\x85 as well as \\n), then truncates at 64 and pads
    with spaces. A 512-byte VBR would be silently shredded. Hence the
    separate raw write below.
    """
    payloads = []
    for spec in specs:
        if '=' not in spec:
            print(f"Error: --raw expects NAME=path, got '{spec}'",
                  file=sys.stderr)
            sys.exit(1)
        name, path = spec.split('=', 1)
        if not os.path.isfile(path):
            print(f"Error: raw payload '{name}' not found at {path}",
                  file=sys.stderr)
            sys.exit(1)
        with open(path, 'rb') as f:
            data = f.read()
        if not data:
            print(f"Error: raw payload '{name}' ({path}) is empty.",
                  file=sys.stderr)
            sys.exit(1)
        nblocks = (len(data) + BLOCK_SIZE - 1) // BLOCK_SIZE
        payloads.append({
            'name': name,
            'filename': os.path.basename(path),
            'filepath': path,
            'data': data,
            'blocks_needed': nblocks,
            'raw': True,
        })
    return payloads


def code_tokens(line):
    """A line's words outside \\ and ( ) comments."""
    out, skip = [], False
    for t in line.split():
        if skip:
            skip = not t.endswith(')')
            continue
        if t == '\\':
            break
        if t == '(':
            skip = True
            continue
        out.append(t)
    return out


def guard_in_one_block(lines, path):
    """Refuse an EMBED-IF-CARD guard whose }EMBED is in another block.

    Loaded from blocks, the kernel's WORD stops at the end of each
    block, so a guard's skip (pci-enum.fth) would end there and the
    rest of the dropped lines would be compiled. lines: those that go
    into the blocks, 16 to a block, each with its source line number.
    """
    open_at = None
    for i_line, (line, n) in enumerate(lines):
        toks = code_tokens(line)
        for i, t in enumerate(toks):
            named = i > 0 and toks[i - 1] == ':'
            if t == 'EMBED-IF-CARD' and not named:
                if open_at is not None:
                    sys.exit(f'write-catalog: {path}:{n} EMBED-IF-CARD '
                             f'before the }}EMBED of line {open_at}')
                open_at, open_blk = n, i_line // LINES_PER_BLOCK
            elif t == '}EMBED' and not named and open_at is not None:
                if open_blk != i_line // LINES_PER_BLOCK:
                    sys.exit(f'write-catalog: {path}:{open_at} '
                             f'EMBED-IF-CARD closes at line {n}, in the '
                             f'next block: a block load would compile '
                             f'what the guard drops')
                open_at = None
    if open_at is not None:
        sys.exit(f'write-catalog: {path}:{open_at} EMBED-IF-CARD '
                 f'never closed by }}EMBED')


def check_contracts(vocabs):
    """A vocabulary with NAME.json beside NAME.fth offers words: the JSON
    holds "vocabulary", the catalog name, and "words", each offered word
    with its stack effect. The source must define every one of them as
    `: WORD ( effect )`, the comment equal but for spacing. Returns the
    faults, one line each; a vocabulary with no JSON is not checked."""
    faults = []
    for v in vocabs:
        jpath = os.path.splitext(v['filepath'])[0] + '.json'
        if not os.path.isfile(jpath):
            continue
        jname = os.path.basename(jpath)
        try:
            with open(jpath) as f:
                c = json.load(f)
            name, words = c['vocabulary'], c['words']
            if set(c) != {'vocabulary', 'words'} or not isinstance(words, dict) or not words \
                    or not all(isinstance(e, str) for e in words.values()):
                raise ValueError('wanted "vocabulary" and "words", each word with its stack effect')
        except (ValueError, KeyError, TypeError) as e:
            faults.append(f'{jname}: not a contract: {e}')
            continue
        if name != v['name']:
            faults.append(f"{jname}: vocabulary {name}, but {v['filename']} is {v['name']}")
        defs = {}
        for ln in v['source'].splitlines():
            t = ln.split()
            for i in range(len(t) - 1):
                if t[i] == ':' and t[i + 1] in words and t[i + 1] not in defs:
                    rest = t[i + 2:]
                    end = rest.index(')') + 1 if rest[:1] == ['('] and ')' in rest else 0
                    defs[t[i + 1]] = ' '.join(rest[:end])
        for w, effect in words.items():
            want = ' '.join(effect.split())
            if w not in defs:
                faults.append(f"{jname}: {w} {want} is offered, but {v['filename']} does not define {w}")
            elif defs[w] != want:
                faults.append(f"{jname}: {w} {want} is offered, but {v['filename']} defines "
                              f"{w} {defs[w] or 'with no stack comment'}")
    return faults


def place_vocab(next_block, num_blocks):
    """Start block for a vocab, skipping each reserved range in order.

    A vocab may not start inside, end inside, or span any reserved range.
    Reserved ranges are expected to be sorted and non-overlapping; we skip
    past each in turn so a vocab wider than one gap still lands cleanly."""
    start = next_block
    for reserved in (SETTINGS_RESERVED, TELEMETRY_RESERVED, MIRROR_RESERVED, FONT_RESERVED):
        end = start + num_blocks - 1
        if start < reserved.stop and end >= reserved.start:
            start = reserved.stop
    return start


def check_reservation(vocabs, layout):
    """Build-failing invariants for the two-store layout.

    (1) No vocab occupies any reserved range (code store keeps out of the
        data store). NOTE: this is NOT 'packing stays below the HP write
        ceiling' — vocab sources above block 910 are legal code-store
        blocks, read from the RAM memdisk.
    (2) SET_BLK lies inside SETTINGS_RESERVED AND at or below the HP write
        ceiling (the settings data store is reachable through the guard).
    (3) LOG_BLK lies inside TELEMETRY_RESERVED AND at or below the HP
        write ceiling (the telemetry data store is reachable).
    (4) MIRROR_BLK is MIRROR_RESERVED's first block and the whole range
        lies at or below the HP write ceiling (every image block is
        reachable through the guard).
    """
    reserved_ranges = [
        ('settings', SETTINGS_RESERVED),
        ('telemetry', TELEMETRY_RESERVED),
        ('MIRROR', MIRROR_RESERVED),
        ('font', FONT_RESERVED),
    ]
    for v in vocabs:
        s = layout[v['name']]
        e = s + v['blocks_needed'] - 1
        for label, reserved in reserved_ranges:
            if s < reserved.stop and e >= reserved.start:
                print(f"ERROR: {v['name']} (blocks {s}-{e}) overlaps "
                      f"reserved {label} range {reserved.start}-"
                      f"{reserved.stop - 1}. Widen the reservation "
                      f"deliberately — never silently.", file=sys.stderr)
                sys.exit(1)
    if LOG_BLK not in TELEMETRY_RESERVED or LOG_BLK > HP_WRITE_CEILING:
        print(f"ERROR: LOG_BLK={LOG_BLK} outside reserved range "
              f"{TELEMETRY_RESERVED.start}-{TELEMETRY_RESERVED.stop - 1} "
              f"or above write ceiling {HP_WRITE_CEILING}.",
              file=sys.stderr)
        sys.exit(1)
    if MIRROR_BLK != MIRROR_RESERVED.start or \
            MIRROR_RESERVED.stop - 1 > HP_WRITE_CEILING:
        print(f"ERROR: MIRROR_BLK={MIRROR_BLK} is not the first block of "
              f"{MIRROR_RESERVED.start}-{MIRROR_RESERVED.stop - 1}, or the "
              f"range ends above write ceiling {HP_WRITE_CEILING}.",
              file=sys.stderr)
        sys.exit(1)
    if SET_BLK not in SETTINGS_RESERVED or SET_BLK > HP_WRITE_CEILING:
        print(f"ERROR: SET_BLK={SET_BLK} outside reserved range "
              f"{SETTINGS_RESERVED.start}-{SETTINGS_RESERVED.stop - 1} "
              f"or above write ceiling {HP_WRITE_CEILING}.",
              file=sys.stderr)
        sys.exit(1)


def build_catalog_blocks(vocabs, layout):
    """Build catalog as list of block texts (multi-block if needed)."""
    entries = []
    for v in vocabs:
        start_block = layout[v['name']]
        end_block = start_block + v['blocks_needed'] - 1
        entries.append(f"{v['name']} {start_block} {end_block}")

    blocks = []
    for i in range(0, len(entries), CATALOG_DATA_LINES):
        chunk = entries[i:i + CATALOG_DATA_LINES]
        lines = ['\\ VOCAB-CATALOG'] + chunk
        blocks.append('\n'.join(lines))
    return blocks


def build_catalog_text(vocabs, layout):
    """Build the catalog block content (legacy single-block)."""
    blocks = build_catalog_blocks(vocabs, layout)
    return blocks[0] if blocks else '\\ VOCAB-CATALOG'


def main():
    if len(sys.argv) < 3:
        print(__doc__)
        sys.exit(1)

    args = sys.argv[1:]
    raw_specs = []
    positional = []
    i = 0
    while i < len(args):
        if args[i] == '--raw':
            if i + 1 >= len(args):
                print("Error: --raw requires NAME=path", file=sys.stderr)
                sys.exit(1)
            raw_specs.append(args[i + 1])
            i += 2
        else:
            positional.append(args[i])
            i += 1

    if len(positional) < 2:
        print(__doc__)
        sys.exit(1)

    disk_image = positional[0]
    vocab_dir = positional[1]
    payloads = load_raw_payloads(raw_specs)

    if not os.path.isfile(disk_image):
        print(f"Error: disk image '{disk_image}' not found", file=sys.stderr)
        sys.exit(1)

    if not os.path.isdir(vocab_dir):
        print(f"Error: vocab directory '{vocab_dir}' not found", file=sys.stderr)
        sys.exit(1)

    # Scan vocabularies
    vocabs = scan_vocabs(vocab_dir)
    if not vocabs:
        print(f"No .fth files found in {vocab_dir}", file=sys.stderr)
        sys.exit(1)

    # A line of exactly 64 columns runs into the next in a block: refuse
    # any word or string that would join (owner 2026-12-06), before
    # anything is written.
    for v in vocabs:
        write_block_mod.runs_together(v['lines'], v['filename'],
                                      'write-catalog')
        guard_in_one_block(v['lines'], v['filename'])

    # A vocabulary with a contract defines what the contract offers.
    faults = check_contracts(vocabs)
    for x in faults:
        print(f'write-catalog: {x}', file=sys.stderr)
    if faults:
        sys.exit(1)

    # Lint all vocabulary files before writing
    lint_errors = 0
    for v in vocabs:
        issues = lint_mod.lint_fth_file(v['filepath'])
        errors = [i for i in issues if i['level'] == 'ERROR']
        warns = [i for i in issues if i['level'] == 'WARN']
        for e in errors:
            print(lint_mod.format_issue(e))
        lint_errors += len(errors)
        if errors:
            print(f"  Lint FAILED: {v['filename']}")
        else:
            note = f" ({len(warns)} BASE note(s))" if warns else ""
            print(f"  Lint OK: {v['filename']}{note}")
    if lint_errors:
        print(f"\nAborting: {lint_errors} lint error(s). "
              f"Fix before writing catalog.")
        sys.exit(1)

    # Raw payloads are placed and catalogued EXACTLY like vocabs --
    # same place_vocab() skip, same check_reservation() build-fail.
    # They differ only at the write, which is byte-for-byte instead of
    # screen-formatted. Appending them past the layout instead would
    # let a payload land inside SETTINGS_RESERVED, where a runtime
    # settings save would silently overwrite the VBR template.
    #
    # NOT gated on HP_WRITE_CEILING, deliberately: that ceiling is a
    # WRITE constraint (see its comment, and check_reservation's
    # docstring -- "vocab sources above block 910 are legal code-store
    # blocks, read from the RAM memdisk"). A raw payload is read-only
    # data, so it is in the same class as vocab source. Gating it here
    # would fail the build on a condition that is not a defect.
    entries = vocabs + payloads

    # Build catalog blocks first to know how many we need
    # Temp layout with block 2 start — will adjust after
    temp_layout = {}
    temp_next = 2
    for v in entries:
        start = place_vocab(temp_next, v['blocks_needed'])
        temp_layout[v['name']] = start
        temp_next = start + v['blocks_needed']
    cat_blocks = build_catalog_blocks(entries, temp_layout)
    num_cat_blocks = len(cat_blocks)

    # Recompute layout: data starts after catalog blocks
    # Block 0 = reserved, blocks 1..N = catalog, then data
    data_start = 1 + num_cat_blocks
    layout = {}
    next_block = data_start
    for v in entries:
        start = place_vocab(next_block, v['blocks_needed'])
        layout[v['name']] = start
        next_block = start + v['blocks_needed']

    # Rebuild catalog with correct block numbers
    cat_blocks = build_catalog_blocks(entries, layout)

    # Two-store invariants — fail the BUILD, not the bench
    check_reservation(entries, layout)

    image_size = os.path.getsize(disk_image)
    needed_size = next_block * BLOCK_SIZE
    if needed_size > image_size:
        print(f"Error: need {next_block} blocks ({needed_size} bytes) "
              f"but image is {image_size} bytes", file=sys.stderr)
        sys.exit(1)

    with open(disk_image, 'r+b') as f:
        # Write catalog blocks starting at block 1
        for ci, cat_text in enumerate(cat_blocks):
            cat_data = source_to_block(cat_text)
            f.seek((1 + ci) * BLOCK_SIZE)
            f.write(cat_data)

        # Write each vocabulary at its assigned blocks
        for v in vocabs:
            start = layout[v['name']]
            block_list = source_to_blocks(v['text'])
            for i, block_data in enumerate(block_list):
                f.seek((start + i) * BLOCK_SIZE)
                f.write(block_data)

        # Write raw payloads byte-for-byte. TAIL FILL IS ZERO, stated
        # here rather than inherited: vocab blocks pad with SPACES
        # (0x20) because they are Forth screens, and silently
        # inheriting that for binary would put 0x20 in the slack.
        # Harmless for a 512-byte VBR in a 1024-byte block -- nothing
        # reads past 512, and TPL-SUM only sums 512 -- which is
        # exactly why a wrong fill would be invisible HERE and wrong
        # in the next payload that is not block-aligned.
        for p in payloads:
            start = layout[p['name']]
            span = p['blocks_needed'] * BLOCK_SIZE
            padded = p['data'].ljust(span, b'\x00')
            assert len(padded) == span, (p['name'], len(padded), span)
            f.seek(start * BLOCK_SIZE)
            f.write(padded)

        # The UEFI console font, built from the installed Terminus Font
        # package (never committed). Absent package: a warning and zeroed
        # blocks; only the UEFI framebuffer console needs it.
        font_bin = disk_image + '.font'
        r = subprocess.run([sys.executable, os.path.join(os.path.dirname(
            os.path.abspath(__file__)), 'make_font_blocks.py'), font_bin])
        if r.returncode == 0:
            font = open(font_bin, 'rb').read()
            os.remove(font_bin)
            assert len(font) <= len(FONT_RESERVED) * BLOCK_SIZE, len(font)
            f.seek(FONT_RESERVED.start * BLOCK_SIZE)
            f.write(font)
        elif r.returncode != 2:
            sys.exit(r.returncode)

    # Report
    print(f"Vocabulary Catalog written to {disk_image}")
    print(f"  Block 0: (reserved)")
    for ci in range(num_cat_blocks):
        print(f"  Block {1 + ci}: VOCAB-CATALOG ({ci + 1}/{num_cat_blocks})")
    reservations_printed = False
    def _print_reservations():
        print(f"  Blocks {SETTINGS_RESERVED.start}-"
              f"{SETTINGS_RESERVED.stop - 1}: (reserved: settings, "
              f"SET-BLK={SET_BLK})")
        print(f"  Blocks {TELEMETRY_RESERVED.start}-"
              f"{TELEMETRY_RESERVED.stop - 1}: (reserved: telemetry, "
              f"LOG-BLK={LOG_BLK})")
        print(f"  Blocks {MIRROR_RESERVED.start}-"
              f"{MIRROR_RESERVED.stop - 1}: (reserved: MIRROR image, "
              f"MIRROR-BLK={MIRROR_BLK})")
        print(f"  Blocks {FONT_RESERVED.start}-"
              f"{FONT_RESERVED.stop - 1}: (reserved: UEFI console font)")
    for v in vocabs:
        start = layout[v['name']]
        end = start + v['blocks_needed'] - 1
        if not reservations_printed and start >= FONT_RESERVED.stop:
            _print_reservations()
            reservations_printed = True
        if start == end:
            print(f"  Block {start}: {v['name']} ({v['filename']})")
        else:
            print(f"  Blocks {start}-{end}: {v['name']} ({v['filename']}, "
                  f"{v['blocks_needed']} blocks)")
    if not reservations_printed:
        _print_reservations()
    for p in payloads:
        start = layout[p['name']]
        end = start + p['blocks_needed'] - 1
        span = 'Block %d' % start if start == end else \
            'Blocks %d-%d' % (start, end)
        print(f"  {span}: {p['name']} (RAW {len(p['data'])} bytes "
              f"from {p['filename']}, zero-filled to "
              f"{p['blocks_needed'] * BLOCK_SIZE})")
    print(f"  Total: {next_block} blocks used")


if __name__ == '__main__':
    main()
