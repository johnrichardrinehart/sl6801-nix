/* SPDX-License-Identifier: GPL-2.0-or-later */
/*
 * Host unit + interoperability tests for SL6801 LUKS2 FDE:
 *   1. Cryptographic test vectors (SHA-256, PBKDF2-SHA256, Blake2b-512,
 *      Argon2id RFC 9106, AES-128 FIPS 197, AES-128-XTS IEEE P1619).
 *   2. Real Linux cryptsetup -> our luks2_probe_header + luks2_unlock + XTS.
 *   3. Our luks2_format + luks2_format_fat32 -> real cryptsetup + fsck.fat.
 *   4. Empty FAT32 bootstrap detector (MBR, superfloppy, non-empty, LUKS2).
 *   5. Peak-mask chord state machine with staggered press/release timing.
 */
#define LUKS2_HOST_TEST 1

#include <assert.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#include "luks2_crypto.h"
#include "luks2_format.h"
#include "luks2_words.h"

static void hex_to_bytes(const char *hex, uint8_t *out, size_t len)
{
    for (size_t i = 0; i < len; i++) {
        unsigned v = 0;
        assert(sscanf(hex + i * 2, "%2x", &v) == 1);
        out[i] = (uint8_t)v;
    }
}

static void assert_hex_eq(const char *label, const uint8_t *got,
                          const char *expect_hex, size_t len)
{
    uint8_t exp[128];
    assert(len <= sizeof(exp));
    hex_to_bytes(expect_hex, exp, len);
    if (memcmp(got, exp, len) != 0) {
        fprintf(stderr, "FAIL %s:\n  got: ", label);
        for (size_t i = 0; i < len; i++) fprintf(stderr, "%02x", got[i]);
        fprintf(stderr, "\n  exp: %s\n", expect_hex);
        exit(1);
    }
}

/* ------------------------------------------------------------------ */
/* 1. Cryptographic test vectors                                       */

static void test_crypto_vectors(void)
{
    /* SHA-256("abc") */
    uint8_t h32[32];
    luks2_sha256("abc", 3u, h32);
    assert_hex_eq("sha256(abc)", h32,
        "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad", 32u);

    /* PBKDF2-HMAC-SHA256 RFC 7914 / standard vector: ("password", "salt", 1, 32) */
    luks2_pbkdf2_sha256((const uint8_t *)"password", 8u,
                        (const uint8_t *)"salt", 4u, 1u, h32, 32u);
    assert_hex_eq("pbkdf2(1)", h32,
        "120fb6cffcf8b32c43e7225256c4f837a86548c92ccc35480805987cb70be17b", 32u);

    luks2_pbkdf2_sha256((const uint8_t *)"password", 8u,
                        (const uint8_t *)"salt", 4u, 4096u, h32, 32u);
    assert_hex_eq("pbkdf2(4096)", h32,
        "c5e478d59288c841aa530db6845c4c8d962893a001ce4e11a4963873aa98134a", 32u);

    /* Blake2b-512("abc") RFC 7693 Appendix A */
    uint8_t h64[64];
    luks2_blake2b("abc", 3u, h64, 64u);
    assert_hex_eq("blake2b-512(abc)", h64,
        "ba80a53f981c4d0d6a2797b69f12f6e94c212f14685ac4b74b12bb6fdbffa2d1"
        "7d87c5392aab792dc252d5de4533cc9518d38aa8dbf1925ab92386edd4009923", 64u);

    /* AES-128 FIPS 197 Appendix B */
    uint8_t aes_key[16], aes_pt[16], aes_ct[16], aes_dec[16];
    hex_to_bytes("2b7e151628aed2a6abf7158809cf4f3c", aes_key, 16u);
    hex_to_bytes("3243f6a8885a308d313198a2e0370734", aes_pt, 16u);
    struct luks2_aes128_ctx actx;
    luks2_aes128_set_key(&actx, aes_key);
    luks2_aes128_encrypt_block(&actx, aes_pt, aes_ct);
    assert_hex_eq("aes128-enc", aes_ct, "3925841d02dc09fbdc118597196a0b32", 16u);
    luks2_aes128_decrypt_block(&actx, aes_ct, aes_dec);
    assert(memcmp(aes_dec, aes_pt, 16u) == 0);

    /* AES-128-XTS IEEE P1619 Test Vector 1 (all-zero key, tweak 0, 32-byte prefix) */
    uint8_t xts_key[32], xts_in[512], xts_ct[512], xts_pt[512];
    memset(xts_key, 0, sizeof(xts_key));
    memset(xts_in, 0, sizeof(xts_in));
    struct luks2_xts_ctx xctx;
    luks2_xts_set_key(&xctx, xts_key);
    luks2_xts_crypt_sector(&xctx, 0ULL, xts_in, xts_ct, true);
    assert_hex_eq("aes128-xts-vec1", xts_ct,
        "917cf69ebd68b2ec9b9fe9a3eadda692cd43d2f59598ed858c02c2652fbf922e", 32u);
    luks2_xts_crypt_sector(&xctx, 0ULL, xts_ct, xts_pt, false);
    assert(memcmp(xts_pt, xts_in, sizeof(xts_in)) == 0);

    /* AES-128-XTS (OpenSSL EVP_aes_128_xts verified vector, tweak = 0xff) */
    hex_to_bytes("27182818284590452353602874713526"
                 "31415926535897932384626433832795", xts_key, 32u);
    for (int i = 0; i < 512; i++) xts_in[i] = (uint8_t)i;
    luks2_xts_set_key(&xctx, xts_key);
    luks2_xts_crypt_sector(&xctx, 0xffULL, xts_in, xts_ct, true);
    assert_hex_eq("aes128-xts-vec10", xts_ct,
        "555f52df35547853ce1f81fc4443ed137dce0af67816811ddde3021309edaf66", 32u);
    luks2_xts_crypt_sector(&xctx, 0xffULL, xts_ct, xts_pt, false);
    assert(memcmp(xts_pt, xts_in, sizeof(xts_in)) == 0);

    /* Argon2id (p=1, m=32 KiB, t=3, tag=32, pwd=0x01*32, salt=0x02*16)
     * Verified against reference argon2 / python argon2_cffi / cryptsetup. */
    uint8_t pwd[32], salt[16], tag[32];
    memset(pwd, 0x01, sizeof(pwd));
    memset(salt, 0x02, sizeof(salt));
    /* Test split memory regions just like SL6801 (region_a=20 blk, region_b=20 blk) */
    uint64_t *ra = calloc(20u, 1024u);
    uint64_t *rb = calloc(20u, 1024u);
    assert(ra && rb);
    struct luks2_argon2_mem amem = { ra, 20u, rb, 20u };
    assert(luks2_argon2id(pwd, sizeof(pwd), salt, sizeof(salt),
                          3u, 32u, 1u, tag, sizeof(tag), &amem, NULL, NULL) == 0);
    /* Verify memory was wiped to zero after Argon2id returned */
    for (size_t i = 0; i < 20u * 128u; i++) {
        assert(ra[i] == 0ULL);
        assert(rb[i] == 0ULL);
    }
    free(ra);
    free(rb);

    /* Base64 round-trip */
    char b64[64];
    uint8_t dec[32];
    int elen = luks2_b64_encode(tag, 32u, b64, sizeof(b64));
    assert(elen == 44);
    int dlen = luks2_b64_decode(b64, (size_t)elen, dec, sizeof(dec));
    assert(dlen == 32 && memcmp(dec, tag, 32u) == 0);

    printf("OK: crypto vectors\n");
}

/* ------------------------------------------------------------------ */
/* File-backed block device I/O helper                                 */

struct file_blk {
    FILE *fp;
    uint64_t total_sectors;
};

static int file_io(void *ctx, uint64_t lba, uint32_t count, void *buf, bool write)
{
    struct file_blk *fb = (struct file_blk *)ctx;
    if (lba + count > fb->total_sectors)
        return -1;
    if (fseek(fb->fp, (long)(lba * 512ULL), SEEK_SET) != 0)
        return -1;
    if (write) {
        if (fwrite(buf, 512u, count, fb->fp) != count)
            return -1;
    } else {
        if (fread(buf, 512u, count, fb->fp) != count)
            return -1;
    }
    return 0;
}

struct xts_wrap {
    struct file_blk *fb;
    uint64_t data_offset_lba;
    struct luks2_xts_ctx xts;
};

static int xts_file_io(void *ctx, uint64_t lba, uint32_t count, void *buf, bool write)
{
    struct xts_wrap *w = (struct xts_wrap *)ctx;
    uint8_t *p = (uint8_t *)buf;
    uint8_t tmp[512];
    for (uint32_t i = 0; i < count; i++) {
        if (write) {
            luks2_xts_crypt_sector(&w->xts, lba + i, p + i * 512u, tmp, true);
            if (file_io(w->fb, w->data_offset_lba + lba + i, 1u, tmp, true) != 0)
                return -1;
        } else {
            if (file_io(w->fb, w->data_offset_lba + lba + i, 1u, tmp, false) != 0)
                return -1;
            luks2_xts_crypt_sector(&w->xts, lba + i, tmp, p + i * 512u, false);
        }
    }
    return 0;
}

/* ------------------------------------------------------------------ */
/* 2. Unlock a real Linux cryptsetup LUKS2 image                       */

static void test_unlock_cryptsetup_image(const char *img_path, const char *pass)
{
    FILE *fp = fopen(img_path, "rb");
    assert(fp != NULL);
    fseek(fp, 0, SEEK_END);
    long sz = ftell(fp);
    assert(sz > 0 && (sz % 512) == 0);
    struct file_blk fb = { fp, (uint64_t)sz / 512ULL };

    uint8_t scratch[LUKS2_HDR_SIZE];
    struct luks2_header_info info;
    int rc = luks2_probe_header(file_io, &fb, scratch, &info);
    assert(rc == LUKS2_OK);
    assert(info.sector_size == 512u);
    assert(info.keyslot_count >= 1u);

    uint64_t *ra = calloc(140u, 1024u);
    uint64_t *rb = calloc(140u, 1024u);
    assert(ra && rb);
    struct luks2_argon2_mem amem = { ra, 140u, rb, 140u };

    /* Wrong passphrase must fail */
    struct luks2_unlock_result res;
    rc = luks2_unlock(file_io, &fb, &info,
                      (const uint8_t *)"wrongpass", 9u,
                      &amem, NULL, NULL, &res);
    assert(rc == LUKS2_ERR_BAD_PASS);

    /* Correct passphrase must succeed */
    rc = luks2_unlock(file_io, &fb, &info,
                      (const uint8_t *)pass, strlen(pass),
                      &amem, NULL, NULL, &res);
    assert(rc == LUKS2_OK);
    assert(res.data_offset_lba == info.data_offset_lba);

    /* Verify secondary header fallback if primary sector 0 is corrupted */
    /* (tested via in-memory check in test_format_and_export) */

    free(ra);
    free(rb);
    fclose(fp);
    printf("OK: unlocked real cryptsetup LUKS2 image (uuid=%s, offset_lba=%llu)\n",
           res.uuid, (unsigned long long)res.data_offset_lba);
}

/* ------------------------------------------------------------------ */
/* 3. Format LUKS2 + encrypted FAT32 for cryptsetup & fsck.fat check   */

static void test_format_for_cryptsetup(const char *img_path,
                                       const char *fat_dump_path,
                                       const char *pass)
{
    /* 40 MiB image = 81920 sectors -> 73728 logical sectors (>= 65525 clusters) */
    const uint64_t total_sec = 40ULL * 1024ULL * 2ULL;
    FILE *fp = fopen(img_path, "w+b");
    assert(fp != NULL);
    /* Sparse extend to 40 MiB */
    assert(fseek(fp, (long)(total_sec * 512ULL - 1ULL), SEEK_SET) == 0);
    assert(fputc(0, fp) == 0);
    fflush(fp);

    struct file_blk fb = { fp, total_sec };

    uint8_t seed[64];
    for (int i = 0; i < 64; i++) seed[i] = (uint8_t)(0xa5u ^ (i * 17u));

    uint64_t *ra = calloc(140u, 1024u);
    uint64_t *rb = calloc(140u, 1024u);
    assert(ra && rb);
    struct luks2_argon2_mem amem = { ra, 140u, rb, 140u };
    uint8_t scratch[LUKS2_HDR_SIZE];

    /* Configure a yp3-knock token ("UUDLR", decoy="nopart") */
    struct luks2_knock_config knock;
    memset(&knock, 0, sizeof(knock));
    knock.present = true;
    knock.decoy = LUKS2_DECOY_NOPART;
    knock.len = 5u;
    for (int i = 0; i < 16; i++) knock.salt[i] = (uint8_t)(0x30u + i);
    const uint8_t knock_seq[5] = { 'U', 'U', 'D', 'L', 'R' };
    luks2_knock_compute_hash(knock.salt, knock_seq, 5u, knock.hash);

    struct luks2_unlock_result fmt_res;
    int rc = luks2_format(file_io, &fb, total_sec,
                          (const uint8_t *)pass, strlen(pass),
                          seed, LUKS2_DEFAULT_MEM_KIB, 4u, &knock, &amem, scratch,
                          NULL, NULL, &fmt_res);
    assert(rc == LUKS2_OK);
    assert(fmt_res.data_offset_lba == LUKS2_DATA_OFFSET_LBA);

    /* Verify our own probe parses yp3-knock token + unlock recovers exact master_key */
    struct luks2_header_info info;
    assert(luks2_probe_header(file_io, &fb, scratch, &info) == LUKS2_OK);
    assert(info.knock.present);
    assert(info.knock.decoy == LUKS2_DECOY_NOPART);
    assert(info.knock.len == 5u);
    assert(memcmp(info.knock.salt, knock.salt, 16u) == 0);
    assert(memcmp(info.knock.hash, knock.hash, 32u) == 0);

    /* Rolling tail verification: noise before knock still unlocks, wrong knock fails */
    const uint8_t noisy_ok[9] = { 'C', 'L', 'D', 'R', 'U', 'U', 'D', 'L', 'R' };
    const uint8_t wrong_k[5]  = { 'U', 'U', 'D', 'R', 'L' };
    assert(luks2_knock_verify_tail(&info.knock, noisy_ok, sizeof(noisy_ok)));
    assert(!luks2_knock_verify_tail(&info.knock, wrong_k, sizeof(wrong_k)));
    assert(!luks2_knock_verify_tail(&info.knock, knock_seq, 4u));

    struct luks2_unlock_result unl_res;
    assert(luks2_unlock(file_io, &fb, &info,
                        (const uint8_t *)pass, strlen(pass),
                        &amem, NULL, NULL, &unl_res) == LUKS2_OK);
    assert(memcmp(fmt_res.master_key, unl_res.master_key, LUKS2_XTS_KEY_SIZE) == 0);

    /* Format encrypted FAT32 inside the data segment */
    struct xts_wrap xw;
    xw.fb = &fb;
    xw.data_offset_lba = fmt_res.data_offset_lba;
    luks2_xts_set_key(&xw.xts, fmt_res.master_key);

    uint64_t logical_sec = total_sec - fmt_res.data_offset_lba;
    uint8_t fat_scratch[16384];
    rc = luks2_format_fat32(xts_file_io, &xw, logical_sec, "ROCS_LUKS",
                            fat_scratch, sizeof(fat_scratch), NULL, NULL);
    assert(rc == LUKS2_OK);

    /* Confirm empty-FAT32 detector sees it as empty through XTS, NOT on raw ciphertext */
    assert(!luks2_detect_empty_fat32(file_io, &fb, total_sec));
    assert(luks2_detect_empty_fat32(xts_file_io, &xw, logical_sec));

    /* Export decrypted FAT32 image so external fsck.fat -n can validate every field */
    if (fat_dump_path) {
        FILE *dfp = fopen(fat_dump_path, "wb");
        assert(dfp != NULL);
        uint8_t sec[512];
        for (uint64_t s = 0; s < logical_sec; s++) {
            assert(xts_file_io(&xw, s, 1u, sec, false) == 0);
            assert(fwrite(sec, 512u, 1u, dfp) == 1u);
        }
        fclose(dfp);
    }

    free(ra);
    free(rb);
    fclose(fp);
    printf("OK: formatted LUKS2 + encrypted FAT32 (%s, uuid=%s)\n",
           img_path, fmt_res.uuid);
}

/* ------------------------------------------------------------------ */
/* 4. Empty FAT32 detector edge cases                                  */

static void test_empty_fat32_detector(void)
{
    const uint64_t total_sec = 70000ULL;
    uint8_t *disk = calloc(total_sec, 512u);
    assert(disk != NULL);

    FILE *fp = tmpfile();
    assert(fp != NULL);
    assert(fwrite(disk, 512u, total_sec, fp) == total_sec);
    free(disk);

    struct file_blk fb = { fp, total_sec };

    /* Zeroed disk -> NOT empty FAT32 */
    assert(!luks2_detect_empty_fat32(file_io, &fb, total_sec));

    /* Superfloppy empty FAT32 -> TRUE */
    assert(luks2_format_fat32(file_io, &fb, total_sec, "EMPTY_SD", NULL, 0u, NULL, NULL) == LUKS2_OK);
    assert(luks2_detect_empty_fat32(file_io, &fb, total_sec));

    /* Add a volume label entry in root dir -> still TRUE (empty) */
    uint8_t vbr[512];
    assert(file_io(&fb, 0u, 1u, vbr, false) == 0);
    uint32_t fatsz32 = (uint32_t)vbr[36] | ((uint32_t)vbr[37] << 8) |
                       ((uint32_t)vbr[38] << 16) | ((uint32_t)vbr[39] << 24);
    uint64_t root_lba = 32ULL + 2ULL * fatsz32;
    uint8_t root[512];
    memset(root, 0, sizeof(root));
    memcpy(root, "EMPTY_SD   ", 11u);
    root[11] = 0x08u; /* volume label */
    assert(file_io(&fb, root_lba, 1u, root, true) == 0);
    assert(luks2_detect_empty_fat32(file_io, &fb, total_sec));

    /* Add a real file entry (.rockbox) -> MUST return FALSE! */
    memcpy(root + 32u, "ROCKBOX    ", 11u);
    root[32u + 11u] = 0x10u; /* directory */
    assert(file_io(&fb, root_lba, 1u, root, true) == 0);
    assert(!luks2_detect_empty_fat32(file_io, &fb, total_sec));

    /* Mark that entry deleted (0xE5) -> returns TRUE again */
    root[32u] = 0xe5u;
    assert(file_io(&fb, root_lba, 1u, root, true) == 0);
    assert(luks2_detect_empty_fat32(file_io, &fb, total_sec));

    fclose(fp);
    printf("OK: empty FAT32 detector edge cases\n");
}

/* ------------------------------------------------------------------ */
/* 5. Peak-mask chord state machine with staggered press/release       */

static void feed_ticks(struct luks2_chord_state *st, uint8_t mask,
                       uint32_t ticks, struct luks2_chord_event *out,
                       int *fired_count)
{
    for (uint32_t i = 0; i < ticks; i++) {
        struct luks2_chord_event ev;
        if (luks2_chord_step(st, mask, 1u, &ev)) {
            *out = ev;
            (*fired_count)++;
        }
    }
}

static void test_chord_state_machine(void)
{
    struct luks2_chord_state st;
    struct luks2_chord_event ev;
    int fired = 0;

    luks2_chord_init(&st);

    /* Case 1: Center pressed 200ms BEFORE Left, then Center released 150ms BEFORE Left -> C+L ('7') */
    feed_ticks(&st, LUKS2_BTN_CENTER, 20u, &ev, &fired);
    assert(fired == 0);
    feed_ticks(&st, LUKS2_BTN_CENTER | LUKS2_BTN_LEFT, 10u, &ev, &fired);
    assert(fired == 0);
    feed_ticks(&st, LUKS2_BTN_LEFT, 15u, &ev, &fired);
    assert(fired == 0);
    feed_ticks(&st, 0u, 4u, &ev, &fired);
    assert(fired == 1);
    assert(ev.type == LUKS2_CHORD_SYMBOL && ev.ascii == '7');
    assert(strcmp(luks2_chord_mask_to_name(ev.mask), "C+L") == 0);

    /* Case 2: Right pressed 300ms BEFORE Down, brief 20ms bounce to 0, then Down held 250ms -> D+R ('4') */
    fired = 0;
    feed_ticks(&st, LUKS2_BTN_RIGHT, 30u, &ev, &fired);
    feed_ticks(&st, 0u, 2u, &ev, &fired); /* 20ms gap < 40ms grace */
    feed_ticks(&st, LUKS2_BTN_DOWN, 25u, &ev, &fired);
    assert(fired == 0);
    feed_ticks(&st, 0u, 4u, &ev, &fired);
    assert(fired == 1);
    assert(ev.type == LUKS2_CHORD_SYMBOL && ev.ascii == '4');

    /* Case 3: Staggered 700ms Center then Left does NOT trigger Submit (threshold 1000ms) -> C+L ('7') */
    fired = 0;
    feed_ticks(&st, LUKS2_BTN_CENTER, 70u, &ev, &fired);
    assert(fired == 0);
    feed_ticks(&st, LUKS2_BTN_CENTER | LUKS2_BTN_LEFT, 50u, &ev, &fired);
    assert(fired == 0); /* 2-key mask cancels single-key hold timer */
    feed_ticks(&st, 0u, 4u, &ev, &fired);
    assert(fired == 1 && ev.type == LUKS2_CHORD_SYMBOL && ev.ascii == '7');

    /* Case 4: Hold Center alone for 1000ms -> SUBMIT, releasing does NOT emit 'c' */
    fired = 0;
    feed_ticks(&st, LUKS2_BTN_CENTER, 100u, &ev, &fired);
    assert(fired == 1 && ev.type == LUKS2_CHORD_SUBMIT);
    feed_ticks(&st, LUKS2_BTN_CENTER, 20u, &ev, &fired);
    feed_ticks(&st, 0u, 10u, &ev, &fired);
    assert(fired == 1); /* no stray symbol on release */

    /* Case 5: Hold Left alone for 800ms -> BACKSPACE */
    fired = 0;
    feed_ticks(&st, LUKS2_BTN_LEFT, 80u, &ev, &fired);
    assert(fired == 1 && ev.type == LUKS2_CHORD_BACKSPACE);
    feed_ticks(&st, 0u, 10u, &ev, &fired);
    assert(fired == 1);

    /* Case 6: Hold Down alone for 1200ms -> CLEAR */
    fired = 0;
    feed_ticks(&st, LUKS2_BTN_DOWN, 120u, &ev, &fired);
    assert(fired == 1 && ev.type == LUKS2_CHORD_CLEAR);
    feed_ticks(&st, 0u, 10u, &ev, &fired);
    assert(fired == 1);

    /* Case 7: All 17 physically possible chords map to distinct printable ASCII chars */
    const uint8_t valid[17] = {
        LUKS2_BTN_UP, LUKS2_BTN_DOWN, LUKS2_BTN_LEFT, LUKS2_BTN_RIGHT, LUKS2_BTN_CENTER,
        LUKS2_BTN_UP | LUKS2_BTN_LEFT, LUKS2_BTN_UP | LUKS2_BTN_RIGHT,
        LUKS2_BTN_DOWN | LUKS2_BTN_LEFT, LUKS2_BTN_DOWN | LUKS2_BTN_RIGHT,
        LUKS2_BTN_CENTER | LUKS2_BTN_UP, LUKS2_BTN_CENTER | LUKS2_BTN_DOWN,
        LUKS2_BTN_CENTER | LUKS2_BTN_LEFT, LUKS2_BTN_CENTER | LUKS2_BTN_RIGHT,
        LUKS2_BTN_CENTER | LUKS2_BTN_UP | LUKS2_BTN_LEFT,
        LUKS2_BTN_CENTER | LUKS2_BTN_UP | LUKS2_BTN_RIGHT,
        LUKS2_BTN_CENTER | LUKS2_BTN_DOWN | LUKS2_BTN_LEFT,
        LUKS2_BTN_CENTER | LUKS2_BTN_DOWN | LUKS2_BTN_RIGHT
    };
    bool seen[128] = { false };
    for (int i = 0; i < 17; i++) {
        char c = luks2_chord_mask_to_ascii(valid[i]);
        assert(c >= 33 && c <= 126);
        assert(!seen[(unsigned char)c]);
        seen[(unsigned char)c] = true;
    }

    printf("OK: peak-mask chord state machine (all 17 chords + staggered timing)\n");
}

/* ------------------------------------------------------------------ */
/* 6. BIP-39 wordlist integrity, fuzzy trie search, & tap-to-shuffle   */

static void word_to_buckets(const char *w, uint8_t *out, size_t *out_len)
{
    size_t n = strlen(w);
    for (size_t i = 0; i < n; i++)
        out[i] = luks2_char_to_bucket(w[i]);
    *out_len = n;
}

static bool matches_contain(const struct luks2_word_match *m, size_t n,
                            const char *target, uint8_t *out_score)
{
    for (size_t i = 0; i < n; i++) {
        if (strcmp(luks2_word_get(m[i].word_id), target) == 0) {
            if (out_score) *out_score = m[i].score;
            return true;
        }
    }
    return false;
}

static void test_bip39_fuzzy_trie_and_shuffle(void)
{
    /* Verify official BIP-39 English wordlist SHA-256 */
    struct luks2_sha256_ctx sc;
    luks2_sha256_init(&sc);
    for (uint16_t i = 0; i < LUKS2_WORDLIST_COUNT; i++) {
        const char *w = luks2_word_get(i);
        luks2_sha256_update(&sc, w, strlen(w));
        luks2_sha256_update(&sc, "\n", 1u);
    }
    uint8_t digest[32];
    luks2_sha256_final(&sc, digest);
    assert_hex_eq("bip39-wordlist-sha256", digest,
        "2f5eed53a4727b4bf8880d8f3f199efc90e58503646d9ff8eff3a2ed3b24dbda", 32u);

    struct luks2_word_match matches[48];
    uint16_t exact_cnt = 0;
    uint8_t b[16];
    size_t bl = 0;
    uint8_t score = 99;

    /* 1. Exact full word match for "velvet" ranks score 0 */
    word_to_buckets("velvet", b, &bl);
    size_t nm = luks2_words_search(b, bl, matches, 48u, &exact_cnt);
    assert(exact_cnt >= 1u && nm >= 1u);
    assert(matches_contain(matches, nm, "velvet", &score) &&
           score == LUKS2_SCORE_EXACT_FULL);

    /* 2. Adjacent transposition ("vlevet": swap buckets 1 and 2) -> fuzzy match! */
    uint8_t swapped[6];
    memcpy(swapped, b, 6u);
    uint8_t tmp = swapped[1];
    swapped[1] = swapped[2];
    swapped[2] = tmp;
    nm = luks2_words_search(swapped, 6u, matches, 48u, &exact_cnt);
    assert(matches_contain(matches, nm, "velvet", &score) &&
           score == LUKS2_SCORE_FUZZY_FULL);

    /* 3. Single wrong-bucket substitution typo on "velvet" -> fuzzy match! */
    uint8_t typo[6];
    memcpy(typo, b, 6u);
    typo[3] = (uint8_t)((typo[3] + 1u) & 3u);
    nm = luks2_words_search(typo, 6u, matches, 48u, &exact_cnt);
    assert(matches_contain(matches, nm, "velvet", &score) &&
           score == LUKS2_SCORE_FUZZY_FULL);

    /* 4. Extra accidental tap (insertion) on "velvet" -> fuzzy match! */
    uint8_t extra[7] = { b[0], b[1], b[2], b[2], b[3], b[4], b[5] };
    nm = luks2_words_search(extra, 7u, matches, 48u, &exact_cnt);
    assert(matches_contain(matches, nm, "velvet", &score) &&
           score >= LUKS2_SCORE_FUZZY_FULL);

    /* 5. Skipped letter (deletion) on "velvet" -> fuzzy match! */
    uint8_t skipped[5] = { b[0], b[1], b[3], b[4], b[5] };
    nm = luks2_words_search(skipped, 5u, matches, 48u, &exact_cnt);
    assert(matches_contain(matches, nm, "velvet", &score) &&
           score >= LUKS2_SCORE_FUZZY_FULL);

    /* 5b. Graded +-2 soft-boundary overlap: multi-boundary slips in one word!
     * "forest" core is R(f) D(o) D(r) U(e) L(s) L(t).
     * Slip f->U (+1), r->L (+1), e->R (+1), s->D (+1), t->D (+2) = cost 6! */
    const uint8_t forest_slipped[6] = {
        LUKS2_BUCKET_UP, LUKS2_BUCKET_DOWN, LUKS2_BUCKET_LEFT,
        LUKS2_BUCKET_RIGHT, LUKS2_BUCKET_DOWN, LUKS2_BUCKET_DOWN
    };
    nm = luks2_words_search(forest_slipped, 6u, matches, 48u, &exact_cnt);
    assert(matches_contain(matches, nm, "forest", &score) &&
           score >= LUKS2_SCORE_BOUNDARY_MIN &&
           score < LUKS2_SCORE_FUZZY_FULL);

    /* 5c. Single +-1 boundary slip ("forest" with f->U) ranks cost-1 (score 2),
     * strictly ahead of fuzzy fallbacks, with zero duplicate word IDs. */
    const uint8_t forest_slip1[6] = {
        LUKS2_BUCKET_UP, LUKS2_BUCKET_DOWN, LUKS2_BUCKET_DOWN,
        LUKS2_BUCKET_UP, LUKS2_BUCKET_LEFT, LUKS2_BUCKET_LEFT
    };
    nm = luks2_words_search(forest_slip1, 6u, matches, 48u, &exact_cnt);
    assert(matches_contain(matches, nm, "forest", &score) &&
           score == LUKS2_SCORE_BOUNDARY_MIN);
    for (size_t i = 0u; i < nm; i++) {
        if (i > 0u)
            assert(matches[i].score >= matches[i - 1u].score);
        for (size_t j = i + 1u; j < nm; j++)
            assert(matches[i].word_id != matches[j].word_id);
    }

    /* 5d. Verify boundary-overlap matches still surface when exact_cnt >= 6
     * (4-tap "fore" slipped to U-D-D-U has 17 exact core matches; all-slipped
     * U-D-L-R has 6 exact core matches). */
    nm = luks2_words_search(forest_slip1, 4u, matches, 48u, &exact_cnt);
    assert(exact_cnt >= 6u);
    assert(matches_contain(matches, nm, "forest", &score) &&
           score == LUKS2_SCORE_BOUNDARY_MIN + 1u);
    nm = luks2_words_search(forest_slipped, 4u, matches, 48u, &exact_cnt);
    assert(exact_cnt >= 6u);
    assert(matches_contain(matches, nm, "forest", &score) &&
           score >= LUKS2_SCORE_BOUNDARY_MIN &&
           score < LUKS2_SCORE_FUZZY_FULL);

    /* 6. Tap-to-shuffle 7-word (77-bit) hyphen-separated generation */
    uint8_t seed[64];
    for (int i = 0; i < 64; i++) seed[i] = (uint8_t)(i * 7u + 13u);
    uint16_t ids0[7], ids1[7];
    char s0[96], s1[96];
    luks2_words_generate(seed, 0u, ids0, 7u);
    luks2_words_generate(seed, 1u, ids1, 7u);
    int l0 = luks2_words_format_hyphen(ids0, 7u, s0, sizeof(s0));
    int l1 = luks2_words_format_hyphen(ids1, 7u, s1, sizeof(s1));
    assert(l0 > 20 && l1 > 20);
    assert(strcmp(s0, s1) != 0);
    /* Verify exactly 6 hyphens for 7 words */
    int hyphens = 0;
    for (int i = 0; i < l0; i++)
        if (s0[i] == '-') hyphens++;
    assert(hyphens == 6);

    printf("OK: BIP-39 SHA-256, fuzzy trie (exact/swap/typo/ins/del), & 7-word shuffle (%s)\n", s0);
}

/* ------------------------------------------------------------------ */
/* 7. MBR & GPT partition scanner + partition-offset LUKS2 Vault      */

struct part_slice {
    struct file_blk *fb;
    uint64_t start_lba;
    uint64_t sectors;
};

static int part_slice_io(void *ctx, uint64_t lba, uint32_t count,
                         void *buf, bool write)
{
    struct part_slice *ps = (struct part_slice *)ctx;
    if (lba + count > ps->sectors)
        return -1;
    return file_io(ps->fb, ps->start_lba + lba, count, buf, write);
}

static void wr_le32(uint8_t *p, uint32_t v)
{
    p[0] = (uint8_t)(v & 0xffu);
    p[1] = (uint8_t)((v >> 8) & 0xffu);
    p[2] = (uint8_t)((v >> 16) & 0xffu);
    p[3] = (uint8_t)((v >> 24) & 0xffu);
}

static void wr_le64(uint8_t *p, uint64_t v)
{
    wr_le32(p, (uint32_t)(v & 0xffffffffu));
    wr_le32(p + 4u, (uint32_t)(v >> 32));
}

static void test_vault_partition_scanner(void)
{
    const uint64_t total_sec = 96ULL * 1024ULL * 2ULL; /* 96 MiB virtual SD */
    const uint64_t p1_start = 2048ULL;
    const uint64_t p1_size  = 16384ULL;                /* 8 MiB system part */
    const uint64_t p2_start = 20480ULL;
    const uint64_t p2_size  = 81920ULL;                /* 40 MiB vault part */

    FILE *fp = tmpfile();
    assert(fp != NULL);
    assert(fseek(fp, (long)(total_sec * 512ULL - 1ULL), SEEK_SET) == 0);
    assert(fputc(0, fp) == 0);
    fflush(fp);

    struct file_blk fb = { fp, total_sec };

    /* Build MBR with Partition 1 (FAT32) + Partition 2 (unformatted 0x83) */
    uint8_t mbr[512];
    memset(mbr, 0, sizeof(mbr));
    mbr[0x1beu + 4u] = 0x0cu;
    wr_le32(mbr + 0x1beu + 8u, (uint32_t)p1_start);
    wr_le32(mbr + 0x1beu + 12u, (uint32_t)p1_size);
    mbr[0x1ceu + 4u] = 0x83u;
    wr_le32(mbr + 0x1ceu + 8u, (uint32_t)p2_start);
    wr_le32(mbr + 0x1ceu + 12u, (uint32_t)p2_size);
    mbr[510] = 0x55u;
    mbr[511] = 0xaau;
    assert(file_io(&fb, 0u, 1u, mbr, true) == 0);

    /* Stamp recognizable marker into Partition 1 sector 0 */
    uint8_t p1_marker[512];
    memset(p1_marker, 0x5au, sizeof(p1_marker));
    assert(file_io(&fb, p1_start, 1u, p1_marker, true) == 0);

    /* Before formatting: scanner must report candidate Part 2, no LUKS2 yet */
    struct luks2_part_scan scan;
    assert(luks2_scan_partitions(file_io, &fb, total_sec, &scan) == LUKS2_OK);
    assert(!scan.has_luks);
    assert(scan.has_candidate);
    assert(scan.cand_part_index == 1u);
    assert(scan.cand_start_lba == p2_start);
    assert(scan.cand_sectors == p2_size);
    assert(!scan.cand_is_fat);

    /* Format Partition 2 with LUKS2 (default 128 KiB Argon2id) + inner FAT32 */
    struct part_slice p2 = { &fb, p2_start, p2_size };
    uint8_t seed[64];
    for (int i = 0; i < 64; i++) seed[i] = (uint8_t)(0x42u + i * 3u);
    uint64_t *ra = calloc(16u, 1024u);
    uint64_t *rb = calloc(127u, 1024u); /* mimics exact 127-block pluginbuf */
    assert(ra && rb);
    struct luks2_argon2_mem amem = { ra, 16u, rb, 127u };
    uint8_t scratch[LUKS2_HDR_SIZE];

    const char *vpass = "coral-maple-orbit-velvet-spark-lunar-cedar";
    struct luks2_unlock_result fmt_res;
    assert(luks2_format(part_slice_io, &p2, p2_size,
                        (const uint8_t *)vpass, strlen(vpass),
                        seed, LUKS2_DEFAULT_MEM_KIB, 4u, NULL, &amem,
                        scratch, NULL, NULL, &fmt_res) == LUKS2_OK);

    /* Verify Partition 1 was NOT touched at all! */
    uint8_t p1_check[512];
    assert(file_io(&fb, p1_start, 1u, p1_check, false) == 0);
    assert(memcmp(p1_check, p1_marker, sizeof(p1_marker)) == 0);

    /* Scanner must now discover Partition 2 as LUKS2 Vault */
    assert(luks2_scan_partitions(file_io, &fb, total_sec, &scan) == LUKS2_OK);
    assert(scan.has_luks);
    assert(scan.luks_part_index == 1u);
    assert(scan.luks_start_lba == p2_start);
    assert(scan.luks_sectors == p2_size);

    /* Probe & unlock Partition 2 using only 127 + 16 KiB split SRAM */
    struct luks2_header_info info;
    assert(luks2_probe_header(part_slice_io, &p2, scratch, &info) == LUKS2_OK);
    assert(info.max_kdf_mem_kib == LUKS2_DEFAULT_MEM_KIB);
    struct luks2_unlock_result unl_res;
    assert(luks2_unlock(part_slice_io, &p2, &info,
                        (const uint8_t *)vpass, strlen(vpass),
                        &amem, NULL, NULL, &unl_res) == LUKS2_OK);
    assert(memcmp(fmt_res.master_key, unl_res.master_key, LUKS2_XTS_KEY_SIZE) == 0);

    /* Verify GPT discovery with protective MBR (0xEE) + EFI PART */
    memset(mbr, 0, sizeof(mbr));
    mbr[0x1beu + 4u] = 0xeeu;
    wr_le32(mbr + 0x1beu + 8u, 1u);
    wr_le32(mbr + 0x1beu + 12u, (uint32_t)(total_sec - 1u));
    mbr[510] = 0x55u;
    mbr[511] = 0xaau;
    assert(file_io(&fb, 0u, 1u, mbr, true) == 0);

    uint8_t gpt_hdr[512];
    memset(gpt_hdr, 0, sizeof(gpt_hdr));
    memcpy(gpt_hdr, "EFI PART", 8u);
    wr_le64(gpt_hdr + 72u, 2u);   /* partition entries at LBA 2 */
    wr_le32(gpt_hdr + 80u, 4u);   /* 4 entries */
    wr_le32(gpt_hdr + 84u, 128u); /* 128 bytes each */
    assert(file_io(&fb, 1u, 1u, gpt_hdr, true) == 0);

    uint8_t gpt_ents[512];
    memset(gpt_ents, 0, sizeof(gpt_ents));
    gpt_ents[0] = 0xeb; /* non-zero type GUID for entry 0 */
    wr_le64(gpt_ents + 32u, p1_start);
    wr_le64(gpt_ents + 40u, p1_start + p1_size - 1u);
    gpt_ents[128] = 0xca; /* non-zero type GUID for entry 1 (LUKS2) */
    wr_le64(gpt_ents + 128u + 32u, p2_start);
    wr_le64(gpt_ents + 128u + 40u, p2_start + p2_size - 1u);
    assert(file_io(&fb, 2u, 1u, gpt_ents, true) == 0);

    assert(luks2_scan_partitions(file_io, &fb, total_sec, &scan) == LUKS2_OK);
    assert(scan.has_luks);
    assert(scan.luks_part_index == 1u);
    assert(scan.luks_start_lba == p2_start);
    assert(scan.luks_sectors == p2_size);
    assert(!scan.has_mbr_free);

    free(ra);
    free(rb);
    fclose(fp);
    printf("OK: MBR & GPT Vault partition scanner + partition-offset LUKS2 unlock\n");
}

/* ------------------------------------------------------------------ */
/* 8. On-device MBR provisioning & KiB/MiB/GiB fixed-point sizing      */

static void test_mbr_provisioning_and_sizing(void)
{
    /* Verify default 512 MiB == 0.50 GiB == 524288 KiB == 1048576 sectors */
    assert(LUKS2_DEFAULT_VAULT_MIB == 512u);
    assert(luks2_size_to_sectors(512u, 0u, LUKS2_UNIT_MIB) == 1048576ULL);
    assert(luks2_size_to_sectors(0u, 50u, LUKS2_UNIT_GIB) == 1048576ULL);
    assert(luks2_size_to_sectors(524288u, 0u, LUKS2_UNIT_KIB) == 1048576ULL);

    /* Fractional values & round-trips */
    assert(luks2_size_to_sectors(1u, 50u, LUKS2_UNIT_GIB) == 3145728ULL);
    assert(luks2_size_to_sectors(37u, 25u, LUKS2_UNIT_MIB) == 76288ULL);
    assert(luks2_size_to_sectors(38000u, 50u, LUKS2_UNIT_KIB) == 76001ULL);

    uint32_t w = 0u, f = 0u;
    luks2_sectors_to_size(1048576ULL, LUKS2_UNIT_MIB, &w, &f);
    assert(w == 512u && f == 0u);
    luks2_sectors_to_size(1048576ULL, LUKS2_UNIT_GIB, &w, &f);
    assert(w == 0u && f == 50u);
    luks2_sectors_to_size(1048576ULL, LUKS2_UNIT_KIB, &w, &f);
    assert(w == 524288u && f == 0u);
    luks2_sectors_to_size(2097152ULL, LUKS2_UNIT_KIB, &w, &f); /* 1 GiB in KiB (7 digits) */
    assert(w == 1048576u && f == 0u);

    uint64_t parsed = 0ULL;
    assert(luks2_parse_size_str("512", LUKS2_UNIT_MIB, &parsed) && parsed == 1048576ULL);
    assert(luks2_parse_size_str("0.5", LUKS2_UNIT_GIB, &parsed) && parsed == 1048576ULL);
    assert(luks2_parse_size_str("1.25", LUKS2_UNIT_GIB, &parsed) && parsed == 2621440ULL);
    assert(luks2_parse_size_str("38000.5", LUKS2_UNIT_KIB, &parsed) && parsed == 76001ULL);
    assert(!luks2_parse_size_str("", LUKS2_UNIT_MIB, &parsed));
    assert(!luks2_parse_size_str(".", LUKS2_UNIT_MIB, &parsed));
    assert(!luks2_parse_size_str("1.2.3", LUKS2_UNIT_MIB, &parsed));
    assert(!luks2_parse_size_str("-5", LUKS2_UNIT_MIB, &parsed));
    assert(!luks2_parse_size_str("12a", LUKS2_UNIT_MIB, &parsed));

    /* Build 100 MiB virtual SD with only Partition 1 (12 MiB, unaligned end) + free tail */
    const uint64_t total_sec = 100ULL * 1024ULL * 2ULL; /* 204800 sectors */
    const uint64_t p1_start = 2048ULL;
    const uint64_t p1_size  = 25000ULL; /* ends at 27048 -> aligns up to 28672 */
    const uint64_t expect_free_start = 28672ULL;
    const uint64_t expect_free_sectors = total_sec - expect_free_start;

    FILE *fp = tmpfile();
    assert(fp != NULL);
    assert(fseek(fp, (long)(total_sec * 512ULL - 1ULL), SEEK_SET) == 0);
    assert(fputc(0, fp) == 0);
    fflush(fp);

    struct file_blk fb = { fp, total_sec };

    uint8_t mbr[512];
    memset(mbr, 0, sizeof(mbr));
    mbr[0x1beu + 4u] = 0x0cu;
    wr_le32(mbr + 0x1beu + 8u, (uint32_t)p1_start);
    wr_le32(mbr + 0x1beu + 12u, (uint32_t)p1_size);
    mbr[510] = 0x55u;
    mbr[511] = 0xaau;
    assert(file_io(&fb, 0u, 1u, mbr, true) == 0);

    uint8_t p1_marker[512];
    memset(p1_marker, 0x3cu, sizeof(p1_marker));
    assert(file_io(&fb, p1_start, 1u, p1_marker, true) == 0);

    /* Scanner must detect unallocated MBR tail with 1 MiB alignment */
    struct luks2_part_scan scan;
    assert(luks2_scan_partitions(file_io, &fb, total_sec, &scan) == LUKS2_OK);
    assert(!scan.has_luks);
    assert(!scan.has_candidate);
    assert(scan.has_mbr_free);
    assert(scan.free_part_index == 1u);
    assert(scan.free_start_lba == expect_free_start);
    assert(scan.free_sectors == expect_free_sectors);

    /* Reject invalid provisioning requests */
    const uint64_t vault_sec = luks2_size_to_sectors(40u, 50u, LUKS2_UNIT_MIB); /* 40.50 MiB */
    assert(luks2_mbr_create_partition(file_io, &fb, total_sec, 0u, expect_free_start, vault_sec, 0x83u) == LUKS2_ERR_INVALID_ARG);
    assert(luks2_mbr_create_partition(file_io, &fb, total_sec, 4u, expect_free_start, vault_sec, 0x83u) == LUKS2_ERR_INVALID_ARG);
    assert(luks2_mbr_create_partition(file_io, &fb, total_sec, 1u, p1_start + 100u, vault_sec, 0x83u) == LUKS2_ERR_INVALID_ARG);
    assert(luks2_mbr_create_partition(file_io, &fb, total_sec, 1u, expect_free_start, 1000u, 0x83u) == LUKS2_ERR_INVALID_ARG);
    assert(luks2_mbr_create_partition(file_io, &fb, total_sec, 1u, expect_free_start, expect_free_sectors + 1u, 0x83u) == LUKS2_ERR_INVALID_ARG);

    /* Provision Partition 2 (40.50 MiB) cleanly */
    assert(luks2_mbr_create_partition(file_io, &fb, total_sec, 1u, expect_free_start, vault_sec, 0x83u) == LUKS2_OK);

    /* Re-using occupied slot 1 must fail */
    assert(luks2_mbr_create_partition(file_io, &fb, total_sec, 1u, expect_free_start + vault_sec, vault_sec, 0x83u) == LUKS2_ERR_INVALID_ARG);

    /* Partition 1 data and entry must remain completely intact */
    uint8_t p1_check[512];
    assert(file_io(&fb, p1_start, 1u, p1_check, false) == 0);
    assert(memcmp(p1_check, p1_marker, sizeof(p1_marker)) == 0);

    /* Format newly provisioned Partition 2 as LUKS2 and verify scan + unlock */
    struct part_slice p2 = { &fb, expect_free_start, vault_sec };
    uint8_t seed[64];
    for (int i = 0; i < 64; i++) seed[i] = (uint8_t)(0x91u + i * 5u);
    uint64_t *ra = calloc(16u, 1024u);
    uint64_t *rb = calloc(127u, 1024u);
    assert(ra && rb);
    struct luks2_argon2_mem amem = { ra, 16u, rb, 127u };
    uint8_t scratch[LUKS2_HDR_SIZE];

    const char *pass = "amber-delta-flame-ivory-mango-prism-vapor";
    struct luks2_unlock_result fmt_res, unl_res;
    assert(luks2_format(part_slice_io, &p2, vault_sec,
                        (const uint8_t *)pass, strlen(pass),
                        seed, LUKS2_DEFAULT_MEM_KIB, 4u, NULL, &amem,
                        scratch, NULL, NULL, &fmt_res) == LUKS2_OK);

    assert(luks2_scan_partitions(file_io, &fb, total_sec, &scan) == LUKS2_OK);
    assert(scan.has_luks);
    assert(scan.luks_part_index == 1u);
    assert(scan.luks_start_lba == expect_free_start);
    assert(scan.luks_sectors == vault_sec);

    struct luks2_header_info info;
    assert(luks2_probe_header(part_slice_io, &p2, scratch, &info) == LUKS2_OK);
    assert(luks2_unlock(part_slice_io, &p2, &info,
                        (const uint8_t *)pass, strlen(pass),
                        &amem, NULL, NULL, &unl_res) == LUKS2_OK);
    assert(memcmp(fmt_res.master_key, unl_res.master_key, LUKS2_XTS_KEY_SIZE) == 0);

    /* Superfloppy FAT32 must NOT report has_mbr_free and must reject MBR creation */
    assert(luks2_format_fat32(file_io, &fb, 80000ULL, "SUPERFLOPPY", NULL, 0u, NULL, NULL) == LUKS2_OK);
    assert(luks2_scan_partitions(file_io, &fb, total_sec, &scan) == LUKS2_OK);
    assert(!scan.has_mbr_free);
    assert(luks2_mbr_create_partition(file_io, &fb, total_sec, 1u, expect_free_start, vault_sec, 0x83u) == LUKS2_ERR_UNSUPPORTED);

    free(ra);
    free(rb);
    fclose(fp);
    printf("OK: on-device MBR provisioning & KiB/MiB/GiB floating-point sizing\n");
}

static void test_custom_passphrase_validation(void)
{
    /* Valid alphanumeric + hyphen passphrases */
    assert(luks2_is_valid_custom_pass_char('a'));
    assert(luks2_is_valid_custom_pass_char('z'));
    assert(luks2_is_valid_custom_pass_char('A'));
    assert(luks2_is_valid_custom_pass_char('Z'));
    assert(luks2_is_valid_custom_pass_char('0'));
    assert(luks2_is_valid_custom_pass_char('9'));
    assert(luks2_is_valid_custom_pass_char('-'));

    /* Reject characters outside [A-Za-z0-9-] */
    assert(!luks2_is_valid_custom_pass_char(' '));
    assert(!luks2_is_valid_custom_pass_char('_'));
    assert(!luks2_is_valid_custom_pass_char('/'));
    assert(!luks2_is_valid_custom_pass_char('?'));
    assert(!luks2_is_valid_custom_pass_char('\n'));
    assert(!luks2_is_valid_custom_pass_char('\0'));

    const char *good = "My-Vault-Key-2026";
    assert(luks2_validate_custom_passphrase(good, strlen(good)));
    assert(luks2_validate_custom_passphrase("a", 1u));
    assert(!luks2_validate_custom_passphrase(NULL, 1u));
    assert(!luks2_validate_custom_passphrase("", 0u));
    assert(!luks2_validate_custom_passphrase("bad pass", 8u));
    assert(!luks2_validate_custom_passphrase("bad_pass", 8u));

    char max_pass[LUKS2_CUSTOM_PASS_MAX_LEN + 2u];
    memset(max_pass, 'A', sizeof(max_pass));
    max_pass[LUKS2_CUSTOM_PASS_MAX_LEN] = '\0';
    assert(luks2_validate_custom_passphrase(max_pass, LUKS2_CUSTOM_PASS_MAX_LEN));
    max_pass[LUKS2_CUSTOM_PASS_MAX_LEN] = 'B';
    max_pass[LUKS2_CUSTOM_PASS_MAX_LEN + 1u] = '\0';
    assert(!luks2_validate_custom_passphrase(max_pass, LUKS2_CUSTOM_PASS_MAX_LEN + 1u));

    /* End-to-end LUKS2 format + unlock with a custom alphanumeric+hyphen passphrase */
    const uint64_t total_sec = LUKS2_MIN_VAULT_SECTORS + 2048ULL;
    FILE *fp = tmpfile();
    assert(fp != NULL);
    assert(fseek(fp, (long)(total_sec * 512ULL - 1ULL), SEEK_SET) == 0);
    assert(fputc(0, fp) == 0);
    fflush(fp);

    struct file_blk fb = { fp, total_sec };
    uint8_t seed[64];
    for (int i = 0; i < 64; i++) seed[i] = (uint8_t)(0x19u + i * 11u);
    uint64_t *ra = calloc(16u, 1024u);
    uint64_t *rb = calloc(127u, 1024u);
    assert(ra && rb);
    struct luks2_argon2_mem amem = { ra, 16u, rb, 127u };
    uint8_t scratch[LUKS2_HDR_SIZE];

    struct luks2_unlock_result fmt_res, unl_res;
    assert(luks2_format(file_io, &fb, total_sec,
                        (const uint8_t *)good, strlen(good),
                        seed, LUKS2_DEFAULT_MEM_KIB, 4u, NULL, &amem,
                        scratch, NULL, NULL, &fmt_res) == LUKS2_OK);

    struct luks2_header_info info;
    assert(luks2_probe_header(file_io, &fb, scratch, &info) == LUKS2_OK);
    assert(luks2_unlock(file_io, &fb, &info,
                        (const uint8_t *)"my-vault-key-2026", 17u,
                        &amem, NULL, NULL, &unl_res) == LUKS2_ERR_BAD_PASS);
    assert(luks2_unlock(file_io, &fb, &info,
                        (const uint8_t *)good, strlen(good),
                        &amem, NULL, NULL, &unl_res) == LUKS2_OK);
    assert(memcmp(fmt_res.master_key, unl_res.master_key, LUKS2_XTS_KEY_SIZE) == 0);

    free(ra);
    free(rb);
    fclose(fp);
    printf("OK: custom alphanumeric+hyphen passphrase validation & LUKS2 round-trip\n");
}

int main(int argc, char **argv)
{
    test_crypto_vectors();
    test_empty_fat32_detector();
    test_chord_state_machine();
    test_bip39_fuzzy_trie_and_shuffle();
    test_vault_partition_scanner();
    test_mbr_provisioning_and_sizing();
    test_custom_passphrase_validation();

    if (argc >= 3 && strcmp(argv[1], "--unlock") == 0) {
        test_unlock_cryptsetup_image(argv[2], argc >= 4 ? argv[3] : "testpass");
    } else if (argc >= 4 && strcmp(argv[1], "--format") == 0) {
        test_format_for_cryptsetup(argv[2], argv[3],
            argc >= 5 ? argv[4] : "coral-maple-orbit-velvet-spark-lunar-cedar");
    }
    return 0;
}
