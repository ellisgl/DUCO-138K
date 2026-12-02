// q = d delayed by D clocks. Short delays are flip-flops; D >= BRAM_MIN uses
// a Gowin SDPB block RAM (D >= 3) with a fabric register after it. Device
// version B has no LUT RAM. The SDPB is instantiated because inference folds
// the fabric register into the RAM and ruins timing (see 138k-miner).
module vdelay #(
    parameter integer D = 1,
    parameter integer BRAM_MIN = 1000
) (
    input  wire        clk,
    input  wire [31:0] d,
    output wire [31:0] q
);
    generate
        if (D == 0) begin : g_wire
            assign q = d;
        end else if (D < BRAM_MIN || D < 3) begin : g_ff
            (* syn_srlstyle = "registers" *) reg [32*D-1:0] r = 0;
            if (D == 1) begin : g1
                always @(posedge clk) r <= d;
            end else begin : gn
                always @(posedge clk) r <= {r[32*(D-1)-1:0], d};
            end
            assign q = r[32*D-1 -: 32];
        end else begin : g_ram
            localparam integer PIPE = (D >= 4) ? 1 : 0;
            localparam [8:0]   DD   = D - 2 - PIPE;
            (* syn_preserve = 1 *) reg [8:0] wp = 9'd0;
            wire [8:0]  ra = wp - DD;
            wire [31:0] dout;
            reg  [31:0] rq = 0;
            always @(posedge clk) begin
                wp <= wp + 9'd1;
                rq <= dout;
            end
            assign q = rq;
            SDPB #(
                .READ_MODE(PIPE ? 1'b1 : 1'b0), .BIT_WIDTH_0(32), .BIT_WIDTH_1(32),
                .BLK_SEL_0(3'b000), .BLK_SEL_1(3'b000), .RESET_MODE("SYNC")
            ) u_ram (
                .DO(dout), .DI(d),
                .ADA({wp, 1'b0, 4'b1111}), .ADB({ra, 5'b00000}),
                .CLKA(clk), .CEA(1'b1), .CLKB(clk), .CEB(1'b1),
                .OCE(1'b1), .RESET(1'b0), .BLKSELA(3'b000), .BLKSELB(3'b000)
            );
        end
    endgenerate
endmodule

// Delayed copies of the variable word V[J] for the four later words that use
// it. Word V[t] is computed from register inputs at time t-4. V[J] is ready at
// time 9 for J = 10..12 (the digit words) and J-3 otherwise. Tap k feeds
// V[J + {3,8,14,16}].
module vtaps #(
    parameter integer J = 18,
    parameter integer BRAM_MIN = 1000
) (
    input  wire         clk,
    input  wire [31:0]  din,
    output wire [127:0] taps
);
    localparam integer P = (J <= 12) ? 9 : J - 3;
    function integer off; input integer k;
        off = (k == 0) ? 3 : (k == 1) ? 8 : (k == 2) ? 14 : 16;
    endfunction
    function integer need; input integer k;
        need = (J + off(k) >= 18) && (J + off(k) <= 75);
    endfunction
    function integer dly; input integer k;
        dly = J + off(k) - 4 - P;
    endfunction
    function integer prev; input integer k; integer i;
        begin prev = -1; for (i = 0; i < k; i = i + 1) if (need(i)) prev = i; end
    endfunction
    genvar k;
    generate
        for (k = 0; k < 4; k = k + 1) begin : g
            if (need(k)) begin : on
                localparam integer PV = prev(k);
                localparam integer D  = dly(k) - ((PV < 0) ? 0 : dly(PV));
                wire [31:0] src;
                if (PV < 0) begin : s0 assign src = din; end
                else        begin : s1 assign src = taps[32*PV +: 32]; end
                vdelay #(.D(D), .BRAM_MIN(BRAM_MIN)) u (.clk(clk), .d(src), .q(taps[32*k +: 32]));
            end else begin : off_
                assign taps[32*k +: 32] = 32'd0;
            end
        end
    endgenerate
endmodule
