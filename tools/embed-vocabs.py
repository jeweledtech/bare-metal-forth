#!/usr/bin/env python3
"""
embed-vocabs.py — Strip comments from .fth files and produce a NUL-terminated
binary blob suitable for embedding in the kernel.

Strips:
  - backslash comment lines (to end of line)
  - parenthesized comment blocks (inline stack effects)
  - Newlines → spaces
  - Multiple spaces → single space

The output is a compact Forth token stream that the kernel's INTERPRET
can evaluate directly. No block-format structure needed.

Usage:
    python3 tools/embed-vocabs.py output.bin file1.fth file2.fth ...
"""

import os
import sys
import re

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import lzss


# Standalone init calls to strip from embedded source.
# These are lines that consist of ONLY this word (no colon def).
# CALIBRATE-DELAY hangs on some real hardware; print messages are noise.
STRIP_INIT_CALLS = {'HARDWARE-INIT', 'PM-INFO'}


def strip_comments(source, fname='<source>'):
    """Strip comments and standalone init calls from Forth source.

    An unclosed ( on a line is a hard build error, not a silent
    truncation.  Two real failure shapes route through that path:
    a ( ) stack comment wrapped across lines leaks its continuation
    into the boot token stream as live tokens (2026-09-03: leaked
    '-- b d f -1 | 0 )' wedged boot before the prompt), and a (
    used as a word argument (CHAR ( / ' () gets the rest of its
    line silently dropped.  The same source text has two parsers
    with different comment rules -- only failing closed here keeps
    them agreeing.  ( inside ." / S" strings is exempt: the string
    state machine below passes it verbatim.
    """
    lines = source.split('\n')
    result_lines = []

    for lineno, line in enumerate(lines, 1):
        stripped = line.strip()

        # Skip standalone auto-init calls (but keep colon defs like ": HARDWARE-INIT")
        if stripped in STRIP_INIT_CALLS:
            continue

        # Skip pure \ comment lines
        stripped = line.lstrip()
        if stripped.startswith('\\'):
            continue

        # Remove trailing \ comments (not inside ." strings)
        # Find \ that isn't inside a string
        out = []
        i = 0
        in_dot_quote = False
        in_s_quote = False
        while i < len(line):
            # Check for ." (dot-quote string start)
            if not in_dot_quote and not in_s_quote:
                if line[i:i+2] == '."':
                    out.append('."')
                    i += 2
                    in_dot_quote = True
                    continue
                if line[i:i+2] == 'S"' or line[i:i+2] == 's"':
                    out.append(line[i:i+2])
                    i += 2
                    in_s_quote = True
                    continue
                # Check for \ comment (must have space before or be at start)
                if line[i] == '\\' and (i == 0 or line[i-1] == ' ' or line[i-1] == '\t'):
                    break  # Rest of line is comment
                # Check for ( comment
                if line[i] == '(' and (i == 0 or line[i-1] == ' ' or line[i-1] == '\t'):
                    # Find matching )
                    j = line.find(')', i + 1)
                    if j >= 0:
                        i = j + 1
                        continue
                    else:
                        sys.exit(
                            f"embed-vocabs: {fname}:{lineno}: "
                            f"unclosed ( -- wrapped stack comment "
                            f"or ( as word argument; both diverge "
                            f"from interpreter semantics when "
                            f"embedded. Close it on one line or "
                            f"restructure.\n  {line.rstrip()}")
            elif in_dot_quote:
                if line[i] == '"':
                    in_dot_quote = False
                out.append(line[i])
                i += 1
                continue
            elif in_s_quote:
                if line[i] == '"':
                    in_s_quote = False
                out.append(line[i])
                i += 1
                continue

            out.append(line[i])
            i += 1

        result = ''.join(out).rstrip()
        if result:
            result_lines.append(result)

    return ' '.join(result_lines)


def drop_guards(tokens):
    """--unguard: the stream without its guards (a name after : kept).

    Removes each `v d EMBED-IF-CARD` and `[ v d ] EMBED-IF-CARD`, and
    each `}EMBED`; returns (tokens, guards, closes).
    """
    t, out, n, m = tokens.split(' '), [], 0, 0
    for i, w in enumerate(t):
        named = i > 0 and t[i - 1] == ':'
        if w == 'EMBED-IF-CARD' and not named:
            k = 4 if out[-1:] == [']'] else 2
            del out[-k:]
            n += 1
        elif w == '}EMBED' and not named:
            m += 1
        else:
            out.append(w)
    return ' '.join(out), n, m


def main():
    if len(sys.argv) < 3:
        print(__doc__)
        sys.exit(1)

    args, cards, card_as = sys.argv[1:], {}, None
    # --card PATH=VVVV:DDDD: PATH's text is compiled at boot only when
    # the PCI scan found that card (pci-enum.fth's EMBED-IF-CARD).
    # --card-as VVVV:DDDD=WWWW:EEEE (test images only, never the
    # product's): every guard on the first card tests for the second,
    # one QEMU has, so the card's text compiles as on the machine.
    # --unguard (test images only): no guard at all, every guarded
    # line compiled as before the guards (the card-present reference).
    unguard = False
    while args and args[0] in ('--card', '--card-as', '--unguard'):
        if args[0] == '--unguard':
            unguard, args = True, args[1:]
            continue
        if args[0] == '--card':
            path, ids = args[1].split('=')
            v, d = ids.split(':')
            cards[path] = (v, d)
        else:
            card_as = [x.split(':') for x in args[1].split('=')]
        args = args[2:]
    if unguard and (cards or card_as):
        sys.exit('embed-vocabs: --unguard with --card or --card-as')
    output_file = args[0]
    input_files = args[1:]

    all_tokens, card_as_n, unguard_n = [], 0, 0
    for fpath in input_files:
        with open(fpath, 'r') as f:
            source = f.read()
        tokens = strip_comments(source, fname=fpath)
        if tokens and fpath in cards:
            v, d = cards[fpath]
            if card_as and [v, d] == card_as[0]:
                (v, d), card_as_n = card_as[1], card_as_n + 1
            tokens = (f'BASE @ HEX {v} {d} ROT BASE ! EMBED-IF-CARD '
                      + tokens + ' }EMBED')
        if tokens and unguard:
            tokens, n, m = drop_guards(tokens)
            if n != m:
                sys.exit(f'embed-vocabs: --unguard: {fpath}: {n} guards, '
                         f'{m} }}EMBED')
            unguard_n += n
        if tokens and card_as:
            (v, d), (w, e) = card_as
            tokens, n = re.subn(
                rf'(?<!\S){v} {d}( \])? EMBED-IF-CARD(?!\S)',
                rf'{w} {e}\1 EMBED-IF-CARD', tokens)
            card_as_n += n
        if tokens:
            all_tokens.append(tokens)

    if card_as and card_as_n == 0:
        sys.exit(f'embed-vocabs: --card-as: no guard on '
                 f'{":".join(card_as[0])} in the stream')
    if unguard:
        print(f'  --unguard: {unguard_n} guards removed')
    if card_as:
        print(f'  --card-as: {card_as_n} guards on {":".join(card_as[0])} '
              f'test for {":".join(card_as[1])}')
    combined = ' '.join(all_tokens)

    # Collapse multiple spaces
    combined = re.sub(r'  +', ' ', combined).strip()

    # Write as NUL-terminated binary
    data = combined.encode('ascii') + b'\x00'

    with open(output_file, 'wb') as f:
        f.write(data)

    print(f"Embedded vocab binary: {output_file}")
    print(f"  Input files: {', '.join(input_files)}")
    print(f"  Token stream: {len(combined)} bytes")
    print(f"  Output (with NUL): {len(data)} bytes")

    # The kernel carries the stream packed: <name>.lzs beside <name>.bin
    # (forth.asm takes the .lzs name from EMBED_FILE the same way).
    # lzss.pack unpacks its own output and refuses if it is not the input.
    if output_file.endswith('.bin'):
        packed_file = output_file[:-4] + '.lzs'
        packed = lzss.pack(data)
        with open(packed_file, 'wb') as f:
            f.write(packed)
        print(f"  Packed: {packed_file}, {len(packed)} bytes")
    else:
        print("  Not packed: the output is not named *.bin")


if __name__ == '__main__':
    main()
