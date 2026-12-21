#!/bin/bash
# fire-usb2-v85.sh — fire script for Image-lg1k-v85-crumbmirror (task 303).
# A COPY of fire-usb2-v84.sh with ONE added tag (v85): boot_crumb_live() now
# mirrors every stage onto the STICK as well as the SoC scratch registers,
# and stages that fire before /dev/sda1 opens are queued in RAM instead of
# dropped. The SoC crumbs read back 0 after a board reset, so the stick is
# the only channel that outlives the crash. Same cmdline as v82/v83/v84.
#
# ----- inherited header follows -----
# fire-usb2-v80.sh — fire script for Image-lg1k-v80-sector (task 303).
# v80 = v79 + the sector-preserve fix (emit reads the sector, patches its
# 64-byte slot, writes it back, so the other 7 records survive) + the SP805
# unlock offset fix (0x0C0 -> 0xC00). It also zeroes the log region before
# staging, because RMW would otherwise keep records from an earlier boot.
#
# v79 = v78 + the two root-cause fixes found by task 303 (notes/303-analysis.md):
#   1. CONFIG_CMDLINE_FORCE was y with CONFIG_CMDLINE="panic=5 loglevel=0".
#      That silently discarded EVERY fire's command line, so nouserinit,
#      rex_sticklog=1, rex_stickdev, rex_stickoff, clk_ignore_unused and all
#      rex_* params never took effect on any earlier image. v79 has
#      CMDLINE="" and FORCE unset, so the cmdline below is live for the
#      FIRST time.
#   2. the logger opened the stick by PATH (/dev/sda1), which can never
#      resolve (devtmpfs is never mounted, /init never runs). v79 finds the
#      partition in the block class by name and opens it by dev_t
#      (blkdev_get_by_dev).
# THIS FILE IS A COPY of fire-usb2-v78.sh; the live v78 script is untouched.
# The only v79 changes are the header, the `v79` tag, and the readstick
# --base fix (the region pulled is already at $STICKOFF, so the parser must
# be given --base 0 or it seeks past EOF).
#
# THIS IS A COPY of fire-usb2-v77.sh, which is itself a copy of fire-usb2.sh.
# The live scripts are never edited: other workers may be using them. The only
# task-42 changes to the v77 body are marked "TASK 42"; everything else is
# task 41 / task 36 code inherited verbatim.
#
# WHY v78 EXISTS
# --------------
# v77's logger lived in /init. The v77 fire then PROVED that /init NEVER RUNS:
# the panel showed "REX OS" and the green log (late_initcall_sync) and NEITHER
# of the logger's verdict colours, which means the logger never executed. So
# task 42's logger is IN THE KERNEL (init/rex_sticklog.c) and is hooked into
# every boot stage and the 250 ms pet timer. This script's job for v78 is
# therefore: fire it, and read the records back.
#
# What is new here, over v77:
#   1. the `v78` tag. Same DTB default as v77 (fdt-nomap1.dtb - with the full
#      stock dtb the framebuffer is no-map and every paint is a silent no-op,
#      so the whole verdict is invisible), plus:
#        nouserinit      MANDATORY for v78. drivers/soc/lg1k/usb.c registers
#                        the EHCI/OHCI/xHCI platform devices and
#                        drivers/usb/storage registers usb-storage from the
#                        "USB" user-initcall GROUP, and the only thing that
#                        runs that group without userspace is `nouserinit`
#                        (do_user_initcalls_setup, a device_initcall). Since
#                        /init never runs, without nouserinit the USB bus
#                        NEVER comes up and there is no /dev/sda1 at all.
#        rex_sticklog=1  the kernel-side logger on.
#   2. `readstick` — REWRITTEN. Task 41's readstick pulled a /init-written
#      header+payload. This one pulls the raw 512 KiB region the KERNEL wrote
#      (at REX_STICKOFF, default 1 MiB) and decodes the 64-byte stage records
#      with c1-tools/sticklog/readstick.py, printing the ordered stage list
#      and the final heartbeat. READ-ONLY, no mount, no filesystem.
#   3. `stickinfo` — REWRITTEN, and it now GATES the fire. Measured on the TV
#      on 2026-09-27: sda1 is not empty, it starts with an ISO9660 volume
#      descriptor (volume id ARCH_202607) whose declared size is LARGER than
#      the partition, i.e. a full DVD image is on the stick. A v78 fire writes
#      512 KiB at $REX_STICKOFF and WILL corrupt that image. sda2 (the LG
#      firmware dump) is never touched - the kernel's own allowlist refuses it
#      before opening anything, and this script refuses it too.
#
# Usage:
#   ./fire-usb2-v80.sh stickinfo               # READ-ONLY. What is on the stick?
#   ./fire-usb2-v80.sh display-check           # READ-ONLY. Is the panel scanning FB?
#   ./fire-usb2-v80.sh bootbase                # READ-ONLY. stock btime, for B.
#   ./fire-usb2-v80.sh readstick               # READ-ONLY. Decode the log.
#   ./fire-usb2-v80.sh probe                   # takeover only + prove it took. No kexec.
#   ./fire-usb2-v80.sh stage  v80              # stage + kexec -l, then STOP
#   ./fire-usb2-v80.sh fire   v80              # the above, then `kexec -e`
#   ./fire-usb2-v80.sh restore                 # hand the panel back to webOS
#
# WHAT THE PANEL SHOULD SHOW, in order, for a healthy v78 fire:
#   red "REX OS"                     paging_init ran.
#   dark grey + green USB lines      late_initcall_sync(rex_usblog_init) ran.
#   CYAN   "REX STICKLOG"            /dev/sda1 was found AND a write was
#                                    VERIFIED BY READBACK. Logging works.
#   BLUE / GREEN held 25 s           die() / panic() - the last word is on the
#                                    stick too, as a PANIC/DIE record.
#   then stock.
#   YELLOW "REX STICKLOG"            the device was found but the write failed.
#   MAGENTA "REX STICKLOG"           /dev/sda1 never appeared within 20 s.
#                                    There is no file to read; that IS the finding.
#   none of cyan/yellow/magenta      the kernel died before the verdict could
#                                    be painted, i.e. before late_initcall.
#
# NOTE the ordering: the green kernel log is painted at late_initcall_sync and
# the stick verdict necessarily comes later (the stick cannot exist before the
# USB bus comes up). The verdict is the LAST full-screen colour before the
# reset, which is the one to report.
#
# Override any part with env vars, e.g.
#   REX_STICKDEV=/dev/sdb1 REX_STICKOFF=0x800000 REX_STICKCONFIRM=1 \
#     ./fire-usb2-v80.sh fire v79
#
# THIS IS A COPY of fire-usb2.sh. The live script is never edited: another
# worker may be using it. Everything in here that is not a task-36 addition
# is byte-identical to fire-usb2.sh as of 2026-09-27 12:50.
#
# Task 36 added three things:
#   1. the `v76` tag,
#   2. `readbeacon` — READ-ONLY. Pulls every candidate stage-beacon sink out
#      of the TV with physdump/devmem and decodes the 64-byte records our
#      kernel left there. This is the answer to "how far did the kernel get",
#      and it also says WHICH of the addresses is a usable channel.
#   3. `census` — READ-ONLY. The same dumps taken BEFORE a fire, so the
#      post-reset read can be compared against what stock already had at
#      each address. Without this baseline, "the record is gone" is
#      indistinguishable from "our kernel never wrote it".
#
# It also adds REX_NOTAKEOVER=1, which skips the display takeover. The
# takeover is the one variable that differs between the Sep 13 fires (which
# the director believes reset at ~15 s) and today's v65 control fires (which
# demonstrably do), and for a beacon fire the panel tells us nothing anyway.
#
# NOTHING here fires by itself except the `fire` mode, and that only runs
# `kexec -e` after proving kexec_loaded=1. Recovery is a power-cycle; all
# work is RAM-resident.
#
# Usage:
#   ./fire-usb2-v76.sh display-check            # READ-ONLY. What is the panel scanning?
#   ./fire-usb2-v76.sh census                  # READ-ONLY. Baseline dump of the beacon sinks.
#   ./fire-usb2-v76.sh readbeacon               # READ-ONLY. Decode the beacon after a fire.
#   ./fire-usb2-v76.sh bootbase                 # READ-ONLY. stock btime, for the B calculation.
#   ./fire-usb2-v76.sh probe                    # takeover only + prove it took. No kexec.
#   ./fire-usb2-v76.sh stage  <tag>             # stage + kexec -l, then STOP
#   ./fire-usb2-v76.sh fire   <tag>             # the above, then `kexec -e`
#   ./fire-usb2-v76.sh restore                  # hand the panel back to webOS safely
#
# Tags: v51 v65 v70 v71 v72 v73 v74 v75 v76.
# Override any part with env vars, e.g.
#   REX_CMDLINE_EXTRA="rex_beacon=1" REX_NOTAKEOVER=1 ./fire-usb2-v76.sh fire v76
set -u

TV=${TV:-192.168.2.30}
KEY=${KEY:-$HOME/.ssh/id_ed25519}
D=${D:-$HOME/lgtv-usb/deploy}
DTB=${DTB:-$D/fdt-nomap1.dtb}   # stock dtb MINUS the one `no-map` line on
                                # kdrv_buffer1 (md5 1ab7897868025a5f48b40671fe35f8be).
                                # task 41's whole control surface is a panel
                                # paint, and with the full stock dtb that buffer
                                # is unmapped so every paint is a silent no-op.
                                # Override DTB=$D/fdt.dtb to reproduce the
                                # "nothing is ever visible" failure on purpose.
FB=${FB:-0x57418000}            # raw-ARGB scanout address
CMD_EXTRA=${REX_CMDLINE_EXTRA:-}
# TASK 42: the USB device the KERNEL writes the log to, and where. The kernel
# (init/rex_sticklog.c) has its own allowlist: it refuses anything that is not
# /dev/sd<X>1 before it opens or writes anything, so /dev/sda2 - the user's LG
# firmware dump - is never touched. The checks here are the same rule applied
# before the fire, so a typo is caught by this script and not by the kernel.
STICKDEV=${REX_STICKDEV:-/dev/sda1}
STICKOFF=${REX_STICKOFF:-0x100000}   # MUST match the kernel's rex_stickoff
STICKLEN=${REX_STICKLEN:-0x80000}    # 512 KiB = the whole 1024-sector ring
STICKCAP=${REX_STICKCAP:-8388608}   # 8 MB, task 41's /init cap; unused by v78
PARSER=${REX_PARSER:-$HOME/lgtv-usb/c1-tools/sticklog/readstick.py}
PHYSDUMP=${PHYSDUMP:-$HOME/lgtv-usb/c1-tools/physdump/physdump}
REDBLOCK=${REDBLOCK:-$HOME/lgtv-usb/c1-tools/probe/redrow-page.bin}
# Visible probe mark: 1024 x 256 px opaque red, top-left of the raw-ARGB
# buffer. 1024 px = 4096 bytes = exactly one page, and $FB is page aligned,
# so each row is a single `dd bs=4096 seek=<page>` with no byte-offset
# arithmetic on the TV (busybox dd has no seek_bytes). PROBE_H is the number
# of rows; the block is PROBE_H*4096 bytes tall.
PROBE_H=${PROBE_H:-256}

# ---- task 36: the stage-beacon sinks. MUST stay in step with
# ---- rex_beacon_sinks[] in init/main.c and with c1-tools/rexbeacon/rexbeacon.py.
# Each entry is "name phys [mmio]". The seven DRAM sinks are inside the System
# RAM ranges live stock /proc/iomem reports, which are the only places a stock
# read can reach; the mmio sink is the micom mailbox page, read with devmem
# because physdump mmaps /dev/mem and MMIO does not go through that path.
# The addresses are measured, not guessed - see the comment above
# rex_beacon_sinks[] in init/main.c and §2/§3 of the task 36 report.
# 0x34000000 is deliberately absent: it is not decodable (bus error from
# stock) and a stamp there would abort the kernel.
BEACON_SINKS=${BEACON_SINKS:-"band-lo 0x82400000|band-1 0x84000000|band-2 0x8b400000|band-3 0x96000000|band-4 0xa0000000|band-hi 0xa7000000|old-pick 0xbff00000"}
BEACON_MICOM=0xf0004400
BEACON_SPAN=0x1000          # one page per DRAM sink
BEACON_PARSER=${BEACON_PARSER:-$HOME/lgtv-usb/c1-tools/rexbeacon/rexbeacon.py}

# --- a self-named `ssh` MUST use `command ssh`, or it recurses forever --------
ssh()  { command ssh -o StrictHostKeyChecking=no -o ConnectTimeout=10 -o BatchMode=yes -i "$KEY" -p 2222 "root@$TV" "$@"; }
xfer() { scp -q -o StrictHostKeyChecking=no -o ConnectTimeout=10 -i "$KEY" -P 2222 "$1" "root@$TV:$2"; }
xback(){ scp -q -o StrictHostKeyChecking=no -o ConnectTimeout=10 -i "$KEY" -P 2222 "root@$TV:$1" "$2"; }
# every remote command runs under the TV's own busybox timeout (GNU `timeout N`
# does NOT work there; the busybox one wants `-t N`)
# $* not $1: task 29. With $1 every multi-word call silently lost its
# arguments, i.e. `t cat /proc/lg/fbdev/fb0/fbmem` ran a bare `cat` and
# `t /tmp/kexec-aarch64 -l /tmp/Image ...` ran kexec with no arguments.
t()    { ssh "timeout -t 12 $*"; }

die() { echo "*** ABORT: $*" >&2; exit 1; }

# Task 29. Live stock /proc/iomem, top level:
#   00000000-337fffff System RAM
#   47800000-7cffffff System RAM
#   80000000-bfffffff System RAM
# 0x33800000..0x477fffff - the dtb's no-map /mem_reserve window kdrv_buffer1,
# which the crash log lives in - is therefore NOT in the linear map and has no
# __va() mapping. `dd if=/dev/mem` there passes valid_phys_addr_range() (which
# only checks < high_memory) and then copies through __va(), i.e. it faults
# inside STOCK webOS. Refuse every such address; physdump (mmap) is the way.
mem_guard() {
  local a n e
  a=$(($1)); n=$(($2)); e=$((a + n - 1))
  for r in "0 0x337fffff" "0x47800000 0x7cffffff" "0x80000000 0xbfffffff"; do
    set -- $r
    if (( a >= $1 && e <= $2 )); then return 0; fi
  done
  die "0x$(printf %x "$a")..0x$(printf %x "$e") is not inside a linear-mapped RAM range.
    read()/dd on /dev/mem there faults in STOCK webOS. Use physdump (it mmaps),
    or pick an address inside the framebuffer."
}

case "${1:-}" in
  probe|stage|fire|readlog|restore|display-check|bootbase|readbeacon|census|readstick|readmarks|stickinfo|rmmodscript|rmmodlog) MODE=$1; shift ;;
  *) sed -n '2,50p' "$0"; exit 1 ;;
esac
TAG=${1:-}
PHYS=${1:-0x34000000}

case "$MODE:$TAG" in  # ---- the Sep 13 "last known good" control: NO nouserinit, USB chain in the
  # ---- user-initcall group (so it never runs) — the pipeline v65 actually used.
  # ---- v51: the one build the user SAW paint "REX OS" (2026-09-13 01:51, stock dtb). Positive control.
  fire:v51|stage:v51)
    IMG=$D/Image-lg1k-v51-faultpaint
    CMDLINE="console=ttyAMA0,115200n81 earlycon=pl011,0xfe000000 panic=10" ;;
  fire:v65|stage:v65)
    IMG=$D/Image-lg1k-v65-usbdelay
    CMDLINE="console=ttyAMA0,115200n81 earlycon=pl011,0xfe000000 loglevel=8 clk_ignore_unused panic=90" ;;
  fire:v70|stage:v70)
    IMG=$D/Image-lg1k-v70-usbprobe
    CMDLINE="console=ttyAMA0,115200n81 earlycon=pl011,0xfe000000 loglevel=8 clk_ignore_unused usbcore.wisa=1 nouserinit panic=10 rex_usblog=12" ;;
  fire:v71|stage:v71)
    IMG=$D/Image-lg1k-v71-usbinit-stock
    CMDLINE="console=ttyAMA0,115200n81 earlycon=pl011,0xfe000000 loglevel=8 clk_ignore_unused usbcore.wisa=1 panic=10 rex_usblog=12" ;;
  fire:v72|stage:v72)
    IMG=$D/Image-lg1k-v72-logdump
    CMDLINE="console=ttyAMA0,115200n81 earlycon=pl011,0xfe000000 loglevel=8 clk_ignore_unused usbcore.wisa=1 nouserinit panic=10 rex_usblog=12" ;;
  fire:v73|stage:v73)
    IMG=$D/Image-lg1k-v73-logdump-ioremap
    CMDLINE="console=ttyAMA0,115200n81 earlycon=pl011,0xfe000000 loglevel=8 clk_ignore_unused usbcore.wisa=1 nouserinit panic=10 rex_usblog=12" ;;
  # v73 = v72 with the log mirror MAPPED (ioremap_reserved_ram) instead of
  # __va()-ed. v72 could not have worked: 0x34000000 is not in the linear map,
  # so its mirror faulted in timer context and its readback path faulted stock.
  # Same cmdline as v72, so v72 -> v73 is a one-variable A/B.
  fire:v74|stage:v74)
    IMG=$D/Image-lg1k-v74-osdscan
    CMDLINE="console=ttyAMA0,115200n81 earlycon=pl011,0xfe000000 loglevel=8 clk_ignore_unused usbcore.wisa=1 nouserinit panic=10 rex_usblog=12" ;;
  # v74 = v73 + task 30's display patch: on-panel text is no longer vertically
  # mirrored, and a late_initcall reads the OSD xlist0 bitmap register
  # (0xc9010338) and repaints the beacon at whatever the hardware is really
  # scanning. Same cmdline AND byte-identical embedded .config as v73
  # (md5 29ab7b1985d9e2dc3deb426f2d01eae6), so v73 -> v74 is a one-variable A/B.
  # Add rex_osdscan=0 to REX_CMDLINE_EXTRA to disable the register discovery.
  # ---- task 31: the DISPLAY-FREE progress channel. Same base cmdline as the
  # ---- v65 control, so the only variable is rex_rebootat=<stage>, which makes
  # ---- the kernel PSCI-reset the board the moment it reaches that stage. A
  # ---- fast return of port 2222 then proves the stage was reached.
  # ---- REX_STAGE=<stage> selects it (default `entry`, the cheapest possible
  # ---- proof that the reset primitive itself works on this board).
  fire:v75|stage:v75)
    IMG=$D/Image-lg1k-v75-rebootat
    CMDLINE="console=ttyAMA0,115200n81 earlycon=pl011,0xfe000000 loglevel=8 clk_ignore_unused panic=90 rex_rebootat=${REX_STAGE:-entry}" ;;
  # ---- task 36: the stage beacon. Same base cmdline as the v65 control, plus
  # ---- rex_beacon=2 (all sinks). NO rex_rebootat: the beacon keeps running
  # ---- after the stage, so there is nothing to gain from resetting at one.
  # ---- rex_beacon=0 off / 1 DRAM sinks only (takes the micom page out of the
  # ---- picture) / 2 all sinks (default). rex_logdump is left at its new
  # ---- default of 0, i.e. the printk mirror is OFF, because its old default
  # ---- address is undecodable and killed v72/v73 rather than logging them.
  # ---- REX_NOTAKEOVER=1 skips the display takeover (recommended here).
  fire:v76|stage:v76)
    IMG=$D/Image-lg1k-v76-beacon
    CMDLINE="console=ttyAMA0,115200n81 earlycon=pl011,0xfe000000 loglevel=8 clk_ignore_unused panic=90 rex_beacon=${REX_BEACON:-2}" ;;
  # ---- task 41: the USB-stick crash log. Same base cmdline as the v65
  # ---- control, plus:
  # ----   nouserinit     the USB user-initcall group runs from the kernel
  # ----                  instead of waiting for /init to write /proc/usercalls.
  # ----                  The entire task hinges on the USB bus coming up, so
  # ----                  take it out of userspace's hands.
  # ----   rex_sticklog=1 turn the /init stick logger on (0 = off, the A/B).
  # ----   rex_logdev=... which partition to write (see STICKDEV above).
  # ---- DO NOT add rex_usblog=<seconds> here: it repaints the green kernel log
  # ---- at that second, which would wipe our cyan/yellow verdict off the panel
  # ---- just before the reset. Default (0) paints once at late_initcall only.
  # ---- The fire is NOT unattended: watch the panel, see the section header of
  # ---- this file for what each colour means.
  # ---- task 42: the KERNEL-side stick log. Same base cmdline as the v65
  # control, plus:
  # ----   nouserinit     MANDATORY. The USB host controllers and the
  # ----                  usb-storage driver are registered from the "USB"
  # ----                  user-initcall GROUP, and the ONLY thing that runs
  # ----                  that group without userspace is `nouserinit`
  # ----                  (do_user_initcalls_setup is a device_initcall and
  # ----                  calls do_user_initcalls("1")). /init never runs on
  # ----                  our kernel, so without this there is no /dev/sda1
  # ----                  and the whole feature is dead. It is not a
  # ----                  nicety: it is the difference between the logger
  # ----                  working and there being no device to log to.
  # ----   rex_sticklog=1 turn the kernel-side logger on (0 = off, the A/B).
  # ----   rex_stickdev=  which partition. The kernel refuses anything that is
  # ----                  not /dev/sd<X>1, so sda2 can never be written even
  # ----                  if this line is edited.
  # ----   rex_stickoff=  byte offset of the log region; must match REX_STICKOFF
  # ----                  above or `readstick` will decode the wrong bytes.
  # ---- DO NOT add rex_usblog=<seconds> here: it repaints the green kernel log
  # ---- at that second, which would wipe the stick verdict off the panel.
  # ---- Watch the panel: the LAST full-screen colour before the reset is the
  # ---- verdict (cyan = verified, yellow = write failed, magenta = no device).
  fire:v78|stage:v78)
    IMG=$D/Image-lg1k-v78-sticklog
    CMDLINE="console=ttyAMA0,115200n81 earlycon=pl011,0xfe000000 loglevel=8 clk_ignore_unused panic=90 nouserinit rex_sticklog=${REX_STICKLOG:-1} rex_stickdev=${STICKDEV} rex_stickoff=${STICKOFF}" ;;
  # ---- task 303: v79 = v78 + the two root-cause fixes. Same cmdline as v78,
  # ---- which v79 ACTUALLY HONOURS (v78's CMDLINE_FORCE discarded it).
  # ---- rex_hw=1 is the default (C1 MMIO on); stated explicitly so this line
  # ---- records what the TV build expects.
  fire:v79|stage:v79)
    IMG=$D/Image-lg1k-v79-sticklog2
    CMDLINE="console=ttyAMA0,115200n81 earlycon=pl011,0xfe000000 loglevel=8 clk_ignore_unused panic=90 nouserinit rex_hw=1 rex_sticklog=${REX_STICKLOG:-1} rex_stickdev=${STICKDEV} rex_stickoff=${STICKOFF}" ;;
  # ---- task 303 follow-up: v80 = v79 + sector preserve. v79 zeroed the other 7
  # ---- record slots in a sector on every write, so FOUND(seq 0)/VERDICT(seq 1)
  # ---- were wiped by heartbeats and only the last record per sector survived.
  # ---- v80 reads the sector, patches its slot, writes it back.
  # ---- Also fixes the SP805 unlock offset (0x0C0 -> 0xC00, harmless either way).
  fire:v80|stage:v80)
    IMG=$D/Image-lg1k-v80-sector
    CMDLINE="console=ttyAMA0,115200n81 earlycon=pl011,0xfe000000 loglevel=8 clk_ignore_unused panic=90 nouserinit rex_hw=1 rex_sticklog=${REX_STICKLOG:-1} rex_stickdev=${STICKDEV} rex_stickoff=${STICKOFF}" ;;
  # ---- task 304: v81 = v80 + the /init watchdog rollback fix. The v80
  # ---- readback proved the kernel was alive to 5.01 s and the stick logger
  # ---- worked; what killed the board was /init's userspace pet loop writing
  # ---- 0xFACE0001 while the kernel's doorbell was at ~0xFACE25xx. v81 gates
  # ---- that loop OFF by default (rex_userpet=0) and, when enabled, makes it
  # ---- continue the live counter. Also: 250 ms kernel heartbeat (was 1000),
  # ---- userspace stick logger default OFF (rex_uslog=0; it targeted LBA 0),
  # ---- and /init step marks at 1.5 MiB (sector 3073+).
  fire:v81|stage:v81)
    IMG=$D/Image-lg1k-v81-userpet
    CMDLINE="console=ttyAMA0,115200n81 earlycon=pl011,0xfe000000 loglevel=8 clk_ignore_unused panic=90 nouserinit rex_hw=1 rex_sticklog=${REX_STICKLOG:-1} rex_stickdev=${STICKDEV} rex_stickoff=${STICKOFF} rex_userpet=${REX_USERPET:-0} rex_uslog=${REX_USLOG:-0}" ;;
  # ---- task 305: v82 = v81 + the wifi discriminator. The v81 fire died 1.86 s
  # ---- after /init's `insmod wlan_mt7668.ko`, with the stick logger healthy
  # ---- (8 heartbeats, 4.17 s -> 6.01 s) and no panic/oops paint. This image
  # ---- ADDS a rex_nowifi knob and marks around the wifi step:
  # ----   REX_NOWIFI=1  skips the whole wifi bring-up, lands `wifi-skipped`
  # ----   REX_NOWIFI=0  the v81 path, lands `wifi-pre`, `wifi-post-insmod`,
  # ----                 `wifi-up` (so the last MARK names the step it died in)
  # ---- Fire the SAME image twice and the answer is a yes/no: if it lives with
  # ---- rex_nowifi=1 and dies again at ~6 s with rex_nowifi=0, the MT7668 USB
  # ---- probe is the killer; if it dies either way, it is something else.
  fire:v82|stage:v82)
    IMG=$D/Image-lg1k-v82-nowifi
    CMDLINE="console=ttyAMA0,115200n81 earlycon=pl011,0xfe000000 loglevel=8 clk_ignore_unused panic=90 nouserinit rex_hw=1 rex_sticklog=${REX_STICKLOG:-1} rex_stickdev=${STICKDEV} rex_stickoff=${STICKOFF} rex_userpet=${REX_USERPET:-0} rex_uslog=${REX_USLOG:-0} rex_nowifi=${REX_NOWIFI:-0}" ;;
  # ---- task 305 diagnostic: v83 = v82 + per-initcall stage records L00..L35
  # ---- written to the stick before each level-7 (late) initcall. Same
  # ---- cmdline as v82. The last Lnn record names the initcall that hung.
  fire:v83|stage:v83)
    IMG=$D/Image-lg1k-v83-initcall
    CMDLINE="console=ttyAMA0,115200n81 earlycon=pl011,0xfe000000 loglevel=8 clk_ignore_unused panic=90 nouserinit rex_hw=1 rex_sticklog=${REX_STICKLOG:-1} rex_stickdev=${STICKDEV} rex_stickoff=${STICKOFF} rex_userpet=${REX_USERPET:-0} rex_uslog=${REX_USLOG:-0} rex_nowifi=${REX_NOWIFI:-0}" ;;
  # ---- task 305 diagnostic: v84 = v83 + heartbeat name carries the level and
  # ---- initcall index the boot CPU is in ("hb l7.05"). v83 proved level 7
  # ---- never began before death; v84 names the level/index it WAS stuck in.
  fire:v84|stage:v84)
    IMG=$D/Image-lg1k-v84-initpos
    CMDLINE="console=ttyAMA0,115200n81 earlycon=pl011,0xfe000000 loglevel=8 clk_ignore_unused panic=90 nouserinit rex_hw=1 rex_sticklog=${REX_STICKLOG:-1} rex_stickdev=${STICKDEV} rex_stickoff=${STICKOFF} rex_userpet=${REX_USERPET:-0} rex_uslog=${REX_USLOG:-0} rex_nowifi=${REX_NOWIFI:-0}" ;;
  # ---- task 303 diagnostic: v85 = v84 + boot_crumb_live() mirrored to the
  # ---- stick (0x88..0x93, 0x9E..0xA1) + pre-open stages queued instead of
  # ---- dropped. v84 proved initcalls finished; v85 localises the death in
  # ---- the post-initcall window (rodata remap / free_initmem / preinit).
  fire:v85|stage:v85)
    IMG=$D/Image-lg1k-v85-crumbmirror
    CMDLINE="console=ttyAMA0,115200n81 earlycon=pl011,0xfe000000 loglevel=8 clk_ignore_unused panic=90 nouserinit rex_hw=1 rex_sticklog=${REX_STICKLOG:-1} rex_stickdev=${STICKDEV} rex_stickoff=${STICKOFF} rex_userpet=${REX_USERPET:-0} rex_uslog=${REX_USLOG:-0} rex_nowifi=${REX_NOWIFI:-0}" ;;
  # ---- task 306: v86 = v85 + /init marks moved ABOVE the mounts (mark
  # ---- init-start / proc / sysfs / dev / mkdir / devpts) + the kvget()
  # ---- PATH fix (cat/tr/grep/tail/cut did not exist before --install, so
  # ---- EVERY cmdline knob read as unset) + rex-init: prints in kernel_init
  # ---- to localise the QEMU stop. Same cmdline as v85.
  fire:v86|stage:v86)
    IMG=$D/Image-lg1k-v86-initmarks
    CMDLINE="console=ttyAMA0,115200n81 earlycon=pl011,0xfe000000 loglevel=8 clk_ignore_unused panic=90 nouserinit rex_hw=1 rex_sticklog=${REX_STICKLOG:-1} rex_stickdev=${STICKDEV} rex_stickoff=${STICKOFF} rex_userpet=${REX_USERPET:-0} rex_uslog=${REX_USLOG:-0} rex_nowifi=${REX_NOWIFI:-0}" ;;
  # ---- task 306: v87 = v86 minus the crumb_write(0xFE060110) calls in the
  # ---- exec path. Those fault on the unmapped address while setup_arg_pages()
  # ---- holds mmap_sem for write, and arm64 do_page_fault() then does
  # ---- down_read(&mm->mmap_sem) on itself -> kernel_init deadlocks forever
  # ---- (no panic, watchdog reset ~3.4 s). Same cmdline as v85/v86.
  fire:v87|stage:v87)
    IMG=$D/Image-lg1k-v87-execfix
    CMDLINE="console=ttyAMA0,115200n81 earlycon=pl011,0xfe000000 loglevel=8 clk_ignore_unused panic=90 nouserinit rex_hw=1 rex_sticklog=${REX_STICKLOG:-1} rex_stickdev=${STICKDEV} rex_stickoff=${STICKOFF} rex_userpet=${REX_USERPET:-0} rex_uslog=${REX_USLOG:-0} rex_nowifi=${REX_NOWIFI:-0}" ;;
  # ---- task 306: v88 = v87 + working /init. The stock webOS busybox has NO
  # ---- mount applet and NO --install (checked, exit 127), so /proc and /sys
  # ---- were never mounted and no applet symlink ever existed. Adds
  # ---- /rexmount (static aarch64 mount helper) and builds /bin symlinks
  # ---- from `busybox --list`. Same cmdline as v85..v87.
  fire:v88|stage:v88)
    IMG=$D/Image-lg1k-v88-mounts
    CMDLINE="console=ttyAMA0,115200n81 earlycon=pl011,0xfe000000 loglevel=8 clk_ignore_unused panic=90 nouserinit rex_hw=1 rex_sticklog=${REX_STICKLOG:-1} rex_stickdev=${STICKDEV} rex_stickoff=${STICKOFF} rex_userpet=${REX_USERPET:-0} rex_uslog=${REX_USLOG:-0} rex_nowifi=${REX_NOWIFI:-0}" ;;
  # ---- task 306: v91 = v90 + a real remote shell. v90 fixes the kernel bug
  # ---- that stopped wlan_mt7668.ko loading (reloc_data imm_mask (1<<32) UB
  # ---- made every negative R_AARCH64_PREL32 look like an overflow -> module
  # ---- insert failed -> no wifi at all). v91 adds dropbear on :22 (busybox
  # ---- has no telnetd), /etc/passwd, the TV's own ed25519 host key and
  # ---- root's authorized_keys; udhcpc retry replaces the dead iw/wpa_cli
  # ---- loop. Same cmdline as v88.
  fire:v92|stage:v92)
    IMG=$D/Image-lg1k-v92-sshd
    CMDLINE="console=ttyAMA0,115200n81 earlycon=pl011,0xfe000000 loglevel=8 clk_ignore_unused panic=90 nouserinit rex_hw=1 rex_sticklog=${REX_STICKLOG:-1} rex_stickdev=${STICKDEV} rex_stickoff=${STICKOFF} rex_userpet=${REX_USERPET:-0} rex_uslog=${REX_USLOG:-0} rex_nowifi=${REX_NOWIFI:-0}" ;;
  # ---- task 306: v93 = v92 + the PROVEN micom ucom transaction in the 250 ms
  # ---- timer (frame 0x403, doorbell 0xFACE0000|seq, payload 0xC0C0, ack
  # ---- clear 0x4180, start 0x4280, poll ack bit0, check echo 0x4104) --
  # ---- live replay kept the board alive 60 s at both 25 Hz and 4 Hz.
  fire:v93|stage:v93)
    IMG=$D/Image-lg1k-v93-ucompet
    CMDLINE="console=ttyAMA0,115200n81 earlycon=pl011,0xfe000000 loglevel=8 clk_ignore_unused panic=90 nouserinit rex_hw=1 rex_sticklog=${REX_STICKLOG:-1} rex_stickdev=${STICKDEV} rex_stickoff=${STICKOFF} rex_userpet=${REX_USERPET:-0} rex_uslog=${REX_USLOG:-0} rex_nowifi=${REX_NOWIFI:-0}" ;;
  # ---- task 306: v94 = v93 + INSTRUMENTATION ONLY, same boot behaviour.
  # ----  (1) the DIE/PANIC record is QUEUED and written by the logger
  # ----      kthread, because v93's oops ran with preempt disabled and the
  # ----      emit guard dropped the record -> zero trace on the stick.
  # ----  (2) the record carries the fault PC ("die%08x") and the context
  # ----      (preempt_count / in_interrupt / irqs_disabled) in its err word.
  # ----  (3) a "pet%u/%u/%u" record every 10 s: pet-timer ticks, ucom
  # ----      noack and mismatch counters, so the 739 s stop is attributable.
  # ----  (4) readable glyphs (c1_display.h mirror fix, absent from v93).
  fire:v94|stage:v94)
    IMG=$D/Image-lg1k-v94-instr
    CMDLINE="console=ttyAMA0,115200n81 earlycon=pl011,0xfe000000 loglevel=8 clk_ignore_unused panic=90 nouserinit rex_hw=1 rex_sticklog=${REX_STICKLOG:-1} rex_stickdev=${STICKDEV} rex_stickoff=${STICKOFF} rex_userpet=${REX_USERPET:-0} rex_uslog=${REX_USLOG:-0} rex_nowifi=${REX_NOWIFI:-0}" ;;
  # ---- task 306: v95 = v94 + WIRED ETHERNET so ssh is actually reachable.
  # ----  v94 proved the stick logger works and then /init hung between mark
  # ----  08 and 09, inside the wifi block; eth0 was never touched at all
  # ----  because that code sat inside the `else` of the rex_nowifi test.
  # ----  (1) .config gains STMMAC_ETH + STMMAC_PLATFORM + DWMAC_GENERIC
  # ----      ("snps,dwmac"), PHYLIB + SUNPLUS_PHY, MII, OF_MDIO, ETHERNET.
  # ----  (2) /init brings eth0 up unconditionally and BEFORE dropbear, with
  # ----      its own marks (eth-pre / eth-up / eth-dhcp / eth-ip).
  # ----  (3) rex_nowifi defaults to 1 here: wifi is not what ssh needs and
  # ----      the wifi branch is what stalled v94.
  # ----  No DTB change: stmmac_mdio_register() auto-detects the PHY at MDIO
  # ----  addr 1 from the ethernet-phy@01 child node, so no phy-handle needed.
  fire:v95|stage:v95)
    IMG=$D/Image-lg1k-v95-eth
    CMDLINE="console=ttyAMA0,115200n81 earlycon=pl011,0xfe000000 loglevel=8 clk_ignore_unused panic=90 nouserinit rex_hw=1 rex_sticklog=${REX_STICKLOG:-1} rex_stickdev=${STICKDEV} rex_stickoff=${STICKOFF} rex_userpet=${REX_USERPET:-0} rex_uslog=${REX_USLOG:-0} rex_nowifi=${REX_NOWIFI:-1}" ;;
  # ---- v96 = v95 + a die screen you can actually read, and nothing else.
  # ----  v95 reached the panel and then oopsed: blue background, white text,
  # ----  repainted 25x by arch/arm64/kernel/traps.c:267 c1_diag(). At scale 4
  # ----  the glyphs are 28 px on a 1080-line panel - the user saw "white
  # ----  dots". Nothing else changed: same .config, same /init, same DTB, so
  # ----  if the fault PC is identical, v95 vs v96 is a pure A/B on the paint.
  # ----  (1) c1_diag message line: scale 4 -> 6, capped at 52 chars total.
  # ----  (2) c1_diag PC line: scale 4 -> 8, moved y=160 -> y=220 so the two
  # ----      lines cannot overlap.
  # ----  The stick is wiped and must be IN THE TV for this fire: the die
  # ----  record (traps.c:264 "die%08x") is the machine-readable copy of the
  # ----  same datum, and it is lost if the stick is in the PC.
  fire:v96|stage:v96)
    IMG=$D/Image-lg1k-v96-diebig
    CMDLINE="console=ttyAMA0,115200n81 earlycon=pl011,0xfe000000 loglevel=8 clk_ignore_unused panic=90 nouserinit rex_hw=1 rex_sticklog=${REX_STICKLOG:-1} rex_stickdev=${STICKDEV} rex_stickoff=${STICKOFF} rex_userpet=${REX_USERPET:-0} rex_uslog=${REX_USLOG:-0} rex_nowifi=${REX_NOWIFI:-1}" ;;
  # ---- v97 = v96 + the NULL-bdev guard and a backgrounded, instrumented
  # ----  wifi bring-up (task 307). v96 never fired. Changes vs v96:
  # ----  (1) init/rex_sticklog.c: emit() returns -ENODEV when rex_sl_bdev
  # ----      is NULL; v94/v95 oopsed at PC=0x3bdf34 from petstat ~10 s in.
  # ----  (2) /init: the whole wifi branch runs in ( ... ) & with markn=100,
  # ----      so a wedged `ifconfig wlan0 up` can no longer hold rtnl_lock
  # ----      and block eth + dropbear. Marks: usb census, dmesg tail, poll,
  # ----      up / up-HUNG, dhcp, dhcp-wext (-D wext retry).
  # ----  (3) real wpa_supplicant.conf in the initramfs (was a placeholder).
  # ----  CMDLINE defaults rex_nowifi=0: this fire ATTEMPTS wifi.
  fire:v97|stage:v97)
    IMG=$D/Image-lg1k-v97-guard
    CMDLINE="console=ttyAMA0,115200n81 earlycon=pl011,0xfe000000 loglevel=8 clk_ignore_unused panic=90 nouserinit rex_hw=1 rex_sticklog=${REX_STICKLOG:-1} rex_stickdev=${STICKDEV} rex_stickoff=${STICKOFF} rex_userpet=${REX_USERPET:-0} rex_uslog=${REX_USLOG:-0} rex_nowifi=${REX_NOWIFI:-0}" ;;
  # ---- v98 = v97 + two fixes for the two things the v97 stick proved.
  # ----  (1) wlan_mt7668.ko: wlanProbe aborts with "Wi-Fi already ON!" when
  # ----      the MT7668 is left powered by stock webOS across kexec, then
  # ----      its error unwind calls wiphy_unregister on an unregistered
  # ----      wiphy and oopses under rtnl_lock. The check's b.ne (0x54bb0)
  # ----      is now an unconditional b to the success path, so the probe
  # ----      runs wlanProbeWork -> wlanDownloadFW -> halHifPowerOffWifi,
  # ----      which powers the chip off properly before FW DL.
  # ----  (2) /init: marks before the stick accepts writes (~30 s) were lost
  # ----      because mark()'s dd failed silently. Every mark now also goes
  # ----      to /marks.log (ramfs) and replay_marks() flushes it to the
  # ----      stick as soon as /dev/sda1 takes writes.
  # ----  CMDLINE defaults rex_nowifi=0: this fire ATTEMPTS wifi.
  fire:v98|stage:v98)
    IMG=$D/Image-lg1k-v98-stickfix
    CMDLINE="console=ttyAMA0,115200n81 earlycon=pl011,0xfe000000 loglevel=8 clk_ignore_unused panic=90 nouserinit rex_hw=1 rex_sticklog=${REX_STICKLOG:-1} rex_stickdev=${STICKDEV} rex_stickoff=${STICKOFF} rex_userpet=${REX_USERPET:-0} rex_uslog=${REX_USLOG:-0} rex_nowifi=${REX_NOWIFI:-0}" ;;
  # ---- v98-rmmod = the v98 kernel, but the fire does NOT go straight to
  # ----  `kexec -e`. Stock first tears its own wifi driver down, so the
  # ----  MT7668 is handed to our kernel with no vendor firmware resident
  # ----  and no already-ON state to trip over.
  # ----  Why: v98's module patch (b 0x54c28) does reach wlanDownloadFW's
  # ----  already-ON recovery, but after halHifPowerOffWifi the chip stops
  # ----  answering bulk IN (usb_readsb ffffff92 = -110 ETIMEDOUT), probe
  # ----  fails -5, and the unwind oopses in wiphy_unregister under
  # ----  rtnl_lock ~36 s in. A fresh chip removes the premise entirely.
  # ----  What runs on stock (detached, see rmmod_script()):
  # ----    gate kexec_loaded==1 -> stop connman/wpa -> ifconfig wlan0 down
  # ----    -> rmmod wlan_mt7668_usb -> prove lsmod is clear -> kexec -e.
  # ----  SAFE TO UNLOAD: cleanup_module only glUnregisterBus + frees the IO
  # ----  buffer; usb_driver.disconnect (0xadf50) clears drvdata and
  # ----  usb_put_dev. Neither calls halHifPowerOffWifi. Only
  # ----  wlanAdapterStop (0x5730) powers the chip down, and it is on the
  # ----  probe error unwind, not the unload path.
  # ----  CMDLINE is identical to v98: this tag changes WHEN we fire, not WHAT.
  fire:v98-rmmod|stage:v98-rmmod)
    IMG=$D/Image-lg1k-v98-stickfix
    CMDLINE="console=ttyAMA0,115200n81 earlycon=pl011,0xfe000000 loglevel=8 clk_ignore_unused panic=90 nouserinit rex_hw=1 rex_sticklog=${REX_STICKLOG:-1} rex_stickdev=${STICKDEV} rex_stickoff=${STICKOFF} rex_userpet=${REX_USERPET:-0} rex_uslog=${REX_USLOG:-0} rex_nowifi=${REX_NOWIFI:-0}"
    RMMOD=1 ;;
  # ---- v99 = v98 + the crash map. v93, v98 and v98-rmmod all oopsed at the
  # ----  same PC, __call_rcu+0x24 (ffffffc000108ca4, kernel/rcu/tree.c:3053),
  # ----  ~6 s in, in process context. The PC alone names nobody (call_rcu has
  # ----  thousands of callers), so die() now also queues DIE records:
  # ----  lr<lr>, bt1..bt4<return addrs from the fp chain>, c:<task comm>.
  # ----  Decode with deploy/vmlinux-v99 + addr2line. REX_SL_BUILD = 0x99.
  # ----  CMDLINE identical to v98. Plain fire (no rmmod): the crash is the same either way.
  fire:v99|stage:v99)
    IMG=$D/Image-lg1k-v99-crashmap
    CMDLINE="console=ttyAMA0,115200n81 earlycon=pl011,0xfe000000 loglevel=8 clk_ignore_unused panic=90 nouserinit rex_hw=1 rex_sticklog=${REX_STICKLOG:-1} rex_stickdev=${STICKDEV} rex_stickoff=${STICKOFF} rex_userpet=${REX_USERPET:-0} rex_uslog=${REX_USLOG:-0} rex_nowifi=${REX_NOWIFI:-0}" ;;
  # ---- v100 = v99 + wiphy_unregister guard (REX_SL_BUILD 0x9A) + the 6 stock
  # ----  Wi-Fi files in the initramfs (WIFI_RAM_CODE was missing) + the /init
  # ----  full-dmesg streamer ON at 1 GiB of sda1 (header sector 2097152,
  # ----  payload +4096). Header/readback/overlap bugs of v77 fixed.
  fire:v100|stage:v100)
    IMG=$D/Image-lg1k-v100-wiphyguard
    CMDLINE="console=ttyAMA0,115200n81 earlycon=pl011,0xfe000000 loglevel=8 clk_ignore_unused panic=90 nouserinit rex_hw=1 rex_sticklog=${REX_STICKLOG:-1} rex_stickdev=${STICKDEV} rex_stickoff=${STICKOFF} rex_userpet=${REX_USERPET:-0} rex_uslog=${REX_USLOG:-1} rex_logdev=/dev/sda1 rex_logoff=1073741824 rex_logmax=8388608 rex_logwait=20 rex_nowifi=${REX_NOWIFI:-0}" ;;
  # ---- v101 = v100 + /init writes the WHOLE dmesg (busybox dd, proven path)
  # ----  to sda1 LBA 2097152 (header) / 2097160 (text), every 3 s for 60 s,
  # ----  + rex_wifireauth=1: USB authorized 0->1 on 043e:3110 before insmod.
  fire:v101|stage:v101)
    IMG=$D/Image-lg1k-v101-dfull
    CMDLINE="console=ttyAMA0,115200n81 earlycon=pl011,0xfe000000 loglevel=8 clk_ignore_unused panic=90 nouserinit rex_hw=1 rex_sticklog=${REX_STICKLOG:-1} rex_stickdev=${STICKDEV} rex_stickoff=${STICKOFF} rex_userpet=${REX_USERPET:-0} rex_uslog=0 rex_wifireauth=${REX_WIFIREAUTH:-1} rex_nowifi=${REX_NOWIFI:-0}" ;;
  # ---- v102 = v101 + stock btmtk_usb.ko insmod before wlan (ROM patch + WMT
  # ----  reset, as stock) + reg.c: rcu_free_regdom skips non-slab regd.
  fire:v102|stage:v102)
    IMG=$D/Image-lg1k-v102-btfirst
    CMDLINE="console=ttyAMA0,115200n81 earlycon=pl011,0xfe000000 loglevel=8 clk_ignore_unused panic=90 nouserinit rex_hw=1 rex_sticklog=${REX_STICKLOG:-1} rex_stickdev=${STICKDEV} rex_stickoff=${STICKOFF} rex_userpet=${REX_USERPET:-0} rex_uslog=0 rex_btfirst=${REX_BTFIRST:-1} rex_wifireauth=${REX_WIFIREAUTH:-0} rex_nowifi=${REX_NOWIFI:-0}" ;;
  # ---- v103 = v102 + LG struct wiphy ABI pad (8 bytes after bands[], size 0x420)
  fire:v103|stage:v103)
    IMG=$D/Image-lg1k-v103-wiphyabi
    CMDLINE="console=ttyAMA0,115200n81 earlycon=pl011,0xfe000000 loglevel=8 clk_ignore_unused panic=90 nouserinit rex_hw=1 rex_sticklog=${REX_STICKLOG:-1} rex_stickdev=${STICKDEV} rex_stickoff=${STICKOFF} rex_userpet=${REX_USERPET:-0} rex_uslog=0 rex_btfirst=${REX_BTFIRST:-1} rex_wifireauth=${REX_WIFIREAUTH:-0} rex_nowifi=${REX_NOWIFI:-0}" ;;
  # ---- v104 = the v103 kernel, fired the v98-rmmod way: stock stops connman /
  # ----  wpa_supplicant, rmmods wlan_mt7668_usb (wlanAdapterStop + glBusRelease =
  # ----  the chip's Wi-Fi side is shut down cleanly) and only then kexecs. v103
  # ----  showed no crash but the chip still times out on the first EP5 read.
  fire:v104|stage:v104)
    IMG=$D/Image-lg1k-v104-screen
    CMDLINE="console=ttyAMA0,115200n81 earlycon=pl011,0xfe000000 loglevel=8 clk_ignore_unused panic=90 nouserinit rex_hw=1 rex_sticklog=${REX_STICKLOG:-1} rex_stickdev=${STICKDEV} rex_stickoff=${STICKOFF} rex_userpet=${REX_USERPET:-0} rex_uslog=0 rex_btfirst=${REX_BTFIRST:-1} rex_wifireauth=${REX_WIFIREAUTH:-0} rex_nowifi=${REX_NOWIFI:-0}"
    RMMOD=1 ;;
  fire:v105|stage:v105)
    IMG=$D/Image-lg1k-v105-wpalog
    CMDLINE="console=ttyAMA0,115200n81 earlycon=pl011,0xfe000000 loglevel=8 clk_ignore_unused panic=90 nouserinit rex_hw=1 rex_sticklog=${REX_STICKLOG:-1} rex_stickdev=${STICKDEV} rex_stickoff=${STICKOFF} rex_userpet=${REX_USERPET:-0} rex_uslog=0 rex_btfirst=${REX_BTFIRST:-1} rex_wifireauth=${REX_WIFIREAUTH:-0} rex_nowifi=${REX_NOWIFI:-0}"
    RMMOD=1 ;;
  fire:v106|stage:v106)
    IMG=$D/Image-lg1k-v106-wpalibs
    CMDLINE="console=ttyAMA0,115200n81 earlycon=pl011,0xfe000000 loglevel=8 clk_ignore_unused panic=90 nouserinit rex_hw=1 rex_sticklog=${REX_STICKLOG:-1} rex_stickdev=${STICKDEV} rex_stickoff=${STICKOFF} rex_userpet=${REX_USERPET:-0} rex_uslog=0 rex_btfirst=${REX_BTFIRST:-1} rex_wifireauth=${REX_WIFIREAUTH:-0} rex_nowifi=${REX_NOWIFI:-0}"
    RMMOD=1 ;;
  fire:v107|stage:v107)
    IMG=$D/Image-lg1k-v107-dhcpfix
    CMDLINE="console=ttyAMA0,115200n81 earlycon=pl011,0xfe000000 loglevel=8 clk_ignore_unused panic=90 nouserinit rex_hw=1 rex_sticklog=${REX_STICKLOG:-1} rex_stickdev=${STICKDEV} rex_stickoff=${STICKOFF} rex_userpet=${REX_USERPET:-0} rex_uslog=0 rex_btfirst=${REX_BTFIRST:-1} rex_wifireauth=${REX_WIFIREAUTH:-0} rex_nowifi=${REX_NOWIFI:-0}"
    RMMOD=1 ;;
  fire:v108|stage:v108)
    IMG=$D/Image-lg1k-v108-4bands
    CMDLINE="console=ttyAMA0,115200n81 earlycon=pl011,0xfe000000 loglevel=8 clk_ignore_unused panic=90 nouserinit rex_hw=1 rex_sticklog=${REX_STICKLOG:-1} rex_stickdev=${STICKDEV} rex_stickoff=${STICKOFF} rex_userpet=${REX_USERPET:-0} rex_uslog=0 rex_btfirst=${REX_BTFIRST:-1} rex_wifireauth=${REX_WIFIREAUTH:-0} rex_nowifi=${REX_NOWIFI:-0}"
    RMMOD=1 ;;
  *) case "$MODE" in probe|readlog|restore|display-check|bootbase|readbeacon|census|readstick|readmarks|stickinfo|rmmodscript|rmmodlog) ;; *) die "unknown tag '$TAG' (v51|v65|v70|v71|v72|v73|v74|v75|v76|v77|v78|v79|v80|v81|v82|v83|v84|v85|v86|v87|v88|v92|v93|v94|v95|v96|v97|v98|v98-rmmod|v99|v100|v101|v102|v103|v104|v105|v106|v107|v108)" ;; esac ;;
esac
[ -n "${CMDLINE:-}" ] && CMDLINE="$CMDLINE $CMD_EXTRA"

say() { echo; echo "=== $* ==="; }

# ------------------------------------------------------ v98-rmmod teardown ----
# The one source of truth for the detached stock-side script. Both the dry run
# (`rmmodscript`) and the real fire pipe this same text, so what you review is
# byte-for-byte what runs.
#
# Design notes that are not obvious from the code:
#  * The kexec gate is checked FIRST, before anything that can kill the
#    network. Tearing wifi down and then discovering kexec_loaded=0 would
#    leave the box dark with no way in and no way to power-cycle it.
#  * The log goes to eMMC (/mnt/lg/cmn_data = /dev/mmcblk0p55 ext4, rw), NOT
#    to the stick. Stock has /dev/sda1 mounted rw as tfat at
#    /tmp/usb/sda/sda1, and our kernel writes the same device RAW at
#    rex_stickoff=0x100000. A tfat page-cache flush over that region could
#    corrupt the ring we are trying to read.
#  * `timeout` on stock is BusyBox v1.29.3 and wants `-t SECS`, not `SECS`.
#  * The module is loaded by the udev kmod alias for 043e:3110 and its FILE
#    is kernel/wlan_mt7668.ko, but its MODULE NAME is wlan_mt7668_usb (that
#    is what lsmod and rmmod want). `modprobe wlan_mt7668_usb` would fail;
#    `modprobe wlan_mt7668` or insmod of the .ko would work.
#  * Nothing reloads it after rmmod: 80-drivers.rules only autoloads on an
#    `add` uevent and the device stays enumerated; no script on stock
#    insmods it. connman/wpa are stopped only so they stop fighting the
#    teardown, not because they can reload the driver.
rmmod_script() {
  cat <<'REX_RMMOD_EOF'
#!/bin/sh
# rex-rmmod.sh - written by fire-usb2-v85.sh fire v98-rmmod. Runs DETACHED
# on stock webOS: `ifconfig wlan0 down` kills the ssh that launched it.
# Purpose: leave the MT7668 with no vendor firmware resident, then kexec into
# our kernel so probe sees a cold chip instead of "Wi-Fi already ON".
# Writes nothing to flash except one log file on eMMC.
LOG=/mnt/lg/cmn_data/rex-rmmod.log
: >> "$LOG" 2>/dev/null || LOG=/var/rex-rmmod.log
say() { echo "[$(date '+%Y-%m-%d %H:%M:%S')] $*" >> "$LOG" 2>/dev/null; sync; }
fail() { say "FAIL: $*"; say "ABORTING WITHOUT KEXEC"; exit 1; }

say "=== rex-rmmod start pid=$$ log=$LOG ==="
say "uptime: $(cut -d' ' -f1 /proc/uptime)s"

# ---- step 1: the kexec gate, while the network still works ----
[ -x /tmp/kexec-aarch64 ] || fail "/tmp/kexec-aarch64 missing or not executable"
KL=$(cat /sys/kernel/kexec_loaded 2>/dev/null)
say "kexec_loaded=$KL"
[ "$KL" = "1" ] || fail "kexec_loaded != 1 (kexec -l did not take)"
say "before: lsmod wlan_mt7668_usb matches = $(lsmod | grep -c '^wlan_mt7668_usb')"
say "before: $(ifconfig wlan0 2>/dev/null | grep -o 'inet addr:[0-9.]*' | head -1)"

# ---- step 2: give the launching ssh a moment to close its channel ----
sleep 2

# ---- step 3: stop the things that would fight the teardown ----
# connman is Restart=on-failure with CAP_SYS_MODULE; wpa_supplicant holds the
# netdev. None of them can reload the module, but all of them try to keep
# wlan0 up, which is the opposite of what we want.
for u in webos-connman-adapter.service connman.service; do
  R=$(timeout -t 10 systemctl stop "$u" 2>&1); say "systemctl stop $u -> rc=$? $R"
done
R=$(timeout -t 10 killall wpa_supplicant 2>&1); say "killall wpa_supplicant -> rc=$? $R"

# ---- step 4: link down. The ssh dies here; this script does not. ----
R=$(timeout -t 10 ifconfig wlan0 down 2>&1); say "ifconfig wlan0 down -> rc=$? $R"

# ---- step 5: the actual unload, bounded so a wedged rmmod cannot hang us ----
R=$(timeout -t 20 rmmod wlan_mt7668_usb 2>&1); say "rmmod wlan_mt7668_usb -> rc=$? $R"

# ---- step 6: prove it is gone. If not: stay on stock and say why. ----
if lsmod | grep -q '^wlan_mt7668_usb'; then
  say "lsmod STILL lists wlan_mt7668_usb:"
  lsmod | grep '^wlan_mt7668' >> "$LOG" 2>/dev/null
  say "dmesg tail:"
  dmesg | tail -20 >> "$LOG" 2>/dev/null
  say "restoring wifi so the box stays reachable"
  timeout -t 10 ifconfig wlan0 up >/dev/null 2>&1; say "  ifconfig wlan0 up rc=$?"
  timeout -t 20 systemctl start connman.service >/dev/null 2>&1; say "  systemctl start connman rc=$?"
  fail "module still loaded after rmmod"
fi
say "OK: lsmod no longer lists wlan_mt7668_usb"

# ---- step 7: fire. If kexec -e returns, the kexec did not take effect. ----
say "calling /tmp/kexec-aarch64 -e"
sync
/tmp/kexec-aarch64 -e >> "$LOG" 2>&1
RC=$?
say "kexec -e RETURNED rc=$RC - the kexec did NOT take effect"
sync
exit 1
REX_RMMOD_EOF
}

# Dry run: print the exact remote script and touch nothing. Also honoured from
# the fire path via REX_RMMOD_DRYRUN=1, which is why this sits before every
# staging step rather than inside the fire branch.
if [ "$MODE" = rmmodscript ] || [ "${REX_RMMOD_DRYRUN:-0}" = 1 ]; then
  say "v98-rmmod remote script (DRY RUN - nothing is sent to the TV)"
  rmmod_script
  exit 0
fi

# Read the teardown log back. READ-ONLY, and it is the only way to find out
# what happened if the kexec did not take: the log is on eMMC, so it survives
# a board reset, but our kernel does not mount eMMC.
if [ "$MODE" = rmmodlog ]; then
  say "rex-rmmod log on the TV (read-only)"
  ssh 'for f in /mnt/lg/cmn_data/rex-rmmod.log /var/rex-rmmod.log; do if [ -f "$f" ]; then echo "--- $f ---"; cat "$f"; fi; done; true' \
    || echo "(TV unreachable, or no log yet)"
  exit 0
fi

# ---------------------------------------------------- census / readbeacon ----
# READ-ONLY on the TV. These two modes are the whole point of task 36.
#
# `census` is run BEFORE a fire and `readbeacon` AFTER it. Run against the
# same addresses, the pair is the positive control this project has never
# had: every sink is a 4 KB page whose content we know stock had before the
# fire, so "a record is there afterwards" is proof our kernel wrote it, and
# "the page is zero" or "the page is full of something else" is proof it did
# not survive. Neither of those two failures can be confused with the other,
# and neither can be confused with "the kernel died early" - that is what
# the sentinel slot and the heartbeat are for.
#
# RAM sinks go through physdump, NOT `dd if=/dev/mem`: read_mem() on this
# kernel only checks valid_phys_addr_range() (< high_memory) and then copies
# through __va(), which is not mapped for the dtb's no-map window and faults
# inside STOCK webOS. physdump mmap()s /dev/mem and goes through the page
# tables. The micom sink is MMIO, so it is read with `devmem` one word at a
# time (remap_pfn_range on a device address is not something to rely on).
beacon_dump() {
  local RDIR=/tmp/rexb.$$ LDIR n=0 s nm ph
  LDIR=${REX_OUT:-/tmp/rexbeacon-$1}
  say "$1: dumping every beacon sink (read-only on the TV)"
  [ -f "$PHYSDUMP" ] || die "missing $PHYSDUMP (aarch64-linux-gnu-gcc -static -O2 -o physdump physdump.c)"
  LMD5=$(md5sum "$PHYSDUMP" | cut -d' ' -f1)
  xfer "$PHYSDUMP" /tmp/physdump || die "scp physdump failed"
  RMD5=$(ssh 'md5sum /tmp/physdump' | cut -d' ' -f1 | tr -d '\r')
  echo "physdump md5: local $LMD5 / TV $RMD5"
  [ "$LMD5" = "$RMD5" ] || die "physdump md5 mismatch on the TV"
  ssh 'chmod +x /tmp/physdump'
  rm -rf "$LDIR"; mkdir -p "$LDIR"
  local ARGS=""
  IFS='|' read -ra SINKS <<< "$BEACON_SINKS"
  for s in "${SINKS[@]}"; do
    n=$((n + 1)); nm="${s%% *}"; ph="${s##* }"
    echo "  $nm @ $ph"
    mem_guard "$ph" "$BEACON_SPAN" || return 1
    ssh "timeout -t 20 /tmp/physdump $ph $BEACON_SPAN $RDIR.rxb$n.bin" >/dev/null \
      || echo "    WARN: physdump returned non-zero for $nm"
    xback "$RDIR.rxb$n.bin" "$LDIR/$nm.bin" || die "scp back failed for $nm"
    ARGS="$ARGS --sink $nm=$LDIR/$nm.bin"
  done
  # micom mailbox page: 0x400..0x80c, i.e. the 16 record slots plus the
  # heartbeat. Read with `devmem` one word at a time - physdump mmaps
  # /dev/mem and remap_pfn_range on a device address is not something to rely
  # on. NOTE the decimal literals: busybox ash on this TV has no hex
  # arithmetic in $(( )) ("sh: 0x...: bad number"), so the addresses are
  # computed here and passed in as decimal.
  MICOM_LO=$((BEACON_MICOM))
  MICOM_HI=$((BEACON_MICOM + 0x80c))
  echo "  micom @ $BEACON_MICOM (devmem, one word at a time, $(($MICOM_HI - $MICOM_LO)) bytes)"
  ssh "timeout -t 180 sh -c 'echo \">#devmem\" > $RDIR.micom.txt; a=$MICOM_LO; e=$MICOM_HI; while [ \$a -lt \$e ]; do echo \"\$a \$(devmem \$a 32 2>/dev/null)\" >> $RDIR.micom.txt; a=\$((\$a + 4)); done; wc -l < $RDIR.micom.txt'" \
    | tail -2
  MW=$(xback "$RDIR.micom.txt" "$LDIR/micom.txt" 2>/dev/null; wc -l < "$LDIR/micom.txt" 2>/dev/null || echo 0)
  echo "  micom words read: ${MW:-0} (want $(( (0x80c) / 4 + 1 )))"
  [ "${MW:-0}" -lt 10 ] && echo "  *** WARN: the micom read came back empty - do NOT read anything into it ***"
  ARGS="$ARGS --sink micom=$LDIR/micom.txt"
  ssh "rm -f $RDIR.rxb*.bin $RDIR.micom.txt" 2>/dev/null
  [ -f "$BEACON_PARSER" ] || die "missing $BEACON_PARSER"
  echo
  python3 "$BEACON_PARSER" --label "task 36 stage beacon - $1 - $(date '+%F %T')" $ARGS
}

if [ "$MODE" = census ]; then
  say "PRE-FIRE BASELINE. This is what stock webOS already has at each sink."
  echo "Run it immediately BEFORE the fire; the post-fire readbeacon is only"
  echo "meaningful next to it."
  t 'head -30 /proc/iomem' 2>/dev/null | sed 's/^/  /'
  beacon_dump census
  echo
  echo "Save this output. Without it, a post-fire 'all zeros' cannot be"
  echo "told apart from 'our kernel never wrote there'."
  exit 0
fi

if [ "$MODE" = readbeacon ]; then
  beacon_dump readbeacon
  echo
  say "how to read this"
  cat <<'EOF'
  slot 0  = sentinel. Present  => this address is a working channel AND the
            kernel reached mm_init. Absent => the kernel never got that far,
            or this address does not survive. Compare with the `census` run.
  slots 1+ = one per boot stage, in order, each with the stage name and the
            jiffies it was written at. The highest slot present is the last
            stage our kernel reached.
  HEARTBEAT = the 250 ms pet timer's counter, rewritten in place, so its
            value after the reset is the LAST time our kernel was provably
            alive. 2 s => it died at 2 s. 14 s => it was fine until 14 s and
            something outside killed it.
  CKSUM-BAD / NOT-CLEAN => the record is ours but was modified in place, i.e.
            something wrote to it after we did.
EOF
  exit 0
fi

# --------------------------------------------------------------- stickinfo ---
# TASK 42. READ-ONLY, and the mode to run BEFORE every v78 fire - it now GATES
# the fire, because v78 writes 512 KiB over whatever is at $STICKOFF.
#
# The v78 kernel writes RAW, 512 bytes at a time, at a fixed offset. No
# filesystem, no mount, no mkfs, no superblock: deliberate, because the kernel
# is expected to die without warning, and a raw single-sector write can cost at
# most the tail of ONE 64-byte record.
#
# MEASURED ON THE TV 2026-09-27 (task 41's stickinfo, re-checked here): sda1 is
# NOT empty. It starts with an ISO9660 volume descriptor ("CD001", volume id
# ARCH_202607) whose declared size (640832 x 2048 = 1.31 GB) is LARGER than the
# partition itself - i.e. a full DVD image is on the stick. A v78 fire writes
# 512 KiB at $STICKOFF and WILL corrupt part of that image. That is the user's
# call to make, not this script's.
#
# sda2 holds the LG firmware dump. It is never written: the kernel's own
# allowlist (rex_sticklog_dev_ok) refuses it before opening anything, and the
# check below refuses it before the fire is even staged.
if [ "$MODE" = stickinfo ]; then
  say "USB STICK: devices (read-only)"
  t 'ls -l /dev/sd* 2>/dev/null' 2>/dev/null | sed 's/^/  /'
  t 'grep -E " (sd[a-z]|sd[a-z][0-9]+)$" /proc/partitions' 2>/dev/null | sed 's/^/  /'
  t 'mount | grep -i usb' 2>/dev/null | sed 's/^/  /'
  echo
  say "1. TARGET SAFETY: is $STICKDEV something we are allowed to write?"
  # The same rule the kernel applies, applied here so a typo never reaches a
  # fire. sda2 is named explicitly because it is the firmware dump.
  case "$STICKDEV" in
    /dev/sda2)
      cat <<'EOF'
  *** REFUSED: /dev/sda2 is the LG firmware dump. ***
  The v78 kernel refuses it too (rex_sticklog_dev_ok) before it opens or
  writes anything, so a fire pointed here would simply not log. Point the
  logger at a different partition instead; do not "make it work" by relaxing
  either check.
EOF
      exit 1 ;;
    /dev/sd[a-z]1)  echo "  OK: $STICKDEV is partition 1 of a /dev/sdX disk" ;;
    *) echo "  *** REFUSED: $STICKDEV does not match /dev/sd<X>1. ***"; exit 1 ;;
  esac
  echo
  say "2. what is at offset $STICKOFF on $STICKDEV (what a v78 fire overwrites)"
  # $STICKOFF is in bytes; busybox dd has no seek_bytes, so convert here and
  # pass a 512-byte-granular skip, which is all the kernel ever uses.
  OFF_DEC=$(printf '%d' "$STICKOFF")
  t "dd if=$STICKDEV bs=512 count=1 skip=$((OFF_DEC / 512)) 2>/dev/null | hexdump -C | head -3" | sed 's/^/  /'
  # pull the ISO primary volume descriptor (LBA 16) and parse it LOCALLY: the
  # ssh banner shares stdout with the command, so comparing a remote string
  # against "CD001" does not work.
  PVD=$(mktemp /tmp/rexpvd.XXXXXX)
  ssh "timeout -t 15 dd if=$STICKDEV bs=2048 skip=16 count=1 2>/dev/null" > "$PVD" 2>/dev/null
  ISO=$(dd if="$PVD" bs=1 skip=1 count=5 2>/dev/null | tr -d '\r\n')
  if [ "$ISO" = "CD001" ]; then
    VOL=$(dd if="$PVD" bs=1 skip=40 count=32 2>/dev/null | tr -d '\000' | tr -d '\r')
    VBLK=$(od -An -tu4 -j80 -N4 "$PVD" 2>/dev/null | tr -d ' ')
    echo "  *** $STICKDEV IS AN ISO9660 IMAGE (volume id '$VOL',"
    echo "  *** declared $VBLK x 2048 B = $((VBLK * 2048 / 1048576)) MiB). ***"
    echo "  *** A v78 fire WILL OVERWRITE $STICKLEN bytes of it at $STICKOFF. ***"
  else
    echo "  (no ISO9660 signature at LBA 16)"
  fi
  rm -f "$PVD"
  echo
  say "3. is there already a v78 log there?"
  t "dd if=$STICKDEV bs=512 count=64 skip=$((OFF_DEC / 512)) 2>/dev/null | strings -n 5 | head -6" | sed 's/^/  /'
  echo "  (REXSL2 above => a v78 fire already wrote records here)"
  cat <<EOF

  WHAT TO DO NEXT
    * A v78 fire writes $STICKLEN bytes at offset $STICKOFF of $STICKDEV and
      nothing else. No mkfs, no mount, no other sector. If that range holds
      something you want to keep, do not fire.
    * If you do not care about the image above, fire with:
          REX_STICKCONFIRM=1 ./fire-usb2-v80.sh fire v80
    * If you want to keep it, either
        - point the logger at a different empty partition or stick:
              REX_STICKDEV=/dev/sdb1 REX_STICKCONFIRM=1 \\
              ./fire-usb2-v80.sh fire v80
          (the kernel requires a partition node and only partition 1; it
           refuses /dev/sdX and refuses sda2), or
        - choose an offset past the end of the image:
              REX_STICKOFF=0x14000000 ...
          (MUST be 512-aligned, and MUST be the same value used later for
           readstick, or readstick decodes the wrong bytes).
    * sda2 is never written by anything here.
EOF
  exit 0
fi

# --------------------------------------------------------------- readstick ---
# TASK 42. READ-ONLY. Pull the log off the stick AFTER the board has reset to
# stock. No mount and no filesystem on either side: the kernel wrote raw sectors
# at $STICKOFF, so this reads the same bytes back with dd and decodes them
# locally with c1-tools/sticklog/readstick.py.
if [ "$MODE" = readstick ]; then
  LDIR=${REX_OUT:-$HOME/lgtv-usb/live-artifacts/sticklog-$(date +%Y%m%d-%H%M%S)}
  mkdir -p "$LDIR"
  [ -f "$PARSER" ] || die "missing decoder $PARSER"
  case "$STICKDEV" in
    /dev/sda2) die "/dev/sda2 is the firmware dump and is never read for a log" ;;
    /dev/sd[a-z]1) : ;;
    *) die "STICKDEV=$STICKDEV is not a /dev/sd<X>1 partition" ;;
  esac
  say "pulling $STICKLEN bytes from $STICKDEV at offset $STICKOFF (read-only)"
  # busybox dd has no seek_bytes, so convert the byte offset to a 512-byte
  # skip. That is exactly the granularity the kernel writes at.
  OFF_DEC=$(printf '%d' "$STICKOFF")
  LEN_DEC=$(printf '%d' "$STICKLEN")
  BS=$((OFF_DEC / 512))
  NB=$((LEN_DEC / 512))
  echo "  dd if=$STICKDEV bs=512 skip=$BS count=$NB"
  # The ssh banner shares stdout with the command, so it would be prepended to
  # the binary stream. Taking the LAST $LEN_DEC bytes drops it: the payload is
  # always the tail of what was captured.
  RAW=$(mktemp /tmp/rexstick.XXXXXX)
  ssh "timeout -t 120 dd if=$STICKDEV bs=512 skip=$BS count=$NB 2>/dev/null" > "$RAW" 2>/dev/null
  GOT=$(stat -c%s "$RAW" 2>/dev/null || echo 0)
  echo "  pulled $GOT bytes (wanted $LEN_DEC)"
  if [ "$GOT" -lt "$LEN_DEC" ]; then
    echo "  *** short read. Is the stick still in, and is $STICKDEV still the"
    echo "  *** same partition it was at fire time? ***"
  fi
  tail -c "$LEN_DEC" "$RAW" > "$LDIR/stick-region.bin" 2>/dev/null
  rm -f "$RAW"
  say "decoding $LDIR/stick-region.bin"
  # v79 fix: stick-region.bin ALREADY starts at $STICKOFF (dd skip=$BS), so
  # the parser must seek 0 inside it. Passing --base "$STICKOFF" made
  # readstick.py seek 1 MiB into a 512 KiB file and read nothing.
  # The printed phys_off is thus the offset INSIDE the region; the record's
  # own SECTOR field (partition-relative, 2048 = 1 MiB) is the absolute one.
  echo "  (region base on $STICKDEV = $STICKOFF; phys_off printed is region-relative)"
  python3 "$PARSER" "$LDIR/stick-region.bin" --base 0 --len "$LEN_DEC" ${REX_QUIET:+--quiet}
  RC=$?
  echo
  echo "  raw region saved: $LDIR/stick-region.bin"
  if [ $RC -ne 0 ]; then
    cat <<'EOF'
  NO VALID RECORDS FOUND. What that means, in order of likelihood:
    1. The panel showed MAGENTA -> /dev/sda1 never appeared. The USB bus never
       came up in our kernel, so there was nothing to write to. That is the
       single most important thing this fire can tell us, and it is a result.
    2. The panel showed YELLOW  -> the device was there and the write failed.
    3. The panel showed neither -> the kernel died before late_initcall, i.e.
       before the logger's retry thread could open anything.
    4. The log IS there but this read covered the wrong range: check that the
       REX_STICKOFF used for `fire` matches the one used for `readstick`.
EOF
  fi
  exit 0
fi

# --------------------------------------------------------------- readmarks ---
# TASK 304. READ-ONLY. The /init step marks live at 1.5 MiB (sector 3072),
# one 512-byte sector per step, 3073 upwards for /init's own marks.
# task 307: the wifi bring-up runs in a BACKGROUND subshell from markn=100
# (sector 3172+), so the window must cover 256 sectors (to 3327) or every
# wifi/census/dmesg mark is invisible on readback.
if [ "$MODE" = readmarks ]; then
  case "$STICKDEV" in
    /dev/sda2) die "/dev/sda2 is the firmware dump and is never read for marks" ;;
    /dev/sd[a-z]1) : ;;
    *) die "STICKDEV=$STICKDEV is not a /dev/sd<X>1 partition" ;;
  esac
  say "pulling 256 sectors from $STICKDEV at sector 3072 (read-only)"
  RAW=$(mktemp /tmp/rexmarks.XXXXXX)
  ssh "timeout -t 30 dd if=$STICKDEV bs=512 skip=3072 count=256 2>/dev/null" > "$RAW" 2>/dev/null
  tail -c 131072 "$RAW" > "$RAW.m"
  rm -f "$RAW"
  echo "  MARK lines found:"
  strings -n 5 "$RAW.m" | grep '^MARK ' | sed 's/^/    /' || echo "    (none)"
  echo "  raw marks saved: $RAW.m"
  exit 0
fi

# ---------------------------------------------------------------- readlog -----
if [ "$MODE" = readlog ]; then
  LEN=${LEN:-0x80000}      # the kernel maps REX_LOGDUMP_SIZE = 0x80000
  say "reading the REXLOG42 mirror at $PHYS ($LEN bytes) with physdump"
  # NOT `dd if=/dev/mem`. read_mem() on this kernel checks only
  # valid_phys_addr_range() (< high_memory) and then copies through __va(addr);
  # 0x34000000 passes the check and is unmapped, so that read faults in STOCK
  # webOS. physdump mmap()s /dev/mem instead: mmap_mem() -> phys_mem_access_prot()
  # -> remap_pfn_range(), i.e. page tables, with no linear-map check at all.
  [ -f "$PHYSDUMP" ] || die "missing $PHYSDUMP (build: aarch64-linux-gnu-gcc -static -O2 -o physdump physdump.c)"
  LMD5=$(md5sum "$PHYSDUMP" | cut -d' ' -f1)
  xfer "$PHYSDUMP" /tmp/physdump || die "scp physdump failed"
  RMD5=$(ssh 'md5sum /tmp/physdump' | cut -d' ' -f1 | tr -d '\r')
  echo "physdump md5: local $LMD5 / TV $RMD5"
  [ "$LMD5" = "$RMD5" ] || die "physdump md5 mismatch on the TV"
  t chmod +x /tmp/physdump
  t "/tmp/physdump $PHYS $LEN /tmp/rexlog.bin"
  ssh 'ls -l /tmp/rexlog.bin; head -c 8 /tmp/rexlog.bin | od -c | head -1; strings -n 6 /tmp/rexlog.bin | tail -120' \
    | grep -viE 'WARNING|post-quantum|openssh|upgraded|PQC'
  exit 0
fi

# ---------------------------------------------------------------- restore -----
if [ "$MODE" = restore ]; then
  # Order matters (verified live 2026-09-27): a frozen display IGNORES flip_test,
  # so unfreeze FIRST. Then point FB0 back at its first page (0x56c00000) as AFBC.
  say "restoring the panel to webOS (unfreeze -> afbc scanout -> CONT -> refresh page 2)"
  t echo "0 > /proc/lg/fbdev/freeze"
  t echo "\"0 0x56c00000 7680 1920 1080 afbc\" > /proc/lg/fbdev/flip_test"
  SM=$(ssh 'pgrep surface-manager' 2>/dev/null | tr -d '\r')
  [ -n "$SM" ] && { ssh "kill -CONT $SM"; echo "compositor CONT ($SM)"; } || echo "WARN: no surface-manager"
  # webOS flips between 0x56c00000 and 0x57418000 but only redraws damaged
  # regions, so our paint stays in page 2 and the panel flickers. Copy page 1
  # over page 2 (0x818000 bytes, both inside mapped RAM) - verified fix.
  ssh "timeout -t 15 dd if=/dev/mem of=/tmp/fbA.bin bs=4096 skip=355328 count=2072 2>/dev/null && timeout -t 15 dd if=/tmp/fbA.bin of=/dev/mem bs=4096 seek=357400 count=2072 conv=notrunc 2>/dev/null && echo page2-refreshed; rm -f /tmp/fbA.bin"
  t cat /proc/lg/fbdev/fb0/fbmem
  exit 0
fi

# ---------------------------------------------------------- display-check ----
# Task 30. Strictly READ-ONLY: it writes nothing on the TV, not even /tmp, and
# never signals a process. It exists because `fbmem` alone has never settled
# "is the panel really scanning our buffer": fbmem is what the *driver* believes,
# while the answer that matters is the address the OSD hardware is fetching from.
# The two disagree in the wild (measured 2026-09-27: fbmem said 0x57418000,
# the OSD xlist0 bitmap register said 0x56c00000), so read both.
if [ "$MODE" = display-check ]; then
  say "PRE-FLIGHT"
  t 'cat /proc/cmdline | cut -c1-60' 2>/dev/null | sed 's/^/  cmdline: /'

  say "1. driver cache: /proc/lg/fbdev/fb0/fbmem  (what FBDEV thinks it programmed)"
  FBMEM=$(t cat /proc/lg/fbdev/fb0/fbmem 2>/dev/null | tr -d '\r' | tail -1)
  echo "  $FBMEM"

  say "2. driver state: /proc/lg/fbdev/osdinfo (FB0 lines only)"
  t cat /proc/lg/fbdev/osdinfo 2>/dev/null \
    | grep -E '^FB\(|b_use_afbc|b_osd_hdr_flush|fb_base_phys|osd_bm_paddr|pixel.stride|bits_per_pixel|fb_flip_cnt'

  say "3. HARDWARE: the OSD register block, per 0x100-byte xlist entry"
  # /proc/lg/fbdev/regdump prints the OSD block (base 0xc9010100) one dword per
  # line, as " 0xc9010338 (+0x0238) = 56c00000". The driver's per-xlist struct
  # (FBDEV_O20_CMN_WriteHdrRegs) keeps the bitmap ("fbmem") address at +0x238 and
  # OSD_CTRL_HDR2 (w/h) at +0x228, so xlist N's bitmap register is
  # 0xc9010100 + N*0x100 + 0x238.
  RD=$(t cat /proc/lg/fbdev/regdump 2>/dev/null)
  HW=""
  for n in 0 1 2; do
    reg=$(printf '0x%x' $((0xc9010100 + 0x238 + n * 0x100)))
    val=$(echo "$RD" | grep -F "$reg " | head -1 | sed -n 's/.*= *//p' | tr -d '\r')
    [ "$n" = 0 ] && HW=$val
    echo "  xlist$n bitmap register ($reg) = ${val:-<not found>}"
  done
  echo "  HW_SCANOUT=0x${HW:-?}   FB=$FB"
  case "$HW" in
    "${FB#0x}") echo "  => the OSD hardware IS fetching from $FB. A kernel paint there is visible." ;;
    "")         echo "  => could not read the register; do not trust this check." ;;
    *)          echo "  => the OSD hardware is fetching from 0x$HW, NOT from $FB.
     A kernel paint at $FB would be INVISIBLE. That is the whole 'nothing on the
     panel' failure mode: do NOT fire until flip_test has moved the hardware." ;;
  esac

  say "4. freeze: not readable on this driver"
  t cat /proc/lg/fbdev/freeze 2>/dev/null | sed 's/^/  /'
  echo "  (proc(6) read is unimplemented; the freeze flag is the driver ctx byte +34."
  echo "   Infer it: after flip_test, if the hardware address and fbmem agree and"
  echo "   stay that way across two reads 5 s apart, the freeze took.)"

  say "5. compositor"
  # NB: never start a remote command with $(...) - the remote shell expands it
  # before busybox timeout runs, and timeout then tries to exec "p=1880".
  t 'pgrep surface-manager | while read x; do echo "  pid $x state $(cut -d" " -f3 /proc/$x/stat)"; done' 2>/dev/null
  t 'pgrep surface-manager >/dev/null || echo "  surface-manager NOT RUNNING"' 2>/dev/null
  echo "  state T = SIGSTOPped (our takeover holds), R/S = running (it can flip again)."

  say "6. second read of fbmem (5 s later) - did anything move?"
  sleep 5
  FBMEM2=$(t cat /proc/lg/fbdev/fb0/fbmem 2>/dev/null | tr -d '\r' | tail -1)
  echo "  $FBMEM2"
  [ "$FBMEM" = "$FBMEM2" ] && echo "  stable" || echo "  CHANGED - something is still re-programming the OSD"
  exit 0
fi

# ---------------------------------------------------------------- bootbase ----
# READ-ONLY. The rex_rebootat channel (task 31) turns the board reset itself
# into a progress signal, but "2222 came back 45 s after kexec -e" only means
# something once you know how long stock takes from reset to ssh. That number
# is NOT a constant of the machine - it depends on how far into the eMMC/FS
# check webOS is when dropbear starts - so it is measured, once per fire, from
# the TV's own /proc/stat `btime` (the epoch the running stock kernel started):
#
#   B = (local time port 2222 first answered) - btime
#
# and the stage's own time is (observed 2222 time) - B. Run this right after a
# fire (or after any plain power-cycle) with the wall clock noted.
# NB on parsing btime: do NOT `tr -dc 0-9` the whole ssh output - the login
# banner carries digits of its own and they get glued onto the number. Take
# the field that follows the literal "btime " instead.
if [ "$MODE" = bootbase ]; then
  say "stock kernel start epoch (read-only)"
  NOW=$(date +%s)
  BT=$(ssh 'timeout -t 10 sh -c "grep -m1 btime /proc/stat"' 2>/dev/null | grep -o 'btime [0-9]*' | head -1 | cut -d' ' -f2)
  UP=$(ssh 'timeout -t 10 cat /proc/uptime' 2>/dev/null | tr -dc '0-9.')
  [ -n "$BT" ] || die "could not read /proc/stat btime (is the TV on stock webOS?)"
  echo "  local now (epoch)   = $NOW"
  echo "  btime (kernel start)= $BT"
  echo "  stock uptime now    = ${UP:-?} s   (now-btime = $((NOW - BT)) s)"
  echo "  => right after a fire, (the local time 2222 first answered) - $BT = B,"
  echo "     the stock reset->ssh cost to subtract from every observation."
  exit 0
fi

# ----------------------------------------------------------------- probe -----
say "PRE-FLIGHT: is the TV on stock webOS and is it reachable?"
ssh 'cat /proc/cmdline | cut -c1-80' | grep -qiE 'modelName|OLED55C17' \
  || echo "  (cannot confirm stock cmdline — carry on, but note it)"
t cat /proc/lg/fbdev/fb0/fbmem | tee /tmp/fbmem.before
echo "  ^ scanout BEFORE takeover"

if [ "$MODE" != probe ]; then
  [ -f "${IMG:-}" ] || die "missing image $IMG"
  [ -f "$DTB" ]       || die "missing dtb $DTB"
  say "STAGE: push + verify"
  # TASK 42: the write gate. v78 overwrites $STICKLEN bytes at $STICKOFF of
  # $STICKDEV, and `stickinfo` measured an ISO9660 image there. Refuse to
  # stage unless the human has explicitly confirmed they are OK with that.
  if [ "${REX_STICKCONFIRM:-0}" != 1 ]; then
    say "REFUSING TO STAGE: REX_STICKCONFIRM is not set"
    cat <<EOF
  A v78 fire writes $STICKLEN bytes at offset $STICKOFF of $STICKDEV.
  Run '$0 stickinfo' first: it will tell you what is currently there.
  If that is acceptable:
      REX_STICKCONFIRM=1 $0 fire v80
  If it is not, pick another partition or offset - see the stickinfo output.
EOF
    exit 1
  fi
  echo "  REX_STICKCONFIRM=1 given: proceeding to overwrite $STICKLEN bytes at $STICKOFF of $STICKDEV"
  # NOTE: do NOT pre-zero the region from here. Stock webOS has sda1 mounted
  # rw (tfat), so a raw dd from this side would race the FAT driver's cache.
  # The first fire has nothing to clear anyway (no REXSL2 records exist in the
  # region, checked on the TV). If a LATER fire needs the ring cleared because
  # an earlier one wrote records, do it from the PC with the stick unplugged.
  xfer "$IMG" /tmp/Image      || die "scp image failed"
  xfer "$DTB" /tmp/fdt.dtb    || die "scp dtb failed"
  xfer "$D/kexec-aarch64" /tmp/kexec-aarch64 || die "scp kexec failed"
  t chmod +x /tmp/kexec-aarch64
  echo "--- md5 on the TV vs local (must match) ---"
  REMOTE=$(ssh 'md5sum /tmp/Image /tmp/fdt.dtb /tmp/kexec-aarch64' | tr -d '\r')
  echo "$REMOTE"
  LOCAL="  $(md5sum "$IMG" | cut -d' ' -f1)  (Image)
  $(md5sum "$DTB" | cut -d' ' -f1)  (fdt.dtb)
  $(md5sum "$D/kexec-aarch64" | cut -d' ' -f1)  (kexec-aarch64)"
  echo "--- expected ---"; echo "$LOCAL"
  echo "$REMOTE" | grep -q "$(md5sum "$IMG" | cut -d' ' -f1)" || die "IMAGE MD5 MISMATCH — the push was truncated, do not fire"
  echo "  image md5 OK"
  echo "  size on TV: $(ssh 'stat -c%s /tmp/Image' | tr -d '\r')  (local $(stat -c%s "$IMG"))"
fi

if [ "${REX_NOTAKEOVER:-0}" = 1 ]; then
  say "DISPLAY TAKEOVER SKIPPED (REX_NOTAKEOVER=1)"
  cat <<'EOF'
  The panel keeps scanning whatever webOS left it on, so NOTHING our kernel
  paints will be visible. That is expected and irrelevant for a beacon fire:
  the channel is RAM/MMIO, not the screen. This flag exists because the
  takeover is the one variable that differs between the Sep 13 fires and
  today's v65 control, and leaving it out makes a v76 fire a clean A/B.
  The panel is left exactly as webOS had it, so there is nothing to restore.
EOF
  [ "$MODE" = probe ] && { say "PROBE: nothing to probe with the takeover off."; exit 0; }
else
say "DISPLAY TAKEOVER (without this, NO kernel paint is ever visible)"
# A frozen display silently ignores flip_test (the freeze byte gates every
# update path), and the freeze state can't be read back, so ALWAYS unfreeze first.
# The live compositor re-flips FB0 many times a second: pause it FIRST, or it
# overwrites our flip_test before we can check or freeze it (verified live).
ssh 'SM=$(pgrep surface-manager); [ -n "$SM" ] && kill -STOP "$SM" && echo "compositor STOPped ($SM)" || echo "WARN: no surface-manager"'
t echo "0 > /proc/lg/fbdev/freeze"
t echo "\"0 $FB 7680 1920 1080 argb\" > /proc/lg/fbdev/flip_test"
# fbmem is the driver's cache and can lag the hardware by seconds: poll it
# BEFORE freezing (while frozen, nothing updates).
AFTER=""
for i in 1 2 3 4 5 6; do
  sleep 1
  AFTER=$(t cat /proc/lg/fbdev/fb0/fbmem)
  echo "$AFTER" | grep -qi 'argb' && break
done
echo "$AFTER"
t echo "1 > /proc/lg/fbdev/freeze"
if echo "$AFTER" | grep -qi 'argb'; then
  echo "  *** TAKEOVER CONFIRMED: scanout is raw ARGB at $FB ***"
else
  echo "  *** TAKEOVER NOT CONFIRMED (no 'argb' in fbmem). ***"
  echo "  *** Every kernel paint will be INVISIBLE.  Do NOT fire. ***"
  echo "  Run './fire-usb2.sh restore' and tell Claude before retrying."
  exit 2
fi

# A VISIBLE test block, not a single pixel (task 29): one pixel on a 55" panel
# is invisible, which made this step prove nothing.
#   1024 x 256 px opaque red (BGRA 00 00 ff ff), top-left of the 1920x1080
#   raw-ARGB buffer at $FB. One row is exactly 4096 bytes = one page and $FB is
#   page aligned, so each row is a single `dd bs=4096 seek=<page>` with no
#   byte-offset arithmetic on the TV. The buffer stride (7680) is irrelevant:
#   we only write the first 4096 bytes of each row.
# 0x57418000..+1 MB is inside the linear map, so write() through /dev/mem is
# safe here (mem_guard checks it).
say "PUSH A 1024 x $PROBE_H RED TEST BLOCK (proves the panel scans $FB right now)"
mem_guard "$FB" $((PROBE_H * 4096)) || exit 1
[ -f "$REDBLOCK" ] && [ "$(stat -c%s "$REDBLOCK")" = "4096" ] || {
  mkdir -p "$(dirname "$REDBLOCK")"
  printf '\x00\x00\xff\xff%.0s' {1..1024} > "$REDBLOCK"   # 1024 px = one page
}
xfer "$REDBLOCK" /tmp/redrow.bin || die "scp redrow failed"
RMD5=$(ssh 'md5sum /tmp/redrow.bin' | cut -d' ' -f1 | tr -d '\r')
LMD5=$(md5sum "$REDBLOCK" | cut -d' ' -f1)
echo "redrow md5: local $LMD5 / TV $RMD5"
[ "$LMD5" = "$RMD5" ] || die "redrow md5 mismatch on the TV"
ssh "timeout -t 30 sh -c 'i=0; while [ \$i -lt $PROBE_H ]; do dd if=/tmp/redrow.bin of=/dev/mem bs=4096 seek=\$(( $FB/4096 + i )) conv=notrunc 2>/dev/null || echo ROW\$i-FAILED; i=\$((i+1)); done; echo block-written \$i pages at $FB'"

if [ "$MODE" = probe ]; then
  say "PROBE DONE. The panel is in raw-ARGB mode with a 1024 x $PROBE_H red block at $FB."
  echo "Nothing was kexec'd. If you do NOT see a red rectangle top-left, the takeover is lying to us."
  echo "Recover with: $0 restore   (or just power-cycle)"
  exit 0
fi
fi   # end of the REX_NOTAKEOVER branch

say "KEXEC LOAD"
echo "cmdline: $CMDLINE"
t /tmp/kexec-aarch64 -l /tmp/Image --dtb=/tmp/fdt.dtb "--command-line=\"$CMDLINE\""
LOADED=$(ssh 'cat /sys/kernel/kexec_loaded' 2>/dev/null | tr -d '\r')
echo "kexec_loaded=$LOADED"
[ "$LOADED" = "1" ] || die "kexec_loaded != 1 — refusing to fire"

if [ "$MODE" = stage ]; then
  say "STAGED, NOT FIRED. The panel is raw-ARGB with a frozen compositor."
  echo "Fire it with:  $0 fire $TAG    (this script would re-stage, which is fine)"
  echo "Or hand the panel back:        $0 restore"
  exit 0
fi

say "FIRE"
echo "WATCH THE PANEL. Report the LAST full-screen colour you see."
echo "  red 'REX OS'                     paging_init ran."
echo "  dark grey + green USB lines      late_initcall_sync(rex_usblog_init) ran."
echo "  CYAN   'REX STICKLOG'            GOOD: /dev/$STICKDEV found, a write was"
echo "                                    verified by readback. The log is good;"
echo "                                    read it with:  $0 readstick"
echo "  YELLOW 'REX STICKLOG'            the device was found, the write failed."
echo "  MAGENTA 'REX STICKLOG'           /dev/$STICKDEV never appeared in 20 s."
echo "                                    THE USB BUS NEVER CAME UP. That is a"
echo "                                    real finding - there is no file to read."
echo "  BLUE / GREEN held 25 s           die() / panic(); the message is on the"
echo "                                    panel AND a PANIC/DIE record is on the"
echo "                                    stick. Photograph it."
echo "  none of the above                the kernel died before late_initcall."
sync
t sync; t sync
KEXEC_T=$(date +%s)
if [ "${RMMOD:-0}" = 1 ]; then
  # v98-rmmod: do NOT fire from here. Ship the teardown script and start it
  # DETACHED, so the ssh dying with wlan0 does not kill it. The script does
  # gate -> stop connman/wpa -> wlan0 down -> rmmod -> verify -> kexec -e.
  say "RMMOD TEARDOWN (stock unloads its own driver, then kexecs)"
  TMP=$(mktemp /tmp/rex-rmmod.XXXXXX)
  rmmod_script > "$TMP"
  LMD5=$(md5sum "$TMP" | cut -d' ' -f1)
  xfer "$TMP" /tmp/rex-rmmod.sh || die "scp of the teardown script failed"
  RMD5=$(ssh 'md5sum /tmp/rex-rmmod.sh' | cut -d' ' -f1 | tr -d '\r')
  echo "teardown script md5: local $LMD5 / TV $RMD5"
  [ "$LMD5" = "$RMD5" ] || die "teardown script md5 mismatch on the TV"
  ssh 'chmod +x /tmp/rex-rmmod.sh' || die "chmod of the teardown script failed"
  rm -f "$TMP"
  echo "the link drops in ~2 s, when the script takes wlan0 down. Expected."
  echo "teardown log (eMMC, survives a board reset): /mnt/lg/cmn_data/rex-rmmod.log"
  echo "read it later with:  $0 rmmodlog"
  ssh 'nohup setsid /tmp/rex-rmmod.sh </dev/null >/tmp/rex-rmmod.out 2>&1 & echo launched' < /dev/null || true
else
  ssh '/tmp/kexec-aarch64 -e' || true
fi
echo
echo "=== fired. polling ports (22=dropbear 23=busybox telnetd 2222=stock=reset) ==="
for i in $(seq 1 24); do
  p=""
  for port in 22 23 2222; do
    timeout 2 bash -c "cat </dev/null >/dev/tcp/$TV/$port" 2>/dev/null && p="$p $port"
  done
  [ -n "$p" ] && echo "t+$((i*5))s OPEN:$p"
  case "$p" in *2222*) echo "=> stock is back: that is a BOARD RESET."; break;; esac
  sleep 5
done
# With rex_rebootat the interesting number is the wall clock at which 2222
# answered, minus B (stock's reset->ssh cost, see `bootbase`). Print both.
if [ -n "${CMDLINE:-}" ] && case "$CMDLINE" in *rex_rebootat=*) true;; *) false;; esac; then
  NOW=$(date +%s)
  BT=$(ssh 'timeout -t 10 sh -c "grep -m1 btime /proc/stat"' 2>/dev/null | grep -o 'btime [0-9]*' | head -1 | cut -d' ' -f2)
  say "rex_rebootat timing"
  echo "  stage                 = ${REX_STAGE:-entry}"
  echo "  kexec -e at (epoch)   = $KEXEC_T"
  echo "  2222 answered at      = $NOW"
  [ -n "$BT" ] && echo "  stock btime           = $BT  => B (reset->ssh) = $((NOW - BT)) s" \
    || echo "  (no btime: port 2222 never came back, so the stage was NOT reached)"
  [ -n "$BT" ] && echo "  => stage reached ~$((NOW - BT)) s after the reset the kernel issued"
fi
echo "=== done. If the box reset, pull the crash log with:  $0 readlog ==="
