`timescale 1ns/1ps
// Checks a window of nonces starting at FIRST_N of a FIRST_LEN digit range.
module tb_long;
    parameter integer N = 2, LEN = 10; parameter [33:0] START = 0;
    reg clk = 0; always #5 clk = ~clk;
    reg rst = 1, load = 0;
    reg [319:0] lh; reg [31:0] target;
    wire found, busy, done; wire [39:0] fb; wire [N-1:0] fm;
    duco_core #(.N(N), .MAXLEN(10), .FIRST_LEN(LEN), .FIRST_N(START)) dut (.clk(clk), .rst(rst),
        .job_load(load), .abort(1'b0), .last_hash(lh), .target(target),
        .found(found), .found_base(fb), .found_mask(fm), .busy(busy), .done(done));
    reg [351:0] job [0:0]; reg [31:0] exp [0:63]; reg [39:0] win [0:0];
    integer idx = 0, errors = 0, hits = 0, i, w;
    wire [31:0] a [0:N-1]; reg [31:0] q [0:N-1], qq [0:N-1];
    genvar g; generate for (g = 0; g < N; g = g + 1) begin : p
        assign a[g] = dut.lane[g].u.sa[76];
        always @(posedge clk) begin q[g] <= a[g]; qq[g] <= q[g]; end
    end endgenerate
    always @(negedge clk) begin
        if (dut.vp[dut.LAT-1] && dut.len == LEN) for (i = 0; i < N; i = i + 1) if (idx < 64) begin
            if (qq[i] !== exp[idx]) begin errors = errors + 1; if (errors < 4) $display("idx %0d got %h want %h", idx, qq[i], exp[idx]); end
            idx = idx + 1;
        end
        if (found && dut.len == LEN) for (i = 0; i < N; i = i + 1) if (fm[i]) begin
            hits = hits + 1; if (fb + i !== win[0]) begin errors = errors + 1; $display("hit %0d want %0d", fb + i, win[0]); end
        end
    end
    initial begin
        $readmemh("long_job.hex", job); $readmemh("long_a76.hex", exp); $readmemh("long_win.hex", win);
        repeat (5) @(negedge clk); rst = 0; {lh, target} = job[0];
        @(negedge clk); load = 1; @(negedge clk); load = 0;
        repeat (900) @(negedge clk);
        $display("N=%0d LEN=%0d START=%0d checked=%0d hits=%0d errors=%0d %s", N, LEN, START, idx, hits, errors,
                 (idx == 64 && hits == 1 && errors == 0) ? "PASS" : "FAIL");
        $finish;
    end
endmodule
