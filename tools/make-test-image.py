#!/usr/bin/env python3
"""make-test-image.py - build the in-machine test image (TASK_FORTH_TEST_RUNNER).

test.img = the product image (combined.img), byte for byte, followed by
test blocks. The product part is never rewritten: the tool copies it and
appends. Blocks use the product's own layout (write-block.py: 16 lines of
64 characters per 1024-byte block).

The first test block is a generated banner. When the run reaches it,
it prints TEST-IMAGE and the first 8 hex digits of the product image's
sha256. The run starts with one top-level THRU over the banner and every
source block (printed by the build). The banner must not THRU the rest
itself: a nested LOAD resumes in a buffer the nested THRU has reused
(found 2026-11-13: STACK UNDERFLOW after the RESULT line). A wrong block
number shows up
as a missing or wrong banner, not as silent garbage (the RAM block path
has no upper bound).

A suite that needs a block-loaded vocabulary says so with a line
`\\ PRELOAD: NAME`. Test text may not load it (see NESTED_LOADS), so the
build puts `S" NAME" LOAD-VOCAB` in front of the start line, which is
typed at the prompt, not read from a block. The start line is printed
and written to OUT.start; the launcher and the card carry exactly that.
A typed line holds at most TIB_SIZE - 1 characters (src/kernel/forth.asm;
255): a longer one is cut where the kernel stops reading. When the start
line fits it is one line, as it always was. When it does not, OUT.start
holds several lines, typed in order, each after the guest's `ok`: the
LOAD-VOCABs (as many to a line as fit), then the SETUPs, then the THRU.
Any one line still over the limit is refused, and nothing is built.

A suite whose vocabulary needs one word run before its cases (one that
reads blocks, which block text may not) says `\\ SETUP: NAME WORD`. The
build puts `ALSO NAME WORD PREVIOUS` on the start line after the
LOAD-VOCABs. NAME uses PRELOAD's characters (A-Z, 0-9, -); WORD may be
any printable characters with no lowercase letters (so FONTS-OK? is a
word). Refused: either name outside its set, a WORD that loads blocks,
a second SETUP for one NAME, and a NAME no PRELOAD line names.

A suite that reads a file in the machine says `\\ PAYLOAD: NAME WORD FILE`
(FILE relative to the test source's own folder). The build writes the
file's bytes, as they are, into raw blocks after the source blocks (each
file from a fresh block, the last padded with zeros), and puts
`ALSO NAME DECIMAL blk len WORD PREVIOUS` in the SETUP group of the start
line, in the order the lines appear: WORD ( blk len -- ) copies them
where the suite reads them. THRU never covers these blocks. NAME and WORD
are checked as SETUP's are; FILE must exist. With no PAYLOAD line the
image and the start line are exactly as they were.

A test source holding any byte over 0x7F is refused, naming the file
and line: write-block.py would write each such byte as ?, silently.

No case is split across two blocks (private FUTURE-TODO entry 27): a case
runs from a line starting `T{` to the first line holding `}T`, and when it
would start in one block and end in the next, blank lines move it whole to
the next. The runner skips a case after a suite's first failure by reading
up to its `}T`, which it cannot do across a block's end. A case of more
than 16 lines, or one with no `}T`, is refused, naming the file and line.

With --card the build also writes one more generated block, after every
other, and OUT.card. The block defines RUN-CARD, a word whose body is the
start line's pieces (each LOAD-VOCAB, then the THRU), compiled in decimal;
OUT.card holds the one line a hardware card types in place of the start
line: `DECIMAL blk LOAD RUN-CARD`. RUN-CARD runs from the prompt, so its
loads are not nested. The product part, the test blocks and OUT.start are
exactly as without --card; THRU never covers the new block. Refused, by
name: a start line with a SETUP or PAYLOAD piece (its word is not found
when RUN-CARD is compiled) and a block of more than 16 lines.

RUN-CARD's first word is RC-QUIET. A line typed on the machine's keyboard
starts to run while Enter is still down; its release byte then lands in the
kernel's keyboard buffer, which nothing in a run reads, and the runner
fails every case that ends with a byte there (found on hardware
2026-12-12). RC-QUIET empties the buffer and waits until no byte has come
for 100 timer ticks (a second at the rate the kernel sets at boot,
TICK-HZ-BOOT; 19 ticks at a BIOS's 18.2 a second until 2026-12-13); a held
key repeats, so it is waited out, and its release with it. On the serial
line no byte comes and the wait is the one second.

Usage:
  make-test-image.py [--card] PRODUCT OUT [SOURCE.fth ...]   build, print
      first block
  make-test-image.py --verify PRODUCT OUT           re-read OUT from disk;
      exit 1 unless its first len(PRODUCT) bytes hash identical to PRODUCT
  make-test-image.py --start-at MARKER PRODUCT OUT OUT2.start
      OUT.start with its THRU stopped before the one block that starts with
      MARKER, then a last typed line reading the banner and from that block
      on: for an image whose first read is meant to end in an abort

The first test block number is computed, never hard-coded:
  (len(PRODUCT) - HEADER) / 1024, HEADER = boot sector + padded kernel,
  read from src/kernel/forth.asm (COMBINED_HEADER_SIZE's two terms).
"""
import hashlib
import os
import re
import sys
from importlib.machinery import SourceFileLoader

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
WB = SourceFileLoader('write_block', os.path.join(ROOT, 'tools', 'write-block.py')).load_module()
BLOCK = WB.BLOCK_SIZE
NESTED_LOADS = {'LOAD', 'THRU', 'LOAD-VOCAB', 'RELOAD-VOCAB'}
PRELOAD = re.compile(r'^\\ PRELOAD: ([A-Z0-9-]+)\s*$')
VOCAB_NAME = re.compile(r'^[A-Z0-9-]+$')          # PRELOAD's set
SETUP_WORD = re.compile(r'^[\x21-\x7e]+$')        # printable, no space


def line_limit():
    """The longest line the prompt reads: TIB_SIZE - 1, from the kernel."""
    src = open(os.path.join(ROOT, 'src', 'kernel', 'forth.asm')).read()
    m = re.search(r'^TIB_SIZE\s+equ\s+(\d+)', src, re.M)
    if not m:
        sys.exit('make-test-image: TIB_SIZE not found in forth.asm')
    return int(m.group(1)) - 1


def start_lines(loads, setups, thru, limit):
    """The typed lines: one if it fits, else loads, setups, thru."""
    one = ' '.join(loads + setups + [thru])
    if len(one) <= limit:
        return [one]
    lines = []
    for group in (loads, setups, [thru]):
        cur = ''
        for piece in group:
            if cur and len(cur) + 1 + len(piece) > limit:
                lines.append(cur)
                cur = piece
            else:
                cur = f'{cur} {piece}' if cur else piece
        if cur:
            lines.append(cur)
    return lines


def header_size():
    """BOOT_SECTOR_SIZE + KERNEL_PADDED_SIZE, from the kernel source."""
    src = open(os.path.join(ROOT, 'src', 'kernel', 'forth.asm')).read()
    vals = {}
    for name in ('BOOT_SECTOR_SIZE', 'KERNEL_PADDED_SIZE'):
        m = re.search(rf'^{name}\s+equ\s+(0x[0-9A-Fa-f]+|\d+)', src, re.M)
        if not m:
            sys.exit(f'make-test-image: {name} not found in forth.asm')
        vals[name] = int(m.group(1), 0)
    return vals['BOOT_SECTOR_SIZE'] + vals['KERNEL_PADDED_SIZE']


def sha256(data):
    return hashlib.sha256(data).hexdigest()


def first_block(product_len):
    hdr = header_size()
    rest = product_len - hdr
    if rest < 0 or rest % BLOCK:
        sys.exit(f'make-test-image: product is {product_len} B; minus the '
                 f'{hdr} B header that is not a whole number of blocks')
    return rest // BLOCK


def keep_cases_whole(text, path):
    """The source's lines, with blank lines put in front of any case that
    would start in one block and end in the next (FUTURE-TODO 27)."""
    return '\n'.join(ln for ln, _ in case_layout(text, path))


def case_layout(text, path):
    """keep_cases_whole's lines, each with its source line number (0 for a
    blank line put in front of a case)."""
    lines = text.splitlines()
    out, i = [], 0
    while i < len(lines):
        ln = lines[i]
        toks = ln.split()
        if toks and toks[0] == 'T{':
            j = i
            while j < len(lines) and '}T' not in lines[j].split():
                j += 1
            if j == len(lines):
                sys.exit(f'make-test-image: {path}:{i + 1} a case with no }}T; '
                         f'nothing built')
            k = j - i + 1
            if k > WB.SCREEN_LINES:
                sys.exit(f'make-test-image: {path}:{i + 1} a case of {k} lines, '
                         f'over a block\'s {WB.SCREEN_LINES}; nothing built')
            pos = len(out) % WB.SCREEN_LINES
            if pos + k > WB.SCREEN_LINES:
                out += [('', 0)] * (WB.SCREEN_LINES - pos)
            out += [(lines[m], m + 1) for m in range(i, j + 1)]
            i = j + 1
        else:
            out.append((ln, i + 1))
            i += 1
    return out


def build(product_path, out_path, sources, card=False):
    product = open(product_path, 'rb').read()
    first = first_block(len(product))
    tag = sha256(product)[:8]

    src_blocks = []
    preloads = []
    setups = {}                 # vocabulary -> word, in first-seen order
    payloads = []               # (vocabulary, word, file), in order
    for path in sources:
        raw = open(path, 'rb').read()
        # write-block.py writes any byte over 0x7F as ?, silently (an
        # RTF escape once written as the character itself became ? in a
        # case's input): refuse instead.
        for n, bl in enumerate(raw.splitlines(), 1):
            bad = [i for i, c in enumerate(bl) if c > 0x7F]
            if bad:
                sys.exit(f'make-test-image: {path}:{n} holds a byte over '
                         f'0x7F (0x{bl[bad[0]]:02X} at column {bad[0] + 1}); '
                         f'a block line is ASCII; nothing built')
        # As open(path).read() gave it: newlines made universal.
        text = raw.decode('ascii').replace('\r\n', '\n').replace('\r', '\n')
        # Block format cuts a line at 64 characters with no warning (how
        # a THEN once became THE): refuse instead of truncating.
        lines = text.splitlines()
        for n, ln in enumerate(lines, 1):
            if len(ln) > WB.SCREEN_COLS:
                sys.exit(f'make-test-image: {path}:{n} is {len(ln)} '
                         f'characters; a block line holds 64')
            # A load started from block text resumes in a buffer the
            # nested load may have reused (kernel limitation, FUTURE-TODO
            # in the private repo). Test source never loads blocks; the
            # run is one top-level THRU. Comments count too, to keep the
            # check simple and strict.
            # SETUP: a word run once at the prompt, from the start line,
            # before the suites (it may read blocks, which block text may
            # not: the buffer holding the text could be reused).
            if ln.startswith('\\ SETUP:'):
                toks = ln[len('\\ SETUP:'):].split()
                where = f'make-test-image: {path}:{n} SETUP'
                if len(toks) != 2:
                    sys.exit(f'{where} wants two names, a vocabulary and '
                             f'a word; got {len(toks)}')
                v, w = toks
                if not VOCAB_NAME.match(v):
                    sys.exit(f'{where} vocabulary name {v!r} rejected: '
                             f'only A-Z, 0-9 and - (the PRELOAD set)')
                if not SETUP_WORD.match(w) or w != w.upper():
                    sys.exit(f'{where} word {w!r} rejected: printable '
                             f'characters only, no lowercase letters')
                if w in NESTED_LOADS:
                    sys.exit(f'{where} word {w} rejected: it loads blocks')
                if v in setups:
                    sys.exit(f'{where} for {v} rejected: a second SETUP '
                             f'for one vocabulary ({setups[v]} came first)')
                setups[v] = w
                continue
            if ln.startswith('\\ PAYLOAD:'):
                toks = ln[len('\\ PAYLOAD:'):].split()
                where = f'make-test-image: {path}:{n} PAYLOAD'
                if len(toks) != 3:
                    sys.exit(f'{where} wants a vocabulary, a word and a '
                             f'file; got {len(toks)}')
                v, w, fn = toks
                if not VOCAB_NAME.match(v):
                    sys.exit(f'{where} vocabulary name {v!r} rejected: '
                             f'only A-Z, 0-9 and - (the PRELOAD set)')
                if not SETUP_WORD.match(w) or w != w.upper():
                    sys.exit(f'{where} word {w!r} rejected: printable '
                             f'characters only, no lowercase letters')
                if w in NESTED_LOADS:
                    sys.exit(f'{where} word {w} rejected: it loads blocks')
                fp = os.path.join(os.path.dirname(os.path.abspath(path)), fn)
                if not os.path.isfile(fp):
                    sys.exit(f'{where} file {fn} not found ({fp})')
                payloads.append((v, w, fp))
                continue
            m = PRELOAD.match(ln)
            if m and m.group(1) not in preloads:
                preloads.append(m.group(1))
            elif ln.startswith('\\ PRELOAD:') and not m:
                sys.exit(f'make-test-image: {path}:{n} PRELOAD wants one '
                         f'uppercase vocabulary name')
            hit = NESTED_LOADS & {w.upper() for w in ln.split()}
            if hit:
                sys.exit(f'make-test-image: {path}:{n} uses '
                         f'{" ".join(sorted(hit))}; test source must '
                         f'not load blocks (nested-load limitation)')
        layout = case_layout(text, path)
        WB.runs_together(layout, path, 'make-test-image')
        src_blocks += WB.source_to_blocks('\n'.join(ln for ln, _ in layout))
    for v in setups:
        if v not in preloads:
            sys.exit(f'make-test-image: SETUP names {v}, which no PRELOAD '
                     f'line loads')
    pay_blocks, pay_pieces = [], []
    blk = first + 1 + len(src_blocks)
    for v, w, fp in payloads:
        if v not in preloads:
            sys.exit(f'make-test-image: PAYLOAD names {v}, which no '
                     f'PRELOAD line loads')
        data = open(fp, 'rb').read()
        nb = (len(data) + BLOCK - 1) // BLOCK
        pay_blocks.append(data + bytes(nb * BLOCK - len(data)))
        pay_pieces.append(f'ALSO {v} DECIMAL {blk} {len(data)} {w} PREVIOUS')
        blk += nb
    lines = [
        '\\ TEST-IMAGE banner (tools/make-test-image.py, generated)',
        f': TI-BANNER ." TEST-IMAGE {tag}" CR ; TI-BANNER',
    ]
    for ln in lines:
        if len(ln) > WB.SCREEN_COLS:
            sys.exit(f'make-test-image: banner line over 64: {ln!r}')
    banner = WB.source_to_block('\n'.join(lines))

    limit = line_limit()
    starts = start_lines([f'S" {v}" LOAD-VOCAB' for v in preloads],
                         [f'ALSO {v} {w} PREVIOUS' for v, w in setups.items()]
                         + pay_pieces,
                         f'DECIMAL {first} {first + len(src_blocks)} THRU', limit)
    for ln in starts:
        if len(ln) > limit:
            sys.exit(f'make-test-image: a typed line is {len(ln)} characters, '
                     f'over the prompt\'s {limit} (TIB_SIZE - 1); nothing '
                     f'built: {ln[:60]}...')

    card_block, card_line = b'', None
    if card:
        if setups or pay_pieces:
            sys.exit('make-test-image: --card: the start line holds a SETUP or '
                     'PAYLOAD piece, whose word is not found when RUN-CARD is '
                     'compiled; nothing built')
        body, cur = [], ' '
        for piece in [f'S" {v}" LOAD-VOCAB' for v in preloads]:
            if len(cur) + 1 + len(piece) > WB.SCREEN_COLS:
                body.append(cur)
                cur = ' '
            cur += ' ' + piece
        if cur.strip():
            body.append(cur)
        body.append(f'  DECIMAL {first} {first + len(src_blocks)} THRU ;')
        clines = ['\\ RUN-CARD (tools/make-test-image.py --card, generated)',
                  'DECIMAL',
                  ': RC-EMPTY ( -- ) KB-RING-COUNT @ DUP KB-RING-TAIL @ + 15 AND',
                  '  KB-RING-TAIL ! NEGATE KB-RING-COUNT +! ;',
                  ': RC-WAIT ( -- f ) RC-EMPTY TICK-COUNT @ BEGIN',
                  '  KB-RING-COUNT @ IF DROP -1 EXIT THEN',
                  '  TICK-COUNT @ OVER - 100 < 0= UNTIL DROP 0 ;',
                  ': RC-QUIET ( -- ) BEGIN RC-WAIT 0= UNTIL ;',
                  ': RUN-CARD RC-QUIET'] + body
        if len(clines) > 16 or any(len(ln) > WB.SCREEN_COLS for ln in clines):
            sys.exit(f'make-test-image: --card: RUN-CARD does not fit one block '
                     f'({len(clines)} lines); nothing built')
        card_block = WB.source_to_block('\n'.join(clines))
        card_line = (f'DECIMAL {first + 1 + len(src_blocks) + len(pay_blocks)} '
                     f'LOAD RUN-CARD')

    tmp = out_path + '.tmp'
    with open(tmp, 'wb') as f:
        f.write(product)
        f.write(banner)
        for b in src_blocks:
            f.write(b)
        for b in pay_blocks:
            f.write(b)
        f.write(card_block)
    os.replace(tmp, out_path)
    if card_line:
        with open(out_path + '.card', 'w') as f:
            f.write(card_line + '\n')
    elif os.path.exists(out_path + '.card'):
        os.remove(out_path + '.card')
    last = first + len(src_blocks)
    with open(out_path + '.start', 'w') as f:
        f.write('\n'.join(starts) + '\n')
    print(f'test image: {out_path}')
    print(f'  product  {len(product)} B sha256 {sha256(product)}')
    print(f'  banner   TEST-IMAGE {tag}')
    print(f'  first test block {first}')
    if len(starts) == 1:
        print(f'  start line: {starts[0]}')
    else:
        print(f'  start lines: {len(starts)}, each typed after ok '
              f'(one is over {limit} characters)')
        for ln in starts:
            print(f'  start line: {ln}')
    print(f'  source blocks {len(src_blocks)} ({first + 1}..{first + len(src_blocks)})'
          if src_blocks else '  source blocks 0')
    for (v, w, fp), piece in zip(payloads, pay_pieces):
        print(f'  payload {os.path.basename(fp)}: {piece}')
    if card_line:
        print(f'  card line: {card_line}')


def verify(product_path, out_path):
    product = open(product_path, 'rb').read()
    with open(out_path, 'rb') as f:
        head = f.read(len(product))
    want, got = sha256(product), sha256(head)
    if want != got:
        print(f'FAIL: test image product part differs from {product_path}\n'
              f'  product   {want}\n  test.img  {got} (first {len(product)} B)')
        sys.exit(1)
    print(f'OK: test image product part = {product_path} ({want[:16]})')


def start_at(marker, product_path, img_path, out_path):
    """A start file for an image whose first read is meant to end in an abort
    (private TASK_X64_FIRST_LEAF 69r, owner ruling O1): IMG.start's lines with
    the THRU stopped before the one block that starts with MARKER, then a last
    typed line that reads the banner again (the launcher checks it in the last
    line's output) and from that block to the end."""
    product = open(product_path, 'rb').read()
    img = open(img_path, 'rb').read()
    lines = [ln for ln in open(img_path + '.start').read().splitlines() if ln.strip()]
    m = re.search(r'DECIMAL (\d+) (\d+) THRU$', lines[-1])
    if not m:
        sys.exit(f'make-test-image: --start-at: {img_path}.start does not end in a THRU')
    first, last = int(m.group(1)), int(m.group(2))
    hits = [first + i for i in range(1, last - first + 1)
            if img[len(product) + i * BLOCK:].startswith(marker.encode('ascii'))]
    if len(hits) != 1:
        sys.exit(f'make-test-image: --start-at: {marker!r} starts '
                 f'{"no block" if not hits else f"{len(hits)} blocks"} of {img_path}; '
                 f'it must start exactly one; nothing written')
    at = hits[0]
    if at < first + 2:
        sys.exit(f'make-test-image: --start-at: {marker!r} starts the first source '
                 f'block; nothing would be read before it')
    lines[-1] = lines[-1][:m.start()] + f'DECIMAL {first} {at - 1} THRU'
    lines.append(f'DECIMAL {first} {first} THRU {at} {last} THRU')
    limit = line_limit()
    for ln in lines:
        if len(ln) > limit:
            sys.exit(f'make-test-image: --start-at: a typed line is {len(ln)} '
                     f'characters, over the prompt\'s {limit}')
    with open(out_path + '.tmp', 'w') as f:
        f.write('\n'.join(lines) + '\n')
    os.replace(out_path + '.tmp', out_path)
    for ln in lines:
        print(f'  start line: {ln}')


def main(argv):
    if len(argv) == 3 and argv[0] == '--verify':
        verify(argv[1], argv[2])
    elif len(argv) == 5 and argv[0] == '--start-at':
        start_at(argv[1], argv[2], argv[3], argv[4])
    elif len(argv) >= 3 and argv[0] == '--card' and not argv[1].startswith('-'):
        build(argv[1], argv[2], argv[3:], card=True)
    elif len(argv) >= 2 and not argv[0].startswith('-'):
        build(argv[0], argv[1], argv[2:])
    else:
        sys.exit(__doc__)


if __name__ == '__main__':
    main(sys.argv[1:])
