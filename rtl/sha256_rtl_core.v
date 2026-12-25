`timescale 1ns / 1ps
// FIPS 180-4 SHA-256 64-round hardware engine with hardware-enforced gate_allow lock.
// If gate_allow == 0, digest_out is forced to 256'd0 in hardware.

module sha256_rtl_core (
    input  wire         clk,
    input  wire         rst_n,
    input  wire         start,
    input  wire         gate_allow,
    input  wire [511:0] block_in,
    output reg          busy,
    output reg          done,
    output reg  [255:0] digest_out,
    output reg  [31:0]  cycle_count
);

    localparam [31:0] H0_INIT = 32'h6a09e667;
    localparam [31:0] H1_INIT = 32'hbb67ae85;
    localparam [31:0] H2_INIT = 32'h3c6ef372;
    localparam [31:0] H3_INIT = 32'ha54ff53a;
    localparam [31:0] H4_INIT = 32'h510e527f;
    localparam [31:0] H5_INIT = 32'h9b05688c;
    localparam [31:0] H6_INIT = 32'h1f83d9ab;
    localparam [31:0] H7_INIT = 32'h5be0cd19;

    function [31:0] rotr;
        input [31:0] x;
        input integer n;
        begin
            rotr = (x >> n) | (x << (32 - n));
        end
    endfunction

    function [31:0] k_rom;
        input [5:0] idx;
        begin
            case (idx)
                6'd0:  k_rom = 32'h428a2f98; 6'd1:  k_rom = 32'h71374491;
                6'd2:  k_rom = 32'hb5c0fbcf; 6'd3:  k_rom = 32'he9b5dba5;
                6'd4:  k_rom = 32'h3956c25b; 6'd5:  k_rom = 32'h59f111f1;
                6'd6:  k_rom = 32'h923f82a4; 6'd7:  k_rom = 32'hab1c5ed5;
                6'd8:  k_rom = 32'hd807aa98; 6'd9:  k_rom = 32'h12835b01;
                6'd10: k_rom = 32'h243185be; 6'd11: k_rom = 32'h550c7dc3;
                6'd12: k_rom = 32'h72be5d74; 6'd13: k_rom = 32'h80deb1fe;
                6'd14: k_rom = 32'h9bdc06a7; 6'd15: k_rom = 32'hc19bf174;
                6'd16: k_rom = 32'he49b69c1; 6'd17: k_rom = 32'hefbe4786;
                6'd18: k_rom = 32'h0fc19dc6; 6'd19: k_rom = 32'h240ca1cc;
                6'd20: k_rom = 32'h2de92c6f; 6'd21: k_rom = 32'h4a7484aa;
                6'd22: k_rom = 32'h5cb0a9dc; 6'd23: k_rom = 32'h76f988da;
                6'd24: k_rom = 32'h983e5152; 6'd25: k_rom = 32'ha831c66d;
                6'd26: k_rom = 32'hb00327c8; 6'd27: k_rom = 32'hbf597fc7;
                6'd28: k_rom = 32'hc6e00bf3; 6'd29: k_rom = 32'hd5a79147;
                6'd30: k_rom = 32'h06ca6351; 6'd31: k_rom = 32'h14292967;
                6'd32: k_rom = 32'h27b70a85; 6'd33: k_rom = 32'h2e1b2138;
                6'd34: k_rom = 32'h4d2c6dfc; 6'd35: k_rom = 32'h53380d13;
                6'd36: k_rom = 32'h650a7354; 6'd37: k_rom = 32'h766a0abb;
                6'd38: k_rom = 32'h81c2c92e; 6'd39: k_rom = 32'h92722c85;
                6'd40: k_rom = 32'ha2bfe8a1; 6'd41: k_rom = 32'ha81a664b;
                6'd42: k_rom = 32'hc24b8b70; 6'd43: k_rom = 32'hc76c51a3;
                6'd44: k_rom = 32'hd192e819; 6'd45: k_rom = 32'hd6990624;
                6'd46: k_rom = 32'hf40e3585; 6'd47: k_rom = 32'h106aa070;
                6'd48: k_rom = 32'h19a4c116; 6'd49: k_rom = 32'h1e376c08;
                6'd50: k_rom = 32'h2748774c; 6'd51: k_rom = 32'h34b0bcb5;
                6'd52: k_rom = 32'h391c0cb3; 6'd53: k_rom = 32'h4ed8aa4a;
                6'd54: k_rom = 32'h5b9cca4f; 6'd55: k_rom = 32'h682e6ff3;
                6'd56: k_rom = 32'h748f82ee; 6'd57: k_rom = 32'h78a5636f;
                6'd58: k_rom = 32'h84c87814; 6'd59: k_rom = 32'h8cc70208;
                6'd60: k_rom = 32'h90befffa; 6'd61: k_rom = 32'ha4506ceb;
                6'd62: k_rom = 32'hbef9a3f7; 6'd63: k_rom = 32'hc67178f2;
                default: k_rom = 32'h0;
            endcase
        end
    endfunction

    localparam [1:0] ST_IDLE   = 2'd0,
                     ST_ROUNDS = 2'd1,
                     ST_FINISH = 2'd2;

    reg [1:0]  state;
    reg [5:0]  round;
    reg        allow_latched;
    reg [31:0] a, b, c, d, e, f, g, h;
    reg [31:0] w_reg [0:15];
    integer    i;

    wire [31:0] w_curr = w_reg[0];
    wire [31:0] s0     = rotr(w_reg[1], 7)  ^ rotr(w_reg[1], 18) ^ (w_reg[1] >> 3);
    wire [31:0] s1     = rotr(w_reg[14], 17) ^ rotr(w_reg[14], 19) ^ (w_reg[14] >> 10);
    wire [31:0] w_next = w_reg[0] + s0 + w_reg[9] + s1;

    wire [31:0] S1   = rotr(e, 6) ^ rotr(e, 11) ^ rotr(e, 25);
    wire [31:0] ch   = (e & f) ^ ((~e) & g);
    wire [31:0] temp1 = h + S1 + ch + k_rom(round) + w_curr;
    wire [31:0] S0   = rotr(a, 2) ^ rotr(a, 13) ^ rotr(a, 22);
    wire [31:0] maj  = (a & b) ^ (a & c) ^ (b & c);
    wire [31:0] temp2 = S0 + maj;

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            state         <= ST_IDLE;
            round         <= 6'd0;
            busy          <= 1'b0;
            done          <= 1'b0;
            allow_latched <= 1'b0;
            digest_out    <= 256'd0;
            cycle_count   <= 32'd0;
            a <= 32'd0; b <= 32'd0; c <= 32'd0; d <= 32'd0;
            e <= 32'd0; f <= 32'd0; g <= 32'd0; h <= 32'd0;
            for (i = 0; i < 16; i = i + 1) w_reg[i] <= 32'd0;
        end else begin
            done <= 1'b0;
            case (state)
                ST_IDLE: begin
                    busy <= 1'b0;
                    if (start) begin
                        allow_latched <= gate_allow;
                        a <= H0_INIT; b <= H1_INIT; c <= H2_INIT; d <= H3_INIT;
                        e <= H4_INIT; f <= H5_INIT; g <= H6_INIT; h <= H7_INIT;
                        for (i = 0; i < 16; i = i + 1) begin
                            w_reg[i] <= block_in[511 - i*32 -: 32];
                        end
                        round       <= 6'd0;
                        cycle_count <= 32'd1;
                        busy        <= 1'b1;
                        state       <= ST_ROUNDS;
                    end
                end

                ST_ROUNDS: begin
                    cycle_count <= cycle_count + 32'd1;
                    h <= g;
                    g <= f;
                    f <= e;
                    e <= d + temp1;
                    d <= c;
                    c <= b;
                    b <= a;
                    a <= temp1 + temp2;

                    for (i = 0; i < 15; i = i + 1) begin
                        w_reg[i] <= w_reg[i + 1];
                    end
                    w_reg[15] <= w_next;

                    if (round == 6'd63) begin
                        state <= ST_FINISH;
                    end else begin
                        round <= round + 6'd1;
                    end
                end

                ST_FINISH: begin
                    cycle_count <= cycle_count + 32'd1;
                    busy        <= 1'b0;
                    done        <= 1'b1;
                    state       <= ST_IDLE;
                    if (allow_latched) begin
                        digest_out <= {
                            H0_INIT + a,
                            H1_INIT + b,
                            H2_INIT + c,
                            H3_INIT + d,
                            H4_INIT + e,
                            H5_INIT + f,
                            H6_INIT + g,
                            H7_INIT + h
                        };
                    end else begin
                        // Hardware security lock: refuse digest if Witness Gate rejected frame
                        digest_out <= 256'd0;
                    end
                end

                default: state <= ST_IDLE;
            endcase
        end
    end

endmodule
