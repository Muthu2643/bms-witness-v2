#include "tinyml_sw.h"
#include "tinyml_weights.h"
#include <stddef.h>

static int8_t clamp_s8(int32_t v) {
    if (v > 127)  return 127;
    if (v < -128) return -128;
    return (int8_t)v;
}

static int8_t relu_s8(int32_t acc) {
    int32_t s = acc >> 6;
    if (s <= 0)   return 0;
    if (s > 127)  return 127;
    return (int8_t)s;
}

static uint16_t clamp_u16(int32_t v, uint16_t max_val) {
    if (v <= 0) return 0;
    if (v > (int32_t)max_val) return max_val;
    return (uint16_t)v;
}

void tinyml_sw_infer(
    int32_t mV, int32_t mA, int32_t dC,
    int32_t prev_mV, int32_t prev_dC, int32_t r_int_mohm,
    uint16_t *ml_soh10_out, uint16_t *anom_out
) {
    int8_t x[6];
    int8_t h1[16];
    int8_t h2[8];
    int32_t out0 = 0, out1 = 0;

    x[0] = clamp_s8((mV - 3850) >> 3);
    x[1] = clamp_s8((mA + 1250) >> 4);
    x[2] = clamp_s8((dC - 290)  >> 1);
    x[3] = clamp_s8((mV - prev_mV) >> 3);
    x[4] = clamp_s8(dC - prev_dC);
    x[5] = clamp_s8(r_int_mohm - 72);

    for (int n = 0; n < 16; n++) {
        int32_t acc = B1_Q[n];
        for (int k = 0; k < 6; k++) {
            acc += (int32_t)x[k] * (int32_t)W1_Q[n][k];
        }
        h1[n] = relu_s8(acc);
    }

    for (int n = 0; n < 8; n++) {
        int32_t acc = B2_Q[n];
        for (int k = 0; k < 16; k++) {
            acc += (int32_t)h1[k] * (int32_t)W2_Q[n][k];
        }
        h2[n] = relu_s8(acc);
    }

    for (int n = 0; n < 2; n++) {
        int32_t acc = B3_Q[n];
        for (int k = 0; k < 8; k++) {
            acc += (int32_t)h2[k] * (int32_t)W3_Q[n][k];
        }
        if (n == 0) out0 = acc >> 6;
        else        out1 = acc >> 6;
    }

    *ml_soh10_out = clamp_u16(out0 + 860, 1000U);
    *anom_out     = clamp_u16(out1 + 64, 255U);
}

/* Standalone C99 SHA-256 matching rtl/sha256_rtl_core.v for cycle benchmarking */
#define ROTR32(x, n) (((x) >> (n)) | ((x) << (32U - (n))))

static const uint32_t K_SW[64] = {
    0x428a2f98U,0x71374491U,0xb5c0fbcfU,0xe9b5dba5U,0x3956c25bU,0x59f111f1U,0x923f82a4U,0xab1c5ed5U,
    0xd807aa98U,0x12835b01U,0x243185beU,0x550c7dc3U,0x72be5d74U,0x80deb1feU,0x9bdc06a7U,0xc19bf174U,
    0xe49b69c1U,0xefbe4786U,0x0fc19dc6U,0x240ca1ccU,0x2de92c6fU,0x4a7484aaU,0x5cb0a9dcU,0x76f988daU,
    0x983e5152U,0xa831c66dU,0xb00327c8U,0xbf597fc7U,0xc6e00bf3U,0xd5a79147U,0x06ca6351U,0x14292967U,
    0x27b70a85U,0x2e1b2138U,0x4d2c6dfcU,0x53380d13U,0x650a7354U,0x766a0abbU,0x81c2c92eU,0x92722c85U,
    0xa2bfe8a1U,0xa81a664bU,0xc24b8b70U,0xc76c51a3U,0xd192e819U,0xd6990624U,0xf40e3585U,0x106aa070U,
    0x19a4c116U,0x1e376c08U,0x2748774cU,0x34b0bcb5U,0x391c0cb3U,0x4ed8aa4aU,0x5b9cca4fU,0x682e6ff3U,
    0x748f82eeU,0x78a5636fU,0x84c87814U,0x8cc70208U,0x90befffaU,0xa4506cebU,0xbef9a3f7U,0xc67178f2U
};

void sha256_sw_record(
    uint32_t seq, uint16_t eff_claim, uint16_t ml_soh10,
    uint16_t anom_score, uint16_t pack_id, uint8_t digest_out[32]
) {
    uint32_t w[64];
    for (int i = 0; i < 16; i++) w[i] = 0U;

    w[0] = seq;
    w[1] = ((uint32_t)eff_claim << 16) | (uint32_t)ml_soh10;
    w[2] = ((uint32_t)anom_score << 16) | (uint32_t)pack_id;
    w[3] = 0x80000000U;
    w[15] = 96U;

    for (int i = 16; i < 64; i++) {
        uint32_t s0 = ROTR32(w[i-15], 7U) ^ ROTR32(w[i-15], 18U) ^ (w[i-15] >> 3);
        uint32_t s1 = ROTR32(w[i-2], 17U) ^ ROTR32(w[i-2], 19U) ^ (w[i-2] >> 10);
        w[i] = w[i-16] + s0 + w[i-7] + s1;
    }

    uint32_t a = 0x6a09e667U, b = 0xbb67ae85U, c = 0x3c6ef372U, d = 0xa54ff53aU;
    uint32_t e = 0x510e527fU, f = 0x9b05688cU, g = 0x1f83d9abU, h = 0x5be0cd19U;

    for (int i = 0; i < 64; i++) {
        uint32_t S1 = ROTR32(e, 6U) ^ ROTR32(e, 11U) ^ ROTR32(e, 25U);
        uint32_t ch = (e & f) ^ ((~e) & g);
        uint32_t t1 = h + S1 + ch + K_SW[i] + w[i];
        uint32_t S0 = ROTR32(a, 2U) ^ ROTR32(a, 13U) ^ ROTR32(a, 22U);
        uint32_t maj = (a & b) ^ (a & c) ^ (b & c);
        uint32_t t2 = S0 + maj;
        h = g; g = f; f = e; e = d + t1;
        d = c; c = b; b = a; a = t1 + t2;
    }

    uint32_t H[8] = {
        0x6a09e667U + a, 0xbb67ae85U + b, 0x3c6ef372U + c, 0xa54ff53aU + d,
        0x510e527fU + e, 0x9b05688cU + f, 0x1f83d9abU + g, 0x5be0cd19U + h
    };
    for (int i = 0; i < 8; i++) {
        digest_out[i*4 + 0] = (uint8_t)(H[i] >> 24);
        digest_out[i*4 + 1] = (uint8_t)(H[i] >> 16);
        digest_out[i*4 + 2] = (uint8_t)(H[i] >> 8);
        digest_out[i*4 + 3] = (uint8_t)(H[i]);
    }
}
