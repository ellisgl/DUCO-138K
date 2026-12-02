// Shared by all lanes: nonce -> decimal digits -> variable schedule V[t].
//
// The schedule is linear over XOR, so W = V ^ C: V holds only the digit nibbles
// of the lane 0 nonce (base + n*N, always even for N = 2), C everything else.
// Lane 1 differs from lane 0 only in bit 0 of the last digit, so its schedule
// is the same V with different constants: V is built once (AsicBoost idea).
//
// vn[t] (at [32*(75-t) +: 32]) is the D input of the V[t] register; lanes XOR
// their own C into it. n is sampled 38 clocks before V10..V12 are valid.
module sha1_front #(
    parameter integer N = 1,
    parameter integer BRAM_MIN = 1000
) (
    input  wire             clk,
    input  wire [33:0]      n,
    input  wire [33:0]      base,
    input  wire [3:0]       len,
    output wire [66*32-1:0] vn
);
    generate if (N != 1 && N != 2) begin : g_bad
        N_MUST_BE_1_OR_2 err ();        // last-digit pairing needs N = 1 or 2
    end endgenerate
    // ---- nonce -> decimal digits, left-aligned in the message
    reg [33:0] badd = 0, m = 0, x = 0;
    reg [3:0]  len_r = 0;
    always @(posedge clk) begin
        badd  <= base;
        len_r <= len;
        m     <= n * N;
        x     <= m + badd;
    end
    wire [39:0] bcd;
    bin2bcd u_bcd (.clk(clk), .bin(x), .bcd(bcd));
    reg [39:0] dig = 0, dig2 = 0;      // dig[39:36] = first character
    always @(posedge clk) begin
        case (len_r)
            4'd1: dig <= {bcd[3:0], 36'd0};
            4'd2: dig <= {bcd[7:0], 32'd0};
            4'd3: dig <= {bcd[11:0], 28'd0};
            4'd4: dig <= {bcd[15:0], 24'd0};
            4'd5: dig <= {bcd[19:0], 20'd0};
            4'd6: dig <= {bcd[23:0], 16'd0};
            4'd7: dig <= {bcd[27:0], 12'd0};
            4'd8: dig <= {bcd[31:0], 8'd0};
            4'd9: dig <= {bcd[35:0], 4'd0};
            default: dig <= bcd;
        endcase
        dig2 <= dig;
    end


    wire [31:0]  v  [0:75];
    wire [127:0] tp [0:75];
    `define VN(t) vn[32*(75-(t)) +: 32]
    genvar t, j;
    assign `VN(10) = {4'd0, dig[39:36], 4'd0, dig[35:32], 4'd0, dig[31:28], 4'd0, dig[27:24]};
    assign `VN(11) = {4'd0, dig[23:20], 4'd0, dig[19:16], 4'd0, dig[15:12], 4'd0, dig[11:8]};
    assign `VN(12) = {4'd0, dig[7:4], 4'd0, dig[3:0], 16'd0};
    assign v[10] = {4'd0, dig2[39:36], 4'd0, dig2[35:32], 4'd0, dig2[31:28], 4'd0, dig2[27:24]};
    assign v[11] = {4'd0, dig2[23:20], 4'd0, dig2[19:16], 4'd0, dig2[15:12], 4'd0, dig2[11:8]};
    assign v[12] = {4'd0, dig2[7:4], 4'd0, dig2[3:0], 16'd0};
    generate
        for (j = 0; j <= 75; j = j + 1) begin : w
            if ((j >= 10 && j <= 12) || j >= 18) begin : live
                vtaps #(.J(j), .BRAM_MIN(BRAM_MIN)) u (.clk(clk), .din(v[j]), .taps(tp[j]));
            end else begin : zero
                assign v[j]  = 32'd0;
                assign tp[j] = 128'd0;
            end
        end
        for (t = 13; t <= 17; t = t + 1) begin : z
            assign `VN(t) = 32'd0;
        end
        for (t = 18; t <= 75; t = t + 1) begin : gen
            wire [31:0] s = tp[t-3][31:0] ^ tp[t-8][63:32] ^ tp[t-14][95:64] ^ tp[t-16][127:96];
            reg  [31:0] q = 0;
            assign `VN(t) = {s[30:0], s[31]};
            always @(posedge clk) q <= `VN(t);
            assign v[t] = q;
        end
    endgenerate
    `undef VN
endmodule
