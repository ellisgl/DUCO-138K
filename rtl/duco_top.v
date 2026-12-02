// Tang Console 138K top: DUCO-S1 core behind a UART.
//
// Host -> FPGA:  'J' + last_hash[40 ASCII] + target[4, big-endian a76]
//                'X' abort (ignored when idle; 64 of them resynchronise)
// FPGA -> host:  'A' + {MAXLEN[3:0], N[3:0]}   job accepted
//                'N' + nonce[5, BE] + mask    candidates nonce+i for each mask bit i
//                'D'                          all nonces below 10^MAXLEN tried
module duco_top #(
    parameter integer USE_PLL  = 1,
    parameter integer PLL_MDIV = 20,
    parameter integer PLL_ODIV = 8,
    parameter integer CLK_HZ   = USE_PLL ? 50_000_000 * PLL_MDIV / PLL_ODIV : 50_000_000,
    parameter integer BAUD     = 115_200,
    parameter integer N        = 1,         // lanes, 1..8
    parameter integer BRAM_MIN = 1000,
    parameter integer MAXLEN   = 10
) (
    input  wire       sys_clk,
    input  wire       key_user_n,
    input  wire       uartRx,
    output wire       uartTx,
    output wire [1:0] leds_n
);
    wire clk, pll_lock;
    generate if (USE_PLL) begin : g_pll
        miner_pll #(.MDIV(PLL_MDIV), .ODIV(PLL_ODIV)) u_pll (.clkin(sys_clk), .clkout(clk), .lock(pll_lock));
    end else begin : g_nopll
        assign clk = sys_clk;
        assign pll_lock = 1'b1;
    end endgenerate

    reg [7:0] por = 0;
    reg [1:0] key_s = 2'b11, lock_s = 2'b00;
    reg       rst = 1'b1;
    always @(posedge clk) begin
        key_s  <= {key_s[0], key_user_n};
        lock_s <= {lock_s[0], pll_lock};
        if (!key_s[1] || !lock_s[1]) por <= 0;
        else if (por != 8'hff)       por <= por + 1'b1;
        rst <= (por != 8'hff);
    end

    wire [7:0] rx_data;
    wire       rx_valid, tx_busy;
    reg  [7:0] tx_data;
    reg        tx_start;
    uart_rx #(.CLK_HZ(CLK_HZ), .BAUD(BAUD)) u_rx (.clk(clk), .rx(uartRx), .data(rx_data), .valid(rx_valid));
    uart_tx #(.CLK_HZ(CLK_HZ), .BAUD(BAUD)) u_tx (.clk(clk), .data(tx_data), .start(tx_start), .busy(tx_busy), .tx(uartTx));

    reg [351:0] job_sh = 0;
    reg [5:0]   job_cnt = 0;
    reg         rx_job = 0, job_load = 0, abort = 0;
    always @(posedge clk) begin
        job_load <= 1'b0;
        abort    <= 1'b0;
        if (rst) rx_job <= 1'b0;
        else if (rx_valid) begin
            if (!rx_job) begin
                if (rx_data == "J") begin rx_job <= 1'b1; job_cnt <= 0; end
                if (rx_data == "X") abort <= 1'b1;
            end else begin
                job_sh  <= {job_sh[343:0], rx_data};
                job_cnt <= job_cnt + 1'b1;
                if (job_cnt == 6'd43) begin rx_job <= 1'b0; job_load <= 1'b1; end
            end
        end
    end

    wire          found, busy, done;
    wire [39:0]   found_base;
    wire [N-1:0]  found_mask;
    duco_core #(.N(N), .BRAM_MIN(BRAM_MIN), .MAXLEN(MAXLEN)) u_core (
        .clk(clk), .rst(rst), .job_load(job_load), .abort(abort),
        .last_hash(job_sh[351:32]), .target(job_sh[31:0]),
        .found(found), .found_base(found_base), .found_mask(found_mask),
        .busy(busy), .done(done));

    reg        p_ack = 0, p_n = 0, p_d = 0, d_sent = 0, led1 = 0;
    reg [47:0] n_hold;
    reg [55:0] tx_sh;
    reg [2:0]  tx_left = 0;
    wire [3:0] lanes = N, digits = MAXLEN;
    always @(posedge clk) begin
        tx_start <= 1'b0;
        if (rst) begin
            p_ack <= 0; p_n <= 0; p_d <= 0; d_sent <= 0; tx_left <= 0;
        end else begin
            if (tx_left == 0 && !tx_busy && !tx_start) begin
                if (p_ack)    begin tx_sh <= {"A", digits, lanes, 40'd0}; tx_left <= 3'd2; p_ack <= 0; end
                else if (p_n) begin tx_sh <= {"N", n_hold};       tx_left <= 3'd7; p_n   <= 0; end
                else if (p_d) begin tx_sh <= {"D", 48'd0};        tx_left <= 3'd1; p_d   <= 0; end
            end else if (tx_left != 0 && !tx_busy && !tx_start) begin
                tx_data  <= tx_sh[55:48];
                tx_start <= 1'b1;
                tx_sh    <= {tx_sh[47:0], 8'd0};
                tx_left  <= tx_left - 1'b1;
            end
            if (found) begin
                led1 <= ~led1;
                if (!p_n) begin p_n <= 1'b1; n_hold <= {found_base, {(8-N){1'b0}}, found_mask}; end
            end
            if (done && !d_sent) begin p_d <= 1'b1; d_sent <= 1'b1; end
            // results of an aborted or replaced job are dropped
            if (job_load || abort) begin p_n <= 0; p_d <= 0; d_sent <= 1'b1; end
            if (job_load) begin p_ack <= 1'b1; d_sent <= 1'b0; end
        end
    end
    assign leds_n = {~led1, ~busy};
endmodule
