#include <stdio.h>
#include <stdint.h>
#include <assert.h>
#include "tinyml_sw.h"

int main(void) {
    uint16_t soh = 0, anom = 0;
    uint8_t dig[32];

    /* 1. Match Verilog Testbench 3a: (4026mV, -500mA, 260dC, R=48) */
    tinyml_sw_infer(4026, -500, 260, 4026, 260, 48, &soh, &anom);
    printf("Healthy: soh=%u anom=%u\n", soh, anom);
    assert(soh == 999U && anom == 0U);

    /* 2. Match Verilog Testbench 2: (3678mV, -2000mA, 333dC, prev 3810/315, R=96) */
    tinyml_sw_infer(3678, -2000, 333, 3810, 315, 96, &soh, &anom);
    printf("Aged 72%%: soh=%u anom=%u\n", soh, anom);
    assert(soh == 710U && anom == 0U);

    /* 3. Thermal Spike: (3780mV, -500mA, 520dC, prev 3820/310, R=65) */
    tinyml_sw_infer(3780, -500, 520, 3820, 310, 65, &soh, &anom);
    printf("Thermal: soh=%u anom=%u\n", soh, anom);
    assert(anom == 255U);

    /* 4. Check SHA-256 matches Verilog IP digest 3a: seq=1, eff=990, ml=999, anom=0, pack=1 */
    sha256_sw_record(1U, 990U, 999U, 0U, 1U, dig);
    printf("SW Digest[0..3]: %02x%02x%02x%02x\n", dig[0], dig[1], dig[2], dig[3]);
    assert(dig[0] == 0x92U && dig[1] == 0x90U && dig[2] == 0xe7U && dig[3] == 0x1fU);

    printf("ALL C GOLDEN & BIT-EXACT RTL MATCH TESTS PASSED!\n");
    return 0;
}
