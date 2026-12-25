#include "signer.h"

#include <stddef.h>
#include <string.h>
#include "uECC.h"

#ifdef __MICROBLAZE__
#include "xil_printf.h"
#define SIGNER_OUT xil_printf
#else
#include <stdio.h>
#define SIGNER_OUT printf
#endif

/* ---------------- Standalone C99 SHA-256 (No malloc) ---------------- */

typedef struct {
    uint32_t state[8];
    uint64_t bit_count;
    uint8_t  buf[64];
    size_t   buf_len;
} bms_sha256_t;

static uint32_t rotr32(uint32_t val, uint32_t bits)
{
    return (val >> bits) | (val << (32U - bits));
}

static uint32_t load_be32(const uint8_t *p)
{
    return ((uint32_t)p[0] << 24) |
           ((uint32_t)p[1] << 16) |
           ((uint32_t)p[2] << 8)  |
           ((uint32_t)p[3]);
}

static void store_be32(uint8_t *p, uint32_t v)
{
    p[0] = (uint8_t)(v >> 24);
    p[1] = (uint8_t)(v >> 16);
    p[2] = (uint8_t)(v >> 8);
    p[3] = (uint8_t)(v);
}

static void sha256_transform(bms_sha256_t *ctx, const uint8_t block[64])
{
    static const uint32_t k_tbl[64] = {
        0x428a2f98U, 0x71374491U, 0xb5c0fbcfU, 0xe9b5dba5U,
        0x3956c25bU, 0x59f111f1U, 0x923f82a4U, 0xab1c5ed5U,
        0xd807aa98U, 0x12835b01U, 0x243185beU, 0x550c7dc3U,
        0x72be5d74U, 0x80deb1feU, 0x9bdc06a7U, 0xc19bf174U,
        0xe49b69c1U, 0xefbe4786U, 0x0fc19dc6U, 0x240ca1ccU,
        0x2de92c6fU, 0x4a7484aaU, 0x5cb0a9dcU, 0x76f988daU,
        0x983e5152U, 0xa831c66dU, 0xb00327c8U, 0xbf597fc7U,
        0xc6e00bf3U, 0xd5a79147U, 0x06ca6351U, 0x14292967U,
        0x27b70a85U, 0x2e1b2138U, 0x4d2c6dfcU, 0x53380d13U,
        0x650a7354U, 0x766a0abbU, 0x81c2c92eU, 0x92722c85U,
        0xa2bfe8a1U, 0xa81a664bU, 0xc24b8b70U, 0xc76c51a3U,
        0xd192e819U, 0xd6990624U, 0xf40e3585U, 0x106aa070U,
        0x19a4c116U, 0x1e376c08U, 0x2748774cU, 0x34b0bcb5U,
        0x391c0cb3U, 0x4ed8aa4aU, 0x5b9cca4fU, 0x682e6ff3U,
        0x748f82eeU, 0x78a5636fU, 0x84c87814U, 0x8cc70208U,
        0x90befffaU, 0xa4506cebU, 0xbef9a3f7U, 0xc67178f2U
    };

    uint32_t w[64];
    uint32_t a, b, c, d, e, f, g, h;
    uint32_t i;

    for (i = 0U; i < 16U; i++) {
        w[i] = load_be32(&block[i * 4U]);
    }
    for (i = 16U; i < 64U; i++) {
        uint32_t s0 = rotr32(w[i - 15U], 7U) ^ rotr32(w[i - 15U], 18U) ^ (w[i - 15U] >> 3U);
        uint32_t s1 = rotr32(w[i - 2U], 17U) ^ rotr32(w[i - 2U], 19U)  ^ (w[i - 2U] >> 10U);
        w[i] = w[i - 16U] + s0 + w[i - 7U] + s1;
    }

    a = ctx->state[0];
    b = ctx->state[1];
    c = ctx->state[2];
    d = ctx->state[3];
    e = ctx->state[4];
    f = ctx->state[5];
    g = ctx->state[6];
    h = ctx->state[7];

    for (i = 0U; i < 64U; i++) {
        uint32_t S1  = rotr32(e, 6U) ^ rotr32(e, 11U) ^ rotr32(e, 25U);
        uint32_t ch  = (e & f) ^ ((~e) & g);
        uint32_t t1  = h + S1 + ch + k_tbl[i] + w[i];
        uint32_t S0  = rotr32(a, 2U) ^ rotr32(a, 13U) ^ rotr32(a, 22U);
        uint32_t maj = (a & b) ^ (a & c) ^ (b & c);
        uint32_t t2  = S0 + maj;

        h = g;
        g = f;
        f = e;
        e = d + t1;
        d = c;
        c = b;
        b = a;
        a = t1 + t2;
    }

    ctx->state[0] += a;
    ctx->state[1] += b;
    ctx->state[2] += c;
    ctx->state[3] += d;
    ctx->state[4] += e;
    ctx->state[5] += f;
    ctx->state[6] += g;
    ctx->state[7] += h;
}

static void sha256_begin(bms_sha256_t *ctx)
{
    ctx->state[0] = 0x6a09e667U;
    ctx->state[1] = 0xbb67ae85U;
    ctx->state[2] = 0x3c6ef372U;
    ctx->state[3] = 0xa54ff53aU;
    ctx->state[4] = 0x510e527fU;
    ctx->state[5] = 0x9b05688cU;
    ctx->state[6] = 0x1f83d9abU;
    ctx->state[7] = 0x5be0cd19U;
    ctx->bit_count = 0ULL;
    ctx->buf_len   = 0U;
}

static void sha256_feed(bms_sha256_t *ctx, const uint8_t *data, size_t len)
{
    size_t idx = 0U;
    ctx->bit_count += (uint64_t)len * 8ULL;

    while (idx < len) {
        size_t space = 64U - ctx->buf_len;
        size_t chunk = (len - idx < space) ? (len - idx) : space;
        memcpy(&ctx->buf[ctx->buf_len], &data[idx], chunk);
        ctx->buf_len += chunk;
        idx += chunk;

        if (ctx->buf_len == 64U) {
            sha256_transform(ctx, ctx->buf);
            ctx->buf_len = 0U;
        }
    }
}

static void sha256_finish(bms_sha256_t *ctx, uint8_t out[32])
{
    uint32_t i;

    ctx->buf[ctx->buf_len++] = 0x80U;
    if (ctx->buf_len > 56U) {
        while (ctx->buf_len < 64U) {
            ctx->buf[ctx->buf_len++] = 0x00U;
        }
        sha256_transform(ctx, ctx->buf);
        ctx->buf_len = 0U;
    }
    while (ctx->buf_len < 56U) {
        ctx->buf[ctx->buf_len++] = 0x00U;
    }

    store_be32(&ctx->buf[56], (uint32_t)(ctx->bit_count >> 32));
    store_be32(&ctx->buf[60], (uint32_t)(ctx->bit_count & 0xFFFFFFFFULL));
    sha256_transform(ctx, ctx->buf);

    for (i = 0U; i < 8U; i++) {
        store_be32(&out[i * 4U], ctx->state[i]);
    }
}

/* ---------------- micro-ecc Deterministic Context ---------------- */

typedef struct {
    uECC_HashContext base;
    bms_sha256_t     sha;
} uecc_sha256_ctx_t;

static void uecc_hash_init(const uECC_HashContext *base)
{
    uecc_sha256_ctx_t *ctx = (uecc_sha256_ctx_t *)base;
    sha256_begin(&ctx->sha);
}

static void uecc_hash_update(const uECC_HashContext *base,
                             const uint8_t *message,
                             unsigned message_size)
{
    uecc_sha256_ctx_t *ctx = (uecc_sha256_ctx_t *)base;
    sha256_feed(&ctx->sha, message, (size_t)message_size);
}

static void uecc_hash_finish(const uECC_HashContext *base, uint8_t *hash_result)
{
    uecc_sha256_ctx_t *ctx = (uecc_sha256_ctx_t *)base;
    sha256_finish(&ctx->sha, hash_result);
}

/*
 * Bare-metal fallback RNG for micro-ecc internal point-multiplication blinding.
 * RFC 6979 deterministic signing does not rely on this for nonce generation.
 */
static int baremetal_blinding_rng(uint8_t *dest, unsigned size)
{
    static uint32_t lfsr = 0xA55A3C91U;
    unsigned i;
    for (i = 0U; i < size; i++) {
        lfsr ^= lfsr << 13;
        lfsr ^= lfsr >> 17;
        lfsr ^= lfsr << 5;
        dest[i] = (uint8_t)(lfsr & 0xFFU);
    }
    return 1;
}

/* ---------------- Helpers & Key State ---------------- */

/* Fixed 32-byte demo P-256 private key (valid scalar in [1, n-1]). */
static const uint8_t s_demo_priv_key[32] = {
    0x4B, 0x91, 0x2E, 0x7A, 0x10, 0xC3, 0x58, 0x8F,
    0x64, 0xD2, 0x09, 0x3E, 0xB7, 0x41, 0x9A, 0x5C,
    0x22, 0x87, 0xF1, 0x0D, 0x6B, 0xA4, 0x35, 0xE8,
    0x19, 0x74, 0xC0, 0x52, 0x8A, 0x3F, 0xD6, 0x17
};

static uint8_t s_pub_key[64];
static uint8_t s_ready = 0U;

/* Minimal integer-to-ASCII helper avoids pulling printf/snprintf bloat into BRAM. */
static size_t append_u32(char *dst, size_t pos, uint32_t val)
{
    char rev[10];
    size_t n = 0U;

    if (val == 0U) {
        dst[pos++] = '0';
        return pos;
    }
    while (val > 0U) {
        rev[n++] = (char)('0' + (val % 10U));
        val /= 10U;
    }
    while (n > 0U) {
        dst[pos++] = rev[--n];
    }
    return pos;
}

int signer_init(void)
{
    uint32_t i;
    const uECC_Curve curve = uECC_secp256r1();

    uECC_set_rng(baremetal_blinding_rng);

    if (uECC_compute_public_key(s_demo_priv_key, s_pub_key, curve) == 0) {
        return -1;
    }

    s_ready = 1U;

    SIGNER_OUT("PUBKEY,");
    for (i = 0U; i < 64U; i++) {
        SIGNER_OUT("%02x", s_pub_key[i]);
    }
    SIGNER_OUT("\r\n");

    return 0;
}

int signer_sign_record(uint32_t seq,
                       uint16_t claim_soh10,
                       uint16_t wit_soh10,
                       uint16_t pack_id,
                       uint8_t sig_out[64])
{
    char canonical[48];
    size_t len = 0U;
    bms_sha256_t sha;
    uint8_t digest[32];
    uint8_t rfc6979_tmp[128];
    uecc_sha256_ctx_t hctx;

    if ((s_ready == 0U) || (sig_out == NULL)) {
        return -1;
    }

    len = append_u32(canonical, len, seq);
    canonical[len++] = ',';
    len = append_u32(canonical, len, (uint32_t)claim_soh10);
    canonical[len++] = ',';
    len = append_u32(canonical, len, (uint32_t)wit_soh10);
    canonical[len++] = ',';
    len = append_u32(canonical, len, (uint32_t)pack_id);

    sha256_begin(&sha);
    sha256_feed(&sha, (const uint8_t *)canonical, len);
    sha256_finish(&sha, digest);

    hctx.base.init_hash   = uecc_hash_init;
    hctx.base.update_hash = uecc_hash_update;
    hctx.base.finish_hash = uecc_hash_finish;
    hctx.base.block_size  = 64U;
    hctx.base.result_size = 32U;
    hctx.base.tmp         = rfc6979_tmp;

    if (uECC_sign_deterministic(s_demo_priv_key,
                                digest,
                                (unsigned)sizeof(digest),
                                &hctx.base,
                                sig_out,
                                uECC_secp256r1()) == 0) {
        return -1;
    }

    return 0;
}

int signer_sign_digest(const uint8_t digest[32], uint8_t sig_out[64])
{
    uint8_t rfc6979_tmp[128];
    uecc_sha256_ctx_t hctx;

    if ((s_ready == 0U) || (digest == NULL) || (sig_out == NULL)) {
        return -1;
    }

    hctx.base.init_hash   = uecc_hash_init;
    hctx.base.update_hash = uecc_hash_update;
    hctx.base.finish_hash = uecc_hash_finish;
    hctx.base.block_size  = 64U;
    hctx.base.result_size = 32U;
    hctx.base.tmp         = rfc6979_tmp;

    if (uECC_sign_deterministic(s_demo_priv_key,
                                digest,
                                32U,
                                &hctx.base,
                                sig_out,
                                uECC_secp256r1()) == 0) {
        return -1;
    }

    return 0;
}
