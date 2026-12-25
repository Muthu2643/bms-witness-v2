#include <stdbool.h>
#include <stdint.h>
#include <string.h>

#include "xparameters.h"
#include "xuartlite_l.h"
#include "xil_io.h"
#include "xil_printf.h"

#include "signer.h"
#include "tinyml_sw.h"

#define UART_BASE XPAR_AXI_UARTLITE_0_BASEADDR

#if defined(XPAR_AXI_BMS_WITNESS_IP_0_BASEADDR)
#define WITNESS_BASE XPAR_AXI_BMS_WITNESS_IP_0_BASEADDR
#elif defined(XPAR_AXI_BMS_WITNESS_IP_0_S_AXI_BASEADDR)
#define WITNESS_BASE XPAR_AXI_BMS_WITNESS_IP_0_S_AXI_BASEADDR
#else
#error "AXI_BMS_WITNESS_IP_0 base address macro not found in xparameters.h"
#endif

#define REG_CTRL        0x00U
#define REG_SEQ         0x04U
#define REG_VOLT_CURR   0x08U
#define REG_TEMP_CLAIM  0x0CU
#define REG_PACK_ID     0x10U
#define REG_WIT_STATUS  0x1CU
#define REG_GATE_INFO   0x20U
#define REG_HW_CYCLES   0x24U
#define REG_LAST_SEQ    0x28U
#define REG_DIGEST_0    0x2CU
#define REG_XADC_RINT   0x4CU
#define REG_FREE_CYC    0x50U

static const char *reason_str(uint32_t code)
{
    switch (code) {
        case 0U: return "OK";
        case 1U: return "SOH_MISMATCH";
        case 2U: return "REPLAY";
        case 3U: return "ROLLBACK";
        case 4U: return "PACK_SWAP";
        case 5U: return "FAULT_TRIP";
        default: return "UNKNOWN";
    }
}

static const char *parse_i32(const char *p, int32_t *out, bool *ok)
{
    int32_t sign = 1, val = 0;
    bool has_digit = false;
    if (*p == '-') { sign = -1; p++; }
    else if (*p == '+') { p++; }
    while ((*p >= '0') && (*p <= '9')) {
        val = val * 10 + (int32_t)(*p - '0');
        has_digit = true;
        p++;
    }
    if (!has_digit) { *ok = false; return p; }
    *out = val * sign;
    return p;
}

static const char *parse_u32(const char *p, uint32_t *out, bool *ok)
{
    uint32_t val = 0U;
    bool has_digit = false;
    while ((*p >= '0') && (*p <= '9')) {
        val = val * 10U + (uint32_t)(*p - '0');
        has_digit = true;
        p++;
    }
    if (!has_digit) { *ok = false; return p; }
    *out = val;
    return p;
}

typedef struct {
    uint32_t seq;
    int32_t  mV;
    int32_t  mA;
    int32_t  dC;
    uint16_t claim_soh10;
    uint16_t pack_id;
} frame_t;

static bool parse_frame(const char *line, frame_t *f)
{
    const char *p = line;
    bool ok = true;
    uint32_t seq = 0U, claim = 0U, pack = 0U;
    int32_t mV = 0, mA = 0, dC = 0;

    if ((p[0] != 'F') || (p[1] != ',')) return false;
    p += 2;
    p = parse_u32(p, &seq, &ok);   if (!ok || (*p != ',')) return false; p++;
    p = parse_i32(p, &mV, &ok);    if (!ok || (*p != ',')) return false; p++;
    p = parse_i32(p, &mA, &ok);    if (!ok || (*p != ',')) return false; p++;
    p = parse_i32(p, &dC, &ok);    if (!ok || (*p != ',')) return false; p++;
    p = parse_u32(p, &claim, &ok); if (!ok || (*p != ',')) return false; p++;
    p = parse_u32(p, &pack, &ok);  if (!ok) return false;

    f->seq         = seq;
    f->mV          = mV;
    f->mA          = mA;
    f->dC          = dC;
    f->claim_soh10 = (uint16_t)claim;
    f->pack_id     = (uint16_t)pack;
    return true;
}

static void print_hex64(const uint8_t buf[64])
{
    for (uint32_t i = 0U; i < 64U; i++) {
        xil_printf("%02x", buf[i]);
    }
}

int main(void)
{
    char line_buf[96];
    uint32_t line_idx = 0U;
    int32_t prev_mV = 4020, prev_dC = 260;

    xil_printf("\r\nBOOT,BMS_WITNESS_V2_RTL\r\n");
    if (signer_init() != 0) {
        xil_printf("ERR,SIGNER_INIT_FAIL\r\n");
        while (1) { }
    }
    xil_printf("READY,OK\r\n");

    while (1) {
        if (!XUartLite_IsReceiveEmpty(UART_BASE)) {
            uint8_t ch = XUartLite_RecvByte(UART_BASE);
            if ((ch == '\n') || (ch == '\r')) {
                if (line_idx > 0U) {
                    frame_t f;
                    line_buf[line_idx] = '\0';
                    line_idx = 0U;

                    if (parse_frame(line_buf, &f)) {
                        /* 1. Trigger pure-Verilog RTL pipeline: TinyML + Trip + Gate + SHA-256 */
                        Xil_Out32(WITNESS_BASE + REG_SEQ, f.seq);
                        Xil_Out32(WITNESS_BASE + REG_VOLT_CURR,
                                  (((uint32_t)(uint16_t)f.mA) << 16) | ((uint32_t)(uint16_t)f.mV));
                        Xil_Out32(WITNESS_BASE + REG_TEMP_CLAIM,
                                  (((uint32_t)(uint16_t)f.dC) << 16) | ((uint32_t)f.claim_soh10));
                        Xil_Out32(WITNESS_BASE + REG_PACK_ID, (uint32_t)f.pack_id);
                        Xil_Out32(WITNESS_BASE + REG_CTRL, 0x1U);

                        while ((Xil_In32(WITNESS_BASE + REG_CTRL) & 0x2U) == 0U) { }

                        uint32_t wit_stat   = Xil_In32(WITNESS_BASE + REG_WIT_STATUS);
                        uint32_t gate_info  = Xil_In32(WITNESS_BASE + REG_GATE_INFO);
                        uint32_t hw_cycles  = Xil_In32(WITNESS_BASE + REG_HW_CYCLES);
                        uint32_t xadc_rint  = Xil_In32(WITNESS_BASE + REG_XADC_RINT);

                        uint16_t ml_soh10   = (uint16_t)(wit_stat & 0xFFFFU);
                        uint16_t anom_score = (uint16_t)((wit_stat >> 16) & 0xFFFFU);
                        uint16_t eff_claim  = (uint16_t)((gate_info >> 16) & 0xFFFFU);
                        bool     hw_allow   = ((gate_info >> 1) & 0x1U) != 0U;
                        uint32_t rcode      = (gate_info >> 4) & 0x7U;
                        uint16_t r_int      = (uint16_t)((xadc_rint >> 16) & 0xFFFFU);
                        uint16_t xadc_raw   = (uint16_t)(xadc_rint & 0xFFFU);

                        /* 2. Run identical TinyML + SHA-256 in C to measure MicroBlaze SW cycles */
                        uint16_t sw_soh = 0, sw_anom = 0;
                        uint8_t  sw_dig[32];
                        uint32_t t0 = Xil_In32(WITNESS_BASE + REG_FREE_CYC);
                        tinyml_sw_infer(f.mV, f.mA, f.dC, prev_mV, prev_dC, (int32_t)r_int, &sw_soh, &sw_anom);
                        sha256_sw_record(f.seq, eff_claim, ml_soh10, anom_score, f.pack_id, sw_dig);
                        uint32_t t1 = Xil_In32(WITNESS_BASE + REG_FREE_CYC);
                        uint32_t sw_cycles = t1 - t0;
                        prev_mV = f.mV;
                        prev_dC = f.dC;

                        /* 3. Read hardware SHA-256 digest & sign ONLY if hw_allow == 1 */
                        uint8_t hw_digest[32];
                        uint8_t sig[64];
                        memset(sig, 0, sizeof(sig));
                        for (uint32_t w = 0U; w < 8U; w++) {
                            uint32_t val = Xil_In32(WITNESS_BASE + REG_DIGEST_0 + (w * 4U));
                            hw_digest[w*4 + 0] = (uint8_t)(val >> 24);
                            hw_digest[w*4 + 1] = (uint8_t)(val >> 16);
                            hw_digest[w*4 + 2] = (uint8_t)(val >> 8);
                            hw_digest[w*4 + 3] = (uint8_t)(val);
                        }

                        if (hw_allow) {
                            if (signer_sign_digest(hw_digest, sig) != 0) {
                                memset(sig, 0, sizeof(sig));
                                xil_printf("R,%lu,%u,%u,BLOCKED,SIGN_ERR,%u,%u,%lu,%lu,",
                                           (unsigned long)f.seq, (unsigned int)eff_claim,
                                           (unsigned int)ml_soh10, (unsigned int)anom_score,
                                           (unsigned int)xadc_raw, (unsigned long)hw_cycles,
                                           (unsigned long)sw_cycles);
                                print_hex64(sig);
                                xil_printf("\r\n");
                                continue;
                            }
                        }

                        xil_printf("R,%lu,%u,%u,%s,%s,%u,%u,%lu,%lu,",
                                   (unsigned long)f.seq,
                                   (unsigned int)eff_claim,
                                   (unsigned int)ml_soh10,
                                   hw_allow ? "APPROVED" : "BLOCKED",
                                   reason_str(rcode),
                                   (unsigned int)anom_score,
                                   (unsigned int)xadc_raw,
                                   (unsigned long)hw_cycles,
                                   (unsigned long)sw_cycles);
                        print_hex64(sig);
                        xil_printf("\r\n");
                    } else {
                        xil_printf("ERR,BAD_FRAME\r\n");
                    }
                }
            } else if (line_idx < (sizeof(line_buf) - 1U)) {
                line_buf[line_idx++] = (char)ch;
            } else {
                line_idx = 0U;
            }
        }
    }
    return 0;
}
