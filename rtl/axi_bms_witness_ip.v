`timescale 1ns / 1ps
// AXI4-Lite Slave Wrapper integrating:
//   1. tinyml_dsp_accel (DSP48E1 Int8 MLP)
//   2. hw_safety_trip   (10-20 ns fault monitor + XADC die temp)
//   3. hw_witness_gate  (Non-bypassable flip-flop seq/pack/tolerance gate)
//   4. sha256_rtl_core  (64-round hardware SHA-256 gated by hw_allow)

module axi_bms_witness_ip #(
    parameter integer C_S_AXI_DATA_WIDTH = 32,
    parameter integer C_S_AXI_ADDR_WIDTH = 7
)(
    // Board hardware I/O
    input  wire        sw0_force_lie,
    input  wire        btn0_reset,
    input  wire [11:0] xadc_temp_raw,
    output wire [2:0]  led0_rgb,
    output wire        trip_pin_out,

    // AXI4-Lite Slave Interface
    input  wire                              s_axi_aclk,
    input  wire                              s_axi_aresetn,
    input  wire [C_S_AXI_ADDR_WIDTH-1:0]     s_axi_awaddr,
    input  wire [2:0]                        s_axi_awprot,
    input  wire                              s_axi_awvalid,
    output reg                               s_axi_awready,
    input  wire [C_S_AXI_DATA_WIDTH-1:0]     s_axi_wdata,
    input  wire [(C_S_AXI_DATA_WIDTH/8)-1:0] s_axi_wstrb,
    input  wire                              s_axi_wvalid,
    output reg                               s_axi_wready,
    output reg  [1:0]                        s_axi_bresp,
    output reg                               s_axi_bvalid,
    input  wire                              s_axi_bready,
    input  wire [C_S_AXI_ADDR_WIDTH-1:0]     s_axi_araddr,
    input  wire [2:0]                        s_axi_arprot,
    input  wire                              s_axi_arvalid,
    output reg                               s_axi_arready,
    output reg  [C_S_AXI_DATA_WIDTH-1:0]     s_axi_rdata,
    output reg  [1:0]                        s_axi_rresp,
    output reg                               s_axi_rvalid,
    input  wire                              s_axi_rready
);

    // Input configuration registers written via AXI4-Lite
    reg        reg_use_raw;
    reg        start_pulse;
    reg [31:0] reg_seq;
    reg [15:0] reg_mv;
    reg signed [15:0] reg_ma;
    reg signed [15:0] reg_dc;
    reg [15:0] reg_claim;
    reg [15:0] reg_pack_id;
    reg [47:0] reg_raw_feats;

    // Pipeline orchestration wires/regs
    reg        pipe_busy;
    reg        pipe_done;
    reg [31:0] pipe_cycles;
    reg [2:0]  pipe_state;

    localparam [2:0] PS_IDLE   = 3'd0,
                     PS_ML     = 3'd1,
                     PS_TRIP   = 3'd2,
                     PS_GATE   = 3'd3,
                     PS_SHA    = 3'd4;

    wire        ml_busy, ml_done;
    wire [15:0] ml_soh10, ml_anom, ml_rint;
    wire [31:0] ml_cycles;

    reg         trip_eval_pulse;
    wire        trip_active;
    wire [3:0]  trip_flags;
    assign trip_pin_out = trip_active;

    reg         gate_eval_pulse;
    wire        gate_done;
    wire        hw_allow;
    wire [2:0]  reject_reason;
    wire [15:0] eff_claim_out;
    wire [31:0] hw_last_seq;
    wire [15:0] hw_locked_pack;
    wire        hw_pack_locked;

    reg         sha_start_pulse;
    wire        sha_busy, sha_done;
    wire [255:0] sha_digest;
    wire [31:0] sha_cycles;

    // 12-byte big-endian canonical tuple padded to 512 bits per FIPS 180-4:
    // {seq[31:0], eff_claim_out[15:0], ml_soh10[15:0], ml_anom[15:0], reg_pack_id[15:0]} = 96 bits
    wire [511:0] sha_block_padded = {
        reg_seq,
        eff_claim_out,
        ml_soh10,
        ml_anom,
        reg_pack_id,
        8'h80,
        344'd0,
        64'd96
    };

    tinyml_dsp_accel u_tinyml (
        .clk           (s_axi_aclk),
        .rst_n         (s_axi_aresetn),
        .start         (start_pulse),
        .use_raw_feats (reg_use_raw),
        .raw_feats_flat(reg_raw_feats),
        .mv_in         (reg_mv),
        .ma_in         (reg_ma),
        .dc_in         (reg_dc),
        .busy          (ml_busy),
        .done          (ml_done),
        .ml_soh10      (ml_soh10),
        .anom_score    (ml_anom),
        .r_int_mohm_out(ml_rint),
        .cycle_count   (ml_cycles)
    );

    hw_safety_trip u_trip (
        .clk          (s_axi_aclk),
        .rst_n        (s_axi_aresetn),
        .sample_valid (trip_eval_pulse),
        .mv_in        (reg_mv),
        .dc_in        (reg_dc),
        .anom_score   (ml_anom),
        .xadc_temp_raw(xadc_temp_raw),
        .trip_active  (trip_active),
        .trip_flags   (trip_flags)
    );

    hw_witness_gate u_gate (
        .clk           (s_axi_aclk),
        .rst_n         (s_axi_aresetn),
        .hw_reset_btn  (btn0_reset),
        .sw0_force_lie (sw0_force_lie),
        .eval_start    (gate_eval_pulse),
        .seq_in        (reg_seq),
        .pack_id_in    (reg_pack_id),
        .claim_soh10   (reg_claim),
        .ml_soh10      (ml_soh10),
        .anom_score    (ml_anom),
        .trip_active   (trip_active),
        .eval_done     (gate_done),
        .hw_allow      (hw_allow),
        .reject_reason (reject_reason),
        .eff_claim_out (eff_claim_out),
        .hw_last_seq   (hw_last_seq),
        .hw_locked_pack(hw_locked_pack),
        .hw_pack_locked(hw_pack_locked),
        .led0_rgb      (led0_rgb)
    );

    sha256_rtl_core u_sha256 (
        .clk        (s_axi_aclk),
        .rst_n      (s_axi_aresetn),
        .start      (sha_start_pulse),
        .gate_allow (hw_allow),
        .block_in   (sha_block_padded),
        .busy       (sha_busy),
        .done       (sha_done),
        .digest_out (sha_digest),
        .cycle_count(sha_cycles)
    );

    // End-to-end RTL pipeline FSM
    always @(posedge s_axi_aclk or negedge s_axi_aresetn) begin
        if (!s_axi_aresetn) begin
            pipe_state      <= PS_IDLE;
            pipe_busy       <= 1'b0;
            pipe_done       <= 1'b0;
            pipe_cycles     <= 32'd0;
            trip_eval_pulse <= 1'b0;
            gate_eval_pulse <= 1'b0;
            sha_start_pulse <= 1'b0;
        end else begin
            trip_eval_pulse <= 1'b0;
            gate_eval_pulse <= 1'b0;
            sha_start_pulse <= 1'b0;

            case (pipe_state)
                PS_IDLE: begin
                    if (start_pulse) begin
                        pipe_busy   <= 1'b1;
                        pipe_done   <= 1'b0;
                        pipe_cycles <= 32'd1;
                        pipe_state  <= PS_ML;
                    end
                end
                PS_ML: begin
                    pipe_cycles <= pipe_cycles + 32'd1;
                    if (ml_done) begin
                        trip_eval_pulse <= 1'b1;
                        pipe_state      <= PS_TRIP;
                    end
                end
                PS_TRIP: begin
                    pipe_cycles     <= pipe_cycles + 32'd1;
                    gate_eval_pulse <= 1'b1;
                    pipe_state      <= PS_GATE;
                end
                PS_GATE: begin
                    pipe_cycles <= pipe_cycles + 32'd1;
                    if (gate_done) begin
                        sha_start_pulse <= 1'b1;
                        pipe_state      <= PS_SHA;
                    end
                end
                PS_SHA: begin
                    pipe_cycles <= pipe_cycles + 32'd1;
                    if (sha_done) begin
                        pipe_busy  <= 1'b0;
                        pipe_done  <= 1'b1;
                        pipe_state <= PS_IDLE;
                    end
                end
                default: pipe_state <= PS_IDLE;
            endcase
        end
    end

    // AXI4-Lite Write Channel
    reg        aw_en;
    reg [C_S_AXI_ADDR_WIDTH-1:0] axi_awaddr_reg;

    always @(posedge s_axi_aclk or negedge s_axi_aresetn) begin
        if (!s_axi_aresetn) begin
            s_axi_awready  <= 1'b0;
            s_axi_wready   <= 1'b0;
            s_axi_bvalid   <= 1'b0;
            s_axi_bresp    <= 2'b00;
            aw_en          <= 1'b1;
            axi_awaddr_reg <= {C_S_AXI_ADDR_WIDTH{1'b0}};
            start_pulse    <= 1'b0;
            reg_use_raw    <= 1'b0;
            reg_seq        <= 32'd0;
            reg_mv         <= 16'd4000;
            reg_ma         <= -16'sd500;
            reg_dc         <= 16'sd260;
            reg_claim      <= 16'd1000;
            reg_pack_id    <= 16'd1;
            reg_raw_feats  <= 48'd0;
        end else begin
            start_pulse <= 1'b0;

            if (~s_axi_awready && s_axi_awvalid && s_axi_wvalid && aw_en) begin
                s_axi_awready  <= 1'b1;
                s_axi_wready   <= 1'b1;
                axi_awaddr_reg <= s_axi_awaddr;
                aw_en          <= 1'b0;
            end else begin
                s_axi_awready <= 1'b0;
                s_axi_wready  <= 1'b0;
                if (s_axi_bready && s_axi_bvalid) begin
                    aw_en <= 1'b1;
                end
            end

            if (~s_axi_bvalid && s_axi_awready && s_axi_wready) begin
                s_axi_bvalid <= 1'b1;
                s_axi_bresp  <= 2'b00;

                case (axi_awaddr_reg[6:2])
                    5'h00: begin
                        reg_use_raw <= s_axi_wdata[1];
                        if (s_axi_wdata[0] && !pipe_busy) begin
                            start_pulse <= 1'b1;
                        end
                    end
                    5'h01: reg_seq       <= s_axi_wdata;
                    5'h02: begin
                        reg_mv <= s_axi_wdata[15:0];
                        reg_ma <= $signed(s_axi_wdata[31:16]);
                    end
                    5'h03: begin
                        reg_claim <= s_axi_wdata[15:0];
                        reg_dc    <= $signed(s_axi_wdata[31:16]);
                    end
                    5'h04: reg_pack_id            <= s_axi_wdata[15:0];
                    5'h05: reg_raw_feats[31:0]    <= s_axi_wdata;
                    5'h06: reg_raw_feats[47:32]   <= s_axi_wdata[15:0];
                    default: ;
                endcase
            end else if (s_axi_bvalid && s_axi_bready) begin
                s_axi_bvalid <= 1'b0;
            end
        end
    end

    // AXI4-Lite Read Channel & Free-Running Cycle Counter
    reg [31:0] free_cycles;
    always @(posedge s_axi_aclk or negedge s_axi_aresetn) begin
        if (!s_axi_aresetn) free_cycles <= 32'd0;
        else                free_cycles <= free_cycles + 32'd1;
    end

    always @(posedge s_axi_aclk or negedge s_axi_aresetn) begin
        if (!s_axi_aresetn) begin
            s_axi_arready <= 1'b0;
            s_axi_rvalid  <= 1'b0;
            s_axi_rresp   <= 2'b00;
            s_axi_rdata   <= 32'd0;
        end else begin
            if (~s_axi_arready && s_axi_arvalid) begin
                s_axi_arready <= 1'b1;
                s_axi_rvalid  <= 1'b1;
                s_axi_rresp   <= 2'b00;

                case (s_axi_araddr[6:2])
                    5'h00: s_axi_rdata <= {27'd0, sw0_force_lie, trip_active, hw_allow, pipe_done, pipe_busy};
                    5'h01: s_axi_rdata <= reg_seq;
                    5'h02: s_axi_rdata <= {reg_ma, reg_mv};
                    5'h03: s_axi_rdata <= {reg_dc, reg_claim};
                    5'h04: s_axi_rdata <= {15'd0, hw_pack_locked, hw_locked_pack};
                    5'h07: s_axi_rdata <= {ml_anom, ml_soh10};
                    5'h08: s_axi_rdata <= {eff_claim_out, 4'd0, trip_flags, 1'b0, reject_reason, sw0_force_lie, trip_active, hw_allow, pipe_done};
                    5'h09: s_axi_rdata <= pipe_cycles;
                    5'h0A: s_axi_rdata <= hw_last_seq;
                    5'h0B: s_axi_rdata <= sha_digest[255:224];
                    5'h0C: s_axi_rdata <= sha_digest[223:192];
                    5'h0D: s_axi_rdata <= sha_digest[191:160];
                    5'h0E: s_axi_rdata <= sha_digest[159:128];
                    5'h0F: s_axi_rdata <= sha_digest[127:96];
                    5'h10: s_axi_rdata <= sha_digest[95:64];
                    5'h11: s_axi_rdata <= sha_digest[63:32];
                    5'h12: s_axi_rdata <= sha_digest[31:0];
                    5'h13: s_axi_rdata <= {ml_rint, 4'd0, xadc_temp_raw};
                    5'h14: s_axi_rdata <= free_cycles;
                    default: s_axi_rdata <= 32'hDEAD_BEEF;
                endcase
            end else begin
                s_axi_arready <= 1'b0;
                if (s_axi_rvalid && s_axi_rready) begin
                    s_axi_rvalid <= 1'b0;
                end
            end
        end
    end

endmodule
