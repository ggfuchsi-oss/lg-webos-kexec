#!/bin/bash
# Read the c1 sticklog ring OFF THE STICK, on this PC, with no TV and no ssh.
#
# Use this when the TV is alive under our kernel (so stock webOS never comes
# back and `fire-usb2-v85.sh readstick` cannot run), or whenever the box is
# unreachable. The ring lives on the stick: pulling the stick and running this
# is always available, and it is strictly READ-ONLY - dd reads, nothing writes.
#
# usage: ./readstick-local.sh /dev/sdX1        (partition, the one with the ring)
#        ./readstick-local.sh /path/region.bin (already-dd'd region)
#
# Defaults match the fire: STICKOFF=0x100000 (sector 2048), STICKLEN=0x80000.
set -u
SRC=${1:?usage: $0 /dev/sdX1 | region.bin}
OFF=${REX_STICKOFF:-0x100000}
LEN=${REX_STICKLEN:-0x80000}
PARSER=$(dirname "$0")/c1-tools/sticklog/readstick.py
OUT=${REX_OUT:-$HOME/lgtv-usb/live-artifacts/local-$(date +%Y%m%d-%H%M%S)}

[ -f "$PARSER" ] || { echo "missing decoder $PARSER"; exit 1; }
OFF_DEC=$(printf '%d' "$OFF")
LEN_DEC=$(printf '%d' "$LEN")
mkdir -p "$OUT"

if [ -b "$SRC" ]; then
  # Refuse the obvious footguns before touching anything.
  case "$SRC" in
    /dev/sda2) echo "REFUSING: $SRC is the firmware dump partition."; exit 1 ;;
    /dev/sd[a-z]1|/dev/sd[a-z][0-9]|/dev/sd[a-z]) : ;;
  esac
  if lsblk -no MOUNTPOINT "$SRC" 2>/dev/null | grep -q .; then
    echo "REFUSING: $SRC is mounted. Unmount it first (read-only read of a mounted"
    echo "          partition can return stale cache)."; exit 1
  fi
  # Sanity: a ring at 1 MiB needs the partition to be at least 1.5 MiB.
  SZ=$(blockdev --getsize64 "$SRC" 2>/dev/null || echo 0)
  if [ "$SZ" -lt $((OFF_DEC + LEN_DEC)) ]; then
    echo "REFUSING: $SRC is $SZ bytes, need at least $((OFF_DEC + LEN_DEC))."
    echo "          Is this the right partition? The ring is not here."
    exit 1
  fi
  echo "pulling $LEN_DEC bytes from $SRC at $OFF (READ-ONLY)"
  dd if="$SRC" of="$OUT/stick-region.bin" bs=512 \
     skip=$((OFF_DEC / 512)) count=$((LEN_DEC / 512)) 2>&1 | tail -2
else
  echo "using existing image $SRC"
  cp "$SRC" "$OUT/stick-region.bin" || exit 1
fi

GOT=$(stat -c%s "$OUT/stick-region.bin" 2>/dev/null || echo 0)
echo "have $GOT bytes (wanted $LEN_DEC)"
if [ "$GOT" -lt "$LEN_DEC" ]; then
  echo "*** short read - the ring may be truncated, but decoding anyway ***"
fi

# stick-region.bin ALREADY starts at $OFF, so the parser must seek 0.
echo "=== decoding ==="
python3 "$PARSER" "$OUT/stick-region.bin" --base 0 --len "$LEN_DEC"
RC=$?
echo
echo "raw region saved: $OUT/stick-region.bin"
echo "uptime: subtract INITIAL_JIFFIES (4294937296) from the jiffies column,"
echo "        mask to 32 bits, divide by HZ=100. The T(s) column is raw."
exit $RC
