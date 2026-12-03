// Rounds 10..75 of one lane: one nonce per clock.
//
// Time 10 is the input of round 10. Every vn word and this lane's constants are
// registered on arrival, which splits the long route from the shared front to a
// lane placed far from it. The front therefore runs one clock ahead: it samples
// the decimal counter at time 9 - 3; a76 is valid at 76, hit at 78 -> LAT = 72.
module sha1_lane (
    input  wire             clk,
    input  wire [31:0]      target,        // required a76
    input  wire [31:0]      a10, a9, a8, zc, gc,
    input  wire [66*32-1:0] vn,            // next V[t] at [32*(75-t) +: 32]
    input  wire [66*32-1:0] cw,            // this lane's C[t], same layout
    output reg              hit
);
    function [31:0] kt; input integer t;
        kt = (t < 20) ? 32'h5A827999 : (t < 40) ? 32'h6ED9EBA1 :
             (t < 60) ? 32'h8F1BBCDC : 32'hCA62C1D6;
    endfunction
    genvar t;
    reg  [66*32-1:0] vr = 0, cr = 0;       // local copies (cr is static while hashing)
    always @(posedge clk) begin
        vr <= vn;
        cr <= cw;
    end
    wire [31:0] wf [10:75];                // W[t] = V[t] ^ C[t]
    wire [31:0] kw [12:75];                // K + W
    generate
        for (t = 10; t <= 75; t = t + 1) begin : gen
            if (t >= 13 && t <= 17) begin : cst
                assign wf[t] = cr[32*(75-t) +: 32];
            end else begin : dyn
                reg [31:0] qf = 0;
                always @(posedge clk) qf <= vr[32*(75-t) +: 32] ^ cr[32*(75-t) +: 32];
                assign wf[t] = qf;
            end
        end
        for (t = 12; t <= 75; t = t + 1) begin : gkw
            reg [31:0] q = 0;
            always @(posedge clk) q <= wf[t] + kt(t);
            assign kw[t] = q;
        end
    endgenerate

    // ---- rounds 10..75
    wire [31:0] sa [10:76], sb [10:76], sc [10:76], sz [10:76], sg [10:76];
    reg  [31:0] z10 = 0, g11 = 0;
    always @(posedge clk) begin
        z10 <= zc + wf[10];
        g11 <= gc + wf[11];
    end
    assign sa[10] = a10;
    assign sb[10] = a9;
    assign sc[10] = a8;
    assign sz[10] = z10;
    assign sg[10] = g11;
    generate
        for (t = 10; t <= 75; t = t + 1) begin : r
            wire [31:0] k2;
            if (t <= 73) begin : gk assign k2 = kw[t+2]; end
            else         begin : gz assign k2 = 32'd0;   end
            sha1_stage #(.R(t)) u (
                .clk(clk), .a(sa[t]), .b(sb[t]), .c(sc[t]), .z(sz[t]), .g(sg[t]), .kw(k2),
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
