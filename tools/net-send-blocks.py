#!/usr/bin/env python3
"""Send Forth blocks to a ForthOS machine over raw Ethernet (NET-DICT).

The dev-box end of NET-DICT's block transfer (forth/dict/net-dict.fth):
the machine runs NET-RECV-BLOCKS, this sends the blocks as EtherType 88B5
frames and ends with the done frame, which carries the number of data
frames sent, so the machine can print "Received N of M blocks".

Input is a .fth source file, cut into 1024-byte blocks the way the image
builder lays out source (16 lines of 64 characters, space padded): a new
vocabulary is written as source, and no image has to be built to send it.
A line over 64 characters is refused, not cut.  A definition must not run
across a block boundary (each block is LOADed on its own); --dry-run shows
where the boundaries fall.

    sudo python3 tools/net-send-blocks.py IFACE FILE.fth [--at BLK]
    python3 tools/net-send-blocks.py IFACE FILE.fth [--at BLK] --dry-run

--at       first block number on the machine (block BLK, BLK+1, ...);
           without it, the first free stretch of the image
--image    the built blocks image the machine boots (default
           build/blocks.img beside this script), read for its layout
--force    send to a range that is not free
--gap-ms   pause after each frame, in milliseconds (default 2)
--dst      destination MAC (default ff:ff:ff:ff:ff:ff, broadcast)
--dry-run  print the blocks and frames, send nothing (no root needed)

Free means: inside the image, not block 0, not a catalog block, not in
any catalog entry (tools/catalog_layout.py, the catalog the machine
reads) or reserved range (tools/write-catalog.py: settings, telemetry,
MIRROR, font), and all zero in the image.  A range that is not free is
refused, naming what it would hit, unless --force is given.

Frame (net-dict.fth): dst 6, src 6, type 88B5, command 2 (big-endian:
1 data, 3 done), block# 2, offset 2 (0), payload length 2, payload.
A data frame is 22 + 1024 = 1046 bytes; the done frame has block# = the
count, length 0, and is padded to 60 bytes.  Sending needs root
(AF_PACKET); the owner runs the sudo line.  Standard library only.
"""

import argparse
import importlib.util
import os
import socket
import struct
import sys
import time

ETHERTYPE = 0x88B5
CMD_BDATA = 1
CMD_BDONE = 3
BLOCK_SIZE = 1024
LINES = 16
COLS = 64
FRAME_MIN = 60


def source_to_blocks(text):
    """Cut source text into 1024-byte blocks, 16 lines of 64 characters."""
    lines = text.splitlines()
    for n, line in enumerate(lines, 1):
        if len(line) > COLS:
            raise ValueError(f'line {n} has {len(line)} characters; '
                             f'a block line holds {COLS}')
        if not line.isascii():
            raise ValueError(f'line {n} is not ASCII')
    while lines and not lines[-1].strip():
        lines.pop()
    if not lines:
        raise ValueError('no source lines')
    blocks = []
    for i in range(0, len(lines), LINES):
        chunk = lines[i:i + LINES]
        chunk += [''] * (LINES - len(chunk))
        blocks.append(''.join(l.ljust(COLS) for l in chunk).encode('ascii'))
    return blocks


TOOLS = os.path.dirname(os.path.abspath(__file__))


def _tool(name, file):
    spec = importlib.util.spec_from_file_location(
        name, os.path.join(TOOLS, file))
    mod = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(mod)
    return mod


def layout(image):
    """(blocks in the image, [(first, last, name)] taken, image bytes)."""
    catalog_layout = _tool('catalog_layout', 'catalog_layout.py')
    write_catalog = _tool('write_catalog', 'write-catalog.py')
    with open(image, 'rb') as f:
        data = f.read()
    detail = catalog_layout.read_catalog_detail(image)
    if not detail:
        raise ValueError(f'{image}: no catalog')
    taken = [(0, 0, 'block 0')]
    cat_last = max(v[2] for v in detail.values())
    taken.append((catalog_layout.CATALOG_BLK, cat_last, 'the catalog'))
    for label, r in (('settings', write_catalog.SETTINGS_RESERVED),
                     ('telemetry', write_catalog.TELEMETRY_RESERVED),
                     ('MIRROR', write_catalog.MIRROR_RESERVED),
                     ('font', write_catalog.FONT_RESERVED)):
        taken.append((r.start, r.stop - 1, f'the {label} reserve'))
    for name, (first, last, _) in detail.items():
        taken.append((first, last, name))
    return len(data) // BLOCK_SIZE, sorted(taken), data


def range_problems(at, n, nblocks, taken, data):
    """What blocks at..at+n-1 would hit; [] when the range is free."""
    last = at + n - 1
    out = []
    if at < 0 or last >= nblocks:
        out.append(f'the image has blocks 0..{nblocks - 1}')
    for first, end, name in taken:
        if first <= last and at <= end:
            out.append(f'{name} ({first}..{end})')
    if not out:
        used = [b for b in range(at, last + 1)
                if any(data[b * BLOCK_SIZE:(b + 1) * BLOCK_SIZE])]
        if used:
            out.append(f'blocks with content in the image: {used[0]}'
                       + (f' and {len(used) - 1} more' if len(used) > 1
                          else ''))
    return out


def first_free(n, nblocks, taken, data):
    for at in range(1, nblocks - n + 1):
        if not range_problems(at, n, nblocks, taken, data):
            return at
    return None


def frame(dst, src, cmd, blk, payload=b''):
    f = (dst + src + struct.pack('>HHHHH', ETHERTYPE, cmd, blk, 0,
                                 len(payload)) + payload)
    return f.ljust(FRAME_MIN, b'\0')


def parse_mac(s):
    b = bytes(int(x, 16) for x in s.split(':'))
    if len(b) != 6:
        raise ValueError(f'bad MAC {s!r}')
    return b


def iface_mac(iface):
    with open(f'/sys/class/net/{iface}/address') as f:
        return parse_mac(f.read().strip())


def main():
    ap = argparse.ArgumentParser(description=__doc__.split('\n')[0])
    ap.add_argument('iface')
    ap.add_argument('source')
    ap.add_argument('--at', type=int)
    ap.add_argument('--image', default=os.path.join(
        os.path.dirname(TOOLS), 'build', 'blocks.img'))
    ap.add_argument('--force', action='store_true')
    ap.add_argument('--gap-ms', type=float, default=2.0)
    ap.add_argument('--dst', default='ff:ff:ff:ff:ff:ff')
    ap.add_argument('--dry-run', action='store_true')
    a = ap.parse_args()

    try:
        with open(a.source, encoding='ascii', errors='strict') as f:
            blocks = source_to_blocks(f.read())
        dst = parse_mac(a.dst)
    except (OSError, ValueError) as e:
        sys.exit(f'net-send-blocks: {e}')
    try:
        nblocks, taken, data = layout(a.image)
    except (OSError, ValueError) as e:
        sys.exit(f'net-send-blocks: image {a.image}: {e}')
    if a.at is None:
        a.at = first_free(len(blocks), nblocks, taken, data)
        if a.at is None:
            sys.exit(f'net-send-blocks: no free stretch of {len(blocks)} '
                     f'blocks in {a.image}')
    else:
        hits = range_problems(a.at, len(blocks), nblocks, taken, data)
        if hits:
            msg = (f'blocks {a.at}..{a.at + len(blocks) - 1} are not free: '
                   + '; '.join(hits))
            if not a.force:
                sys.exit(f'net-send-blocks: {msg} (--force to send anyway)')
            print(f'net-send-blocks: --force: {msg}')
    last = a.at + len(blocks) - 1
    if a.at < 0 or last > 0xFFFF:
        sys.exit(f'net-send-blocks: blocks {a.at}..{last} do not fit '
                 f'the 16-bit block# field')

    if a.dry_run:
        src = bytes(6)
        try:
            src = iface_mac(a.iface)
        except (OSError, ValueError):
            pass
    else:
        try:
            src = iface_mac(a.iface)
        except (OSError, ValueError) as e:
            sys.exit(f'net-send-blocks: interface {a.iface}: {e}')

    frames = [frame(dst, src, CMD_BDATA, a.at + i, b)
              for i, b in enumerate(blocks)]
    frames.append(frame(dst, src, CMD_BDONE, len(blocks)))

    print(f'{a.source}: {len(blocks)} block(s), to blocks {a.at}..{last}')
    if a.dry_run:
        for i, b in enumerate(blocks):
            print(f'--- block {a.at + i} ---')
            for r in range(LINES):
                print(b[r * COLS:(r + 1) * COLS].decode('ascii').rstrip())
        for f in frames:
            cmd, blk, _, plen = struct.unpack('>HHHH', f[14:22])
            print(f'frame {len(f)} B: command {cmd} block# {blk} '
                  f'length {plen}')
        print('dry run: nothing sent')
        return

    s = socket.socket(socket.AF_PACKET, socket.SOCK_RAW)
    try:
        s.bind((a.iface, 0))
        for f in frames:
            s.send(f)
            time.sleep(a.gap_ms / 1000.0)
    finally:
        s.close()
    print(f'Sent {len(blocks)} data frame(s) and the done frame '
          f'(count {len(blocks)}) on {a.iface}')


if __name__ == '__main__':
    main()
