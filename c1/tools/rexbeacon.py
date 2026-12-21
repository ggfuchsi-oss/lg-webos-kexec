#!/usr/bin/env python3
"""rexbeacon.py - decode the LG C1 stage-beacon records (task 36).

Reads the raw dumps taken by `fire-usb2-v76.sh readbeacon` and prints, per
sink, every 64-byte record the custom kernel managed to leave behind.

Record layout (16 little-endian words, 64 bytes), written by
rex_beacon_record() in init/main.c:

  w0  magic 0x42363752 ("R76B")
  w1  sink tag        w8  jiffies when written      w12 0x00000000 invalidate
  w2  slot            w9  sink base phys            w13 checksum of w0..w12
  w3  stage id        w10 build id 0x76             w14 0xA5A5A5A5 readback
  w4-7 stage name (16 bytes ASCII, NUL padded)     w15 0
                     w11 HZ

At sink_base + 0x800 the 250 ms heartbeat: w0 = seq, w1 = seq, w2 = jiffies
(two copies of the counter so a torn write is visible).

Usage:
  rexbeacon.py [--label TEXT] --sink NAME=FILE [--sink NAME=FILE ...]
"""

import argparse
import struct
import sys

MAGIC = 0x42363752
RB = 0xA5A5A5A5
STRIDE = 64
SLOTS = 16
HB_OFF = 0x800


def u32s(buf):
    n = len(buf) // 4
    return list(struct.unpack("<%dI" % n, buf[: n * 4]))


def load_words(path):
    """Binary dump, or the text form `devmem` produces on the TV (one
    "<addr> <value>" line per word, value in hex)."""
    with open(path, "rb") as f:
        raw = f.read()
    if raw[:2] != b">#":  # not our marker -> plain binary dump
        return u32s(raw)
    words = []
    for line in raw.decode("latin1").splitlines():
        if line.startswith("#") or line.startswith(">#") or not line.strip():
            continue
        v = line.split()[-1].strip().lstrip("0x").lstrip("0X")
        words.append(int(v, 16) if v else 0)
    return words


def decode_record(w, base):
    """Return a dict if words w[0:16] look like one of ours, else None."""
    if len(w) < 16:
        return None
    magic, tag, slot, sid = w[0], w[1], w[2], w[3]
    name = struct.pack("<4I", w[4], w[5], w[6], w[7]).split(b"\0")[0]
    jiffies, phys, build, hz = w[8], w[9], w[10], w[11]
    inval, csum, rb = w[12], w[13], w[14]
    if magic != MAGIC:
        return None
    return dict(tag=tag, slot=slot, sid=sid, name=name.decode("latin1"),
                jiffies=jiffies, phys=phys, build=build, hz=hz,
                inval=inval, csum=csum, rb=rb,
                csum_ok=((sum(w[0:13]) & 0xFFFFFFFF) == csum),
                clean=(inval == 0 and rb == RB))


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--sink", action="append", default=[],
                    metavar="NAME=FILE", help="a sink dump")
    ap.add_argument("--label", default="", help="heading for this dump set")
    a = ap.parse_args()
    if not a.sink:
        ap.error("need at least one --sink NAME=FILE")

    if a.label:
        print("=" * 72)
        print(a.label)
        print("=" * 72)

    winners = []
    losers = []
    for spec in a.sink:
        name, _, path = spec.partition("=")
        try:
            w = load_words(path)
        except OSError as e:
            print("\n### sink %-10s : CANNOT READ %s (%s)" % (name, path, e))
            continue
        print("\n### sink %-10s  (%d words read)" % (name, len(w)))

        recs = []
        for slot in range(SLOTS):
            off = slot * STRIDE // 4
            rec = decode_record(w[off:off + 16], name)
            if rec:
                recs.append(rec)
                secs = ("%8.2f s" % (rec["jiffies"] / float(rec["hz"]))
                        if rec["hz"] else "        ?")
                flags = []
                if not rec["csum_ok"]:
                    flags.append("CKSUM-BAD")
                if not rec["clean"]:
                    flags.append("NOT-CLEAN(inval=%08x rb=%08x)"
                                 % (rec["inval"], rec["rb"]))
                print("  slot %2d  id %2d  %-12s jiffies %-10u %s  %s"
                      % (rec["slot"], rec["sid"], rec["name"] or "-",
                         rec["jiffies"], secs, " ".join(flags) or "ok"))
            elif any(w[off:off + 16]):
                recs.append(rec)
                print("  slot %2d  NON-ZERO, NOT OURS: %s"
                      % (slot, " ".join("%08x" % x for x in w[off:off + 4])))
        if not recs:
            print("  (all %d slots zero: this sink was never written by our"
                  " kernel, or stock wiped it)" % SLOTS)

        hb = w[HB_OFF // 4:HB_OFF // 4 + 3]
        hb_ok = (len(hb) == 3 and (hb[0] & 0xF0000000) == 0xC0000000)
        if any(hb):
            seq, seq2, jif = (list(hb) + [0, 0, 0])[:3]
            torn = " TORN-PAIR" if seq != seq2 else ""
            hz = next((r["hz"] for r in recs if r and r["hz"]), 0)
            secs = ("  (%8.2f s of kernel life)" % (jif / float(hz))) if hz else ""
            print("  HEARTBEAT%s seq=%u%s jiffies=%u%s"
                  % ("" if hb_ok else " NOT-OURS", seq & 0x0FFFFFFF,
                     torn, jif, secs))
        else:
            hb_ok = False
            print("  HEARTBEAT: zero - the pet timer never stamped this sink"
                  " (or stock wiped it)")

        if [r for r in recs if r] or hb_ok:
            winners.append(name)
        elif recs:
            losers.append(name)

    print()
    if losers:
        print("SINKS WITH NON-ZERO CONTENT THAT IS NOT OURS (stock overwrote"
              " them): %s" % ", ".join(losers))
    if winners:
        print("SINKS WITH DATA: %s" % ", ".join(winners))
        print("=> These survive a reset + a stock webOS boot. Use one of them"
              " as the channel;")
        print("   re-run with rex_logdump=<that phys> to get the printk text"
              " back as well.")
    else:
        print("SINKS WITH DATA: none.")
        print("=> Either the kernel never reached mm_init (the first stage"
              " that can stamp),")
        print("   or every one of these addresses is wiped by stock before"
              " port 2222 answers.")
        print("   The panel / btime evidence is what separates the two; see"
              " the report.")
    return 0


if __name__ == "__main__":
    sys.exit(main())
