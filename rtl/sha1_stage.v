// SHA-1 round R in look-ahead form; one 32-bit carry chain per register.
// State: a = a[R], b = a[R-1], c = a[R-2] (unrotated),
//   z = f + e + K + W of round R, g = e + K + W of round R+1.
// Also takes kw = K + W of round R+2.
module sha1_stage #(parameter integer R = 10) (
    input  wire        clk,
    input  wire [31:0] a, b, c, z, g, kw,
    // preserved: synthesis otherwise retimes the last rounds' a/z across the
    // adder, which puts two carry chains in one clock
    (* syn_preserve = 1 *) output reg [31:0] ao,
    (* syn_preserve = 1 *) output reg [31:0] zo,
    output reg  [31:0] bo, co, go
);
    wire [31:0] c1 = {b[1:0], b[31:2]};      // C and D of round R+1
    wire [31:0] d1 = {c[1:0], c[31:2]};
    wire [31:0] f1 = (R + 1 < 20) ? (a & c1) | (~a & d1) :
                     (R + 1 >= 40 && R + 1 < 60) ? (a & c1) | (a & d1) | (c1 & d1) :
                     a ^ c1 ^ d1;
    always @(posedge clk) begin
        ao <= {a[26:0], a[31:27]} + z;
        bo <= a;
        co <= b;
        zo <= f1 + g;
        go <= d1 + kw;
    end
endmodule
