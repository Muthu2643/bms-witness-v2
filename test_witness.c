#include <assert.h>
#include <stdio.h>
#include <string.h>
#include "witness.h"

int main(void)
{
    witness_input_t in;
    witness_output_t out;

    witness_reset();

    /* 1. Honest baseline (cycle 1 -> 2 -> 3 with -500 mA to -2000 mA pulse) */
    in = (witness_input_t){ .seq = 1, .mV = 4026, .mA = -500,  .dC = 260, .claim_soh10 = 1000, .pack_id = 1, .force_lie_sw = false };
    out = witness_process(&in);
    assert(out.approve == true && strcmp(out.reason, "OK") == 0);

    in = (witness_input_t){ .seq = 2, .mV = 3953, .mA = -2000, .dC = 278, .claim_soh10 = 999,  .pack_id = 1, .force_lie_sw = false };
    out = witness_process(&in);
    printf("[1] Honest     -> approve=%d wit=%u reason=%s\n", out.approve, out.wit_soh10, out.reason);
    assert(out.approve == true && strcmp(out.reason, "OK") == 0);

    /* 2. Firmware Lie (claims 95.0% when aged cell is ~79.0%) */
    /* Simulate aged sample at seq=150 (R_int ~ 84 mOhm => dV = 1500mA * 84mOhm = 126 mV) */
    in = (witness_input_t){ .seq = 150, .mV = 3870, .mA = -500,  .dC = 300, .claim_soh10 = 790, .pack_id = 1, .force_lie_sw = false };
    witness_process(&in);
    in = (witness_input_t){ .seq = 151, .mV = 3744, .mA = -2000, .dC = 318, .claim_soh10 = 950, .pack_id = 1, .force_lie_sw = false };
    out = witness_process(&in);
    printf("[2] FW Lie     -> approve=%d wit=%u reason=%s\n", out.approve, out.wit_soh10, out.reason);
    assert(out.approve == false && strcmp(out.reason, "SOH_MISMATCH") == 0);

    /* 3. Replay Attack (same seq=151 resent) */
    out = witness_process(&in);
    printf("[3] Replay     -> approve=%d wit=%u reason=%s\n", out.approve, out.wit_soh10, out.reason);
    assert(out.approve == false && strcmp(out.reason, "REPLAY") == 0);

    /* 4. Rollback Attack (older seq=120) */
    in.seq = 120;
    in.claim_soh10 = 830;
    out = witness_process(&in);
    printf("[4] Rollback   -> approve=%d wit=%u reason=%s\n", out.approve, out.wit_soh10, out.reason);
    assert(out.approve == false && strcmp(out.reason, "ROLLBACK") == 0);

    /* 5. Pack Swap (pack_id changed from 1 to 2) */
    in.seq = 152;
    in.pack_id = 2;
    out = witness_process(&in);
    printf("[5] Pack Swap  -> approve=%d wit=%u reason=%s\n", out.approve, out.wit_soh10, out.reason);
    assert(out.approve == false && strcmp(out.reason, "PACK_SWAP") == 0);

    /* 6. Hardware SW0 Force Lie */
    in.pack_id = 1;
    in.seq = 153;
    in.claim_soh10 = out.wit_soh10;
    in.force_lie_sw = true;
    out = witness_process(&in);
    printf("[6] SW0 Lie    -> approve=%d wit=%u reason=%s\n", out.approve, out.wit_soh10, out.reason);
    assert(out.approve == false && strcmp(out.reason, "SOH_MISMATCH") == 0);

    printf("ALL 6 WITNESS UNIT TESTS PASSED!\n");
    return 0;
}
