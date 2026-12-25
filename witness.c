#include "witness.h"

#include <stddef.h>

/* Fixed-point calibration matching NASA B0005 18650 (2.0 Ah, R_int 48->96 mOhm) */
#define SOH_TOLERANCE_10      30U     /* +/- 3.0% allowed difference */
#define FORCE_LIE_SOH10       950U    /* 95.0% fake claim when SW0 is ON */
#define MIN_DI_MA             200     /* Minimum current step for dV/dI check */
#define RINT_NEW_MOHM         48      /* 100.0% SoH internal resistance */
#define RINT_AGED_MOHM        96      /* 72.0% SoH internal resistance */
#define SOH_SPAN_10           280     /* 1000 - 720 = 28.0% span across R_int range */

typedef struct {
    bool     initialized;
    uint16_t locked_pack_id;
    uint32_t last_seq;
    int32_t  prev_mV;
    int32_t  prev_mA;
    bool     have_prev_sample;
    uint32_t charge_acc_mAs;  /* Accumulated |I|*dt in mA*s */
    uint16_t last_r_soh10;    /* Last impedance-derived SoH (tenths of %) */
    uint16_t last_wit_soh10;  /* Smoothed independent witness SoH */
} witness_state_t;

static witness_state_t s_ws;

static uint32_t abs_i32(int32_t v)
{
    return (v < 0) ? (uint32_t)(-v) : (uint32_t)v;
}

static uint16_t clamp_soh10(int32_t v)
{
    if (v < 500) {
        return 500U;
    }
    if (v > 1000) {
        return 1000U;
    }
    return (uint16_t)v;
}

void witness_reset(void)
{
    s_ws.initialized      = false;
    s_ws.locked_pack_id   = 0U;
    s_ws.last_seq         = 0U;
    s_ws.prev_mV          = 0;
    s_ws.prev_mA          = 0;
    s_ws.have_prev_sample = false;
    s_ws.charge_acc_mAs   = 0U;
    s_ws.last_r_soh10     = 1000U;
    s_ws.last_wit_soh10   = 1000U;
}

witness_output_t witness_process(const witness_input_t *in)
{
    witness_output_t out;
    uint16_t eff_claim;
    uint16_t cc_soh10;
    uint16_t diff_soh;

    out.approve   = false;
    out.wit_soh10 = s_ws.last_wit_soh10;
    out.eff_claim = 0U;
    out.reason    = "OK";

    if (in == NULL) {
        out.reason = "BAD_INPUT";
        return out;
    }

    eff_claim = in->force_lie_sw ? FORCE_LIE_SOH10 : in->claim_soh10;
    out.eff_claim = eff_claim;

    /* 1. First frame locks the physical pack identity and initializes history */
    if (!s_ws.initialized) {
        s_ws.initialized      = true;
        s_ws.locked_pack_id   = in->pack_id;
        s_ws.last_seq         = in->seq;
        s_ws.prev_mV          = in->mV;
        s_ws.prev_mA          = in->mA;
        s_ws.have_prev_sample = true;
        s_ws.last_r_soh10     = 1000U;
        s_ws.last_wit_soh10   = 1000U;
        out.wit_soh10         = 1000U;

        diff_soh = (eff_claim > out.wit_soh10)
                 ? (eff_claim - out.wit_soh10)
                 : (out.wit_soh10 - eff_claim);
        if (diff_soh > SOH_TOLERANCE_10) {
            out.reason = "SOH_MISMATCH";
            return out;
        }
        out.approve = true;
        return out;
    }

    /* 2. Pack-swap check */
    if (in->pack_id != s_ws.locked_pack_id) {
        out.reason = "PACK_SWAP";
        return out;
    }

    /* 3. Monotonic sequence checks (Replay vs Rollback) */
    if (in->seq == s_ws.last_seq) {
        out.reason = "REPLAY";
        return out;
    }
    if (in->seq < s_ws.last_seq) {
        out.reason = "ROLLBACK";
        return out;
    }

    /* 4. Independent Coulomb-counting throughput proxy (500 ms frame interval) */
    s_ws.charge_acc_mAs += abs_i32(in->mA) / 2U;
    /* Map throughput over 200-sample aging window cleanly in integer math */
    cc_soh10 = clamp_soh10(1000 - (int32_t)(s_ws.charge_acc_mAs / 446U));

    /* 5. Ohmic internal resistance trend check: R_int = |dV / dI| in mOhm */
    if (s_ws.have_prev_sample) {
        int32_t dI = in->mA - s_ws.prev_mA;
        uint32_t abs_dI = abs_i32(dI);
        if (abs_dI >= (uint32_t)MIN_DI_MA) {
            uint32_t abs_dV = abs_i32(in->mV - s_ws.prev_mV);
            int32_t r_mohm = (int32_t)((abs_dV * 1000U) / abs_dI);
            int32_t r_soh = 1000 - ((r_mohm - RINT_NEW_MOHM) * SOH_SPAN_10) /
                                   (RINT_AGED_MOHM - RINT_NEW_MOHM);
            s_ws.last_r_soh10 = clamp_soh10(r_soh);
        }
    }

    /* Blend impedance estimate (70%) + Coulomb throughput (30%) */
    out.wit_soh10 = (uint16_t)(((uint32_t)s_ws.last_r_soh10 * 7U +
                                (uint32_t)cc_soh10 * 3U) / 10U);
    s_ws.last_wit_soh10 = out.wit_soh10;
    s_ws.last_seq       = in->seq;
    s_ws.prev_mV        = in->mV;
    s_ws.prev_mA        = in->mA;

    /* 6. Compare BMS claim against independent witness estimate */
    diff_soh = (eff_claim > out.wit_soh10)
             ? (eff_claim - out.wit_soh10)
             : (out.wit_soh10 - eff_claim);

    if (diff_soh > SOH_TOLERANCE_10) {
        out.reason = "SOH_MISMATCH";
        return out;
    }

    out.approve = true;
    out.reason  = "OK";
    return out;
}
