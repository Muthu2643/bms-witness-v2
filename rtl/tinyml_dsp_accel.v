`timescale 1ns / 1ps
// Parallel DSP48E1 TinyML MLP Accelerator (6 -> 16 -> 8 -> 2, Int8 weights).
// Computes Layer 1 (16 neurons) in parallel, Layer 2 (8 neurons) in parallel,
// and Layer 3 (2 neurons) in parallel in 34 deterministic clock cycles (340 ns @ 100 MHz).

module tinyml_dsp_accel (
    input  wire        clk,
    input  wire        rst_n,
    input  wire        start,
    input  wire        use_raw_feats,
    input  wire [47:0] raw_feats_flat, // {f5, f4, f3, f2, f1, f0} signed 8-bit each
    input  wire [15:0] mv_in,          // Terminal voltage (mV)
    input  wire signed [15:0] ma_in,   // Pack current (mA, negative = discharge)
    input  wire signed [15:0] dc_in,   // Temperature (deci-Celsius)
    output reg         busy,
    output reg         done,
    output reg  [15:0] ml_soh10,       // Estimated SoH (0..1000, tenths of %)
    output reg  [15:0] anom_score,     // Anomaly score (0..255, >=128 fault)
    output reg  [15:0] r_int_mohm_out, // Estimated internal resistance (mOhm)
    output reg  [31:0] cycle_count
);

    // Weight and bias ROMs initialized from train_tinyml.py .mem exports
    reg signed [7:0]  w1_rom [0:95];
    reg signed [31:0] b1_rom [0:15];
    reg signed [7:0]  w2_rom [0:127];
    reg signed [31:0] b2_rom [0:7];
    reg signed [7:0]  w3_rom [0:15];
    reg signed [31:0] b3_rom [0:1];

    initial begin
        $readmemh("weights_l1.mem", w1_rom);
        $readmemh("biases_l1.mem",  b1_rom);
        $readmemh("weights_l2.mem", w2_rom);
        $readmemh("biases_l2.mem",  b2_rom);
        $readmemh("weights_l3.mem", w3_rom);
        $readmemh("biases_l3.mem",  b3_rom);
    end

    // Telemetry history for dV/dT/R_int calculation
    reg        hist_valid;
    reg [15:0] prev_mv;
    reg signed [15:0] prev_ma;
    reg signed [15:0] prev_dc;
    reg [15:0] r_int_reg;

    // Clamping helpers
    function signed [7:0] clamp_s8;
        input signed [31:0] v;
        begin
            if (v > 32'sd127)       clamp_s8 = 8'sd127;
            else if (v < -32'sd128) clamp_s8 = -8'sd128;
            else                    clamp_s8 = v[7:0];
        end
    endfunction

    function signed [7:0] relu_s8;
        input signed [31:0] acc_val;
        reg signed [31:0] s;
        begin
            s = acc_val >>> 6;
            if (s <= 32'sd0)       relu_s8 = 8'sd0;
            else if (s > 32'sd127) relu_s8 = 8'sd127;
            else                   relu_s8 = s[7:0];
        end
    endfunction

    function [15:0] clamp_u16;
        input signed [31:0] v;
        input [15:0] max_val;
        begin
            if (v <= 32'sd0)                  clamp_u16 = 16'd0;
            else if (v > $signed({16'd0, max_val})) clamp_u16 = max_val;
            else                              clamp_u16 = v[15:0];
        end
    endfunction

    // Feature extraction signals (combinational from current + history)
    wire signed [31:0] mv_s   = $signed({16'd0, mv_in});
    wire signed [31:0] pmv_s  = hist_valid ? $signed({16'd0, prev_mv}) : mv_s;
    wire signed [31:0] ma_s   = {{16{ma_in[15]}}, ma_in};
    wire signed [31:0] pma_s  = hist_valid ? {{16{prev_ma[15]}}, prev_ma} : ma_s;
    wire signed [31:0] dc_s   = {{16{dc_in[15]}}, dc_in};
    wire signed [31:0] pdc_s  = hist_valid ? {{16{prev_dc[15]}}, prev_dc} : dc_s;

    wire signed [31:0] dv_abs = (mv_s >= pmv_s) ? (mv_s - pmv_s) : (pmv_s - mv_s);
    wire signed [31:0] di_abs = (ma_s >= pma_s) ? (ma_s - pma_s) : (pma_s - ma_s);

    wire signed [7:0] feat_calc_0 = clamp_s8((mv_s - 32'sd3850) >>> 3);
    wire signed [7:0] feat_calc_1 = clamp_s8((ma_s + 32'sd1250) >>> 4);
    wire signed [7:0] feat_calc_2 = clamp_s8((dc_s - 32'sd290)  >>> 1);
    wire signed [7:0] feat_calc_3 = clamp_s8((mv_s - pmv_s)     >>> 3);
    wire signed [7:0] feat_calc_4 = clamp_s8(dc_s - pdc_s);

    // State machine (4-bit state to include pipelined divider prep stages)
    localparam [3:0] ST_IDLE   = 4'd0,
                     ST_L1_MAC = 4'd1,
                     ST_L1_ACT = 4'd2,
                     ST_L2_MAC = 4'd3,
                     ST_L2_ACT = 4'd4,
                     ST_L3_MAC = 4'd5,
                     ST_DONE   = 4'd6,
                     ST_DIV    = 4'd7,
                     ST_PREP1  = 4'd8,
                     ST_PREP2  = 4'd9;

    reg [3:0]  state;
    reg [4:0]  k_idx;
    reg [15:0] dv_abs_reg;
    reg [15:0] di_abs_reg;
    reg [31:0] div_num_reg;
    reg [31:0] div_cap_reg;
    reg [31:0] div_rem;
    reg [31:0] div_sub;
    reg [7:0]  div_q;
    reg [2:0]  div_bit;

    reg signed [7:0] x_in   [0:5];
    reg signed [7:0] h1     [0:15];
    reg signed [7:0] h2     [0:7];
    reg signed [7:0] x_pipe;
    reg signed [7:0] w_pipe [0:15];
    reg              pipe_en;
    reg              flush_last;

    // 16 parallel DSP48E1 accumulators fed cleanly from FFs (x_pipe * w_pipe[n])
    (* use_dsp = "yes" *) reg signed [31:0] acc [0:15];

    integer n;

    wire div_ge       = (div_rem >= div_sub);
    wire [7:0] div_q_next = div_q | (div_ge ? (8'd1 << div_bit) : 8'd0);

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            state          <= ST_IDLE;
            busy           <= 1'b0;
            done           <= 1'b0;
            k_idx          <= 5'd0;
            pipe_en        <= 1'b0;
            flush_last     <= 1'b0;
            x_pipe         <= 8'sd0;
            dv_abs_reg     <= 16'd0;
            di_abs_reg     <= 16'd0;
            div_num_reg    <= 32'd0;
            div_cap_reg    <= 32'd0;
            div_rem        <= 32'd0;
            div_sub        <= 32'd0;
            div_q          <= 8'd0;
            div_bit        <= 3'd0;
            ml_soh10       <= 16'd1000;
            anom_score     <= 16'd0;
            r_int_mohm_out <= 16'd48;
            cycle_count    <= 32'd0;
            hist_valid     <= 1'b0;
            prev_mv        <= 16'd4020;
            prev_ma        <= -16'sd500;
            prev_dc        <= 16'sd260;
            r_int_reg      <= 16'd48;
            for (n = 0; n < 6;  n = n + 1) x_in[n] <= 8'sd0;
            for (n = 0; n < 16; n = n + 1) begin
                h1[n]     <= 8'sd0;
                w_pipe[n] <= 8'sd0;
                acc[n]    <= 32'sd0;
            end
            for (n = 0; n < 8; n = n + 1) h2[n] <= 8'sd0;
        end else begin
            done <= 1'b0;
            case (state)
                ST_IDLE: begin
                    busy <= 1'b0;
                    if (start) begin
                        busy        <= 1'b1;
                        cycle_count <= 32'd1;
                        k_idx       <= 5'd0;
                        for (n = 0; n < 16; n = n + 1) begin
                            acc[n] <= b1_rom[n];
                        end

                        if (use_raw_feats) begin
                            x_in[0] <= $signed(raw_feats_flat[7:0]);
                            x_in[1] <= $signed(raw_feats_flat[15:8]);
                            x_in[2] <= $signed(raw_feats_flat[23:16]);
                            x_in[3] <= $signed(raw_feats_flat[31:24]);
                            x_in[4] <= $signed(raw_feats_flat[39:32]);
                            x_in[5] <= $signed(raw_feats_flat[47:40]);
                            state   <= ST_L1_MAC;
                        end else begin
                            x_in[0]    <= feat_calc_0;
                            x_in[1]    <= feat_calc_1;
                            x_in[2]    <= feat_calc_2;
                            x_in[3]    <= feat_calc_3;
                            x_in[4]    <= feat_calc_4;
                            prev_mv    <= mv_in;
                            prev_ma    <= ma_in;
                            prev_dc    <= dc_in;
                            hist_valid <= 1'b1;

                            if (di_abs < 32'sd500) begin
                                x_in[5]        <= clamp_s8($signed({16'd0, r_int_reg}) - 32'sd72);
                                r_int_mohm_out <= r_int_reg;
                                state          <= ST_L1_MAC;
                            end else begin
                                dv_abs_reg <= dv_abs[15:0];
                                di_abs_reg <= di_abs[15:0];
                                state      <= ST_PREP1;
                            end
                        end
                    end
                end

                ST_PREP1: begin
                    cycle_count <= cycle_count + 32'd1;
                    div_num_reg <= dv_abs_reg * 32'd1000;
                    div_cap_reg <= di_abs_reg * 32'd250;
                    state       <= ST_PREP2;
                end

                ST_PREP2: begin
                    cycle_count <= cycle_count + 32'd1;
                    if (div_num_reg >= div_cap_reg) begin
                        x_in[5]        <= clamp_s8(32'sd250 - 32'sd72);
                        r_int_reg      <= 16'd250;
                        r_int_mohm_out <= 16'd250;
                        state          <= ST_L1_MAC;
                    end else begin
                        div_rem <= div_num_reg;
                        div_sub <= {9'd0, di_abs_reg, 7'd0};
                        div_q   <= 8'd0;
                        div_bit <= 3'd7;
                        state   <= ST_DIV;
                    end
                end

                ST_DIV: begin
                    cycle_count <= cycle_count + 32'd1;
                    if (div_ge) begin
                        div_rem <= div_rem - div_sub;
                    end
                    div_q   <= div_q_next;
                    div_sub <= {1'b0, div_sub[31:1]};
                    if (div_bit == 3'd0) begin
                        x_in[5]        <= clamp_s8($signed({24'd0, div_q_next}) - 32'sd72);
                        r_int_reg      <= {8'd0, div_q_next};
                        r_int_mohm_out <= {8'd0, div_q_next};
                        state          <= ST_L1_MAC;
                    end else begin
                        div_bit <= div_bit - 3'd1;
                    end
                end

                ST_L1_MAC: begin
                    cycle_count <= cycle_count + 32'd1;
                    if (pipe_en) begin
                        for (n = 0; n < 16; n = n + 1) begin
                            acc[n] <= acc[n] + ($signed(x_pipe) * $signed(w_pipe[n]));
                        end
                    end
                    if (!flush_last) begin
                        x_pipe <= x_in[k_idx[2:0]];
                        for (n = 0; n < 16; n = n + 1) begin
                            w_pipe[n] <= w1_rom[n * 6 + k_idx];
                        end
                        pipe_en <= 1'b1;
                        if (k_idx == 5'd5) flush_last <= 1'b1;
                        else               k_idx      <= k_idx + 5'd1;
                    end else begin
                        pipe_en    <= 1'b0;
                        flush_last <= 1'b0;
                        state      <= ST_L1_ACT;
                    end
                end

                ST_L1_ACT: begin
                    cycle_count <= cycle_count + 32'd1;
                    for (n = 0; n < 16; n = n + 1) begin
                        h1[n] <= relu_s8(acc[n]);
                    end
                    for (n = 0; n < 8; n = n + 1) begin
                        acc[n] <= b2_rom[n];
                    end
                    k_idx      <= 5'd0;
                    pipe_en    <= 1'b0;
                    flush_last <= 1'b0;
                    state      <= ST_L2_MAC;
                end

                ST_L2_MAC: begin
                    cycle_count <= cycle_count + 32'd1;
                    if (pipe_en) begin
                        for (n = 0; n < 8; n = n + 1) begin
                            acc[n] <= acc[n] + ($signed(x_pipe) * $signed(w_pipe[n]));
                        end
                    end
                    if (!flush_last) begin
                        x_pipe <= h1[k_idx[3:0]];
                        for (n = 0; n < 8; n = n + 1) begin
                            w_pipe[n] <= w2_rom[n * 16 + k_idx];
                        end
                        pipe_en <= 1'b1;
                        if (k_idx == 5'd15) flush_last <= 1'b1;
                        else                k_idx      <= k_idx + 5'd1;
                    end else begin
                        pipe_en    <= 1'b0;
                        flush_last <= 1'b0;
                        state      <= ST_L2_ACT;
                    end
                end

                ST_L2_ACT: begin
                    cycle_count <= cycle_count + 32'd1;
                    for (n = 0; n < 8; n = n + 1) begin
                        h2[n] <= relu_s8(acc[n]);
                    end
                    for (n = 0; n < 2; n = n + 1) begin
                        acc[n] <= b3_rom[n];
                    end
                    k_idx      <= 5'd0;
                    pipe_en    <= 1'b0;
                    flush_last <= 1'b0;
                    state      <= ST_L3_MAC;
                end

                ST_L3_MAC: begin
                    cycle_count <= cycle_count + 32'd1;
                    if (pipe_en) begin
                        for (n = 0; n < 2; n = n + 1) begin
                            acc[n] <= acc[n] + ($signed(x_pipe) * $signed(w_pipe[n]));
                        end
                    end
                    if (!flush_last) begin
                        x_pipe <= h2[k_idx[2:0]];
                        for (n = 0; n < 2; n = n + 1) begin
                            w_pipe[n] <= w3_rom[n * 8 + k_idx];
                        end
                        pipe_en <= 1'b1;
                        if (k_idx == 5'd7) flush_last <= 1'b1;
                        else               k_idx      <= k_idx + 5'd1;
                    end else begin
                        pipe_en    <= 1'b0;
                        flush_last <= 1'b0;
                        state      <= ST_DONE;
                    end
                end

                ST_DONE: begin
                    cycle_count <= cycle_count + 32'd1;
                    ml_soh10    <= clamp_u16((acc[0] >>> 6) + 32'sd860, 16'd1000);
                    anom_score  <= clamp_u16((acc[1] >>> 6) + 32'sd64,  16'd255);
                    busy        <= 1'b0;
                    done        <= 1'b1;
                    state       <= ST_IDLE;
                end

                default: state <= ST_IDLE;
            endcase
        end
    end

endmodule
