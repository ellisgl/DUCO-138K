// Rounds 10..75 of one lane: one nonce per clock.
//
// Time 10 is the input of round 10. W[t] = V[t] ^ C[t]. C is static while
// hashing. V[t] is a fixed XOR of at most 11 digit bits of the nonce at this
// round, taken from the digit pipeline (see sha1_front). W[t] is registered once
// and goes straight into the g adder of round t-2. Bits of V[t] that no digit
// reaches are not registered at all: W there is just C.
// The digits (dg stage 0) are valid at time 8; a76 at 76, hit at 78.
module sha1_lane #(parameter integer S = 65) (
    input  wire             clk,
    input  wire [31:0]      target,        // required a76
    input  wire [31:0]      a10, a9, a8, zc, e11,
    input  wire [S*40-1:0]  dg,            // digits delayed s clocks at [40*s +: 40]
    input  wire [66*32-1:0] cw,            // C[t] at [32*(75-t) +: 32]
    output reg              hit
);
    // V[t] of a message that is all zero except bit 0 of word s
    function [31:0] resp; input integer s; input integer t;
        reg [32*76-1:0] w; reg [31:0] x; integer i;
        begin
            w = 0; w[32*s +: 32] = 32'd1;
            for (i = 16; i <= t; i = i + 1) begin
                x = w[32*(i-3) +: 32] ^ w[32*(i-8) +: 32] ^ w[32*(i-14) +: 32] ^ w[32*(i-16) +: 32];
                w[32*i +: 32] = {x[30:0], x[31]};
            end
            resp = w[32*t +: 32];
        end
    endfunction
    // The expansion commutes with rotation, so word x at index s contributes
    // the XOR of x rotated left by every set bit of resp(s, t).
    function [31:0] conv; input [31:0] a; input [31:0] x;
        reg [63:0] xx; integer j;
        begin
            xx = {x, x}; conv = 32'd0;
            for (j = 0; j < 32; j = j + 1) if (a[j]) conv = conv ^ xx[63 - j -: 32];
        end
    endfunction
    function [31:0] reach; input [31:0] a; input [31:0] m;     // bits conv can set
        reg [63:0] mm; integer j;
        begin
            mm = {m, m}; reach = 32'd0;
            for (j = 0; j < 32; j = j + 1) if (a[j]) reach = reach | mm[63 - j -: 32];
        end
    endfunction

    genvar t, i;
    wire [31:0] wf [10:75];                // W[t] = V[t] ^ C[t]
    generate
        for (t = 10; t <= 75; t = t + 1) begin : gen
            // W[10], W[11] are needed at time 9, W[t] at time t-2
            localparam integer SI = (t <= 11) ? 0 : t - 11;
            localparam [31:0] A0 = resp(10, t), A1 = resp(11, t), A2 = resp(12, t);
            localparam [31:0] LIVE = reach(A0, 32'h0F0F0F0F) | reach(A1, 32'h0F0F0F0F)
                                   | reach(A2, 32'h0F0F0000);
            wire [39:0] d = dg[40*SI +: 40];
            wire [31:0] v = conv(A0, {4'd0, d[39:36], 4'd0, d[35:32], 4'd0, d[31:28], 4'd0, d[27:24]})
                          ^ conv(A1, {4'd0, d[23:20], 4'd0, d[19:16], 4'd0, d[15:12], 4'd0, d[11:8]})
                          ^ conv(A2, {4'd0, d[7:4],   4'd0, d[3:0],   16'd0});
            wire [31:0] c = cw[32*(75-t) +: 32];
            for (i = 0; i < 32; i = i + 1) begin : b
                if (LIVE[i]) begin : dyn
                    reg q = 1'b0;
                    always @(posedge clk) q <= v[i] ^ c[i];
                    assign wf[t][i] = q;
                end else begin : cst
                    assign wf[t][i] = c[i];
                end
            end
        end
    endgenerate

    // ---- rounds 10..75
    wire [31:0] sa [10:76], sb [10:76], sc [10:76], sz [10:76], sg [10:76];
    reg  [31:0] z10 = 0, g11 = 0;
    always @(posedge clk) begin
        z10 <= zc + wf[10];
        g11 <= e11 + wf[11];
    end
    assign sa[10] = a10;
    assign sb[10] = a9;
    assign sc[10] = a8;
    assign sz[10] = z10;
    assign sg[10] = g11;
    generate
        for (t = 10; t <= 75; t = t + 1) begin : r
            wire [31:0] w2;
            if (t <= 73) begin : gw assign w2 = wf[t+2]; end
            else         begin : gz assign w2 = 32'd0;   end
            sha1_stage #(.R(t)) u (
                .clk(clk), .a(sa[t]), .b(sb[t]), .c(sc[t]), .z(sz[t]), .g(sg[t]), .w(w2),
                .ao(sa[t+1]), .bo(sb[t+1]), .co(sc[t+1]), .zo(sz[t+1]), .go(sg[t+1]));
        end
    endgenerate

    // ---- early exit: H4 = IV4 + rotl30(a76), so 4 rounds are never built
    reg [3:0] eq = 0;
    always @(posedge clk) begin
        eq[0] <= sa[76][7:0]   == target[7:0];
        eq[1] <= sa[76][15:8]  == target[15:8];
        eq[2] <= sa[76][23:16] == target[23:16];
        eq[3] <= sa[76][31:24] == target[31:24];
        hit   <= &eq;
    end
endmodule
