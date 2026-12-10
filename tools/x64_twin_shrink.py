#!/usr/bin/env python3
"""x64_twin_shrink.py [--no-entry] OUT IN [PRIOR...] - the twin images' room (private
TASK_X64_FIRST_LEAF 65).

A units file (-t units64) or a sweep file repeats, word for word, block words
a program file already defines: a unit's block XUB-a has the same body as the
whole program's XQB-a. The twin images cannot hold both in the larger suites,
so a block word of IN whose body is the same text as a block word already
defined (in a PRIOR file or earlier in IN) is left out, and every later
reference to it names the word kept. A body that differs is kept as it is.
The words compiled are the same words; only their copies go. --no-entry
also leaves out the entry words (XU64-..., and X64-... in a sweep file):
the twin runs a unit through its table, and the sweep runs each program
through its table (XQ-SWR). --sweep (a sweep file, read inside a suite
before its cases) also renames its words, XQB- XQT- XQN- XUB- XUT- XUN- XUF-
to XSB- XST- XSN- XVB- XVT- XVN- XVF-, so that none of them hides a word of
the suite's own (a case's ' XQB-... finds the suite's word).
"""
import re
import sys

ENTRY = re.compile(r'^: XU?64-[0-9A-F]+ \( r9 r8 rdx rcx -- rax \)\n.*?;\n', re.M | re.S)
SWEEP = re.compile(r'\b(XQB|XQT|XQN|XUB|XUT|XUN|XUF)-')
SWEEPN = {'XQB': 'XSB', 'XQT': 'XST', 'XQN': 'XSN', 'XUB': 'XVB',
          'XUT': 'XVT', 'XUN': 'XVN', 'XUF': 'XVF'}
BLOCK = re.compile(r'^: (X[QUSV]B-[0-9A-F]+) \( -- next \)\n(.*?;)\n', re.M | re.S)


def main():
    args = sys.argv[1:]
    sweep = args[:1] == ['--sweep']
    noent = sweep or args[:1] == ['--no-entry']
    if noent:
        args = args[1:]
    out, src, priors = args[0], args[1], args[2:]
    seen = {}
    for p in priors:
        for m in BLOCK.finditer(open(p).read()):
            seen.setdefault(m.group(2), m.group(1))
    text = open(src).read()
    if sweep:
        text = SWEEP.sub(lambda m: SWEEPN[m.group(1)] + '-', text)
    alias = {}
    parts = []
    pos = 0
    for m in BLOCK.finditer(text):
        parts.append(text[pos:m.start()])
        body = m.group(2)
        name = m.group(1)
        if body in seen and seen[body] != name:
            alias[name] = seen[body]
        elif body in seen:
            pass
        else:
            seen[body] = name
            parts.append(': %s ( -- next )\n%s\n' % (name, body))
        pos = m.end()
    parts.append(text[pos:])
    res = ''.join(parts)
    if alias:
        pat = re.compile(r"(?<=' )(%s)\b" % '|'.join(map(re.escape, alias)))
        res = pat.sub(lambda m: alias[m.group(1)], res)
    if noent:
        res = ENTRY.sub('', res)
    open(out, 'w').write(res)


if __name__ == '__main__':
    main()
