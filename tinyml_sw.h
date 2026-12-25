#ifndef TINYML_SW_H
#define TINYML_SW_H

#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

/**
 * Software reference implementation of the exact 6->16->8->2 Int8 TinyML MLP
 * + SHA-256 over the 12-byte canonical record, used to benchmark MicroBlaze C
 * execution cycles vs. the parallel Verilog DSP48E1 + SHA-256 RTL IP.
 */
void tinyml_sw_infer(
    int32_t mV, int32_t mA, int32_t dC,
    int32_t prev_mV, int32_t prev_dC, int32_t r_int_mohm,
    uint16_t *ml_soh10_out, uint16_t *anom_out
);

void sha256_sw_record(
    uint32_t seq, uint16_t eff_claim, uint16_t ml_soh10,
    uint16_t anom_score, uint16_t pack_id, uint8_t digest_out[32]
);

#ifdef __cplusplus
}
#endif

#endif /* TINYML_SW_H */
