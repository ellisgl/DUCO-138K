// Behavioural stand-in for Gowin's SDPB (semi-dual-port block RAM) so the
// simulations run without the Gowin simulation library. Only what wdelay.v
// uses is modelled: 32-bit ports (word address in AD[13:5], byte enables in
// ADA[3:0]), synchronous write on CLKA, synchronous read on CLKB, bypass
// (READ_MODE 0: one output register) or pipeline (READ_MODE 1: two) read
// mode, synchronous reset of the read registers.
//
// For a check against the real primitive, compile with
// $GOWIN_HOME/IDE/simlib/gw5a/prim_sim.v instead of this file (the real
// model needs a `GSR GSR(.GSRI(1'b1));` instance in the testbench).
module SDPB #(
    parameter         READ_MODE   = 1'b0,
    parameter integer BIT_WIDTH_0 = 32,
    parameter integer BIT_WIDTH_1 = 32,
    parameter [2:0]   BLK_SEL_0   = 3'b000,
    parameter [2:0]   BLK_SEL_1   = 3'b000,
    parameter         RESET_MODE  = "SYNC"
) (
    output wire [31:0] DO,
    input  wire [31:0] DI,
    input  wire [2:0]  BLKSELA,
    input  wire [2:0]  BLKSELB,
    input  wire [13:0] ADA,
    input  wire [13:0] ADB,
    input  wire        CLKA,
    input  wire        CLKB,
    input  wire        CEA,
    input  wire        CEB,
    input  wire        OCE,
    input  wire        RESET
);
    initial if (BIT_WIDTH_0 != 32 || BIT_WIDTH_1 != 32) begin
        $display("sdpb_sim: only 32-bit ports are modelled");
        $finish;
    end

    reg [31:0] mem [0:511];
    reg [31:0] rd = 32'd0, rq = 32'd0;
    integer i;

    always @(posedge CLKA)
        if (CEA)
            for (i = 0; i < 4; i = i + 1)
                if (ADA[i]) mem[ADA[13:5]][8*i +: 8] <= DI[8*i +: 8];

    always @(posedge CLKB) begin
        if (RESET)    rd <= 32'd0;
        else if (CEB) rd <= mem[ADB[13:5]];
        if (RESET)    rq <= 32'd0;
        else if (OCE) rq <= rd;
    end

    assign DO = (READ_MODE != 0) ? rq : rd;
endmodule
