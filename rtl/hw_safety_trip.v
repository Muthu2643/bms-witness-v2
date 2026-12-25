`timescale 1ns / 1ps
// Deterministic sub-microsecond hardware safety trip (< 20 ns @ 100 MHz).
// Monitors terminal voltage, temperature, XADC live analog channel, and TinyML anomaly score.

module hw_safety_trip (
    input  wire        clk,
    input  wire        rst_n,
    input  wire        sample_valid,
    input  wire [15:0] mv_in,          // Terminal voltage (mV), unsigned 0..6000
    input  wire [15:0] dc_in,          // Temperature (deci-C, e.g. 295 = 29.5 C)
    input  wire [15:0] anom_score,     // TinyML fault score (0..255, >=128 fault)
    input  wire [11:0] xadc_temp_raw,  // Artix-7 XADC die temp 12-bit code (0xFFF max)
    output reg         trip_active,
    output reg  [3:0]  trip_flags      // [3]=ML_ANOM, [2]=OVER_TEMP, [1]=UNDER_VOLT, [0]=OVER_VOLT
);

    localparam [15:0] OV_LIMIT_MV   = 16'd4300;
    localparam [15:0] UV_LIMIT_MV   = 16'd2800;
    localparam [15:0] OT_LIMIT_DC   = 16'd450;   // 45.0 C
    localparam [15:0] ANOM_THRESH   = 16'd128;
    // XADC temperature transfer: T(C) = (code * 503.975 / 4096) - 273.15; ~85C -> code ~ 2910
    localparam [11:0] XADC_OT_CODE  = 12'd2910;

    wire f_ov   = (mv_in > OV_LIMIT_MV);
    wire f_uv   = (mv_in < UV_LIMIT_MV);
    wire f_ot   = (dc_in > OT_LIMIT_DC) || (xadc_temp_raw > XADC_OT_CODE);
    wire f_anom = (anom_score >= ANOM_THRESH);

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            trip_active <= 1'b0;
            trip_flags  <= 4'd0;
        end else if (sample_valid) begin
            trip_flags  <= {f_anom, f_ot, f_uv, f_ov};
            trip_active <= f_ov | f_uv | f_ot | f_anom;
        end
    end

endmodule
