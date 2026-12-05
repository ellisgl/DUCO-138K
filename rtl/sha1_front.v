// Shared by all lanes: the nonce's decimal digits, delayed along the pipeline.
//
// The schedule is linear over XOR, so W = V ^ C: V depends only on the digit
// nibbles of the nonce, C on everything else. SHA-1's expansion diffuses slowly:
// every bit of V[10..75] is the XOR of at most 11 of the 40 digit bits. So each
// lane builds V[t] straight from the digits of the nonce at that round (see
// sha1_lane), and only the digits travel: 40 bits per round, not a 16-word window.
//
// Stage s of lane g is at dg[(g*S + s)*40 +: 40]: the digits left-aligned as in
// the message ([39:36] = first character), delayed s clocks. Lane 1's nonce is
// lane 0's + 1 and lane 0's is always even, so only bit 0 of its last digit
// differs: it has its own copy of the ten bit-0 columns and shares the rest.
module sha1_front #(
    parameter integer N = 1,
    parameter integer S = 65
) (
    input  wire              clk,
    input  wire [39:0]       bcd,           // lane 0 nonce, digit 0 in [3:0]
    input  wire [3:0]        len,
    output wire [N*S*40-1:0] dg
);
    generate if (N != 1 && N != 2) begin : g_bad
        N_MUST_BE_1_OR_2 err ();        // last-digit pairing needs N = 1 or 2
    end endgenerate
    function [39:0] lalign; input [39:0] b; input [3:0] l;
        case (l)
            4'd1: lalign = {b[3:0], 36'd0};
            4'd2: lalign = {b[7:0], 32'd0};
            4'd3: lalign = {b[11:0], 28'd0};
            4'd4: lalign = {b[15:0], 24'd0};
            4'd5: lalign = {b[19:0], 20'd0};
            4'd6: lalign = {b[23:0], 16'd0};
            4'd7: lalign = {b[27:0], 12'd0};
            4'd8: lalign = {b[31:0], 8'd0};
            4'd9: lalign = {b[35:0], 4'd0};
            default: lalign = b;
        endcase
    endfunction
    // local copy: len only changes between runs, and its route to here is long
    (* syn_preserve = 1 *) reg [3:0] len_r = 4'd1;
    always @(posedge clk) len_r <= len;
    wire [39:0] la = lalign(bcd, len_r);

    reg [S*40-1:0] d0 = 0;
    always @(posedge clk) d0 <= {d0[(S-1)*40-1:0], la};
    assign dg[S*40-1:0] = d0;

    genvar s, q;
    generate if (N == 2) begin : odd
        reg  [S*10-1:0] b1 = 0;         // bit 0 of digit q (from the left) at [10*s + q]
        wire [9:0] h;
        for (q = 0; q < 10; q = q + 1) begin : hq
            assign h[q] = la[36 - 4*q] | (len_r == q + 1);
        end
        always @(posedge clk) b1 <= {b1[(S-1)*10-1:0], h};
        for (s = 0; s < S; s = s + 1) begin : st
            for (q = 0; q < 10; q = q + 1) begin : col
                assign dg[(S + s)*40 + 36 - 4*q]      = b1[10*s + q];
                assign dg[(S + s)*40 + 37 - 4*q +: 3] = d0[s*40 + 37 - 4*q +: 3];
            end
        end
    end endgenerate
endmodule
