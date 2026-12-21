# physdump — read physical memory without touching the linear map

Task 29 (2026-09-27). The TV's stock webOS kernel has a weak `/dev/mem`
`read()` that copies through `__va(addr)` after checking only
`valid_phys_addr_range()` (`arch/arm64/mm/mmap.c`). The crash-log mirror at
`0x34000000` passes that check (it is below `high_memory`) but has **no
linear-map mapping at all** — live `/proc/iomem` shows System RAM as
`0..0x337fffff`, `0x47800000..0x7cffffff`, `0x80000000..0xbfffffff`, and
`0x33800000..0x477fffff` is the dtb's no-map `/mem_reserve` window. So
`dd if=/dev/mem ... skip=$((0x34000000/4096))` faults inside **stock** webOS and
can take the box down.

`mmap()` on `/dev/mem` goes `mmap_mem()` → `phys_mem_access_prot()` →
`remap_pfn_range()`, i.e. through the page tables. It has no linear-map check,
so it works for RAM the kernel reserved but never mapped. That is what this
program does.

## Build

```sh
aarch64-linux-gnu-gcc -static -O2 -Wall -o physdump physdump.c
aarch64-linux-gnu-strip physdump      # optional, this is what is shipped
```

Stock's kernel is aarch64 and runs static aarch64 binaries, exactly like
`deploy/kexec-aarch64`. md5 of the shipped binary: `cb55d6a32109f79f0fba6ea85bf0cfed`.

## Use

```sh
./physdump 0x34000000 0x80000 /tmp/rexlog.bin     # on the TV, after scp
```

Arguments: `<phys-hex> <len-hex-or-dec> <outfile> [srcfile]`. `srcfile` (or
`$PHYSDUMP_MEM`) reads from a plain file instead of `/dev/mem` — that is how it
is tested locally under `qemu-aarch64`:

```sh
qemu-aarch64 ./physdump 0x3400 0x200 out.bin mem.bin
```

It reports the `REXLOG42` header length on stderr if the dump starts with the
magic, so a truncated dump is obvious.

`fire-usb2.sh readlog` pushes it to `/tmp/physdump` with an md5 check and calls
it; see that script's `readlog` block.
