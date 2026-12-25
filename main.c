#include <stdbool.h>
#include <stdint.h>
#include <string.h>

#include "xparameters.h"
#include "xuartlite_l.h"
#include "xgpio_l.h"
#include "xil_printf.h"

#include "witness.h"
#include "signer.h"

#define UART_BASE   XPAR_AXI_UARTLITE_0_BASEADDR
#define GPIO_IN     XPAR_AXI_GPIO_IN_BASEADDR
#define GPIO_LED    XPAR_AXI_GPIO_LED_BASEADDR

/* led0_rgb[2:0]: bit0=Red (G6), bit1=Green (F6), bit2=Blue (E1) */
#define LED_OFF     0x0U
#define LED_RED     0x1U
#define LED_GREEN   0x2U
#define LED_BLUE    0x4U

/* Simple signed decimal parser (avoids pulling sscanf/stdio bloat into BRAM). */
static const char *parse_i32(const char *p, int32_t *out, bool *ok)
{
    int32_t sign = 1;
    int32_t val = 0;
    bool has_digit = false;

    if (*p == '-') {
        sign = -1;
        p++;
    } else if (*p == '+') {
        p++;
    }

    while ((*p >= '0') && (*p <= '9')) {
        val = val * 10 + (int32_t)(*p - '0');
        has_digit = true;
        p++;
    }

    if (!has_digit) {
        *ok = false;
        return p;
    }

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

    if (!has_digit) {
        *ok = false;
        return p;
    }

    *out = val;
    return p;
}

/* Parse: F,<seq>,<mV>,<mA>,<dC>,<claim_soh10>,<pack_id> */
static bool parse_frame(const char *line, witness_input_t *in)
{
    const char *p = line;
    bool ok = true;
    uint32_t seq = 0U, claim = 0U, pack = 0U;
    int32_t mV = 0, mA = 0, dC = 0;

    if ((p[0] != 'F') || (p[1] != ',')) {
        return false;
    }
    p += 2;

    p = parse_u32(p, &seq, &ok);
    if (!ok || (*p != ',')) return false;
    p++;

    p = parse_i32(p, &mV, &ok);
    if (!ok || (*p != ',')) return false;
    p++;

    p = parse_i32(p, &mA, &ok);
    if (!ok || (*p != ',')) return false;
    p++;

    p = parse_i32(p, &dC, &ok);
    if (!ok || (*p != ',')) return false;
    p++;

    p = parse_u32(p, &claim, &ok);
    if (!ok || (*p != ',')) return false;
    p++;

    p = parse_u32(p, &pack, &ok);
    if (!ok) return false;

    in->seq         = seq;
    in->mV          = mV;
    in->mA          = mA;
    in->dC          = dC;
    in->claim_soh10 = (uint16_t)claim;
    in->pack_id     = (uint16_t)pack;
    return true;
}

static void print_hex64(const uint8_t buf[64])
{
    uint32_t i;
    for (i = 0U; i < 64U; i++) {
        xil_printf("%02x", buf[i]);
    }
}

int main(void)
{
    char line_buf[96];
    uint32_t line_idx = 0U;
    bool prev_btn0 = false;

    XGpio_WriteReg(GPIO_LED, XGPIO_DATA_OFFSET, LED_BLUE);
    xil_printf("\r\nBOOT,BMS_WITNESS_V1\r\n");

    if (signer_init() != 0) {
        xil_printf("ERR,SIGNER_INIT_FAIL\r\n");
        XGpio_WriteReg(GPIO_LED, XGPIO_DATA_OFFSET, LED_RED);
        while (1) { }
    }

    witness_reset();
    XGpio_WriteReg(GPIO_LED, XGPIO_DATA_OFFSET, LED_GREEN);
    xil_printf("READY,OK\r\n");

    while (1) {
        uint32_t in_bits = XGpio_ReadReg(GPIO_IN, XGPIO_DATA_OFFSET);
        bool sw0  = (in_bits & 0x1U) != 0U;
        bool btn0 = (in_bits & 0x2U) != 0U;

        if (btn0 && !prev_btn0) {
            witness_reset();
            XGpio_WriteReg(GPIO_LED, XGPIO_DATA_OFFSET, LED_BLUE);
            xil_printf("RESET,OK\r\n");
        }
        prev_btn0 = btn0;

        if (!XUartLite_IsReceiveEmpty(UART_BASE)) {
            uint8_t ch = XUartLite_RecvByte(UART_BASE);

            if ((ch == '\n') || (ch == '\r')) {
                if (line_idx > 0U) {
                    witness_input_t w_in;
                    line_buf[line_idx] = '\0';
                    line_idx = 0U;

                    if (parse_frame(line_buf, &w_in)) {
                        witness_output_t w_out;
                        uint8_t sig[64];

                        w_in.force_lie_sw = sw0;
                        w_out = witness_process(&w_in);

                        if (w_out.approve) {
                            if (signer_sign_record(w_in.seq,
                                                   w_out.eff_claim,
                                                   w_out.wit_soh10,
                                                   w_in.pack_id,
                                                   sig) == 0) {
                                XGpio_WriteReg(GPIO_LED, XGPIO_DATA_OFFSET, LED_GREEN);
                                xil_printf("R,%lu,%u,%u,APPROVED,%s,",
                                           (unsigned long)w_in.seq,
                                           (unsigned int)w_out.eff_claim,
                                           (unsigned int)w_out.wit_soh10,
                                           w_out.reason);
                                print_hex64(sig);
                                xil_printf("\r\n");
                            } else {
                                memset(sig, 0, sizeof(sig));
                                XGpio_WriteReg(GPIO_LED, XGPIO_DATA_OFFSET, LED_RED);
                                xil_printf("R,%lu,%u,%u,BLOCKED,SIGN_ERR,",
                                           (unsigned long)w_in.seq,
                                           (unsigned int)w_out.eff_claim,
                                           (unsigned int)w_out.wit_soh10);
                                print_hex64(sig);
                                xil_printf("\r\n");
                            }
                        } else {
                            memset(sig, 0, sizeof(sig));
                            XGpio_WriteReg(GPIO_LED, XGPIO_DATA_OFFSET, LED_RED);
                            xil_printf("R,%lu,%u,%u,BLOCKED,%s,",
                                       (unsigned long)w_in.seq,
                                       (unsigned int)w_out.eff_claim,
                                       (unsigned int)w_out.wit_soh10,
                                       w_out.reason);
                            print_hex64(sig);
                            xil_printf("\r\n");
                        }
                    } else {
                        xil_printf("ERR,BAD_FRAME\r\n");
                    }
                }
            } else if (line_idx < (sizeof(line_buf) - 1U)) {
                line_buf[line_idx++] = (char)ch;
            } else {
                line_idx = 0U; /* overflow guard */
            }
        }
    }

    return 0;
}
