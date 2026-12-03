#!/usr/bin/env python3
"""mem-rows.py ARCHITECTURE.md: the memory map's rows as Forth, for the test
image (private TASK_S3A_FIRST_TRANSLATED_LEAF stage 1, owner 2026-11-30: the
program block's window is checked against the one reservations table, never
a hand-typed copy).

Reads the fenced block under "## Memory Map" and takes every row that starts
with an address range, `0xLO - 0xHI` (HI inclusive). Rows without one (the
VBE framebuffer, which has no fixed address) are not rows here. Prints

    CREATE MEM-ROWS lo , hi , ...   (hex, hi exclusive)
    n CONSTANT MEM-NROWS

in lines of at most 64 characters (a block line). Fails, printing nothing,
if the section, its block or any row is missing or a range runs backwards.
Standard library only.
"""
import re
import sys

ROW = re.compile(r'^(0x[0-9A-Fa-f]+)\s*-\s*(0x[0-9A-Fa-f]+)\s')


def rows(text):
    sec = text.split('\n## Memory Map\n', 1)
    if len(sec) != 2:
        sys.exit('mem-rows: FAIL: no "## Memory Map" section')
    body = sec[1].split('\n## ', 1)[0]
    blk = body.split('```')
    if len(blk) < 3:
        sys.exit('mem-rows: FAIL: no fenced block under "## Memory Map"')
    out = []
    for ln in blk[1].splitlines():
        m = ROW.match(ln)
        if m:
            lo, hi = int(m.group(1), 16), int(m.group(2), 16) + 1
            if hi <= lo:
                sys.exit(f'mem-rows: FAIL: a range runs backwards: {ln.strip()}')
            out.append((lo, hi))
    if not out:
        sys.exit('mem-rows: FAIL: no rows')
    return out


def hx(v):
    """A number for HEX: a leading 0 when its first digit is a letter, so it
    is never found as a word (owner ruling 2026-12-03)."""
    t = f'{v:X}'
    return '0' + t if t[0] in 'ABCDEF' else t


def main():
    rs = rows(open(sys.argv[1], encoding='utf-8').read())
    lines = ['\\ mem-rows.fth - made by tools/mem-rows.py from',
             '\\ docs/ARCHITECTURE.md\'s memory map: each row lo hi',
             '\\ (hi exclusive). Not edited by hand.',
             'HEX', 'CREATE MEM-ROWS']
    cur = ''
    for lo, hi in rs:
        item = f'{hx(lo)} , {hx(hi)} , '
        if len(cur) + len(item) > 62:
            lines.append(cur.rstrip())
            cur = ''
        cur += item
    if cur:
        lines.append(cur.rstrip())
    lines += [f'{hx(len(rs))} CONSTANT MEM-NROWS', 'DECIMAL']
    sys.stdout.write('\n'.join(lines) + '\n')


if __name__ == '__main__':
    main()
