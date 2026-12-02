// Minimal 8N1 UART receiver / transmitter.

module uart_rx #(parameter integer CLK_HZ = 50_000_000, parameter integer BAUD = 115_200) (
    input  wire       clk,
    input  wire       rx,
    output reg  [7:0] data,
    output reg        valid
);
    localparam integer DIV = CLK_HZ / BAUD;
    reg [2:0]  sync = 3'b111;
    reg [15:0] cnt = 0;
    reg [3:0]  bitn = 0;
    reg        active = 0;
    reg [7:0]  sh;
    always @(posedge clk) begin
        sync  <= {sync[1:0], rx};
        valid <= 1'b0;
        if (!active) begin
            if (!sync[2]) begin active <= 1'b1; cnt <= DIV / 2; bitn <= 0; end
        end else if (cnt != 0) begin
            cnt <= cnt - 1'b1;
        end else begin
            cnt <= DIV - 1;
            if (bitn == 0) begin
                if (sync[2]) active <= 1'b0;          // false start
            end else if (bitn <= 8) begin
                sh <= {sync[2], sh[7:1]};
            end else begin
                active <= 1'b0;
                if (sync[2]) begin data <= sh; valid <= 1'b1; end
            end
            bitn <= bitn + 1'b1;
        end
    end
endmodule

module uart_tx #(parameter integer CLK_HZ = 50_000_000, parameter integer BAUD = 115_200) (
    input  wire       clk,
    input  wire [7:0] data,
    input  wire       start,
    output wire       busy,
    output reg        tx = 1'b1
);
    localparam integer DIV = CLK_HZ / BAUD;
    reg [15:0] cnt = 0;
    reg [3:0]  bitn = 0;
    reg [8:0]  sh;
    reg        active = 0;
    assign busy = active;
    always @(posedge clk) begin
        if (!active) begin
            if (start) begin
                active <= 1'b1; sh <= {data, 1'b0}; bitn <= 0; cnt <= 0;
            end
        end else if (cnt != 0) begin
            cnt <= cnt - 1'b1;
        end else begin
            cnt <= DIV - 1;
            if (bitn == 10) begin
                active <= 1'b0; tx <= 1'b1;
            end else begin
                tx <= (bitn == 9) ? 1'b1 : sh[0];
                sh <= {1'b1, sh[8:1]};
                bitn <= bitn + 1'b1;
            end
        end
    end
endmodule
