// =============================================================================
// tb_lprnet_head.v - Testbench RIENG cho lprnet_head
//
// Head nhan: bo nho global-context (4 nhanh x 4 hang x 18 cot x 62 tu 128 bit),
//            4 tong binh phuong SS0..SS3, ROM trong so head, ROM tham so hp.
// Head tinh: R_g = Kfix_g / SS_g ; logit[c][w] = HB[c] + sum_g (P_g[c][w]*R_g) >>> SH_g
//            -> bao hoa int32, ghi RAM logits, argmax tung buoc w, giai ma CTC.
//
// Testbench dung trong so head + tham so (HB, Kfix, SH) THAT trong
// lprnet_head_w.mem / lprnet_head_p.mem (sinh boi export_fpga.py), con du lieu
// global-context thi tao ngau nhien. Mo hinh tham chieu (task golden) viet lai
// dung phep tinh phan cung, roi so: 38x18 logits, 18 argmax, chuoi da giai ma.
//
//   TEST 1: du lieu ngau nhien, SS tinh dung tu du lieu
//   TEST 2: cung du lieu, ep SS3 = 0  -> kiem tra nhanh chia cho 0 (R3 = 0)
//
// Can 2 file lprnet_head_w.mem, lprnet_head_p.mem trong thu muc mo phong
// (sim_only.tcl da add toan bo fpga/mem/*.mem vao project).
// =============================================================================
`timescale 1ns / 1ps

module tb_lprnet_head;
    localparam GCW = 62, T = 18, NCLS = 38, BLANK = 37;

    reg clk = 1'b0;
    reg rst = 1'b1;
    always #5 clk = ~clk;

    reg         start = 1'b0;
    reg  [47:0] ss0, ss1, ss2, ss3;
    wire        busy, done;
    wire [12:0] gc_raddr;
    reg  [127:0] gc_rdata;
    wire [7:0]  hw_addr;
    reg  [1023:0] hw_data;
    wire        lg_we;
    wire [10:0] lg_waddr;
    wire [31:0] lg_wdata;
    wire [18*6-1:0] idx_flat, dec_flat;
    wire [4:0]  dec_len;

    lprnet_head #(.HP_FILE("lprnet_head_p.mem")) dut (
        .clk(clk), .rst(rst), .start(start),
        .ss0(ss0), .ss1(ss1), .ss2(ss2), .ss3(ss3),
        .busy(busy), .done(done),
        .gc_raddr(gc_raddr), .gc_rdata(gc_rdata),
        .hw_addr(hw_addr), .hw_data(hw_data),
        .lg_we(lg_we), .lg_waddr(lg_waddr), .lg_wdata(lg_wdata),
        .idx_flat(idx_flat), .dec_flat(dec_flat), .dec_len(dec_len)
    );

    // ---------------- bo nho mo phong (doc tre 1 chu ky)
    reg [127:0]  gcmem [0:8191];
    reg [1023:0] hwmem [0:185];
    reg [63:0]   hp    [0:63];
    reg [31:0]   lg_rtl [0:2047];
    always @(posedge clk) begin
        gc_rdata <= gcmem[gc_raddr];
        hw_data  <= hwmem[hw_addr];
        if (lg_we) lg_rtl[lg_waddr] <= lg_wdata;
    end

    // thong tin 4 nhanh: offset tu va so tu (giong GC_GROUPS trong lprnet_fpga.py)
    function integer goff_of; input integer g;
        begin case (g) 0: goff_of = 0; 1: goff_of = 8; 2: goff_of = 24; default: goff_of = 56; endcase end
    endfunction
    function integer gnw_of; input integer g;
        begin case (g) 0: gnw_of = 8; 1: gnw_of = 16; 2: gnw_of = 32; default: gnw_of = 6; endcase end
    endfunction

    integer seed = 99;
    integer total_err;
    reg [47:0] SS [0:3];

    // ---------------- tao du lieu global-context ngau nhien + tinh SS
    task gen_data;
        integer g, h, w, gw, i, a;
        reg [15:0] v;
        begin
            for (a = 0; a < 8192; a = a + 1) gcmem[a] = 128'd0;
            for (g = 0; g < 4; g = g + 1) begin
                SS[g] = 0;
                for (h = 0; h < 4; h = h + 1)
                for (w = 0; w < T; w = w + 1)
                for (gw = 0; gw < gnw_of(g); gw = gw + 1)
                for (i = 0; i < 8; i = i + 1) begin
                    v = {$random(seed)} % 3000;
                    gcmem[(h*T + w)*GCW + goff_of(g) + gw][i*16 +: 16] = v;
                    SS[g] = SS[g] + v*v;
                end
            end
        end
    endtask

    // ---------------- mo hinh tham chieu
    reg signed [31:0] lg_exp [0:2047];
    reg [5:0]  idx_exp [0:T-1];
    reg [5:0]  dec_exp [0:T-1];
    integer    len_exp;
    task golden;
        integer g, w, c, h, gw, i, cg, o;
        reg [63:0]  quo;
        reg [31:0]  R [0:3];
        reg [5:0]   SH [0:3];
        reg signed [63:0]  P, lacc, best;
        reg signed [127:0] pp;
        reg signed [31:0]  ls;
        reg signed [7:0]   wv;
        reg [5:0] prev, bi;
        begin
            for (g = 0; g < 4; g = g + 1) begin
                if (SS[g] == 0) R[g] = 0;
                else begin
                    quo = hp[48 + g] / SS[g];
                    R[g] = (quo > 64'h7fffffff) ? 32'h7fffffff : quo[31:0];
                end
                SH[g] = hp[52 + g][5:0];
            end
            for (w = 0; w < T; w = w + 1) begin
                best = 0; bi = 0;
                for (c = 0; c < NCLS; c = c + 1) begin
                    cg = c / 16; o = c % 16;
                    lacc = hp[c];
                    for (g = 0; g < 4; g = g + 1) begin
                        P = 0;
                        for (h = 0; h < 4; h = h + 1)
                        for (gw = 0; gw < gnw_of(g); gw = gw + 1)
                        for (i = 0; i < 8; i = i + 1) begin
                            wv = hwmem[cg*GCW + goff_of(g) + gw][(o*8 + i)*8 +: 8];
                            P = P + wv * $signed({1'b0, gcmem[(h*T + w)*GCW + goff_of(g) + gw][i*16 +: 16]});
                        end
                        pp = P * $signed({1'b0, R[g]});
                        pp = pp >>> SH[g];
                        lacc = lacc + pp[63:0];
                    end
                    ls = (lacc > 64'sd2147483647) ? 32'sh7fffffff :
                         (lacc < -64'sd2147483648) ? 32'sh80000000 : lacc[31:0];
                    lg_exp[w*64 + c] = ls;
                    if (c == 0 || ls > best) begin best = ls; bi = c; end
                end
                idx_exp[w] = bi;
            end
            len_exp = 0; prev = BLANK;
            for (w = 0; w < T; w = w + 1) begin
                if (idx_exp[w] != prev && idx_exp[w] != BLANK) begin
                    dec_exp[len_exp] = idx_exp[w];
                    len_exp = len_exp + 1;
                end
                prev = idx_exp[w];
            end
            $display("[HEAD] R = %0d %0d %0d %0d   SH = %0d %0d %0d %0d", R[0], R[1], R[2], R[3], SH[0], SH[1], SH[2], SH[3]);
        end
    endtask

    task run_test;
        input [8*64-1:0] name;
        integer w, c, e, cyc;
        begin
            $display("[HEAD] ---- %0s", name);
            golden;
            for (w = 0; w < 2048; w = w + 1) lg_rtl[w] = 32'hDEAD_BEEF;
            ss0 = SS[0]; ss1 = SS[1]; ss2 = SS[2]; ss3 = SS[3];
            $display("[HEAD] SS = %0d %0d %0d %0d", ss0, ss1, ss2, ss3);
            @(posedge clk); start <= 1'b1;
            @(posedge clk); start <= 1'b0;
            cyc = 0;
            while (!done) begin @(posedge clk); cyc = cyc + 1; end
            e = 0;
            for (w = 0; w < T; w = w + 1)
                for (c = 0; c < NCLS; c = c + 1)
                    if (lg_rtl[w*64 + c] !== lg_exp[w*64 + c]) begin
                        if (e < 8) $display("[HEAD]   SAI logit w=%0d c=%0d: RTL=%0d  mong doi=%0d",
                                            w, c, $signed(lg_rtl[w*64 + c]), lg_exp[w*64 + c]);
                        e = e + 1;
                    end
            $write("[HEAD] argmax RTL     :");
            for (w = 0; w < T; w = w + 1) $write(" %0d", idx_flat[w*6 +: 6]);
            $write("\n[HEAD] argmax mong doi:");
            for (w = 0; w < T; w = w + 1) begin
                $write(" %0d", idx_exp[w]);
                if (idx_flat[w*6 +: 6] !== idx_exp[w]) e = e + 1;
            end
            $write("\n[HEAD] chuoi RTL (%0d ky tu)     :", dec_len);
            for (w = 0; w < dec_len; w = w + 1) $write(" %0d", dec_flat[w*6 +: 6]);
            $write("\n[HEAD] chuoi mong doi (%0d ky tu):", len_exp);
            for (w = 0; w < len_exp; w = w + 1) begin
                $write(" %0d", dec_exp[w]);
                if (dec_flat[w*6 +: 6] !== dec_exp[w]) e = e + 1;
            end
            $write("\n");
            if (dec_len !== len_exp) e = e + 1;
            $display("[HEAD] %0d chu ky", cyc);
            if (e == 0) $display("[HEAD] PASS: %0s", name);
            else        $display("[HEAD] FAIL: %0s (%0d loi)", name, e);
            total_err = total_err + e;
            repeat (5) @(posedge clk);
        end
    endtask

    // monitor: theo doi trang thai FSM cua head (0 IDLE, 1-3 DIV, 4 INIT, 5 MAC, 6 MACW, 7-9 SCL, 10 FIN, 11 CTC)
    // chi in cac moc chinh: bat dau chia, bat dau MAC (H_INIT lan dau), giai ma CTC, ve IDLE
    reg [3:0] st_prev = 4'd15;
    always @(posedge clk)
        if (dut.st != st_prev) begin
            st_prev <= dut.st;
            if ((dut.st == 4'd1 && st_prev == 4'd0) || (dut.st == 4'd4 && st_prev == 4'd3) ||
                dut.st == 4'd11 || (dut.st == 4'd0 && st_prev != 4'd15))
                $display("[HEAD-MON] t=%0d ns  st=%0d  w=%0d  cg=%0d  busy=%b", $time, dut.st, dut.w, dut.cg, busy);
        end

    initial begin
        total_err = 0;
        $readmemh("lprnet_head_w.mem", hwmem);
        $readmemh("lprnet_head_p.mem", hp);
        if (hp[48] === 64'bx) begin
            $display("[HEAD] Khong doc duoc lprnet_head_p.mem / lprnet_head_w.mem (chay export_fpga.py, add fpga/mem/*.mem vao project)");
            $finish;
        end
        repeat (5) @(posedge clk);
        rst = 1'b0;
        repeat (3) @(posedge clk);

        gen_data;
        run_test("TEST 1: du lieu ngau nhien, SS tinh tu du lieu");

        SS[3] = 0;
        run_test("TEST 2: ep SS3 = 0 (chia cho 0 -> R3 = 0)");

        $display("[HEAD] ===============================================");
        if (total_err == 0) $display("[HEAD] KET QUA: PASS tat ca 2 test");
        else                $display("[HEAD] KET QUA: FAIL (%0d loi)", total_err);
        $display("[HEAD] ===============================================");
        $finish;
    end

    initial begin
        #10_000_000;
        $display("[HEAD] TIMEOUT");
        $finish;
    end
endmodule
