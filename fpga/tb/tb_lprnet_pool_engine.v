// =============================================================================
// tb_lprnet_pool_engine.v - Testbench RIENG cho lprnet_pool_engine
//
// Engine co 2 che do, testbench thu ca hai voi du lieu ngau nhien va so voi mo
// hinh tham chieu viet trong testbench:
//   * gc_mode = 0 (MaxPool 3x3): lane j cua tu ra cwo lay kenh (cwo*8 + j)*sd,
//     out = max cua cua so 3x3 (stride sh, sw).  Thu sd = 1, 2, 4 (dung nhu 3
//     lop MaxPool cua LPRNet).
//   * gc_mode = 1 (GCPOOL): out = tong cua so kh x kw cua tung kenh (16 bit),
//     dong thoi engine phat ss_add = sum(out^2) -> testbench cong lai thanh SS
//     va so voi SS tinh tu mo hinh.
//
// Ket qua: dong [POOL] ... PASS / FAIL. Khong can file .mem.
// =============================================================================
`timescale 1ns / 1ps

module tb_lprnet_pool_engine;
    reg clk = 1'b0;
    reg rst = 1'b1;
    always #5 clk = ~clk;

    reg        start = 1'b0;
    reg        gc_mode;
    reg [6:0]  hin, win, hout, wout, ostride;
    reg [5:0]  cinw, ocw, goff;
    reg [3:0]  kh, kw;
    reg [2:0]  sh, sw, sd;

    wire        busy, done;
    wire [14:0] fm_raddr;
    reg  [63:0] fm_rdata;
    wire        out_we;
    wire [14:0] out_waddr;
    wire [63:0] out_wdata_max;
    wire [127:0] out_wdata_gc;
    wire        ss_valid;
    wire [47:0] ss_add;

    lprnet_pool_engine dut (
        .clk(clk), .rst(rst), .start(start), .gc_mode(gc_mode),
        .win(win), .cinw(cinw), .ocw(ocw), .hout(hout), .wout(wout), .ostride(ostride), .goff(goff),
        .kh(kh), .kw(kw), .sh(sh), .sw(sw), .sd(sd),
        .busy(busy), .done(done),
        .fm_raddr(fm_raddr), .fm_rdata(fm_rdata),
        .out_we(out_we), .out_waddr(out_waddr), .out_wdata_max(out_wdata_max), .out_wdata_gc(out_wdata_gc),
        .ss_valid(ss_valid), .ss_add(ss_add)
    );

    // ---------------- bo nho mo phong (doc tre 1 chu ky)
    localparam NSRC = 4096, NDST = 1024;
    reg [63:0]  fsrc [0:NSRC-1];
    reg [63:0]  dmax [0:NDST-1];
    reg [127:0] dgc  [0:NDST-1];
    reg [63:0]  emax [0:NDST-1];
    reg [127:0] egc  [0:NDST-1];
    reg         eused[0:NDST-1];
    always @(posedge clk) begin
        fm_rdata <= fsrc[fm_raddr % NSRC];
        if (out_we) begin
            dmax[out_waddr % NDST] <= out_wdata_max;
            dgc[out_waddr % NDST]  <= out_wdata_gc;
        end
    end

    integer n_wr;
    reg [63:0] ss_rtl;
    always @(posedge clk) begin
        if (out_we) n_wr = n_wr + 1;
        if (ss_valid) ss_rtl = ss_rtl + ss_add;
    end

    integer seed = 7;
    integer total_err;
    reg [63:0] ss_exp;

    task gen_data;
        integer a, k;
        begin
            for (a = 0; a < NSRC; a = a + 1)
                for (k = 0; k < 8; k = k + 1) fsrc[a][k*8 +: 8] = {$random(seed)} % 256;
            for (a = 0; a < NDST; a = a + 1) begin
                dmax[a] = 64'hDEAD; dgc[a] = 128'hDEAD; emax[a] = 64'hDEAD; egc[a] = 128'hDEAD; eused[a] = 1'b0;
            end
        end
    endtask

    // ---------------- mo hinh tham chieu
    task golden;
        integer oh, ow, cwo, j, ky, kx, c, iy, ix, oa;
        reg [7:0]  v, m;
        reg [15:0] s;
        begin
            ss_exp = 0;
            for (oh = 0; oh < hout; oh = oh + 1)
            for (ow = 0; ow < wout; ow = ow + 1)
            for (cwo = 0; cwo < ocw; cwo = cwo + 1) begin
                oa = (oh*wout + ow)*ostride + goff + cwo;
                eused[oa] = 1'b1;
                for (j = 0; j < 8; j = j + 1) begin
                    m = 0; s = 0;
                    c = gc_mode ? (cwo*8 + j) : (cwo*8 + j)*sd;
                    for (ky = 0; ky < kh; ky = ky + 1)
                    for (kx = 0; kx < kw; kx = kx + 1) begin
                        iy = oh*sh + ky;
                        ix = ow*sw + kx;
                        v = fsrc[(iy*win + ix)*cinw + c/8][(c%8)*8 +: 8];
                        if (v > m) m = v;
                        s = s + v;
                    end
                    emax[oa][j*8 +: 8]  = m;
                    egc[oa][j*16 +: 16] = s;
                    ss_exp = ss_exp + s*s;
                end
            end
        end
    endtask

    task run_test;
        input [8*64-1:0] name;
        integer oa, e, cyc, nout;
        begin
            gen_data;
            golden;
            n_wr = 0; ss_rtl = 0;
            $display("[POOL] ---- %0s", name);
            $display("[POOL] gc_mode=%0d hin=%0d win=%0d cinw=%0d ocw=%0d k=%0dx%0d stride=(%0d,%0d) sd=%0d -> hout=%0d wout=%0d ostride=%0d goff=%0d",
                     gc_mode, hin, win, cinw, ocw, kh, kw, sh, sw, sd, hout, wout, ostride, goff);
            @(posedge clk); start <= 1'b1;
            @(posedge clk); start <= 1'b0;
            cyc = 0;
            while (!done) begin @(posedge clk); cyc = cyc + 1; end
            repeat (3) @(posedge clk);            // cho ss_add cuoi cung
            e = 0; nout = 0;
            for (oa = 0; oa < NDST; oa = oa + 1)
                if (eused[oa]) begin
                    nout = nout + 1;
                    if (!gc_mode && dmax[oa] !== emax[oa]) begin
                        if (e < 8) $display("[POOL]   SAI tu %0d: RTL=%h  mong doi=%h", oa, dmax[oa], emax[oa]);
                        e = e + 1;
                    end
                    if (gc_mode && dgc[oa] !== egc[oa]) begin
                        if (e < 8) $display("[POOL]   SAI tu %0d: RTL=%h  mong doi=%h", oa, dgc[oa], egc[oa]);
                        e = e + 1;
                    end
                end
            if (n_wr != nout) begin
                $display("[POOL]   SAI so lan ghi: %0d (mong doi %0d)", n_wr, nout);
                e = e + 1;
            end
            if (gc_mode) begin
                $display("[POOL]   SS: RTL=%0d  mong doi=%0d", ss_rtl, ss_exp);
                if (ss_rtl !== ss_exp) e = e + 1;
            end else if (ss_rtl != 0) begin
                $display("[POOL]   SAI: che do MaxPool khong duoc phat ss_add");
                e = e + 1;
            end
            $display("[POOL] %0d chu ky, %0d tu ra", cyc, nout);
            if (e == 0) $display("[POOL] PASS: %0s", name);
            else        $display("[POOL] FAIL: %0s (%0d loi)", name, e);
            total_err = total_err + e;
            repeat (5) @(posedge clk);
        end
    endtask

    initial $monitor("[POOL-MON] t=%0d ns  busy=%b done=%b", $time, busy, done);

    initial begin
        total_err = 0;
        repeat (5) @(posedge clk);
        rst = 1'b0;
        repeat (3) @(posedge clk);

        // MaxPool giong lop 2 cua LPRNet (64 kenh, stride 1, sd 1)
        gc_mode = 0; hin = 7; win = 9; cinw = 8; ocw = 8; kh = 3; kw = 3; sh = 1; sw = 1; sd = 1;
        hout = (hin - 3)/sh + 1; wout = (win - 3)/sw + 1; ostride = 8; goff = 0;
        run_test("TEST 1: MaxPool 3x3, stride (1,1), sd=1");

        // giong lop 8: 128 kenh -> lay kenh chan (sd 2), stride ngang 2
        gc_mode = 0; hin = 6; win = 11; cinw = 16; ocw = 8; kh = 3; kw = 3; sh = 1; sw = 2; sd = 2;
        hout = (hin - 3)/sh + 1; wout = (win - 3)/sw + 1; ostride = 8; goff = 0;
        run_test("TEST 2: MaxPool 3x3, stride (1,2), sd=2");

        // giong lop 18: 256 kenh -> sd 4, stride ngang 2
        gc_mode = 0; hin = 5; win = 10; cinw = 32; ocw = 8; kh = 3; kw = 3; sh = 1; sw = 2; sd = 4;
        hout = (hin - 3)/sh + 1; wout = (win - 3)/sw + 1; ostride = 8; goff = 0;
        run_test("TEST 3: MaxPool 3x3, stride (1,2), sd=4");

        // GCPOOL: tong cua so 5x5 stride 5 (giong nhanh f0/f1), ghi vao vung goff
        gc_mode = 1; hin = 10; win = 15; cinw = 2; ocw = 2; kh = 5; kw = 5; sh = 5; sw = 5; sd = 1;
        hout = 2; wout = 3; ostride = 7; goff = 3;
        run_test("TEST 4: GCPOOL cua so 5x5 stride 5, goff=3");

        // GCPOOL cua so (4,10) stride (4,2) giong nhanh f2
        gc_mode = 1; hin = 8; win = 20; cinw = 3; ocw = 3; kh = 4; kw = 10; sh = 4; sw = 2; sd = 1;
        hout = 2; wout = 6; ostride = 9; goff = 5;
        run_test("TEST 5: GCPOOL cua so 4x10 stride (4,2), goff=5");

        $monitoroff;
        $display("[POOL] ===============================================");
        if (total_err == 0) $display("[POOL] KET QUA: PASS tat ca 5 test");
        else                $display("[POOL] KET QUA: FAIL (%0d loi)", total_err);
        $display("[POOL] ===============================================");
        $finish;
    end

    initial begin
        #5_000_000;
        $display("[POOL] TIMEOUT");
        $finish;
    end
endmodule
