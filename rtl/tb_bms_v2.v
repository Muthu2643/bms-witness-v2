`timescale 1ns / 1ps
// Self-checking Vivado XSim testbench verifying:
//   1. sha256_rtl_core against NIST FIPS 180-4 "abc" vector
//   2. tinyml_dsp_accel against Python Int8 golden vectors (tinyml_golden.mem)
//   3. Full axi_bms_witness_ip end-to-end: Honest, Lie, Replay, Rollback, Pack Swap, Thermal Anomaly Trip

module tb_bms_v2;

    reg clk = 1'b0;
    always #5 clk = ~clk; // 100 MHz

    reg rst_n = 1'b0;
    integer err_cnt = 0;

    // ---------------------------------------------------------
    // Unit Test 1: NIST "abc" SHA-256 verification
    // ---------------------------------------------------------
    reg          sha_start = 1'b0;
    reg          sha_allow = 1'b1;
    reg  [511:0] sha_blk   = 512'd0;
    wire         sha_busy, sha_done;
    wire [255:0] sha_dig;
    wire [31:0]  sha_cyc;

    sha256_rtl_core dut_sha (
        .clk        (clk),
        .rst_n      (rst_n),
        .start      (sha_start),
        .gate_allow (sha_allow),
        .block_in   (sha_blk),
        .busy       (sha_busy),
        .done       (sha_done),
        .digest_out (sha_dig),
        .cycle_count(sha_cyc)
    );

    // ---------------------------------------------------------
    // Unit Test 2: TinyML bit-exact verification vs Python
    // ---------------------------------------------------------
    reg         ml_start   = 1'b0;
    reg         ml_use_raw = 1'b1;
    reg  [47:0] ml_raw     = 48'd0;
    wire        ml_busy, ml_done;
    wire [15:0] ml_soh, ml_anom, ml_rint;
    wire [31:0] ml_cyc;

    tinyml_dsp_accel dut_ml (
        .clk           (clk),
        .rst_n         (rst_n),
        .start         (ml_start),
        .use_raw_feats (ml_use_raw),
        .raw_feats_flat(ml_raw),
        .mv_in         (16'd4000),
        .ma_in         (-16'sd500),
        .dc_in         (16'sd260),
        .busy          (ml_busy),
        .done          (ml_done),
        .ml_soh10      (ml_soh),
        .anom_score    (ml_anom),
        .r_int_mohm_out(ml_rint),
        .cycle_count   (ml_cyc)
    );

    // ---------------------------------------------------------
    // Unit Test 3: Full AXI4-Lite IP Integration Test
    // ---------------------------------------------------------
    reg         sw0 = 1'b0;
    reg         btn0 = 1'b0;
    reg  [11:0] xadc_t = 12'd2000;
    wire [2:0]  led0;
    wire        trip_pin;

    reg  [6:0]  awaddr = 0;
    reg         awvalid = 0;
    wire        awready;
    reg  [31:0] wdata = 0;
    reg         wvalid = 0;
    wire        wready;
    wire [1:0]  bresp;
    wire        bvalid;
    reg         bready = 1'b1;
    reg  [6:0]  araddr = 0;
    reg         arvalid = 0;
    wire        arready;
    wire [31:0] rdata;
    wire [1:0]  rresp;
    wire        rvalid;
    reg         rready = 1'b1;

    axi_bms_witness_ip dut_ip (
        .sw0_force_lie(sw0),
        .btn0_reset   (btn0),
        .xadc_temp_raw(xadc_t),
        .led0_rgb     (led0),
        .trip_pin_out (trip_pin),
        .s_axi_aclk   (clk),
        .s_axi_aresetn(rst_n),
        .s_axi_awaddr (awaddr),
        .s_axi_awprot (3'd0),
        .s_axi_awvalid(awvalid),
        .s_axi_awready(awready),
        .s_axi_wdata  (wdata),
        .s_axi_wstrb  (4'hF),
        .s_axi_wvalid (wvalid),
        .s_axi_wready (wready),
        .s_axi_bresp  (bresp),
        .s_axi_bvalid (bvalid),
        .s_axi_bready (bready),
        .s_axi_araddr (araddr),
        .s_axi_arprot (3'd0),
        .s_axi_arvalid(arvalid),
        .s_axi_arready(arready),
        .s_axi_rdata  (rdata),
        .s_axi_rresp  (rresp),
        .s_axi_rvalid (rvalid),
        .s_axi_rready (rready)
    );

    task axi_write;
        input [6:0]  addr;
        input [31:0] data;
        begin
            @(posedge clk);
            awaddr  <= addr;
            wdata   <= data;
            awvalid <= 1'b1;
            wvalid  <= 1'b1;
            @(posedge clk);
            while (!(awready && wready)) @(posedge clk);
            awvalid <= 1'b0;
            wvalid  <= 1'b0;
            while (!bvalid) @(posedge clk);
            @(posedge clk);
        end
    endtask

    task axi_read;
        input  [6:0]  addr;
        output [31:0] out_val;
        begin
            @(posedge clk);
            araddr  <= addr;
            arvalid <= 1'b1;
            @(posedge clk);
            while (!arready) @(posedge clk);
            arvalid <= 1'b0;
            while (!rvalid) @(posedge clk);
            out_val = rdata;
            @(posedge clk);
        end
    endtask

    task run_ip_frame;
        input [31:0] seq;
        input [15:0] mv;
        input signed [15:0] ma;
        input signed [15:0] dc;
        input [15:0] claim;
        input [15:0] pack;
        output [31:0] gate_info;
        output [31:0] cyc_cnt;
        output [31:0] dig0;
        reg [31:0] ctrl_rd;
        begin
            axi_write(7'h04, seq);
            axi_write(7'h08, {ma, mv});
            axi_write(7'h0C, {dc, claim});
            axi_write(7'h10, {16'd0, pack});
            axi_write(7'h00, 32'h0000_0001); // Start RTL pipeline
            ctrl_rd = 32'd0;
            while (ctrl_rd[1] == 1'b0) begin
                axi_read(7'h00, ctrl_rd);
            end
            axi_read(7'h20, gate_info);
            axi_read(7'h24, cyc_cnt);
            axi_read(7'h2C, dig0);
        end
    endtask

    // Load TinyML golden vectors: 5 rows x 8 tokens (6x8b feats + 16b soh + 16b anom)
    reg [15:0] golden_mem [0:39];
    integer g;
    reg [31:0] g_info, g_cyc, g_dig;
    localparam [255:0] NIST_ABC = 256'hba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad;

    initial begin
        $readmemh("tinyml_golden.mem", golden_mem);
        rst_n = 1'b0;
        repeat (5) @(posedge clk);
        rst_n = 1'b1;
        repeat (3) @(posedge clk);

        // --- Test 1: NIST "abc" SHA-256 ---
        sha_blk   = {24'h616263, 8'h80, 416'd0, 64'd24};
        sha_allow = 1'b1;
        @(posedge clk); sha_start <= 1'b1;
        @(posedge clk); sha_start <= 1'b0;
        while (!sha_done) @(posedge clk);
        if (sha_dig !== NIST_ABC) begin
            $display("[FAIL] SHA-256 NIST 'abc' mismatch: %h", sha_dig);
            err_cnt = err_cnt + 1;
        end else begin
            $display("[PASS] SHA-256 NIST 'abc' in %0d cycles: %h", sha_cyc, sha_dig);
        end

        // --- Test 1b: SHA-256 Hardware Gate Zeroing ---
        sha_allow = 1'b0;
        @(posedge clk); sha_start <= 1'b1;
        @(posedge clk); sha_start <= 1'b0;
        while (!sha_done) @(posedge clk);
        if (sha_dig !== 256'd0) begin
            $display("[FAIL] SHA-256 gate_allow=0 did not zero digest!");
            err_cnt = err_cnt + 1;
        end else begin
            $display("[PASS] SHA-256 gate_allow=0 forced digest to 0 in hardware.");
        end

        // --- Test 2: Bit-Exact TinyML vs Python Int8 Golden Vectors ---
        for (g = 0; g < 5; g = g + 1) begin
            ml_raw = {
                golden_mem[g*8 + 5][7:0],
                golden_mem[g*8 + 4][7:0],
                golden_mem[g*8 + 3][7:0],
                golden_mem[g*8 + 2][7:0],
                golden_mem[g*8 + 1][7:0],
                golden_mem[g*8 + 0][7:0]
            };
            @(posedge clk); ml_start <= 1'b1;
            @(posedge clk); ml_start <= 1'b0;
            while (!ml_done) @(posedge clk);
            if (ml_soh !== golden_mem[g*8 + 6] || ml_anom !== golden_mem[g*8 + 7]) begin
                $display("[FAIL] TinyML golden %0d: got soh=%0d anom=%0d, exp soh=%0d anom=%0d",
                         g, ml_soh, ml_anom, golden_mem[g*8 + 6], golden_mem[g*8 + 7]);
                err_cnt = err_cnt + 1;
            end else begin
                $display("[PASS] TinyML golden %0d in %0d cycles: soh=%0d anom=%0d",
                         g, ml_cyc, ml_soh, ml_anom);
            end
        end

        // --- Test 3: End-to-End AXI4-Lite IP Attack Suite ---
        // 3a. Honest sample (seq=1, pack=1, healthy 4026mV, -500mA, 26.0C, claim=990)
        run_ip_frame(32'd1, 16'd4026, -16'sd500, 16'sd260, 16'd990, 16'd1, g_info, g_cyc, g_dig);
        if (g_info[1] !== 1'b1 || g_dig == 32'd0) begin
            $display("[FAIL] IP Honest frame rejected! gate_info=%h dig0=%h", g_info, g_dig);
            err_cnt = err_cnt + 1;
        end else begin
            $display("[PASS] IP Honest Approved in %0d HW cycles | LED=%b | dig0=%h", g_cyc, led0, g_dig);
        end

        // 3b. Firmware Lie (seq=2, claim=950 while aged pulsed load at ~72%) -> REJECT reason=1
        // Prime load step to update R_int ~ 96 mOhm, claim 720 first? Let's test extreme claim=950 on low V=3678mV:
        // Wait: step 1 at -2000mA establishes R_int if dV matches; let's do seq=2 honest pulsed aged step?
        // Actually send 3678mV -2000mA with claim=950: dV = 4026-3678 = 348, dI=1500 -> R_int=232! Let's send realistic step:
        run_ip_frame(32'd2, 16'd3954, -16'sd2000, 16'sd268, 16'd990, 16'd1, g_info, g_cyc, g_dig); // dV=72, dI=1500 -> R_int=48
        run_ip_frame(32'd3, 16'd3954, -16'sd2000, 16'sd268, 16'd750, 16'd1, g_info, g_cyc, g_dig); // Claim 75% vs ~99% -> SOH_MISMATCH
        if (g_info[1] !== 1'b0 || g_info[6:4] !== 3'd1 || g_dig !== 32'd0) begin
            $display("[FAIL] IP Firmware Lie not blocked! gate_info=%h dig0=%h", g_info, g_dig);
            err_cnt = err_cnt + 1;
        end else begin
            $display("[PASS] IP Firmware Lie Blocked (reason=%0d, dig0=%h, LED=%b)", g_info[6:4], g_dig, led0);
        end

        // 3c. Replay Attack (seq=2 == hw_last_seq) -> REPLAY reason=2
        run_ip_frame(32'd2, 16'd3954, -16'sd2000, 16'sd268, 16'd990, 16'd1, g_info, g_cyc, g_dig);
        if (g_info[1] !== 1'b0 || g_info[6:4] !== 3'd2 || g_dig !== 32'd0) begin
            $display("[FAIL] IP Replay not blocked! gate_info=%h", g_info);
            err_cnt = err_cnt + 1;
        end else begin
            $display("[PASS] IP Replay Blocked (reason=%0d)", g_info[6:4]);
        end

        // 3d. Rollback Attack (seq=1 < hw_last_seq) -> ROLLBACK reason=3
        run_ip_frame(32'd1, 16'd3954, -16'sd2000, 16'sd268, 16'd990, 16'd1, g_info, g_cyc, g_dig);
        if (g_info[1] !== 1'b0 || g_info[6:4] !== 3'd3 || g_dig !== 32'd0) begin
            $display("[FAIL] IP Rollback not blocked! gate_info=%h", g_info);
            err_cnt = err_cnt + 1;
        end else begin
            $display("[PASS] IP Rollback Blocked (reason=%0d)", g_info[6:4]);
        end

        // 3e. Pack Swap (seq=4, pack_id=99 != 1) -> PACK_SWAP reason=4
        run_ip_frame(32'd4, 16'd3954, -16'sd2000, 16'sd268, 16'd990, 16'd99, g_info, g_cyc, g_dig);
        if (g_info[1] !== 1'b0 || g_info[6:4] !== 3'd4 || g_dig !== 32'd0) begin
            $display("[FAIL] IP Pack Swap not blocked! gate_info=%h", g_info);
            err_cnt = err_cnt + 1;
        end else begin
            $display("[PASS] IP Pack Swap Blocked (reason=%0d)", g_info[6:4]);
        end

        // 3f. Thermal Runaway / Anomaly Trip (seq=5, T=52.0C, claim=990) -> FAULT_TRIP reason=5
        run_ip_frame(32'd5, 16'd3780, -16'sd500, 16'sd520, 16'd820, 16'd1, g_info, g_cyc, g_dig);
        if (g_info[1] !== 1'b0 || g_info[6:4] !== 3'd5 || trip_pin !== 1'b1 || g_dig !== 32'd0) begin
            $display("[FAIL] IP Thermal Trip failed! gate_info=%h trip=%b", g_info, trip_pin);
            err_cnt = err_cnt + 1;
        end else begin
            $display("[PASS] IP Thermal Fault Trip Triggered (reason=%0d, trip_pin=%b, flags=%b)",
                     g_info[6:4], trip_pin, g_info[11:8]);
        end

        if (err_cnt == 0) begin
            $display("ALL RTL VERIFICATION TESTS PASSED!");
        end else begin
            $display("FAILED WITH %0d ERRORS!", err_cnt);
        end
        $finish;
    end

endmodule
