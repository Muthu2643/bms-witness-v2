#ifndef WITNESS_H
#define WITNESS_H

#include <stdbool.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef struct {
    uint32_t seq;          /* Monotonic frame sequence number */
    int32_t  mV;           /* Terminal voltage in millivolts */
    int32_t  mA;           /* Pack current in milliamps (negative = discharge) */
    int32_t  dC;           /* Cell temperature in deci-Celsius (295 = 29.5 C) */
    uint16_t claim_soh10;  /* BMS claimed SoH in tenths of % (820 = 82.0%) */
    uint16_t pack_id;      /* Physical pack identifier */
    bool     force_lie_sw; /* True if hardware SW0 forces a spoofed 95.0% claim */
} witness_input_t;

typedef struct {
    bool        approve;    /* True ONLY if all physical and history checks pass */
    uint16_t    wit_soh10;  /* Independent witness SoH estimate (tenths of %) */
    uint16_t    eff_claim;  /* Effective claim evaluated (950 if force_lie_sw is on) */
    const char *reason;     /* "OK", "SOH_MISMATCH", "REPLAY", "ROLLBACK", "PACK_SWAP" */
} witness_output_t;

/** Reset witness state (called on startup or BTN0 press). */
void witness_reset(void);

/** Run independent physics + history checks on one telemetry frame. */
witness_output_t witness_process(const witness_input_t *in);

#ifdef __cplusplus
}
#endif

#endif /* WITNESS_H */
