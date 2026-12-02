`timescale 1ns/1ps
// Every in-range a76 is checked against the Python model for each digit
// count, plus hit reporting, replacing a job mid-flight, and abort.
// run_core.sh sets NL (lanes) and BM (BRAM_MIN); defaults let editors lint it alone.
`ifndef NL
`define NL 2
`endif
`ifndef BM
`define BM 1000
`endif
module tb_core;
    parameter integer N = `NL, BRAM_MIN = `BM, MAXLEN = 4;
    reg clk = 0; always #5 clk = ~clk;
    reg rst = 1, load = 0, abort = 0;
    reg [319:0] lh; reg [31:0] target;
    wire found, busy, done; wire [39:0] fb; wire [N-1:0] fm;
    duco_core #(.N(N), .BRAM_MIN(BRAM_MIN), .MAXLEN(MAXLEN)) dut (
        .clk(clk), .rst(rst), .job_load(load), .abort(abort), .last_hash(lh), .target(target),
        .found(found), .found_base(fb), .found_mask(fm), .busy(busy), .done(done));
    reg [351:0] jobs [0:1];
    reg [31:0] exp [0:19999];             // [job*10000 + nonce]
    reg [39:0] win [0:1];
    integer job = 0, checked = 0, errors = 0, hits = 0, i;
    reg [9999:0] seen;
    reg [39:0] nn, lim;
    wire [31:0] a76 [0:N-1];
    reg  [31:0] a76_q [0:N-1], a76_qq [0:N-1];
    genvar g; generate for (g = 0; g < N; g = g + 1) begin : p
        assign a76[g] = dut.lane[g].u.sa[76];
        always @(posedge clk) begin a76_q[g] <= a76[g]; a76_qq[g] <= a76_q[g]; end
    end endgenerate
    always @(negedge clk) begin
        if (dut.vp[dut.LAT-1]) begin
            lim = (dut.len == 1) ? 10 : (dut.len == 2) ? 100 : (dut.len == 3) ? 1000 : 10000;
            for (i = 0; i < N; i = i + 1) begin
                nn = 40'(dut.base) + (40'(dut.n_ctr) - 40'(dut.LAT)) * 40'(N) + 40'(i);
                if (nn < lim) begin
                    checked = checked + 1; seen[nn[13:0]] = 1;
                    if (a76_qq[i] !== exp[job*10000 + 32'(nn)]) begin
                        errors = errors + 1;
                        if (errors < 8) $display("MISMATCH job %0d nonce %0d got %08x exp %08x",
                            job, nn, a76_qq[i], exp[job*10000 + 32'(nn)]);
                    end
                end
            end
        end
        // past the end of a range the digits alias; those hits are the host's to reject
        if (found) for (i = 0; i < N; i = i + 1) if (fm[i] && fb + 40'(i) < lim) begin
            hits = hits + 1;
            if (fb + 40'(i) !== win[job]) begin errors = errors + 1; $display("bad hit %0d", fb + 40'(i)); end
        end
    end
    task start(input integer j); begin
        @(negedge clk); #1 {lh, target} = jobs[j]; load = 1;
        @(negedge clk); #1 job = j; seen = 0; hits = 0; load = 0;
    end endtask
    initial begin
        $readmemh("vectors/jobs.hex", jobs); $readmemh("vectors/a76.hex", exp); $readmemh("vectors/win.hex", win);
        repeat (5) @(negedge clk); rst = 0;
        start(1); repeat (1500) @(negedge clk);       // replaced mid-flight
        start(0); wait (done); if (hits !== 1) begin errors = errors + 1; $display("job0 hits %0d", hits); end
        if (&seen !== 1'b1) begin errors = errors + 1; $display("job0 skipped nonces"); end
        hits = 0;
        start(1); wait (done); if (hits !== 1) begin errors = errors + 1; $display("job1 hits %0d", hits); end
        if (&seen !== 1'b1) begin errors = errors + 1; $display("job1 skipped nonces"); end
        start(1); repeat (400) @(negedge clk); abort = 1; @(negedge clk); abort = 0;
        repeat (3000) @(negedge clk);
        if (busy || done || hits != 0) begin errors = errors + 1; $display("abort failed"); end
        $display("N=%0d BRAM_MIN=%0d checked=%0d errors=%0d %s", N, BRAM_MIN, checked, errors,
                 (errors == 0 && checked > 20000) ? "PASS" : "FAIL");
        $finish;
    end
    initial begin #20000000 $display("TIMEOUT FAIL"); $finish; end
endmodule
