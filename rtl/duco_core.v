// DUCO-S1 search core: finds nonce with SHA1(last_hash || decimal(nonce)).
//
// Per job: rounds 0..9 (only last_hash) are run once by a small sequential
// unit. Then for each digit count 1..10: fill the constant schedule C, issue
// every nonce of that length (N per clock), drain, next length.
// A hit matches 32 of 160 digest bits; the host verifies it.
module duco_core #(
    parameter integer N = 1,
    parameter integer BRAM_MIN = 1000,
    parameter integer MAXLEN = 10,
    parameter integer FIRST_LEN = 1,        // simulation only: start further in
    parameter [33:0]  FIRST_N   = 0
) (
    input  wire         clk,
    input  wire         rst,
    input  wire         job_load,      // 1-cycle strobe, job inputs stay stable
    input  wire         abort,
    input  wire [319:0] last_hash,     // 40 ASCII bytes, first byte on top
    input  wire [31:0]  target,        // a76 of the expected digest
    output reg          found,
    output reg  [39:0]  found_base,    // nonce of lane 0; lane i is +i
    output reg  [N-1:0] found_mask,
    output reg          busy,
    output reg          done
);
    localparam integer LAT = 72;       // n sampled -> hit (see sha1_lane)
    localparam [31:0]  K0  = 32'h5A827999;

    function [63:0] pow10; input integer e; integer i;      // 9e9 needs > 32 bits
        begin pow10 = 64'd1; for (i = 0; i < e; i = i + 1) pow10 = pow10 * 64'd10; end
    endfunction
    function [63:0] base_of; input integer l;
        base_of = (l <= 1) ? 64'd0 : pow10(l - 1);
    endfunction
    function [63:0] last_of; input integer l;       // ceil(count / N) - 1
        last_of = (((l <= 1) ? 64'd10 : 64'd9 * pow10(l - 1)) + N - 1) / N - 64'd1;
    endfunction
    function [39:0] bcd_of; input [63:0] v; integer i; reg [63:0] x;
        begin
            x = v; bcd_of = 40'd0;
            for (i = 0; i < 10; i = i + 1) begin bcd_of[4*i +: 4] = x % 64'd10; x = x / 64'd10; end
        end
    endfunction

    localparam [2:0] IDLE = 0, PRE = 1, FILL = 2, SETTLE = 3, RUN = 4, DRAIN = 5, SETTLEN = 6;
    reg [2:0] st = IDLE;
    reg [7:0] k = 0;
    reg [1:0] step = 0;
    reg [3:0] len = 1;

    // ---- rounds 0..9, four clocks each, then zc/gc
    reg [319:0] lh = 0;
    reg [31:0]  pa = 0, pb = 0, pc = 0, pd = 0, pe = 0, acc = 0, zc = 0, gc = 0, tgt = 0;
    wire [31:0] ch = (pb & pc) | (~pb & pd);

    // ---- constant schedule: shift chain, C[t] ends at position 75-t
    function [95:0] tmpl; input [3:0] l; integer i;
        begin
            tmpl = 96'd0;
            for (i = 0; i < 12; i = i + 1)
                tmpl[95 - 8*i -: 8] = (i < l) ? 8'h30 : (i == l) ? 8'h80 : 8'h00;
        end
    endfunction
    reg [95:0] tm = 0;
    reg [31:0] fw = 0;
    reg        use_fw = 0;
    (* syn_preserve = 1 *) reg [5:0] sh = 0;    // copies keep the enable nets short
    // One chain per lane: lane i has i added to the last digit, i.e. XORed
    // into its ASCII byte of the template.
    wire [N*66*32-1:0] cws;
    reg  [95:0] dm = 0;                         // bit 0 of the last digit's byte
    reg  [31:0] fwd = 0;
    genvar gi, gl;
    generate for (gl = 0; gl < N; gl = gl + 1) begin : chain
        reg  [66*32-1:0] cw = 0;
        wire [31:0] x16 = cw[32*2 +: 32] ^ cw[32*7 +: 32] ^ cw[32*13 +: 32] ^ cw[32*15 +: 32];
        wire [31:0] cin = use_fw ? (gl ? fw ^ fwd : fw) : {x16[30:0], x16[31]};
        assign cws[gl*66*32 +: 66*32] = cw;
        for (gi = 0; gi < 66; gi = gi + 1) begin : b
            if (gi == 0) begin : h
                always @(posedge clk) if (sh[0]) cw[31:0] <= cin;
            end else begin : s
                always @(posedge clk) if (sh[gi / 11]) cw[32*gi +: 32] <= cw[32*(gi-1) +: 32];
            end
        end
    end endgenerate

    // ---- control
    reg  [33:0] n_ctr = 0, base = 0, last_n = 0;
    reg         issue = 0, is_last = 0, inr = 0;   // registered compares
    reg  [33:0] lm1 = 0;
    reg  [LAT-1:0] vp = 0;
    integer i;

    // ---- the lane 0 nonce in decimal: counts with n_ctr, N per clock.
    // bc_start[l] is the first nonce of an l-digit range (elaboration-time).
    wire [39:0] bc_start [1:10];
    generate for (gl = 1; gl <= 10; gl = gl + 1) begin : bs
        localparam [39:0] S = bcd_of(base_of(gl) + {30'd0, FIRST_N} * N);
        assign bc_start[gl] = S;
    end endgenerate
    reg  [39:0] bc = 0, bstart = 0;
    reg  [9:1]  nines = 0;                 // digits 1..i are all 9 (one clock late:
                                           // carries are at least 10/N clocks apart)
    wire        c0 = bc[3:0] >= 4'(10 - N);
    reg  [39:0] bc_next;
    integer di;
    always @(*) begin
        bc_next = bc;
        bc_next[3:0] = c0 ? bc[3:0] + 4'(N) - 4'd10 : bc[3:0] + 4'(N);
        for (di = 1; di < 10; di = di + 1)
            if (c0 && (di == 1 || nines[di - 1]))
                bc_next[4*di +: 4] = (bc[4*di +: 4] == 4'd9) ? 4'd0 : bc[4*di +: 4] + 4'd1;
    end
    reg all9;
    always @(posedge clk) begin
        all9 = 1'b1;
        for (di = 1; di < 10; di = di + 1) begin
            all9 = all9 && (bc[4*di +: 4] == 4'd9);
            nines[di] <= all9;
        end
    end
    always @(posedge clk) begin
        base <= 0; last_n <= 0;
        for (i = 1; i <= 10; i = i + 1)
            if (len == i) begin base <= base_of(i); last_n <= last_of(i); bstart <= bc_start[i]; end
        tm <= tmpl(len);
        dm <= 96'd0;
        for (i = 1; i <= 10; i = i + 1) if (len == i) dm[96 - 8*i] <= 1'b1;
        sh <= {6{st == FILL}};
        use_fw <= (k < 16);
        fw <= (k < 10) ? lh[319:288] : (k == 10) ? tm[95:64] : (k == 11) ? tm[63:32] :
              (k == 12) ? tm[31:0] : (k == 15) ? {23'd0, 6'd40 + {2'd0, len}, 3'd0} : 32'd0;
        fwd <= (k == 10) ? dm[95:64] : (k == 11) ? dm[63:32] : (k == 12) ? dm[31:0] : 32'd0;
        vp <= {vp[LAT-2:0], issue};
        lm1 <= last_n - 34'd1;
        is_last <= (st == RUN) && (n_ctr == lm1);

        case (st)
        PRE: begin
            step <= step + 2'd1;
            if (inr) case (step)
                0: acc <= pe + lh[319:288];
                1: acc <= acc + K0;
                2: acc <= acc + ch;
                3: begin
                    {pa, pb, pc, pd, pe} <= {acc + {pa[26:0], pa[31:27]}, pa, pb[1:0], pb[31:2], pc, pd};
                    lh <= {lh[287:0], lh[319:288]};
                    k  <= k + 8'd1;
                    inr <= (k != 9);
                end
            endcase else case (step)
                0: acc <= pe + K0;
                1: begin zc <= acc + ch; gc <= pd + K0; end
                3: begin st <= FILL; k <= 0; end
                default: ;
            endcase
        end
        FILL: begin
            if (k < 10) lh <= {lh[287:0], lh[319:288]};
            k <= k + 8'd1;
            if (k == 75) begin st <= SETTLE; k <= 0; end
        end
        SETTLE: begin
            k <= k + 8'd1;
            n_ctr <= FIRST_N;
            bc    <= bstart;
            if (k == 8) begin st <= RUN; issue <= 1'b1; end
        end
        RUN: begin
            n_ctr <= n_ctr + 34'd1;
            bc    <= bc_next;
            if (is_last) begin issue <= 1'b0; st <= DRAIN; k <= 0; end
        end
        DRAIN: begin
            n_ctr <= n_ctr + 34'd1;
            bc    <= bc_next;
            k <= k + 8'd1;
            if (k == LAT + 8) begin
                k <= 0;
                if (len == MAXLEN) begin st <= IDLE; busy <= 1'b0; done <= 1'b1; end
                else begin len <= len + 4'd1; st <= SETTLEN; end
            end
        end
        SETTLEN: begin               // let tm / base / last_n follow len
            k <= k + 8'd1;
            if (k == 3) begin st <= FILL; k <= 0; end
        end
        default: ;
        endcase

        if (rst || abort || job_load) begin
            st <= (job_load && !rst) ? PRE : IDLE;
            busy <= job_load && !rst;
            done <= 1'b0; issue <= 1'b0; vp <= 0;
            k <= 0; step <= 0; len <= FIRST_LEN; inr <= 1'b1;
        end
        if (job_load) begin
            lh  <= last_hash;
            tgt <= target;
            {pa, pb, pc, pd, pe} <= {32'h67452301, 32'hEFCDAB89, 32'h98BADCFE, 32'h10325476, 32'hC3D2E1F0};
        end
    end

    // ---- lanes
    wire [N-1:0] hit;
    wire [66*32-1:0] vn;
    sha1_front #(.N(N), .BRAM_MIN(BRAM_MIN)) u_front (.clk(clk), .bcd(bc), .len(len), .vn(vn));
    generate for (gi = 0; gi < N; gi = gi + 1) begin : lane
        sha1_lane u (
            .clk(clk), .target(tgt),
            .a10(pa), .a9(pb), .a8({pc[29:0], pc[31:30]}), .zc(zc), .gc(gc),
            .vn(vn), .cw(cws[gi*66*32 +: 66*32]), .hit(hit[gi]));
    end endgenerate

    // ---- result: n is rebuilt from the issue counter
    reg         h1 = 0, h2 = 0;
    reg [N-1:0] m1 = 0, m2 = 0;
    reg [33:0]  n1 = 0, n2 = 0;
    always @(posedge clk) begin
        h1 <= vp[LAT-1] && |hit;
        m1 <= hit;
        n1 <= n_ctr - LAT;
        h2 <= h1; m2 <= m1; n2 <= n1 * N;
        found      <= h2 && !rst && !abort && !job_load;
        found_mask <= m2;
        found_base <= {6'd0, n2 + base};
    end
endmodule
