/* SPDX-License-Identifier: GPL-2.0-or-later */
/* Host unit and integration tests for SL6801 Rockbox OBEX Object Push
 * (obex.c + sdp.c + rfcomm.c) compiled directly with ASan/UBSan. */
#define _GNU_SOURCE
#include <assert.h>
#include <errno.h>
#include <fcntl.h>
#include <pthread.h>
#include <semaphore.h>
#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <unistd.h>

#define HAVE_BLUETOOTH_OBEX 1
#define OBEX_HOST_TEST 1

#ifndef MIN
#define MIN(a, b) ((a) < (b) ? (a) : (b))
#endif
#ifndef MAX
#define MAX(a, b) ((a) > (b) ? (a) : (b))
#endif

static char test_root[256];
static char test_music_dir[300];
static char test_inbox_dir[320];

#define OBEX_ROOT_DIR test_music_dir
#define OBEX_INBOX_DIR test_inbox_dir
#define logf(...) ((void)0)

static size_t host_strlcpy(char *dst, const char *src, size_t size)
{
    size_t len = strlen(src);
    if (size) {
        size_t copy = len >= size ? size - 1 : len;
        memcpy(dst, src, copy);
        dst[copy] = '\0';
    }
    return len;
}
#define strlcpy host_strlcpy

static int host_mkdir(const char *path)
{
    return mkdir(path, 0755);
}
#define mkdir(p) host_mkdir(p)

static bool file_exists(const char *path)
{
    struct stat st;
    return stat(path, &st) == 0;
}

/* POSIX shims for Rockbox kernel semaphores and threads */
#define TIMEOUT_BLOCK (-1)
#define IF_PRIO(...)
#define IF_COP(...)

struct semaphore {
    sem_t sem;
};

static void semaphore_init(struct semaphore *s, int max, int start)
{
    (void)max;
    assert(sem_init(&s->sem, 0, (unsigned int)start) == 0);
}

static int semaphore_wait(struct semaphore *s, int timeout)
{
    (void)timeout;
    while (sem_wait(&s->sem) != 0)
        assert(errno == EINTR);
    return 0;
}

static void semaphore_release(struct semaphore *s)
{
    assert(sem_post(&s->sem) == 0);
}

#define MAX_HOST_THREADS 16
static pthread_t host_threads[MAX_HOST_THREADS];
static bool host_thread_used[MAX_HOST_THREADS];

static void *host_thread_trampoline(void *arg)
{
    void (*fn)(void) = (void (*)(void))(uintptr_t)arg;
    fn();
    return NULL;
}

static unsigned int create_thread(void (*function)(void), void *stack,
                                  size_t stack_size, unsigned flags,
                                  const char *name)
{
    (void)stack;
    (void)stack_size;
    (void)flags;
    (void)name;
    for (unsigned int i = 0; i < MAX_HOST_THREADS; i++) {
        if (!host_thread_used[i]) {
            host_thread_used[i] = true;
            int rc = pthread_create(&host_threads[i], NULL,
                                    host_thread_trampoline,
                                    (void *)(uintptr_t)function);
            assert(rc == 0);
            return i + 1;
        }
    }
    assert(0 && "too many host threads");
    return 0;
}

static void thread_wait(unsigned int thread_id)
{
    assert(thread_id >= 1 && thread_id <= MAX_HOST_THREADS);
    assert(host_thread_used[thread_id - 1]);
    assert(pthread_join(host_threads[thread_id - 1], NULL) == 0);
    host_thread_used[thread_id - 1] = false;
}

/* Rockbox buflib core_alloc_top() / core_free() host shims with cap injection */
#define MAX_HOST_ALLOCS 16
static void *host_allocs[MAX_HOST_ALLOCS];
static size_t host_alloc_limit = (size_t)-1;
static int host_alloc_live;

static int core_alloc_top(size_t size)
{
    if (size > host_alloc_limit)
        return -1;
    for (int i = 0; i < MAX_HOST_ALLOCS; i++) {
        if (!host_allocs[i]) {
            host_allocs[i] = calloc(1, size);
            assert(host_allocs[i] != NULL);
            host_alloc_live++;
            return i + 1;
        }
    }
    assert(0 && "too many host allocs");
    return -1;
}

static void core_pin(int handle)
{
    assert(handle >= 1 && handle <= MAX_HOST_ALLOCS && host_allocs[handle - 1]);
}

static void *core_get_data(int handle)
{
    assert(handle >= 1 && handle <= MAX_HOST_ALLOCS && host_allocs[handle - 1]);
    return host_allocs[handle - 1];
}

static int core_free(int handle)
{
    assert(handle >= 1 && handle <= MAX_HOST_ALLOCS && host_allocs[handle - 1]);
    free(host_allocs[handle - 1]);
    host_allocs[handle - 1] = NULL;
    host_alloc_live--;
    return 0;
}

/* Minimal bt_state subset matching firmware/bluetooth/bt.h */
#define BT_HDR 9
#define BT_TX_SIZE (BT_HDR + 400)
#define BT_MTU 1021
#define PSM_SDP 0x0001
#define PSM_RFCOMM 0x0003
#define PSM_AVCTP 0x0017
#define PSM_AVDTP 0x0019
#define HFP_AG_CHANNEL 1
#define OBEX_OPP_CHANNEL 2
#define OBEX_RFCOMM_MTU 1011
#define OBEX_RX_CREDITS 7
#define OBEX_MAX_PACKET 0xfffe
#define OBEX_WBUF_SIZE 16384
#define OBEX_WBUF_SLOTS 3
#define OBEX_IO_STACK 2048
#define OBEX_HBUF_SIZE 256
#define OBEX_NAME_MAX 96
#define OBEX_PATH_MAX 384

enum { T_AVDTP = 1 };
enum { CHAN_OPEN, CHAN_DATA, CHAN_CLOSED };
enum { RS_NONE, RS_W4_L2CAP, RS_W4_UA, RS_W4_SABM, RS_OPEN };
enum { DLC_NONE, DLC_W4_PN, DLC_W4_UA, DLC_OPEN };

struct l2cap_chan {
    uint16_t lcid, rcid, psm, rmtu;
    uint8_t state, flags, ident;
};

struct rfcomm {
    struct l2cap_chan *l2;
    uint8_t state;
    bool initiator;
    uint8_t dlc;
    uint8_t dlci;
    bool cfc;
    uint8_t tx_credits, rx_credits;
    uint16_t mtu;
    uint8_t obex_dlc;
    uint8_t obex_dlci;
    bool obex_cfc;
    uint8_t obex_tx_credits, obex_rx_credits;
    uint16_t obex_mtu;
};

struct hfp {
    bool tried;
    uint8_t hf_channel;
    bool battery_ok;
    uint8_t battery;
};

struct obex_wslot {
    uint16_t len;
    uint8_t data[OBEX_WBUF_SIZE];
};

struct obex_io {
    long stack[OBEX_IO_STACK / sizeof(long)];
    struct obex_wslot wslots[];
};

struct bt_obex {
    bool ch_open;
    bool connected;
    bool receiving;
    bool boosted;
    bool has_body;
    bool slot_held;
    volatile bool io_stop;
    volatile bool io_sync_req;
    volatile bool io_err;
    uint8_t state;
    uint8_t op;
    uint8_t hdr_id;
    uint8_t drain_rsp;
    uint8_t io_slots;
    int fd;
    int io_handle;
    struct obex_io *io;
    unsigned int io_thread;
    struct semaphore io_free;
    struct semaphore io_full;
    struct semaphore io_done;
    uint16_t peer_max;
    uint16_t pkt_rem;
    uint16_t hdr_rem;
    uint16_t hbuf_len;
    volatile uint32_t q_head;
    volatile uint32_t q_tail;
    uint32_t obj_length;
    uint32_t bytes_written;
    uint32_t files_received;
    char tmp_path[OBEX_PATH_MAX];
    char final_path[OBEX_PATH_MAX];
    char last_name[OBEX_NAME_MAX];
    uint8_t hbuf[OBEX_HBUF_SIZE];
};

struct bt_state {
    bool usb;
    struct l2cap_chan *sdp_query;
    struct rfcomm rfcomm;
    struct hfp hfp;
    struct bt_obex obex;
    uint8_t tx[BT_TX_SIZE];
};

static struct bt_state g_bt;
static struct bt_state *bt = &g_bt;

static inline uint16_t get_le16(const uint8_t *p) { return (uint16_t)(p[0] | (p[1] << 8)); }
static inline uint16_t get_be16(const uint8_t *p) { return (uint16_t)((p[0] << 8) | p[1]); }
static inline uint32_t get_be32(const uint8_t *p)
{
    return ((uint32_t)p[0] << 24) | ((uint32_t)p[1] << 16) |
           ((uint32_t)p[2] << 8) | p[3];
}
static inline void put_le16(uint8_t *p, uint16_t v) { p[0] = (uint8_t)v; p[1] = (uint8_t)(v >> 8); }
static inline void put_be16(uint8_t *p, uint16_t v) { p[0] = (uint8_t)(v >> 8); p[1] = (uint8_t)v; }
static inline void put_be32(uint8_t *p, uint32_t v)
{
    p[0] = (uint8_t)(v >> 24);
    p[1] = (uint8_t)(v >> 16);
    p[2] = (uint8_t)(v >> 8);
    p[3] = (uint8_t)v;
}

/* Captured TX frames from either direct obex tests or rfcomm/sdp L2CAP */
static uint8_t cap_rfcomm[16][256];
static size_t cap_rfcomm_len[16];
static int cap_rfcomm_cnt;
static bool use_real_rfcomm;

static uint8_t cap_l2cap[16][512];
static size_t cap_l2cap_len[16];
static int cap_l2cap_cnt;

static int timer_avdtp_cancels;
static int qos_fast_cnt;
static int hfp_open_cnt, hfp_rx_cnt, hfp_closed_cnt;

static void hci_qos_fast(void)
{
    qos_fast_cnt++;
}

static void bt_timer(int t, long ticks)
{
    if (t == T_AVDTP && ticks == 0)
        timer_avdtp_cancels++;
}

static struct l2cap_chan *l2cap_open(uint16_t psm) { (void)psm; return NULL; }
static void l2cap_close(struct l2cap_chan *c) { (void)c; }

static void l2cap_send(struct l2cap_chan *c, size_t len)
{
    (void)c;
    assert(cap_l2cap_cnt < 16);
    assert(len <= sizeof cap_l2cap[0]);
    memcpy(cap_l2cap[cap_l2cap_cnt], bt->tx + BT_HDR, len);
    cap_l2cap_len[cap_l2cap_cnt] = len;
    cap_l2cap_cnt++;
}

static void hfp_sdp_done(void) {}
static void hfp_open(void) { hfp_open_cnt++; }
static void hfp_rx(const uint8_t *p, size_t len) { (void)p; (void)len; hfp_rx_cnt++; }
static void hfp_closed(void) { hfp_closed_cnt++; }

/* Forward declarations for obex.c <-> rfcomm.c */
void obex_open(void);
void obex_rx(const uint8_t *p, size_t len);
void obex_closed(void);
bool obex_active(void);
void obex_usb_connected(void);

static uint8_t *real_rfcomm_data(void);
static void real_rfcomm_send(size_t len);
static void real_rfcomm_send_obex(size_t len);

static uint8_t direct_tx_buf[256];
static uint8_t *rfcomm_data(void)
{
    return use_real_rfcomm ? real_rfcomm_data() : direct_tx_buf;
}

static void rfcomm_send_obex(size_t len)
{
    if (use_real_rfcomm) {
        real_rfcomm_send_obex(len);
        return;
    }
    assert(cap_rfcomm_cnt < 16);
    assert(len <= sizeof cap_rfcomm[0]);
    memcpy(cap_rfcomm[cap_rfcomm_cnt], direct_tx_buf, len);
    cap_rfcomm_len[cap_rfcomm_cnt] = len;
    cap_rfcomm_cnt++;
}

/* Include the real patched obex.c directly! */
#include "obex.c"

/* Include real patched rfcomm.c (renaming its public symbols so our mock hook
 * can toggle between direct OBEX tests and full RFCOMM integration tests). */
#define rfcomm_data real_rfcomm_data
#define rfcomm_send real_rfcomm_send
#define rfcomm_send_obex real_rfcomm_send_obex
#define bt_h_included 1
#pragma GCC diagnostic push
#pragma GCC diagnostic ignored "-Wunused-function"
#include "rfcomm_body.inc"
#undef rfcomm_data
#undef rfcomm_send
#undef rfcomm_send_obex
#include "sdp_body.inc"
#pragma GCC diagnostic pop

static void reset_env(void)
{
    assert(host_alloc_live == 0);
    host_alloc_limit = (size_t)-1;
    memset(&g_bt, 0, sizeof g_bt);
    g_bt.obex.fd = -1;
    cap_rfcomm_cnt = 0;
    cap_l2cap_cnt = 0;
    timer_avdtp_cancels = 0;
    qos_fast_cnt = 0;
    hfp_open_cnt = hfp_rx_cnt = hfp_closed_cnt = 0;
    use_real_rfcomm = false;
}

static size_t append_utf16_name(uint8_t *dst, const uint16_t *chars, size_t nchars, bool nul)
{
    size_t vlen = (nchars + (nul ? 1 : 0)) * 2;
    dst[0] = 0x01; /* HDR_NAME */
    put_be16(dst + 1, (uint16_t)(3 + vlen));
    size_t off = 3;
    for (size_t i = 0; i < nchars; i++) {
        put_be16(dst + off, chars[i]);
        off += 2;
    }
    if (nul) {
        put_be16(dst + off, 0);
        off += 2;
    }
    return off;
}

static size_t append_ascii_name(uint8_t *dst, const char *s)
{
    uint16_t tmp[128];
    size_t n = strlen(s);
    assert(n < 128);
    for (size_t i = 0; i < n; i++)
        tmp[i] = (uint8_t)s[i];
    return append_utf16_name(dst, tmp, n, true);
}

static void feed_chunked(const uint8_t *pkt, size_t len, size_t chunk)
{
    for (size_t i = 0; i < len; i += chunk) {
        size_t n = MIN(chunk, len - i);
        obex_rx(pkt + i, n);
    }
}

static void send_connect(uint16_t peer_max)
{
    uint8_t pkt[7] = { 0x80, 0x00, 0x07, 0x10, 0x00, (uint8_t)(peer_max >> 8), (uint8_t)peer_max };
    feed_chunked(pkt, sizeof pkt, 3);
}

static void read_file_exact(const char *path, uint8_t *out, size_t expected_len)
{
    int fd = open(path, O_RDONLY);
    assert(fd >= 0);
    ssize_t r = read(fd, out, expected_len + 16);
    close(fd);
    assert(r == (ssize_t)expected_len);
}

static void test_full_multipacket_put(void)
{
    reset_env();
    obex_open();
    assert(obex_active());
    assert(timer_avdtp_cancels == 1);
    assert(qos_fast_cnt == 1);

    send_connect(2048);
    assert(cap_rfcomm_cnt == 1);
    assert(cap_rfcomm_len[0] == 7);
    assert(cap_rfcomm[0][0] == 0xa0);
    assert(get_be16(cap_rfcomm[0] + 5) == OBEX_MAX_PACKET);

    /* Packet 1: PUT with NAME + LENGTH + BODY */
    uint8_t p1[256];
    size_t off = 3;
    off += append_ascii_name(p1 + off, "01 - Forever Young.mp3");
    p1[off++] = 0xc3;
    put_be32(p1 + off, 11);
    off += 4;
    p1[off++] = 0x48;
    put_be16(p1 + off, 3 + 5);
    off += 2;
    memcpy(p1 + off, "hello", 5);
    off += 5;
    p1[0] = 0x02;
    put_be16(p1 + 1, (uint16_t)off);
    feed_chunked(p1, off, 13);
    assert(cap_rfcomm_cnt == 2);
    assert(cap_rfcomm[1][0] == 0x90); /* CONTINUE */

    char final_path[400];
    snprintf(final_path, sizeof final_path, "%s/01 - Forever Young.mp3", test_inbox_dir);
    assert(!file_exists(final_path)); /* atomic: not committed yet */

    /* Packet 2: PUT_FINAL with END_OF_BODY */
    uint8_t p2[32];
    off = 3;
    p2[off++] = 0x49;
    put_be16(p2 + off, 3 + 6);
    off += 2;
    memcpy(p2 + off, " world", 6);
    off += 6;
    p2[0] = 0x82;
    put_be16(p2 + 1, (uint16_t)off);
    feed_chunked(p2, off, 5);
    assert(cap_rfcomm_cnt == 3);
    assert(cap_rfcomm[2][0] == 0xa0); /* SUCCESS */

    assert(file_exists(final_path));
    uint8_t buf[32];
    read_file_exact(final_path, buf, 11);
    assert(memcmp(buf, "hello world", 11) == 0);
    assert(g_bt.obex.files_received == 1);
    assert(strcmp(g_bt.obex.last_name, "01 - Forever Young.mp3") == 0);

    /* DISCONNECT */
    uint8_t disc[3] = { 0x81, 0x00, 0x03 };
    obex_rx(disc, sizeof disc);
    assert(cap_rfcomm_cnt == 4);
    assert(cap_rfcomm[3][0] == 0xa0);
    obex_closed();
    assert(!obex_active());
}

static void test_sanitization_and_dedup(void)
{
    reset_env();
    obex_open();
    send_connect(1024);

    /* Path traversal + illegal FAT32 characters */
    const char *inputs[] = {
        "../../etc/passwd",
        "C:\\Users\\bad:name*?<>|.mp3",
        "...",
    };
    const char *expected[] = {
        "passwd",
        "bad_name_____.mp3",
        "received.bin",
    };

    for (int i = 0; i < 3; i++) {
        uint8_t pkt[256];
        size_t off = 3;
        off += append_ascii_name(pkt + off, inputs[i]);
        pkt[off++] = 0x49;
        put_be16(pkt + off, 3 + 2);
        off += 2;
        pkt[off++] = 'O';
        pkt[off++] = 'K';
        pkt[0] = 0x82;
        put_be16(pkt + 1, (uint16_t)off);
        cap_rfcomm_cnt = 0;
        obex_rx(pkt, off);
        assert(cap_rfcomm_cnt == 1 && cap_rfcomm[0][0] == 0xa0);
        assert(strcmp(g_bt.obex.last_name, expected[i]) == 0);
        char path[400];
        snprintf(path, sizeof path, "%s/%s", test_inbox_dir, expected[i]);
        assert(file_exists(path));
    }

    /* UTF-16BE non-ASCII name: "Café.flac" */
    {
        const uint16_t cafe[] = { 'C', 'a', 'f', 0x00e9, '.', 'f', 'l', 'a', 'c' };
        uint8_t pkt[128];
        size_t off = 3;
        off += append_utf16_name(pkt + off, cafe, 9, true);
        pkt[off++] = 0x49;
        put_be16(pkt + off, 3 + 1);
        off += 2;
        pkt[off++] = 'Z';
        pkt[0] = 0x82;
        put_be16(pkt + 1, (uint16_t)off);
        cap_rfcomm_cnt = 0;
        obex_rx(pkt, off);
        assert(cap_rfcomm_cnt == 1 && cap_rfcomm[0][0] == 0xa0);
        assert(strcmp(g_bt.obex.last_name, "Caf\xc3\xa9.flac") == 0);
    }

    /* Duplicate filename disambiguation + zero-byte PUT_FINAL */
    for (int i = 0; i < 2; i++) {
        uint8_t pkt[128];
        size_t off = 3;
        off += append_ascii_name(pkt + off, "dup.mp3");
        pkt[0] = 0x82;
        put_be16(pkt + 1, (uint16_t)off);
        cap_rfcomm_cnt = 0;
        obex_rx(pkt, off);
        assert(cap_rfcomm_cnt == 1 && cap_rfcomm[0][0] == 0xa0);
    }
    assert(strcmp(g_bt.obex.last_name, "dup_1.mp3") == 0);
    char p1[400], p2[400];
    snprintf(p1, sizeof p1, "%s/dup.mp3", test_inbox_dir);
    snprintf(p2, sizeof p2, "%s/dup_1.mp3", test_inbox_dir);
    assert(file_exists(p1) && file_exists(p2));
    obex_closed();
}

static void test_abort_usb_oversized_and_unknown(void)
{
    reset_env();
    obex_open();
    send_connect(1024);

    /* Start PUT, then ABORT: verify .obex_rx.part is deleted */
    uint8_t pkt[128];
    size_t off = 3;
    off += append_ascii_name(pkt + off, "aborted.mp3");
    pkt[off++] = 0x48;
    put_be16(pkt + off, 3 + 4);
    off += 2;
    memcpy(pkt + off, "data", 4);
    off += 4;
    pkt[0] = 0x02;
    put_be16(pkt + 1, (uint16_t)off);
    cap_rfcomm_cnt = 0;
    obex_rx(pkt, off);
    assert(cap_rfcomm_cnt == 1 && cap_rfcomm[0][0] == 0x90);

    char tmp_path[400];
    snprintf(tmp_path, sizeof tmp_path, "%s/.obex_rx.part", test_inbox_dir);
    assert(file_exists(tmp_path));

    uint8_t abt[3] = { 0xff, 0x00, 0x03 };
    obex_rx(abt, sizeof abt);
    assert(cap_rfcomm_cnt == 2 && cap_rfcomm[1][0] == 0xa0);
    assert(!file_exists(tmp_path));
    assert(g_bt.obex.files_received == 0);

    /* USB active guard */
    g_bt.usb = true;
    cap_rfcomm_cnt = 0;
    obex_rx(pkt, off);
    assert(cap_rfcomm_cnt == 1 && cap_rfcomm[0][0] == 0xd3); /* SERVICE_UNAVAILABLE */
    assert(!file_exists(tmp_path));
    g_bt.usb = false;

    /* Unsupported GET opcode */
    uint8_t get_op[3] = { 0x83, 0x00, 0x03 };
    cap_rfcomm_cnt = 0;
    obex_rx(get_op, sizeof get_op);
    assert(cap_rfcomm_cnt == 1 && cap_rfcomm[0][0] == 0xd1); /* NOT_IMPLEMENTED */

    /* Oversized packet (length 65535 > 0xfffe) followed by valid DISCONNECT */
    static uint8_t big[65535];
    memset(big, 0x41, sizeof big);
    big[0] = 0x02;
    put_be16(big + 1, (uint16_t)sizeof big);
    cap_rfcomm_cnt = 0;
    feed_chunked(big, sizeof big, 1008);
    assert(cap_rfcomm_cnt == 1 && cap_rfcomm[0][0] == 0xcd); /* ENTITY_TOO_LARGE */

    uint8_t disc[3] = { 0x81, 0x00, 0x03 };
    obex_rx(disc, sizeof disc);
    assert(cap_rfcomm_cnt == 2 && cap_rfcomm[1][0] == 0xa0);
    obex_closed();
}

static void test_large_streaming_and_1byte_chunks(void)
{
    reset_env();
    obex_open();
    send_connect(32767);
    assert(cap_rfcomm_cnt == 1 && cap_rfcomm[0][0] == 0xa0);
    assert(get_be16(cap_rfcomm[0] + 5) == OBEX_MAX_PACKET);

    /* 1. Stream a 45,000-byte payload across two 20 KiB PUTs + PUT_FINAL */
    const size_t total = 45000;
    uint8_t *src = malloc(total);
    uint8_t *got = malloc(total + 16);
    uint8_t *pkt = malloc(OBEX_MAX_PACKET);
    assert(src && got && pkt);
    for (size_t i = 0; i < total; i++)
        src[i] = (uint8_t)((i * 37u + 13u) & 0xffu);

    /* PUT #1: NAME + LENGTH + 20,000 B BODY, fed in 1008-byte RFCOMM frames */
    size_t off = 3;
    off += append_ascii_name(pkt + off, "large-stream.mp3");
    pkt[off++] = 0xc3;
    put_be32(pkt + off, (uint32_t)total);
    off += 4;
    pkt[off++] = 0x48;
    put_be16(pkt + off, (uint16_t)(3 + 20000));
    off += 2;
    memcpy(pkt + off, src, 20000);
    off += 20000;
    pkt[0] = 0x02;
    put_be16(pkt + 1, (uint16_t)off);
    cap_rfcomm_cnt = 0;
    feed_chunked(pkt, off, 1008);
    assert(cap_rfcomm_cnt == 1 && cap_rfcomm[0][0] == 0x90);
    assert(g_bt.obex.boosted);

    /* PUT #2: 20,000 B BODY */
    off = 3;
    pkt[off++] = 0x48;
    put_be16(pkt + off, (uint16_t)(3 + 20000));
    off += 2;
    memcpy(pkt + off, src + 20000, 20000);
    off += 20000;
    pkt[0] = 0x02;
    put_be16(pkt + 1, (uint16_t)off);
    cap_rfcomm_cnt = 0;
    feed_chunked(pkt, off, 1008);
    assert(cap_rfcomm_cnt == 1 && cap_rfcomm[0][0] == 0x90);

    /* PUT_FINAL #3: remaining 5,000 B END_OF_BODY */
    off = 3;
    pkt[off++] = 0x49;
    put_be16(pkt + off, (uint16_t)(3 + 5000));
    off += 2;
    memcpy(pkt + off, src + 40000, 5000);
    off += 5000;
    pkt[0] = 0x82;
    put_be16(pkt + 1, (uint16_t)off);
    cap_rfcomm_cnt = 0;
    feed_chunked(pkt, off, 333);
    assert(cap_rfcomm_cnt == 1 && cap_rfcomm[0][0] == 0xa0);
    assert(!g_bt.obex.boosted);

    char path[400];
    snprintf(path, sizeof path, "%s/large-stream.mp3", test_inbox_dir);
    read_file_exact(path, got, total);
    assert(memcmp(src, got, total) == 0);

    /* 2. Feed a PUT_FINAL with ignored TYPE header + NAME + BODY 1 byte at a time */
    off = 3;
    /* TYPE header (0x42) = "audio/mpeg\0" (ignored by server) */
    const char *mime = "audio/mpeg";
    size_t mlen = strlen(mime) + 1;
    pkt[off++] = 0x42;
    put_be16(pkt + off, (uint16_t)(3 + mlen));
    off += 2;
    memcpy(pkt + off, mime, mlen);
    off += mlen;
    off += append_ascii_name(pkt + off, "byte-by-byte.mp3");
    pkt[off++] = 0x49;
    put_be16(pkt + off, (uint16_t)(3 + 4200));
    off += 2;
    memcpy(pkt + off, src, 4200);
    off += 4200;
    pkt[0] = 0x82;
    put_be16(pkt + 1, (uint16_t)off);
    cap_rfcomm_cnt = 0;
    feed_chunked(pkt, off, 1);
    assert(cap_rfcomm_cnt == 1 && cap_rfcomm[0][0] == 0xa0);
    snprintf(path, sizeof path, "%s/byte-by-byte.mp3", test_inbox_dir);
    read_file_exact(path, got, 4200);
    assert(memcmp(src, got, 4200) == 0);

    /* 3. Exact 16 KiB OBEX_WBUF_SIZE boundary + multi-slot (> 100 KiB) async wrap-around */
    {
        off = 3;
        off += append_ascii_name(pkt + off, "exact-16k-async.bin");
        pkt[off++] = 0x48;
        put_be16(pkt + off, (uint16_t)(3 + OBEX_WBUF_SIZE));
        off += 2;
        memcpy(pkt + off, src, OBEX_WBUF_SIZE);
        off += OBEX_WBUF_SIZE;
        pkt[0] = 0x02;
        put_be16(pkt + 1, (uint16_t)off);
        cap_rfcomm_cnt = 0;
        uint32_t prev_head = g_bt.obex.q_head;
        feed_chunked(pkt, off, OBEX_RFCOMM_MTU);
        assert(cap_rfcomm_cnt == 1 && cap_rfcomm[0][0] == 0x90);
        assert(g_bt.obex.q_head == prev_head + 1);
        assert(!g_bt.obex.slot_held);

        off = 3;
        pkt[off++] = 0x49;
        put_be16(pkt + off, 3 + 5);
        off += 2;
        memcpy(pkt + off, src + OBEX_WBUF_SIZE, 5);
        off += 5;
        pkt[0] = 0x82;
        put_be16(pkt + 1, (uint16_t)off);
        cap_rfcomm_cnt = 0;
        obex_rx(pkt, off);
        assert(cap_rfcomm_cnt == 1 && cap_rfcomm[0][0] == 0xa0);
        snprintf(path, sizeof path, "%s/exact-16k-async.bin", test_inbox_dir);
        read_file_exact(path, got, OBEX_WBUF_SIZE + 5);
        assert(memcmp(src, got, OBEX_WBUF_SIZE + 5) == 0);
    }

    /* 4. Multi-slot wrap-around: stream 120 KiB (8 slots across 3-slot ring) */
    {
        const size_t big_total = 120 * 1024;
        uint8_t *big_src = malloc(big_total);
        uint8_t *big_got = malloc(big_total + 16);
        assert(big_src && big_got);
        for (size_t i = 0; i < big_total; i++)
            big_src[i] = (uint8_t)((i * 73u + 19u) & 0xffu);

        size_t sent = 0;
        bool first = true;
        while (sent < big_total) {
            size_t chunk = MIN((size_t)60000, big_total - sent);
            bool last = (sent + chunk == big_total);
            off = 3;
            if (first) {
                off += append_ascii_name(pkt + off, "async-120k.bin");
                pkt[off++] = 0xc3;
                put_be32(pkt + off, (uint32_t)big_total);
                off += 4;
                first = false;
            }
            pkt[off++] = last ? 0x49 : 0x48;
            put_be16(pkt + off, (uint16_t)(3 + chunk));
            off += 2;
            memcpy(pkt + off, big_src + sent, chunk);
            off += chunk;
            pkt[0] = last ? 0x82 : 0x02;
            put_be16(pkt + 1, (uint16_t)off);
            cap_rfcomm_cnt = 0;
            feed_chunked(pkt, off, OBEX_RFCOMM_MTU);
            assert(cap_rfcomm_cnt == 1);
            assert(cap_rfcomm[0][0] == (last ? 0xa0 : 0x90));
            sent += chunk;
        }
        snprintf(path, sizeof path, "%s/async-120k.bin", test_inbox_dir);
        read_file_exact(path, big_got, big_total);
        assert(memcmp(big_src, big_got, big_total) == 0);
        assert(g_bt.obex.q_head == g_bt.obex.q_tail);
        free(big_src);
        free(big_got);
    }

    /* 5. Mid-transfer USB connect aborts and drains background writer */
    {
        off = 3;
        off += append_ascii_name(pkt + off, "usb-abort.bin");
        pkt[off++] = 0x48;
        put_be16(pkt + off, (uint16_t)(3 + OBEX_WBUF_SIZE));
        off += 2;
        memcpy(pkt + off, src, OBEX_WBUF_SIZE);
        off += OBEX_WBUF_SIZE;
        pkt[0] = 0x02;
        put_be16(pkt + 1, (uint16_t)off);
        cap_rfcomm_cnt = 0;
        feed_chunked(pkt, off, OBEX_RFCOMM_MTU);
        assert(cap_rfcomm_cnt == 1 && cap_rfcomm[0][0] == 0x90);
        g_bt.usb = true;
        obex_usb_connected();
        assert(g_bt.obex.fd == -1);
        assert(!g_bt.obex.receiving);
        assert(g_bt.obex.q_head == g_bt.obex.q_tail);
        char tmp_path[400];
        snprintf(tmp_path, sizeof tmp_path, "%s/.obex_rx.part", test_inbox_dir);
        assert(!file_exists(tmp_path));
        g_bt.usb = false;
    }

    free(src);
    free(got);
    free(pkt);
    obex_closed();
    assert(host_alloc_live == 0);
}

static void test_low_memory_fallbacks(void)
{
    const size_t limits[] = {
        sizeof(struct obex_io) + 2 * sizeof(struct obex_wslot), /* 2-slot async */
        sizeof(struct obex_io) + 1 * sizeof(struct obex_wslot), /* 1-slot sync */
        0,                                                      /* 0-slot direct */
    };
    const uint8_t want_slots[] = { 2, 1, 0 };
    const size_t total = 40000;
    uint8_t *src = malloc(total);
    uint8_t *got = malloc(total + 16);
    uint8_t *pkt = malloc(OBEX_MAX_PACKET);
    assert(src && got && pkt);
    for (size_t i = 0; i < total; i++)
        src[i] = (uint8_t)((i * 53u + 7u) & 0xffu);

    for (size_t k = 0; k < 3; k++) {
        reset_env();
        host_alloc_limit = limits[k];
        obex_open();
        assert(g_bt.obex.io_slots == want_slots[k]);
        assert((g_bt.obex.io_thread != 0) == (want_slots[k] >= 2));
        send_connect(32767);

        char fname[64];
        snprintf(fname, sizeof fname, "lowmem-%u.bin", (unsigned)want_slots[k]);
        size_t off = 3;
        off += append_ascii_name(pkt + off, fname);
        pkt[off++] = 0x49;
        put_be16(pkt + off, (uint16_t)(3 + total));
        off += 2;
        memcpy(pkt + off, src, total);
        off += total;
        pkt[0] = 0x82;
        put_be16(pkt + 1, (uint16_t)off);
        cap_rfcomm_cnt = 0;
        feed_chunked(pkt, off, OBEX_RFCOMM_MTU);
        assert(cap_rfcomm_cnt == 1 && cap_rfcomm[0][0] == 0xa0);

        char path[400];
        snprintf(path, sizeof path, "%s/%s", test_inbox_dir, fname);
        read_file_exact(path, got, total);
        assert(memcmp(src, got, total) == 0);
        obex_closed();
        assert(host_alloc_live == 0);
    }

    free(src);
    free(got);
    free(pkt);
}

static void test_sdp_and_rfcomm_integration(void)
{
    reset_env();
    use_real_rfcomm = true;

    struct l2cap_chan sdp_c = { .lcid = 0x40, .rcid = 0x40, .psm = PSM_SDP, .rmtu = 672, .state = 3 };

    /* 1. SDP ServiceSearchAttributeRequest for UUID_OBEX_OBJECT_PUSH (0x1105) */
    const uint8_t sdp_opp_req[] = {
        0x06, 0x00, 0x01, 0x00, 0x0f,   /* PDU=6, TID=1, param_len=15 */
        0x35, 0x03, 0x19, 0x11, 0x05,   /* SEQ(3), UUID16(0x1105) */
        0x01, 0x80,                     /* max attr byte count = 384 */
        0x35, 0x05, 0x0a, 0x00, 0x00, 0xff, 0xff, /* SEQ(5), range 0x0000..0xffff */
        0x00                            /* continuation = 0 */
    };
    sdp_event(&sdp_c, CHAN_DATA, sdp_opp_req, sizeof sdp_opp_req);
    assert(cap_l2cap_cnt == 1);
    assert(cap_l2cap[0][0] == 0x07); /* SDP_SEARCH_ATTR_RSP */
    /* Must contain UUID_RFCOMM + OBEX_OPP_CHANNEL (2) and UUID_OBEX (0x0008) */
    const uint8_t want_rfcomm[] = { 0x19, 0x00, 0x03, 0x08, OBEX_OPP_CHANNEL };
    const uint8_t want_obex[] = { 0x19, 0x00, 0x08 };
    bool found_rfcomm = false, found_obex = false;
    for (size_t i = 0; i + sizeof want_rfcomm <= cap_l2cap_len[0]; i++)
        if (!memcmp(cap_l2cap[0] + i, want_rfcomm, sizeof want_rfcomm))
            found_rfcomm = true;
    for (size_t i = 0; i + sizeof want_obex <= cap_l2cap_len[0]; i++)
        if (!memcmp(cap_l2cap[0] + i, want_obex, sizeof want_obex))
            found_obex = true;
    assert(found_rfcomm && found_obex);

    /* 2. SDP PublicBrowseRoot (0x1002) full scan exercises LIST_SIZE = 416 */
    cap_l2cap_cnt = 0;
    const uint8_t sdp_all_req[] = {
        0x06, 0x00, 0x02, 0x00, 0x0f,
        0x35, 0x03, 0x19, 0x10, 0x02,   /* PublicBrowseRoot */
        0x01, 0x90,                     /* max = 400 */
        0x35, 0x05, 0x0a, 0x00, 0x00, 0xff, 0xff,
        0x00
    };
    sdp_event(&sdp_c, CHAN_DATA, sdp_all_req, sizeof sdp_all_req);
    assert(cap_l2cap_cnt == 1);
    assert(cap_l2cap[0][0] == 0x07);

    /* 3. RFCOMM session opening OBEX_OPP_CHANNEL (dlci = 4) and sending CONNECT */
    struct l2cap_chan rf_c = { .lcid = 0x41, .rcid = 0x41, .psm = PSM_RFCOMM, .rmtu = 672, .state = 3 };
    rfcomm_event(&rf_c, CHAN_OPEN, NULL, 0);

    /* Remote initiator sends SABM(dlci=0) */
    uint8_t sabm0[4] = { 0x03, 0x3f, 0x01, 0 };
    sabm0[3] = fcs(sabm0, 3);
    cap_l2cap_cnt = 0;
    rfcomm_event(&rf_c, CHAN_DATA, sabm0, sizeof sabm0);
    assert(cap_l2cap_cnt == 1 && (cap_l2cap[0][1] & ~0x10) == 0x63); /* UA */

    /* Remote initiator sends MCC_PN for dlci=4 (channel 2) with CFC and N1=1021 */
    uint8_t pn[14] = {
        0x03, 0xef, (uint8_t)((10 << 1) | 1),
        0x83, (uint8_t)((8 << 1) | 1),
        4, 0xf0, 7, 0, (uint8_t)(1021 & 0xff), (uint8_t)(1021 >> 8), 0, 7,
        0
    };
    pn[13] = fcs(pn, 2);
    cap_l2cap_cnt = 0;
    rfcomm_event(&rf_c, CHAN_DATA, pn, sizeof pn);
    assert(cap_l2cap_cnt == 1);
    /* Verify PN response negotiated OBEX_RFCOMM_MTU (1011) and k=7 */
    assert(g_bt.rfcomm.obex_mtu == OBEX_RFCOMM_MTU);
    assert(get_le16(cap_l2cap[0] + 3 + 2 + 4) == OBEX_RFCOMM_MTU);
    assert(cap_l2cap[0][3 + 2 + 7] == 7);

    /* Remote initiator sends SABM(dlci=4); verify UA + MSC with 7 credits */
    uint8_t sabm4[4] = { (uint8_t)(0x03 | (4 << 2)), 0x3f, 0x01, 0 };
    sabm4[3] = fcs(sabm4, 3);
    cap_l2cap_cnt = 0;
    rfcomm_event(&rf_c, CHAN_DATA, sabm4, sizeof sabm4);
    assert(obex_active());
    assert(hfp_open_cnt == 0);
    assert(g_bt.rfcomm.obex_rx_credits == OBEX_RX_CREDITS);
    assert(cap_l2cap_cnt == 2); /* UA, MSC */

    /* Remote sends UIH(dlci=4) containing OBEX CONNECT */
    uint8_t uih[11] = {
        (uint8_t)(0x03 | (4 << 2)), 0xef, (uint8_t)((7 << 1) | 1),
        0x80, 0x00, 0x07, 0x10, 0x00, 0x04, 0x00,
        0
    };
    uih[10] = fcs(uih, 2);
    cap_l2cap_cnt = 0;
    rfcomm_event(&rf_c, CHAN_DATA, uih, sizeof uih);
    assert(cap_l2cap_cnt == 1);
    assert(g_bt.obex.connected);
    /* Verify OBEX 0xA0 CONNECT response inside returned RFCOMM UIH frame */
    const uint8_t *rf = cap_l2cap[0];
    size_t rflen = cap_l2cap_len[0];
    size_t hdr = (rf[1] & 0x10) ? 4 : 3; /* credit byte if P/F set */
    assert(rflen >= hdr + 7 + 1);
    assert((rf[0] >> 2) == 4);
    assert(rf[hdr] == 0xa0);
    assert(get_be16(rf + hdr + 5) == OBEX_MAX_PACKET);

    /* Close RFCOMM L2CAP channel */
    rfcomm_event(&rf_c, CHAN_CLOSED, NULL, 0);
    assert(!obex_active());
    assert(hfp_closed_cnt == 0);
}

static void test_rfcomm_hfp_and_obex_coexistence(void)
{
    /* Scenario A: Remote opens HFP (ch 1, dlci=2), then opens OBEX (ch 2, dlci=4)
     * on the same RFCOMM multiplexer (PipeWire/BlueZ + blueman-sendto case). */
    reset_env();
    use_real_rfcomm = true;

    struct l2cap_chan rf_c = { .lcid = 0x42, .rcid = 0x42, .psm = PSM_RFCOMM, .rmtu = 1021, .state = 3 };
    rfcomm_event(&rf_c, CHAN_OPEN, NULL, 0);

    uint8_t sabm0[4] = { 0x03, 0x3f, 0x01, 0 };
    sabm0[3] = fcs(sabm0, 3);
    rfcomm_event(&rf_c, CHAN_DATA, sabm0, sizeof sabm0);

    /* Open HFP on dlci=2 (channel 1) */
    uint8_t pn2[14] = {
        0x03, 0xef, (uint8_t)((10 << 1) | 1),
        0x83, (uint8_t)((8 << 1) | 1),
        2, 0xf0, 7, 0, 127, 0, 0, 7,
        0
    };
    pn2[13] = fcs(pn2, 2);
    cap_l2cap_cnt = 0;
    rfcomm_event(&rf_c, CHAN_DATA, pn2, sizeof pn2);
    assert(cap_l2cap_cnt == 1);

    uint8_t sabm2[4] = { (uint8_t)(0x03 | (2 << 2)), 0x3f, 0x01, 0 };
    sabm2[3] = fcs(sabm2, 3);
    rfcomm_event(&rf_c, CHAN_DATA, sabm2, sizeof sabm2);
    assert(hfp_open_cnt == 1);
    assert(!obex_active());

    /* Now remote sends PN + SABM for OBEX (ch 2, dlci=4) while HFP is open */
    uint8_t pn4[14] = {
        0x03, 0xef, (uint8_t)((10 << 1) | 1),
        0x83, (uint8_t)((8 << 1) | 1),
        4, 0xf0, 7, 0, (uint8_t)(1021 & 0xff), (uint8_t)(1021 >> 8), 0, 7,
        0
    };
    pn4[13] = fcs(pn4, 2);
    cap_l2cap_cnt = 0;
    rfcomm_event(&rf_c, CHAN_DATA, pn4, sizeof pn4);
    assert(cap_l2cap_cnt == 1);
    assert(g_bt.rfcomm.obex_mtu == OBEX_RFCOMM_MTU);
    assert(g_bt.rfcomm.mtu == 127);

    uint8_t sabm4[4] = { (uint8_t)(0x03 | (4 << 2)), 0x3f, 0x01, 0 };
    sabm4[3] = fcs(sabm4, 3);
    cap_l2cap_cnt = 0;
    rfcomm_event(&rf_c, CHAN_DATA, sabm4, sizeof sabm4);
    assert(obex_active());
    assert(hfp_open_cnt == 1);
    assert(cap_l2cap_cnt == 2); /* UA(4), MSC(4) */

    /* Traffic on both DLCs routes independently */
    uint8_t uih_obex[11] = {
        (uint8_t)(0x03 | (4 << 2)), 0xef, (uint8_t)((7 << 1) | 1),
        0x80, 0x00, 0x07, 0x10, 0x00, 0x04, 0x00,
        0
    };
    uih_obex[10] = fcs(uih_obex, 2);
    cap_l2cap_cnt = 0;
    rfcomm_event(&rf_c, CHAN_DATA, uih_obex, sizeof uih_obex);
    assert(g_bt.obex.connected);
    assert(cap_l2cap_cnt == 1 && (cap_l2cap[0][0] >> 2) == 4);

    uint8_t uih_hfp[7] = {
        (uint8_t)(0x03 | (2 << 2)), 0xef, (uint8_t)((3 << 1) | 1),
        'A', 'T', '\r',
        0
    };
    uih_hfp[6] = fcs(uih_hfp, 2);
    rfcomm_event(&rf_c, CHAN_DATA, uih_hfp, sizeof uih_hfp);
    assert(hfp_rx_cnt == 1);

    /* Close OBEX via DISC(4); HFP remains open and OBEX can reconnect */
    uint8_t disc4[4] = { (uint8_t)(0x03 | (4 << 2)), 0x53, 0x01, 0 };
    disc4[3] = fcs(disc4, 3);
    rfcomm_event(&rf_c, CHAN_DATA, disc4, sizeof disc4);
    assert(!obex_active());
    assert(hfp_closed_cnt == 0);

    rfcomm_event(&rf_c, CHAN_DATA, pn4, sizeof pn4);
    rfcomm_event(&rf_c, CHAN_DATA, sabm4, sizeof sabm4);
    assert(obex_active());

    /* Closing L2CAP tears down both OBEX and HFP cleanly */
    rfcomm_event(&rf_c, CHAN_CLOSED, NULL, 0);
    assert(!obex_active());
    assert(hfp_closed_cnt == 1);

    /* Scenario B: Rockbox initiated the RFCOMM mux (initiator=true) for remote HFP
     * on ch 2 (dlci=4, dir=0); remote opens our OBEX server ch 2 (dlci=5, dir=1). */
    reset_env();
    use_real_rfcomm = true;
    g_bt.rfcomm.l2 = &rf_c;
    g_bt.rfcomm.state = RS_OPEN;
    g_bt.rfcomm.initiator = true;
    g_bt.rfcomm.dlc = DLC_OPEN;
    g_bt.rfcomm.dlci = 4; /* remote ch 2 (dir=0) */
    g_bt.rfcomm.mtu = 127;

    uint8_t pn5[14] = {
        0x01, 0xef, (uint8_t)((10 << 1) | 1),
        0x83, (uint8_t)((8 << 1) | 1),
        5, 0xf0, 7, 0, (uint8_t)(1021 & 0xff), (uint8_t)(1021 >> 8), 0, 7,
        0
    };
    pn5[13] = fcs(pn5, 2);
    cap_l2cap_cnt = 0;
    rfcomm_event(&rf_c, CHAN_DATA, pn5, sizeof pn5);
    assert(cap_l2cap_cnt == 1);
    assert(g_bt.rfcomm.obex_dlci == 5);
    assert(g_bt.rfcomm.obex_mtu == OBEX_RFCOMM_MTU);

    uint8_t sabm5[4] = { (uint8_t)(0x01 | (5 << 2)), 0x3f, 0x01, 0 };
    sabm5[3] = fcs(sabm5, 3);
    rfcomm_event(&rf_c, CHAN_DATA, sabm5, sizeof sabm5);
    assert(obex_active());

    uint8_t uih5[11] = {
        (uint8_t)(0x01 | (5 << 2)), 0xef, (uint8_t)((7 << 1) | 1),
        0x80, 0x00, 0x07, 0x10, 0x00, 0x04, 0x00,
        0
    };
    uih5[10] = fcs(uih5, 2);
    cap_l2cap_cnt = 0;
    rfcomm_event(&rf_c, CHAN_DATA, uih5, sizeof uih5);
    assert(g_bt.obex.connected);
    assert(cap_l2cap_cnt == 1 && (cap_l2cap[0][0] >> 2) == 5);

    rfcomm_event(&rf_c, CHAN_CLOSED, NULL, 0);
    assert(!obex_active());
    assert(hfp_closed_cnt == 1);
}

int main(void)
{
    snprintf(test_root, sizeof test_root, "/tmp/bt-obex-test-XXXXXX");
    assert(mkdtemp(test_root) != NULL);
    snprintf(test_music_dir, sizeof test_music_dir, "%s/Music", test_root);
    snprintf(test_inbox_dir, sizeof test_inbox_dir, "%s/Music/Bluetooth", test_root);

    test_full_multipacket_put();
    test_sanitization_and_dedup();
    test_abort_usb_oversized_and_unknown();
    test_large_streaming_and_1byte_chunks();
    test_low_memory_fallbacks();
    test_sdp_and_rfcomm_integration();
    test_rfcomm_hfp_and_obex_coexistence();
    assert(host_alloc_live == 0);

    printf("ALL BT-OBEX TESTS PASSED\n");
    return 0;
}
