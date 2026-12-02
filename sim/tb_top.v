`timescale 1ns/1ps
// UART end to end: job, ack, candidate; then abort and a second job.
module tb_top;
    reg clk = 0; always #10 clk = ~clk;
    reg rx = 1; wire tx; wire [1:0] leds;
    localparam integer BAUD = 5_000_000, BIT = 200;
    duco_top #(.USE_PLL(0), .BAUD(BAUD), .N(2), .MAXLEN(4)) dut (.sys_clk(clk), .key_user_n(1'b1), .uartRx(rx), .uartTx(tx), .leds_n(leds));
    reg [351:0] jobs [0:1]; reg [39:0] win [0:1];
    task tx_byte(input [7:0] b); integer i; begin
        rx = 0; #(BIT); for (i = 0; i < 8; i = i + 1) begin rx = b[i]; #(BIT); end rx = 1; #(2*BIT);
    end endtask
    task job(input integer j); integer i; begin
        tx_byte("J"); for (i = 43; i >= 0; i = i - 1) tx_byte(jobs[j][8*i +: 8]);
    end endtask
    reg [7:0] got [0:63]; integer n = 0, i; reg [7:0] c;
    always begin
        @(negedge tx); #(BIT/2); for (i = 0; i < 8; i = i + 1) begin #(BIT); c[i] = tx; end
        got[n] = c; n = n + 1; #(BIT);
    end
    integer e = 0, k; reg [31:0] nb;
    task run_job(input integer j); integer w; begin
        n = 0; job(j);
        w = 0; while (n < 9 && w < 2000000) begin #100; w = w + 1; end
        nb = {got[4], got[5], got[6], got[7]};
        if (got[0] !== "A" || got[1] !== 8'h42 || got[2] !== "N" || got[3] !== 0) begin e = e + 1; $display("bad frame"); end
        if (nb + (got[8] == 2 ? 1 : 0) !== win[j]) begin e = e + 1; $display("bad nonce %0d want %0d", nb, win[j]); end
    end endtask
    initial begin
        $readmemh("vectors/jobs.hex", jobs); $readmemh("vectors/win.hex", win);
        #20000; run_job(1);
        #2000; tx_byte("X"); #5000; run_job(0);
        for (k = 0; k < 3; k = k + 1) tx_byte("J");          // half a frame, then resync
        for (k = 0; k < 64; k = k + 1) tx_byte("X");
        #5000; run_job(1);
        $display("tb_top errors=%0d %s", e, e == 0 ? "PASS" : "FAIL"); $finish;
    end
endmodule
