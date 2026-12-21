# LG C1 (OLED55C17LB): our own kernel, online over Wi-Fi

This is the second TV in this repo. The top-level README covers the 50UP81009LR
(Realtek). This folder is the **LG C1**, an LG1K SoC (aarch64), webOS 6, stock kernel
`4.4.84-229.kcl4tv.6`.

## Status (2026-12-21)

| Version | What happened |
|---|---|
| v47 | our kernel stays up (micom keepalive solved) |
| v103 | Wi-Fi driver loads without crashing (struct ABI fix) |
| v104 | Wi-Fi chip wakes up: `wlanProbe: probe success` |
| v106 | `wpa_supplicant` runs, scans, associates |
| **v107** | **ONLINE**: DHCP lease, ping 0 % loss, ssh into our kernel **over Wi-Fi** |
| **v108** | **stable**: 4-band ABI fix, online 6+ min with no oops (v107 died at ~3-4 min) |

As far as we know, this is the first time a self-built kernel has run the LG C1's own
MT7668 Wi-Fi. There's no cable and no serial console: everything runs in RAM via
`kexec`, and a power-cycle returns the TV to stock.

What v107 looked like from the PC:

```
$ ssh root@<tv-ip>        # port 22 = our dropbear, NOT stock webOS
Linux (none) 4.4.84 #258 SMP PREEMPT Mon Dec 21 13:47:41 CET 2026 aarch64
wlan0  inet addr:<lan-ip>  (+ a global IPv6 address)
```

## The four walls (and one more)

Each fix only revealed the next problem.

1. **`struct wiphy` was 8 bytes short (v103).** LG ships the Wi-Fi driver
   (`wlan_mt7668.ko`) as a binary built against *their* kernel headers. Their
   `struct wiphy` is 1056 bytes; ours was 1048. Everything after `bands[]` was
   shifted, so the driver read its `reg_notifier` as `regd` and overran its private
   area. We padded the struct.
2. **The chip must be released before kexec (v104).** If stock webOS still holds the
   chip when we jump, it never answers again (`-110` timeout on the first USB EP5
   read). The fire script now `rmmod`s `wlan_mt7668_usb` on stock first.
3. **`wpa_supplicant` couldn't start (v106).** It's stock's 32-bit ARM binary (glibc
   2.28). It needs `libpthread.so.0` plus a `libsystemd` chain (`libcap`, `libmount`,
   `libblkid`, `libuuid`). We added all six to the initramfs.
4. **Our DHCP script killed the link (v107).** busybox `udhcpc`'s `deconfig` hook ran
   `ifconfig wlan0 down` on every retry. That drops the association about 0.7 s
   after each `CTRL-EVENT-CONNECTED`. Now `deconfig` only clears the address, and
   DHCP waits for CONNECTED.
5. **The real cause behind wall 1 (v108).** A few minutes after going online, v107
   oopsed in `mtk_cfg80211_scan+0x1f0` (task `wpa_supplicant`, via `rdev_scan`). The
   driver read `request->channels[]` at `+0x70`; ours was at `+0x68`.
   Disassembling stock's `nl80211_trigger_scan` gave the layout (`wdev @0x40`,
   `wiphy @0x58`, `no_cck @0x6a`, `channels @0x70`), and it only fits one answer:
   **LG's kernel has 4 Wi-Fi bands, upstream 4.4 has 3.** Every per-band array
   (`wiphy.bands[]`, `scan_request.rates[]`, `bitrate_mask.control[]`, …) is one
   slot longer. The v103 "pad" was really `bands[3]`. v108 adds a reserved 4th band
   and removes the pad. The first scans never crashed because they had more than 32
   channels, and the driver skips that loop then.

**Lesson:** when you run a vendor's binary driver on your own kernel, check *every*
struct it touches against the stock kernel's disassembly. One wrong `#define` can
look like five different bugs.

## How it boots

```
stock webOS (rooted) → rmmod wlan_mt7668_usb → kexec -l Image + full stock dtb
  → kexec -e → OUR kernel (RAM only)
      → micom keepalive (kernel timer, doorbell 0xf0004204)
      → /init (busybox): insmod wlan_mt7668.ko → wpa_supplicant → udhcpc → dropbear :22
      → status on the panel via /proc/rex_screen, full log to a USB stick
```

## Seeing what happens without a serial port

- **`/proc/rex_screen`**: userspace writes `"AARRGGBB LINE1|LINE2"` and the kernel
  paints it to the panel. Green = online, blue = Wi-Fi up without an IP, orange =
  failure.
- **A blue `DIE: OOPS` screen with `PC=`** is painted by our `die()` hook.
- **USB stick log**: the kernel writes a ring (stages, heartbeats, oops PC/LR/
  backtrace) and `/init` writes dmesg plus the `wpa_supplicant -dd` log to raw sectors.
  After the next boot to stock, `tools/fire.sh readstick` or
  `tools/readstick-local.sh` reads it, read-only.

## What's in here

| Path | What |
|---|---|
| `kernel/c1-port.diff` | our changes on top of the K7LP GPL `linux-4.4.3` used in `../rexos/kernel` |
| `kernel/c1.config` | the kernel `.config` |
| `initramfs/init` | the whole boot script (Wi-Fi bring-up, status screens, logging) |
| `initramfs/c1-initramfs.list` | `gen_init_cpio` list: which stock files go in |
| `initramfs/usr/share/udhcpc/default.script` | the fixed DHCP hook |
| `tools/fire.sh` | stage + kexec + stick-log readout (runs from a PC over ssh) |
| `tools/readstick*.{sh,py}` | decode the stick log |
| `tools/src/*.c` | small helpers (physical-memory dump, mount, reset) |

## Not in this repo, on purpose

- **LG binaries and firmware**: `wlan_mt7668.ko`, MT7668 firmware, busybox,
  `wpa_supplicant`, dropbear, the libraries. Pull them from **your own** TV over
  ssh; `c1-initramfs.list` lists every path.
- **Wi-Fi credentials**: copy `etc/wpa_supplicant.conf.example` and fill in yours.
- **ssh keys**: generate your own dropbear host key and `authorized_keys`.

## Trying it on another LG TV

What carries over to other LG1K / webOS 6 TVs:

- **The method**: kexec from a rooted stock system, RAM only, and the stick log for
  visibility.
- **The ABI rule**: compare every vendor-driver struct against stock disassembly.

What has to be checked per model:

- **SoC / kernel**: `uname -a` and `/proc/config.gz`. A Realtek TV is the other half
  of this repo.
- **Wi-Fi chip**: `lsmod` and `/sys/bus/usb/devices`. A different driver means a
  different ABI to check.
- **Watchdog / micom keepalive**: the doorbell address may differ.
- **Display framebuffer address**: `0x57418000` on the C1.

Always fire with the **full stock dtb** (`/sys/firmware/fdt`). A stripped dtb starved
the Wi-Fi hardware here and reset the SoC.

## Safety

There are no eMMC writes. Everything lives in RAM, and pulling power returns the TV to
stock. A bad kernel resets back to webOS, or hangs until you pull power. The stick log
uses raw sectors far past the FAT data. Use a stick you don't care about.

Built with AI (see the top-level README). Every claim in the status table was
confirmed on the real TV, by a photo of the screen or by ssh from the PC.
