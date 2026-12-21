/*
 * physdump - copy physical memory out of a running kernel into a file.
 *
 * Written for the LG C1 kexec project (task 29, 2026-09-27).
 *
 * WHY NOT `dd if=/dev/mem`
 * -----------------------
 * On this kernel /dev/mem read() is weak and unsafe outside the linear map.
 * arch/arm64/mm/mmap.c:
 *
 *   int valid_phys_addr_range(phys_addr_t addr, size_t size)
 *   {
 *       if (addr < PHYS_OFFSET)                       return 0;
 *       if (addr + size > __pa(high_memory - 1) + 1)  return 0;
 *       return 1;
 *   }
 *
 * and drivers/char/mem.c read_mem() then does
 *
 *   buf = (void *)__va(addr);
 *   copy_to_user(..., buf, count);
 *
 * The crash-log mirror lives at 0x34000000, which is *inside* high_memory (RAM
 * ends at 0xc0000000) but is NOT in the linear map: live /proc/iomem shows
 *
 *   00000000-337fffff System RAM
 *   47800000-7cffffff System RAM
 *   80000000-bfffffff System RAM
 *
 * so 0x33800000..0x477fffff (the stock dtb's no-map /mem_reserve window
 * kdrv_buffer1) has no __va() mapping at all. read_mem() passes the check and
 * then copies through an unmapped pointer - a kernel fault in STOCK webOS,
 * i.e. reading the crash log can take the TV down.
 *
 * mmap() does not have that problem. drivers/char/mem.c mmap_mem() only calls
 * valid_mmap_phys_addr_range() (48-bit PHYS_MASK) plus phys_mem_access_prot()
 * (a no-op without CONFIG_STRICT_DEVMEM) and then remap_pfn_range(), which
 * builds real page-table entries. It never touches the linear map, so it works
 * for RAM the kernel has reserved but not mapped.
 *
 * usage:  physdump <phys-hex> <len-hex-or-dec> <outfile> [srcfile]
 *
 *   srcfile, or $PHYSDUMP_MEM, reads from a plain file instead of /dev/mem -
 *   that is how this was tested (qemu-aarch64 ./physdump ... over a file).
 *   Without it, srcfile is /dev/mem.
 *
 * build:  aarch64-linux-gnu-gcc -static -O2 -Wall -o physdump physdump.c
 * (stock's kernel is aarch64 and runs static aarch64 binaries, same as
 *  deploy/kexec-aarch64)
 */
#define _GNU_SOURCE
#include <errno.h>
#include <fcntl.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mman.h>
#include <sys/stat.h>
#include <sys/types.h>
#include <unistd.h>

static void die(const char *what)
{
	fprintf(stderr, "physdump: %s: %s\n", what, strerror(errno));
	exit(1);
}

static void usage(void)
{
	fprintf(stderr,
		"usage: physdump <phys-hex> <len> <outfile> [srcfile]\n"
		"       (srcfile defaults to $PHYSDUMP_MEM, else /dev/mem)\n");
	exit(2);
}

int main(int argc, char **argv)
{
	const char *outpath, *srcpath;
	uint64_t addr, len, map_off, delta;
	long pagesz;
	int fd, ofd;
	unsigned char *map;
	struct stat st;
	uint64_t done = 0;
	char *buf;
	const ssize_t CHUNK = 1 << 16;

	if (argc < 4)
		usage();
	addr = strtoull(argv[1], NULL, 0);
	len  = strtoull(argv[2], NULL, 0);
	outpath = argv[3];
	srcpath = (argc > 4) ? argv[4] : getenv("PHYSDUMP_MEM");
	if (!srcpath || !*srcpath)
		srcpath = "/dev/mem";

	if (len == 0) {
		fprintf(stderr, "physdump: refusing to dump 0 bytes\n");
		return 2;
	}
	if (addr + len < addr) {
		fprintf(stderr, "physdump: address range wraps\n");
		return 2;
	}

	pagesz = sysconf(_SC_PAGESIZE);
	if (pagesz <= 0)
		die("sysconf(_SC_PAGESIZE)");

	/* mmap() takes a page-granular offset; keep the in-page delta. */
	map_off = addr & ~((uint64_t)pagesz - 1);
	delta   = addr - map_off;

	fd = open(srcpath, O_RDONLY | O_SYNC);
	if (fd < 0)
		die(srcpath);

	/* Refuse a short regular file up front: touching a mapping past EOF
	 * raises SIGBUS, which would kill us instead of printing an error. */
	if (fstat(fd, &st) == 0 && S_ISREG(st.st_mode)) {
		if (map_off + delta + len > (uint64_t)st.st_size) {
			fprintf(stderr,
				"physdump: %s is %llu bytes, cannot read %llu at offset %llx\n",
				srcpath, (unsigned long long)st.st_size,
				(unsigned long long)len,
				(unsigned long long)addr);
			return 1;
		}
	}

	map = mmap(NULL, (size_t)(delta + len), PROT_READ, MAP_SHARED, fd,
		   (off_t)map_off);
	if (map == MAP_FAILED)
		die("mmap");

	ofd = open(outpath, O_WRONLY | O_CREAT | O_TRUNC, 0644);
	if (ofd < 0)
		die(outpath);

	buf = malloc(CHUNK);
	if (!buf)
		die("malloc");

	while (done < len) {
		size_t n = (len - done) > (uint64_t)CHUNK ? CHUNK : (size_t)(len - done);
		size_t off = 0;

		while (off < n) {
			ssize_t w = write(ofd, map + delta + done + off, n - off);
			if (w < 0) {
				if (errno == EINTR)
					continue;
				die("write");
			}
			off += (size_t)w;
		}
		done += n;
	}
	free(buf);

	if (fsync(ofd) < 0 && errno != EINVAL && errno != EROFS)
		die("fsync");
	close(ofd);
	munmap(map, (size_t)(delta + len));
	close(fd);

	fprintf(stderr, "physdump: %llu bytes @ %llx from %s -> %s\n",
		(unsigned long long)len, (unsigned long long)addr,
		srcpath, outpath);

	/* Be useful straight away: the Rex log mirror starts with "REXLOG42"
	 * followed by a little-endian u32 length. */
	{
		char magic[8];
		FILE *f = fopen(outpath, "rb");
		if (f) {
			if (fread(magic, 1, 8, f) == 8 && !memcmp(magic, "REXLOG42", 8)) {
				unsigned char lb[4];
				uint32_t l = 0;
				if (fread(lb, 1, 4, f) == 4)
					l = (uint32_t)lb[0] | ((uint32_t)lb[1] << 8) |
					    ((uint32_t)lb[2] << 16) | ((uint32_t)lb[3] << 24);
				fprintf(stderr,
					"physdump: REXLOG42 header present, log length %u bytes%s\n",
					l, (l > len - 16) ? " (TRUNCATED - raise the length)" : "");
			} else {
				fprintf(stderr, "physdump: no REXLOG42 header in the first 8 bytes\n");
			}
			fclose(f);
		}
	}
	return 0;
}
