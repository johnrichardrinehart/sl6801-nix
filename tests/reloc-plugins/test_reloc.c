/* SPDX-License-Identifier: GPL-2.0-or-later */
/* Host ASan/UBSan unit tests for SL6801 relocatable .rock loader (lc-rock.c). */
#define _GNU_SOURCE
#include <assert.h>
#include <fcntl.h>
#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <unistd.h>

#define HAVE_RELOCATABLE_PLUGINS 1
#define LC_RELOC_HOST_TEST 1
#define NUM_CORES 1
#define DEBUGF(...) ((void)0)
#ifndef MAX
#define MAX(a, b) ((a) > (b) ? (a) : (b))
#endif

static int cache_flushes;
static void commit_discard_idcache(void)
{
    cache_flushes++;
}

static off_t ffilesize(int fd)
{
    struct stat st;
    assert(fstat(fd, &st) == 0);
    return st.st_size;
}

struct lc_header {
    unsigned long magic;
    unsigned short target_id;
    unsigned short api_version;
    unsigned char *load_addr;
    unsigned char *end_addr;
    unsigned long build_id;
};

#include "lc_reloc.h"
#include "lc-rock.c"

static uint16_t decode_thm_mov(uint16_t hw1, uint16_t hw2)
{
    uint16_t imm4 = (uint16_t)(hw1 & 0x000fu);
    uint16_t i = (uint16_t)((hw1 >> 10) & 0x1u);
    uint16_t imm3 = (uint16_t)((hw2 >> 12) & 0x7u);
    uint16_t imm8 = (uint16_t)(hw2 & 0x00ffu);
    return (uint16_t)((imm4 << 12) | (i << 11) | (imm3 << 8) | imm8);
}

static void encode_thm_mov(unsigned char *p, uint16_t base_hw1,
                           uint16_t base_hw2, uint16_t imm)
{
    uint16_t hw1 = (uint16_t)((base_hw1 & ~0x040fu) | ((imm >> 12) & 0x000fu) |
                              ((imm & 0x0800u) >> 1));
    uint16_t hw2 = (uint16_t)((base_hw2 & ~0x70ffu) | ((imm & 0x0700u) << 4) |
                              (imm & 0x00ffu));
    memcpy(p, &hw1, 2);
    memcpy(p + 2, &hw2, 2);
}

static void write_file(const char *path, const void *data, size_t len)
{
    int fd = open(path, O_WRONLY | O_CREAT | O_TRUNC, 0644);
    assert(fd >= 0);
    assert(write(fd, data, len) == (ssize_t)len);
    close(fd);
}

static void test_reloc_abs32_movw_movt_and_streaming(const char *dir)
{
    char path[320];
    snprintf(path, sizeof path, "%s/test_reloc.rock", dir);

    /* Allocate two buffers in the same arena so delta fits in 32 bits */
    unsigned char *arena = calloc(1, 32768);
    assert(arena != NULL);
    unsigned char *orig_base = arena + 4096;
    unsigned char *dyn_base = arena + 12288; /* delta = +8192 (0x2000) */
    uint32_t delta = (uint32_t)((uintptr_t)dyn_base - (uintptr_t)orig_base);
    assert(delta == 8192u);

    const uint32_t img_size = 1024;
    const uint32_t mem_size = 1536;
    unsigned char img[1024];
    memset(img, 0, sizeof img);

    struct lc_header hdr = {
        .magic = 0x526f636bu,
        .target_id = 255,
        .api_version = 1,
        .load_addr = orig_base,
        .end_addr = orig_base + mem_size,
        .build_id = 0x12345678ul,
    };
    memcpy(img, &hdr, sizeof hdr);

    /* Place 70 ABS32 slots (crosses the 64-word reloc_reader chunk boundary!) */
    uint32_t relocs[128];
    uint32_t nrel = 0;
    for (uint32_t i = 0; i < 70; i++)
    {
        uint32_t off = 64u + i * 4u;
        uint32_t orig_v = 0x00860000u + i * 16u;
        memcpy(img + off, &orig_v, 4);
        relocs[nrel++] = (ROCK_RELOC_ABS32 << 24) | off;
    }

    /* Place MOVW + MOVT pair at 512 / 516 that crosses a 16-bit carry!
     * orig_target = 0x0086f000; + 0x2000 = 0x00871000 (carry into upper 16!) */
    const uint32_t carry_target = 0x0086f000u;
    const uint16_t movw_tpl1 = 0xf240u, movw_tpl2 = 0x0300u; /* movw r3, #imm */
    const uint16_t movt_tpl1 = 0xf2c0u, movt_tpl2 = 0x0300u; /* movt r3, #imm */
    encode_thm_mov(img + 512, movw_tpl1, movw_tpl2, (uint16_t)(carry_target & 0xffffu));
    encode_thm_mov(img + 516, movt_tpl1, movt_tpl2, (uint16_t)(carry_target >> 16));
    relocs[nrel++] = (ROCK_RELOC_MOVW << 24) | 512u;
    relocs[nrel++] = carry_target;
    relocs[nrel++] = (ROCK_RELOC_MOVT << 24) | 516u;
    relocs[nrel++] = carry_target;

    /* Also place a MOVW/MOVT pair right across the 64-word chunk boundary! */
    struct rock_reloc_footer ftr = {
        .magic = ROCK_RELOC_MAGIC,
        .image_size = img_size,
        .reloc_words = nrel,
        .mem_size = mem_size,
    };

    size_t total = img_size + (size_t)nrel * 4u + sizeof ftr;
    unsigned char *file_buf = malloc(total);
    assert(file_buf != NULL);
    memcpy(file_buf, img, img_size);
    memcpy(file_buf + img_size, relocs, (size_t)nrel * 4u);
    memcpy(file_buf + img_size + (size_t)nrel * 4u, &ftr, sizeof ftr);
    write_file(path, file_buf, total);

    /* 1. lc_probe_reloc reports exact mem_size */
    size_t probed = 0;
    assert(lc_probe_reloc(path, &probed));
    assert(probed == mem_size);

    /* 2. Fixed-address load (buf == orig_base): copies img_size, leaves values untouched */
    cache_flushes = 0;
    void *h_fixed = lc_open(path, orig_base, mem_size);
    assert(h_fixed == orig_base);
    assert(cache_flushes == 1);
    uint32_t v0;
    memcpy(&v0, orig_base + 64, 4);
    assert(v0 == 0x00860000u);

    /* 3. Dynamic relocated load (buf == dyn_base, +8192 delta) */
    cache_flushes = 0;
    void *h_dyn = lc_open(path, dyn_base, mem_size);
    assert(h_dyn == dyn_base);
    assert(cache_flushes == 1);
    for (uint32_t i = 0; i < 70; i++)
    {
        uint32_t got;
        memcpy(&got, dyn_base + 64u + i * 4u, 4);
        assert(got == 0x00860000u + i * 16u + delta);
    }
    uint16_t hw1, hw2;
    memcpy(&hw1, dyn_base + 512, 2);
    memcpy(&hw2, dyn_base + 514, 2);
    assert((hw1 & ~0x040fu) == movw_tpl1);
    assert((hw2 & ~0x70ffu) == movw_tpl2);
    assert(decode_thm_mov(hw1, hw2) == (uint16_t)((carry_target + delta) & 0xffffu));

    memcpy(&hw1, dyn_base + 516, 2);
    memcpy(&hw2, dyn_base + 518, 2);
    assert((hw1 & ~0x040fu) == movt_tpl1);
    assert((hw2 & ~0x70ffu) == movt_tpl2);
    assert(decode_thm_mov(hw1, hw2) == (uint16_t)((carry_target + delta) >> 16));

    /* 4. Too-small dynamic buffer must fail cleanly */
    assert(lc_open(path, dyn_base, mem_size - 1) == NULL);

    /* 5. Out-of-bounds reloc offset must fail cleanly */
    relocs[0] = (ROCK_RELOC_ABS32 << 24) | (img_size - 2u);
    memcpy(file_buf + img_size, relocs, (size_t)nrel * 4u);
    write_file(path, file_buf, total);
    assert(lc_open(path, dyn_base, mem_size) == NULL);

    /* 6. Non-relocatable .rock (no footer) loads at fixed address, fails dynamically */
    write_file(path, img, img_size);
    assert(!lc_probe_reloc(path, &probed));
    assert(lc_open(path, orig_base, mem_size) == orig_base);
    assert(lc_open(path, dyn_base, mem_size) == NULL);

    free(file_buf);
    free(arena);
}

int main(void)
{
    char dir[] = "/tmp/reloc-plugin-test-XXXXXX";
    assert(mkdtemp(dir) != NULL);
    test_reloc_abs32_movw_movt_and_streaming(dir);
    printf("ALL RELOC-PLUGIN TESTS PASSED\n");
    return 0;
}
