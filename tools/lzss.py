#!/usr/bin/env python3
"""lzss.py - pack the boot's embedded stream, and unpack it again.

The kernel carries the stream packed and expands it at boot (forth.asm,
embed_expand).  The packed file:

  +0  cell  the raw stream's size in bytes
  +4  cell  the raw stream's sum: for each byte, sum = rol(sum, 1) + byte,
            in 32 bits, from 0
  +8  items, under one flag byte per eight (bit 0 first):
        flag 1  one byte, as it is
        flag 0  two bytes, low first, as a 16-bit number n: copy
                (n >> 12) + 3 bytes from (n & FFFh) + 1 bytes back

pack() chooses the items that give the fewest bytes (worked out from the
end of the stream backwards); among equals it takes the single byte, then
the nearest and shortest copy.  So the output depends on the input alone.
It always unpacks its own output and refuses to return it if that is not
the input.  No compression library is used.

  python3 tools/lzss.py pack <raw> <packed>
  python3 tools/lzss.py unpack <packed> <raw>
"""
import struct
import sys

MIN_LEN, MAX_LEN, MAX_BACK = 3, 18, 4096


def rotsum(data):
    s = 0
    for b in data:
        s = (((s << 1) | (s >> 31)) + b) & 0xFFFFFFFF
    return s


def _copies(d, i, n, head, prev):
    """The copies open at i: (length, distance), nearest first, each longer
    than the one before."""
    found, best = [], MIN_LEN - 1
    lim = min(MAX_LEN, n - i)
    j = head.get(d[i:i + MIN_LEN], -1) if lim >= MIN_LEN else -1
    while j >= 0 and i - j <= MAX_BACK:
        k = 0
        while k < lim and d[j + k] == d[i + k]:
            k += 1
        if k > best:
            best = k
            found.append((k, i - j))
            if k == lim:
                break
        j = prev[j]
    return found


def _items(d):
    n = len(d)
    head, prev, copies = {}, [-1] * n, [None] * n
    for i in range(n):
        copies[i] = _copies(d, i, n, head, prev)
        if i + MIN_LEN <= n:
            key = d[i:i + MIN_LEN]
            prev[i] = head.get(key, -1)
            head[key] = i
    cost = [0] * (n + 1)                # bits from i to the end
    pick = [None] * n                   # (length, distance); distance 0 = one byte
    for i in range(n - 1, -1, -1):
        c, p = 9 + cost[i + 1], (1, 0)
        lo = MIN_LEN
        for length, back in copies[i]:
            for k in range(lo, length + 1):
                if 17 + cost[i + k] < c:
                    c, p = 17 + cost[i + k], (k, back)
            lo = length + 1
        cost[i], pick[i] = c, p
    return pick


def pack(raw):
    pick, n = _items(raw), len(raw)
    out = bytearray(struct.pack('<II', n, rotsum(raw)))
    i = 0
    while i < n:
        at, flags = len(out), 0
        out.append(0)
        for bit in range(8):
            if i >= n:
                break
            length, back = pick[i]
            if back == 0:
                flags |= 1 << bit
                out.append(raw[i])
            else:
                out += struct.pack('<H', (back - 1) | (length - MIN_LEN) << 12)
            i += length
        out[at] = flags
    out = bytes(out)
    if unpack(out) != raw:
        raise SystemExit('lzss: the packed stream does not unpack to its input')
    return out


def unpack(packed):
    n, want = struct.unpack_from('<II', packed)
    out, p = bytearray(), 8
    while len(out) < n:
        flags = packed[p]
        p += 1
        for bit in range(8):
            if len(out) >= n:
                break
            if flags >> bit & 1:
                out.append(packed[p])
                p += 1
            else:
                w, = struct.unpack_from('<H', packed, p)
                p += 2
                back = (w & 0xFFF) + 1
                if back > len(out):
                    raise SystemExit('lzss: a copy from before the start')
                for _ in range((w >> 12) + MIN_LEN):
                    out.append(out[-back])
    if len(out) != n or p != len(packed):
        raise SystemExit(f'lzss: {len(out)} bytes from {p} of {len(packed)}, want {n} from all')
    if rotsum(out) != want:
        raise SystemExit('lzss: the sum does not match')
    return bytes(out)


if __name__ == '__main__':
    if len(sys.argv) != 4 or sys.argv[1] not in ('pack', 'unpack'):
        sys.exit(__doc__)
    with open(sys.argv[2], 'rb') as f:
        src = f.read()
    with open(sys.argv[3], 'wb') as f:
        f.write(pack(src) if sys.argv[1] == 'pack' else unpack(src))
