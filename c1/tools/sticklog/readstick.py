#!/usr/bin/env python3
"""
readstick.py - decode the LG C1 kernel stick log (task 42).

Reads the RAW region of a USB stick partition that the v78 kernel wrote to and
prints, in order, every boot stage it recorded and the final heartbeat. No
filesystem is involved on either side: the kernel writes raw sectors at a
fixed offset and this reads the same bytes back.

The last record printed is the last thing our kernel PROVABLY did. If the
heartbeat simply stops without a panic/die record, that is the signal: the
board was killed from outside the kernel, at a moment we can name to within
one heartbeat.

Usage:
  readstick.py <raw-file> [options]
  readstick.py --make-synthetic <out>      # a known-good image, for testing

Options:
  --base HEX     byte offset the log starts at (default 0x100000 = 1 MiB)
  --len  HEX     how many bytes to scan      (default 0x80000 = 512 KiB)
  --quiet        only print the summary lines
"""

import argparse
import os
import struct
import sys

MAGIC = b"REXSL2"
REC = 64
SECTOR = 512
PER_SECTOR = SECTOR // REC
DEFAULT_BASE = 0x100000
DEFAULT_LEN = 0x80000

KIND = {
    1: "STAGE",
    2: "HEARTBEAT",
    3: "OPEN-FAIL",
    4: "WRITE-FAIL",
    5: "VERIFY-FAIL",
    6: "PANIC",
    7: "DIE",
    8: "VERDICT",
    9: "FOUND",
    10: "NOIRQ",
}
VERDICT = {1: "no-device", 2: "write-failed", 3: "ok"}
RB = 0xA5A5A5A5

# struct rex_sl_rec, little-endian, packed - see include/linux/c1_sticklog.h
# 6s(6) B(1) B(1) I(4) I(4) 16s(16) then EIGHT I's (hz, build, err, sector,
# cost_j, sum, rb, pad) = 6+1+1+4+4+16+32 = 64 bytes exactly. Getting this
# count wrong is what the assert in decode() below exists to catch.
FMT = "<6sBBI I 16s " + "I" * 8
FIELDS = ("magic", "kind", "stage_id", "seq", "jiffies", "name", "hz",
          "build", "err", "sector", "cost_j", "sum", "rb", "pad")
assert struct.calcsize(FMT) == 64, "FMT is %d bytes, not 64" % struct.calcsize(FMT)
U32_FMT = "<13I"                        # w0..w12, the summed range


def checksum(w):
    """The kernel's additive checksum over w0..w12 plus w15 (pad).

    `w` is the full 16-word record. w13 is `sum` and w14 is `rb`; neither is
    covered, or a record could never validate itself.
    """
    assert len(w) == 16, "checksum() wants all 16 words, got %d" % len(w)
    return (sum(w[0:13]) + w[15]) & 0xFFFFFFFF


def decode(buf, base, length, quiet=False):
    """Yield every valid record found in buf, in sequence order."""
    found = []
    nslots = length // REC
    for slot in range(nslots):
        off = slot * REC
        raw = buf[off:off + REC]
        if len(raw) < REC:
            break
        if raw[0:6] != MAGIC:
            continue
        v = struct.unpack(FMT, raw)
        rec = dict(zip(FIELDS, v))
        if rec["rb"] != RB:
            continue
        w = list(struct.unpack(U32_FMT, raw[0:52]))       # w0..w12
        w += list(struct.unpack("<I", raw[52:56]))         # w13 = sum
        w += list(struct.unpack("<I", raw[56:60]))         # w14 = rb
        w += list(struct.unpack("<I", raw[60:64]))         # w15 = pad
        if checksum(w) != rec["sum"]:
            continue
        name = rec["name"].split(b"\x00")[0].decode("ascii", "replace")
        rec["name"] = name
        rec["slot"] = slot
        rec["phys_off"] = base + (slot // PER_SECTOR) * SECTOR + \
                          (slot % PER_SECTOR) * REC
        found.append(rec)

    found.sort(key=lambda r: r["seq"])
    if not found:
        return []

    hz = found[0]["hz"] or 250
    # t0 is the EARLIEST jiffies, not the first record's: records are sorted
    # by sequence, and a verdict or panic record can carry a smaller jiffies
    # value than the heartbeat that precedes it in the ring.
    t0 = min(r["jiffies"] for r in found)

    if not quiet:
        print("=" * 72)
        print("REX STICKLOG - %d record(s), HZ=%d, build=0x%02x"
              % (len(found), hz, found[0]["build"]))
        print("=" * 72)
        print("  %-5s %-12s %-16s %8s %9s %7s %6s"
              % ("SEQ", "KIND", "NAME", "T(s)", "SECTOR", "COST_j", "ERR"))
        print("  " + "-" * 68)
    for r in found:
        t = (r["jiffies"] - t0) / float(hz)
        if quiet:
            continue
        print("  %-5u %-12s %-16s %8.3f %9u %7u %6u"
              % (r["seq"], KIND.get(r["kind"], "?%d" % r["kind"]),
                 r["name"] or "-", t, r["sector"], r["cost_j"], r["err"]))

    stages = [r for r in found if r["kind"] == 1]
    hbs = [r for r in found if r["kind"] == 2]
    last = found[-1]

    print()
    print("-" * 72)
    print("SUMMARY")
    print("-" * 72)
    print("  records found      : %d" % len(found))
    print("  stage records      : %d" % len(stages))
    if stages:
        print("  stages reached     : %s"
              % " -> ".join(s["name"] for s in stages))
    else:
        print("  stages reached     : NONE - the kernel died before the first"
              " stage write, or the device was never found")
    # Which of the kernel's own stage names we have, versus which we expect.
    print("  last record        : seq=%u kind=%s name=%r at T+%.3f s"
          % (last["seq"], KIND.get(last["kind"], "?"), last["name"],
             (last["jiffies"] - t0) / float(hz)))
    if hbs:
        lh = hbs[-1]
        print("  last heartbeat     : seq=%u at T+%.3f s (jiffies %u)"
              % (lh["seq"], (lh["jiffies"] - t0) / float(hz), lh["jiffies"]))
        print("  heartbeats         : %d over %.3f s"
              % (len(hbs), (hbs[-1]["jiffies"] - hbs[0]["jiffies"]) / float(hz)))
    else:
        print("  last heartbeat     : NONE")
    if stages:
        print("  last STAGE reached : %r at T+%.3f s"
              % (stages[-1]["name"], (stages[-1]["jiffies"] - t0) / float(hz)))
    costs = [r["cost_j"] for r in found if r["kind"] != 8 and r["cost_j"]]
    if costs:
        print("  write cost         : min %u j, max %u j (n=%d)"
              % (min(costs), max(costs), len(costs)))
    v = [r for r in found if r["kind"] == 8]
    if v:
        # A verdict record's `err` is 0 on success. The kernel paints the
        # matching colour; this is the same fact, in the file.
        print("  verdict record    : present at seq=%u%s"
              % (v[-1]["seq"], " (err=%u)" % v[-1]["err"] if v[-1]["err"]
                 else " (no error)"))
    print()
    print("  READING:")
    if not stages:
        print("    No stage records at all. Either the logger never opened the")
        print("    device (look at the panel: MAGENTA = no /dev/sda1), or the")
        print("    kernel died before late_initcall. Check the panel verdict.")
    else:
        print("    The LAST STAGE above is the last place the kernel wrote a")
        print("    record. Anything that fails after it leaves no trace, which")
        print("    is what the heartbeat is for: if the last heartbeat is well")
        print("    after the last stage, the kernel was alive and doing timer")
        print("    work when it died.")
        if hbs and stages and hbs[-1]["seq"] > stages[-1]["seq"]:
            print("    Here the heartbeat runs past the last stage, so the")
            print("    kernel reached the initcall phase and kept running.")
    return found


def make_synthetic(path, base=DEFAULT_BASE):
    """Build a byte-exact known-good image, for testing the decoder itself."""
    names = ["entry", "setup_arch", "mm_init", "micom", "early", "core",
             "postcore", "arch", "subsys", "fs", "device", "late",
             "initcalls", "preinit"]
    state = {"seq": 0, "sectors": {}}

    def cur_sector(seq):
        return state["sectors"].setdefault(seq // PER_SECTOR,
                                           bytearray(SECTOR))

    def put(kind, stage_id, name, jiffies, err=0, cost=3):
        seq = state["seq"]
        off = (seq % PER_SECTOR) * REC
        rec = bytearray(REC)
        rec[0:6] = MAGIC
        rec[6] = kind
        rec[7] = stage_id
        struct.pack_into("<I", rec, 8, seq)
        struct.pack_into("<I", rec, 12, jiffies)
        nb = name.encode()[:15]
        rec[16:16 + len(nb)] = nb
        struct.pack_into("<I", rec, 32, 250)     # hz
        struct.pack_into("<I", rec, 36, 0x78)    # build
        struct.pack_into("<I", rec, 40, err)
        struct.pack_into("<I", rec, 44,
                         base // SECTOR + seq // PER_SECTOR)
        struct.pack_into("<I", rec, 48, cost)
        w = list(struct.unpack(U32_FMT, rec[0:52]))     # w0..w12
        w += [0, 0, 0]                                   # sum, rb, pad
        struct.pack_into("<I", rec, 52, checksum(w))
        struct.pack_into("<I", rec, 56, RB)
        cur_sector(seq)[off:off + REC] = rec
        state["seq"] = seq + 1

    for i, n in enumerate(names):
        put(1, i, n, 100 + i * 40, cost=2)
    for i in range(6):
        put(2, 0xFF, "heartbeat", 900 + i * 250, cost=4)
    put(8, 0xFF, "", 950, cost=0)
    put(6, 0xFF, "Kernel panic - not syncing: test", 1200, cost=5)

    nsect = (state["seq"] + PER_SECTOR - 1) // PER_SECTOR
    with open(path, "wb") as f:
        f.write(b"\xff" * base)          # whatever was there before
        # Sectors in ADDRESS ORDER, because that is the order a reader meets
        # them in and the slot index IS the position within this run.
        for i in range(nsect):
            f.write(bytes(state["sectors"].get(i, bytearray(SECTOR))))
        for _ in range(16 - nsect):       # pad the ring out with empty sectors
            f.write(b"\x00" * SECTOR)
    print("wrote %s (%d bytes, base 0x%x, %d records, %d sectors)"
          % (path, os.path.getsize(path), base, state["seq"], nsect))
    return state["seq"]


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("raw", nargs="?")
    ap.add_argument("--base", default=hex(DEFAULT_BASE))
    ap.add_argument("--len", dest="length", default=hex(DEFAULT_LEN))
    ap.add_argument("--quiet", action="store_true")
    ap.add_argument("--make-synthetic", metavar="OUT")
    a = ap.parse_args()

    if a.make_synthetic:
        make_synthetic(a.make_synthetic,
                       int(a.base, 0) if isinstance(a.base, str) else a.base)
        return 0
    if not a.raw:
        ap.print_help()
        return 2

    with open(a.raw, "rb") as f:
        f.seek(int(a.base, 0))
        buf = f.read(int(a.length, 0))
    if not buf:
        print("could not read %s at 0x%s" % (a.raw, a.base), file=sys.stderr)
        return 1
    recs = decode(buf, int(a.base, 0), len(buf), a.quiet)
    return 0 if recs else 1


if __name__ == "__main__":
    sys.exit(main())
