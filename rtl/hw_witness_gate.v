`timescale 1ns / 1ps
// Non-bypassable hardware Witness Gate in FPGA flip-flops & LUTs.
// Software cannot rewrite hw_last_seq backwards, unlock pack_id, or force hw_allow = 1.

module hw_witness_gate (
    input  wire        clk,
    input  wire        rst_n,
    input  wire        hw_reset_btn,   // Physical BTN0 clears locked pack/seq state
    input  wire        sw0_force_lie,  // Physical SW0 forces 95.0% spoof claim test
    input  wire        eval_start,     // 1-cycle pulse after TinyML + safety trip complete
    input  wire [31:0] seq_in,
    input  wire [15:0] pack_id_in,
    input  wire [15:0] claim_soh10,
    input  wire [15:0] ml_soh10,
    input  wire [15:0] anom_score,
    input  wire        trip_active,
    output reg         eval_done,
    output reg         hw_allow,
    output reg  [2:0]  reject_reason,  // 0=OK, 1=SOH_MISMATCH, 2=REPLAY, 3=ROLLBACK, 4=PACK_SWAP, 5=FAULT_TRIP
    output reg  [15:0] eff_claim_out,
    output reg  [31:0] hw_last_seq,
    output reg  [15:0] hw_locked_pack,
    output reg         hw_pack_locked,
    output reg  [2:0]  led0_rgb        // {B, G, R} active-high for Arty A7 RGB LED0
);

    localparam [15:0] SOH_TOLERANCE_10 = 16'd30; // +/- 3.0%

    wire [15:0] eff_claim = sw0_force_lie ? 16'd950 : claim_soh10;
    wire [15:0] diff_soh  = (eff_claim >= ml_soh10) ? (eff_claim - ml_soh10) : (ml_soh10 - eff_claim);

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            eval_done      <= 1'b0;
            hw_allow       <= 1'b0;
            reject_reason  <= 3'd0;
            eff_claim_out  <= 16'd0;
            hw_last_seq    <= 32'd0;
            hw_locked_pack <= 16'd0;
            hw_pack_locked <= 1'b0;
            led0_rgb       <= 3'b100; // Blue idle before first check
        end else if (hw_reset_btn) begin
            eval_done      <= 1'b0;
            hw_allow       <= 1'b0;
            reject_reason  <= 3'd0;
            hw_last_seq    <= 32'd0;
            hw_locked_pack <= 16'd0;
            hw_pack_locked <= 1'b0;
            led0_rgb       <= 3'b100;
        end else begin
            eval_done <= 1'b0;
            if (eval_start) begin
                eval_done     <= 1'b1;
                eff_claim_out <= eff_claim;

                if (trip_active || (anom_score >= 16'd128)) begin
                    hw_allow      <= 1'b0;
                    reject_reason <= 3'd5; // FAULT_TRIP / ANOMALY
                    led0_rgb      <= 3'b001; // Red
                end else if (hw_pack_locked && (pack_id_in != hw_locked_pack)) begin
                    hw_allow      <= 1'b0;
                    reject_reason <= 3'd4; // PACK_SWAP
                    led0_rgb      <= 3'b001; // Red
                end else if (hw_pack_locked && (seq_in == hw_last_seq)) begin
                    hw_allow      <= 1'b0;
                    reject_reason <= 3'd2; // REPLAY
                    led0_rgb      <= 3'b001; // Red
                end else if (hw_pack_locked && (seq_in < hw_last_seq)) begin
                    hw_allow      <= 1'b0;
                    reject_reason <= 3'd3; // ROLLBACK
                    led0_rgb      <= 3'b001; // Red
                end else if (diff_soh > SOH_TOLERANCE_10) begin
                    hw_allow      <= 1'b0;
                    reject_reason <= 3'd1; // SOH_MISMATCH
                    led0_rgb      <= 3'b001; // Red
                end else begin
                    hw_allow       <= 1'b1;
                    reject_reason  <= 3'd0; // OK
                    hw_last_seq    <= seq_in;
                    hw_locked_pack <= pack_id_in;
                    hw_pack_locked <= 1'b1;
                    led0_rgb       <= 3'b010; // Green
                end
            end
        end
    end

endmodule
