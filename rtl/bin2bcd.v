// Pipelined binary to BCD (double dabble): 34 bits -> 10 digits in 34 clocks.
module bin2bcd (
    input  wire        clk,
    input  wire [33:0] bin,
    output wire [39:0] bcd
);
    function [39:0] add3; input [39:0] x; integer i;
        for (i = 0; i < 10; i = i + 1)
            add3[4*i +: 4] = (x[4*i +: 4] >= 5) ? x[4*i +: 4] + 4'd3 : x[4*i +: 4];
    endfunction
    wire [39:0] d [0:34];
    wire [33:0] r [0:34];
    assign d[0] = 40'd0;
    assign r[0] = bin;
    genvar i;
    generate for (i = 0; i < 34; i = i + 1) begin : s
        reg [39:0] dq = 0;
        reg [33:0] rq = 0;
        wire [39:0] t = add3(d[i]);
        always @(posedge clk) begin
            dq <= {t[38:0], r[i][33]};
            rq <= {r[i][32:0], 1'b0};
        end
        assign d[i+1] = dq;
        assign r[i+1] = rq;
    end endgenerate
    assign bcd = d[34];
endmodule
