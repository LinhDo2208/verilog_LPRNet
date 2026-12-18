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
// ============================================================================
// PHAN 0: THIET LAP CHUNG
// ============================================================================
`timescale 1ns / 1ps  // don vi thoi gian 1 ns, do phan giai 1 ps

// ============================================================================
// PHAN 1: CLOCK, RESET VA CAU HINH LOP
// ============================================================================
module tb_lprnet_pool_engine;  // testbench khong co cong vao/ra
    reg clk = 1'b0;            // clock bat dau o muc 0
    reg rst = 1'b1;            // reset bat dau o muc 1
    always #5 clk = ~clk;      // dao clock moi 5 ns -> 100 MHz

    reg        start = 1'b0;                   // xung start cho engine
    reg        gc_mode;                        // 0 = MaxPool, 1 = tong cua so (global context)
    reg [6:0]  hin, win, hout, wout, ostride;  // kich thuoc vao/ra va khoang cach dia chi giua 2 pixel ra
    reg [5:0]  cinw, ocw, goff;                // so tu vao, so tu ra, vi tri nhanh
    reg [3:0]  kh, kw;                         // kich thuoc cua so
    reg [2:0]  sh, sw, sd;                     // buoc nhay theo hang, cot, kenh

    // ========================================================================
    // PHAN 2: KHOI TAO DUT VA BO NHO MO PHONG
    // ========================================================================
    wire        busy, done;     // co busy/done cua engine
    wire [14:0] fm_raddr;       // dia chi doc feature map do engine phat
    reg  [63:0] fm_rdata;       // du lieu feature map tra ve engine
    wire        out_we;         // cho phep ghi ket qua
    wire [14:0] out_waddr;      // dia chi ghi ket qua
    wire [63:0] out_wdata_max;  // ket qua MaxPool
    wire [127:0] out_wdata_gc;  // ket qua tong cua so
    wire        ss_valid;       // bao ss_add hop le
    wire [47:0] ss_add;         // tong binh phuong cua tu vua ghi

    lprnet_pool_engine dut (                                     // khoi tao engine pooling can kiem tra
        .clk(clk), .rst(rst), .start(start), .gc_mode(gc_mode),  // noi clock, reset, start, che do
        // noi kich thuoc va thong tin dia chi
        .win(win), .cinw(cinw), .ocw(ocw), .hout(hout), .wout(wout), .ostride(ostride), .goff(goff),
        .kh(kh), .kw(kw), .sh(sh), .sw(sw), .sd(sd),             // noi cua so va buoc nhay
        .busy(busy), .done(done),                                // noi co busy/done
        .fm_raddr(fm_raddr), .fm_rdata(fm_rdata),                // noi cong doc feature map
        // noi cong ghi ket qua
        .out_we(out_we), .out_waddr(out_waddr), .out_wdata_max(out_wdata_max), .out_wdata_gc(out_wdata_gc),
        .ss_valid(ss_valid), .ss_add(ss_add)                     // noi tin hieu tong binh phuong
    );                                                           // ket thuc instance dut

    // ---------------- bo nho mo phong (doc tre 1 chu ky)
    localparam NSRC = 4096, NDST = 1024;              // kich thuoc cac bo nho mo phong
    reg [63:0]  fsrc [0:NSRC-1];                      // feature map nguon
    reg [63:0]  dmax [0:NDST-1];                      // ket qua MaxPool do RTL ghi
    reg [127:0] dgc  [0:NDST-1];                      // ket qua tong cua so do RTL ghi
    reg [63:0]  emax [0:NDST-1];                      // ket qua MaxPool mong doi
    reg [127:0] egc  [0:NDST-1];                      // ket qua tong cua so mong doi
    reg         eused[0:NDST-1];                      // danh dau dia chi nao co ket qua mong doi
    always @(posedge clk) begin                       // mo phong bo nho dong bo
        fm_rdata <= fsrc[fm_raddr % NSRC];            // doc feature map tre 1 chu ky
        if (out_we) begin                             // khi engine ghi
            dmax[out_waddr % NDST] <= out_wdata_max;  // luu ket qua MaxPool
            dgc[out_waddr % NDST]  <= out_wdata_gc;   // luu ket qua tong cua so
        end                                           // ket thuc if
    end                                               // ket thuc khoi bo nho

    integer n_wr;                                // dem so lan engine ghi
    reg [63:0] ss_rtl;                           // SS cong don tu cac ss_add cua RTL
    always @(posedge clk) begin                  // khoi dem
        if (out_we) n_wr = n_wr + 1;             // moi lan ghi thi tang bo dem
        if (ss_valid) ss_rtl = ss_rtl + ss_add;  // cong ss_add vao SS cua RTL
    end                                          // ket thuc khoi dem

    integer seed = 7;   // hat giong cho $random
    integer total_err;  // tong so loi
    reg [63:0] ss_exp;  // SS mong doi

    // ========================================================================
    // PHAN 3: TASK SINH DU LIEU NGAU NHIEN
    // ========================================================================
    task gen_data;                                  // task sinh du lieu
        integer a, k;                               // bien cuc bo
        begin                                       // bat dau than task
            for (a = 0; a < NSRC; a = a + 1)        // lap qua moi tu feature map nguon
                for (k = 0; k < 8; k = k + 1) fsrc[a][k*8 +: 8] = {$random(seed)} % 256;  // moi lane 1 gia tri 0..255
            for (a = 0; a < NDST; a = a + 1) begin  // lap qua moi o ket qua
                // xoa ket qua RTL/mong doi bang mau DEAD, bo danh dau
                dmax[a] = 64'hDEAD; dgc[a] = 128'hDEAD; emax[a] = 64'hDEAD; egc[a] = 128'hDEAD; eused[a] = 1'b0;
            end                                     // ket thuc vong
        end                                         // ket thuc than task
    endtask                                         // ket thuc task

    // ========================================================================
    // PHAN 4: MO HINH THAM CHIEU (GOLDEN)
    //     MaxPool: max cua so; GCPOOL: tong cua so va SS = tong binh phuong
    // ========================================================================
    task golden;                                                 // task mo hinh tham chieu
        integer oh, ow, cwo, j, ky, kx, c, iy, ix, oa;           // bien vong lap va chi so
        reg [7:0]  v, m;                                         // gia tri dang xet va max hien tai
        reg [15:0] s;                                            // tong cua so 16 bit
        begin                                                    // bat dau than task
            ss_exp = 0;                                          // xoa SS mong doi
            for (oh = 0; oh < hout; oh = oh + 1)                 // lap hang ra
            for (ow = 0; ow < wout; ow = ow + 1)                 // lap cot ra
            for (cwo = 0; cwo < ocw; cwo = cwo + 1) begin        // lap tu ra
                oa = (oh*wout + ow)*ostride + goff + cwo;        // dia chi ghi = pixel ra * ostride + goff + cwo
                eused[oa] = 1'b1;                                // danh dau dia chi nay can kiem tra
                for (j = 0; j < 8; j = j + 1) begin              // lap 8 kenh trong tu ra
                    m = 0; s = 0;                                // xoa max va tong
                    // kenh can lay: GCPOOL lay lien tiep, MaxPool lay cach sd kenh
                    c = gc_mode ? (cwo*8 + j) : (cwo*8 + j)*sd;
                    for (ky = 0; ky < kh; ky = ky + 1)           // lap hang cua so
                    for (kx = 0; kx < kw; kx = kx + 1) begin     // lap cot cua so
                        iy = oh*sh + ky;                         // hang diem vao
                        ix = ow*sw + kx;                         // cot diem vao
                        v = fsrc[(iy*win + ix)*cinw + c/8][(c%8)*8 +: 8];  // lay gia tri kenh c tai diem (iy, ix)
                        if (v > m) m = v;                        // cap nhat max
                        s = s + v;                               // cong vao tong
                    end                                          // ket thuc vong cua so
                    emax[oa][j*8 +: 8]  = m;                     // luu max mong doi
                    egc[oa][j*16 +: 16] = s;                     // luu tong mong doi
                    ss_exp = ss_exp + s*s;                       // cong binh phuong vao SS mong doi
                end                                              // ket thuc vong kenh
            end                                                  // ket thuc vong diem ra
        end                                                      // ket thuc than task
    endtask                                                      // ket thuc task

    // ========================================================================
    // PHAN 5: TASK CHAY 1 LOP VA SO SANH
    // ========================================================================
    task run_test;                              // task chay 1 test
        input [8*64-1:0] name;                  // ten test de in
        integer oa, e, cyc, nout;               // bien cuc bo
        begin                                   // bat dau than task
            gen_data;                           // sinh du lieu
            golden;                             // tinh ket qua mong doi
            n_wr = 0; ss_rtl = 0;               // xoa bo dem lan ghi va SS cua RTL
            $display("[POOL] ---- %0s", name);  // in ten test
            // in cau hinh lop
            $display("[POOL] gc_mode=%0d hin=%0d win=%0d cinw=%0d ocw=%0d k=%0dx%0d stride=(%0d,%0d) sd=%0d -> hout=%0d wout=%0d ostride=%0d goff=%0d",
                     // (tiep) cac gia tri can in
                     gc_mode, hin, win, cinw, ocw, kh, kw, sh, sw, sd, hout, wout, ostride, goff);
            @(posedge clk); start <= 1'b1;      // phat xung start
            @(posedge clk); start <= 1'b0;      // ha start o chu ky sau
            cyc = 0;                            // xoa bo dem chu ky
            while (!done) begin @(posedge clk); cyc = cyc + 1; end  // cho done, dem so chu ky
            repeat (3) @(posedge clk);            // cho ss_add cuoi cung
            e = 0; nout = 0;                                      // xoa so loi va so tu ra
            for (oa = 0; oa < NDST; oa = oa + 1)                  // duyet moi o ket qua
                if (eused[oa]) begin                              // chi kiem tra o co ket qua mong doi
                    nout = nout + 1;                              // dem so tu ra
                    if (!gc_mode && dmax[oa] !== emax[oa]) begin  // che do MaxPool: so sanh ket qua max
                        // in toi da 8 loi
                        if (e < 8) $display("[POOL]   SAI tu %0d: RTL=%h  mong doi=%h", oa, dmax[oa], emax[oa]);
                        e = e + 1;                                // tang so loi
                    end                                           // ket thuc if
                    if (gc_mode && dgc[oa] !== egc[oa]) begin     // che do GCPOOL: so sanh tong cua so
                        // in toi da 8 loi
                        if (e < 8) $display("[POOL]   SAI tu %0d: RTL=%h  mong doi=%h", oa, dgc[oa], egc[oa]);
                        e = e + 1;                                // tang so loi
                    end                                           // ket thuc if
                end                                               // ket thuc if
            if (n_wr != nout) begin                               // engine phai ghi dung so tu
                $display("[POOL]   SAI so lan ghi: %0d (mong doi %0d)", n_wr, nout);  // in loi so lan ghi
                e = e + 1;                                        // tang so loi
            end                                                   // ket thuc if
            if (gc_mode) begin                                    // che do GCPOOL
                $display("[POOL]   SS: RTL=%0d  mong doi=%0d", ss_rtl, ss_exp);  // in SS cua RTL va SS mong doi
                if (ss_rtl !== ss_exp) e = e + 1;                 // SS phai bang nhau
            end else if (ss_rtl != 0) begin                       // che do MaxPool ma co ss_add
                $display("[POOL]   SAI: che do MaxPool khong duoc phat ss_add");  // bao loi
                e = e + 1;                                        // tang so loi
            end                                                   // ket thuc if
            $display("[POOL] %0d chu ky, %0d tu ra", cyc, nout);  // in so chu ky va so tu ra
            if (e == 0) $display("[POOL] PASS: %0s", name);       // khong loi -> PASS
            else        $display("[POOL] FAIL: %0s (%0d loi)", name, e);  // co loi -> FAIL
            total_err = total_err + e;                            // cong vao tong so loi
            repeat (5) @(posedge clk);                            // nghi 5 chu ky truoc test sau
        end                                                       // ket thuc than task
    endtask                                                       // ket thuc task

    initial $monitor("[POOL-MON] t=%0d ns  busy=%b done=%b", $time, busy, done);  // monitor in busy/done moi khi doi

    // ========================================================================
    // PHAN 6: KICH BAN KIEM TRA (3 TEST MAXPOOL + 2 TEST GCPOOL)
    // ========================================================================
    initial begin                   // khoi kich thich chinh
        total_err = 0;              // xoa tong so loi
        repeat (5) @(posedge clk);  // giu reset 5 chu ky
        rst = 1'b0;                 // nha reset
        repeat (3) @(posedge clk);  // cho them 3 chu ky

        // MaxPool giong lop 2 cua LPRNet (64 kenh, stride 1, sd 1)
        // cau hinh test 1: MaxPool 3x3, stride 1, sd 1
        gc_mode = 0; hin = 7; win = 9; cinw = 8; ocw = 8; kh = 3; kw = 3; sh = 1; sw = 1; sd = 1;
        hout = (hin - 3)/sh + 1; wout = (win - 3)/sw + 1; ostride = 8; goff = 0;  // tinh kich thuoc ra; ra 8 tu/pixel
        run_test("TEST 1: MaxPool 3x3, stride (1,1), sd=1");  // chay test 1

        // giong lop 8: 128 kenh -> lay kenh chan (sd 2), stride ngang 2
        // cau hinh test 2: MaxPool 3x3, stride ngang 2, sd 2
        gc_mode = 0; hin = 6; win = 11; cinw = 16; ocw = 8; kh = 3; kw = 3; sh = 1; sw = 2; sd = 2;
        hout = (hin - 3)/sh + 1; wout = (win - 3)/sw + 1; ostride = 8; goff = 0;  // tinh kich thuoc ra
        run_test("TEST 2: MaxPool 3x3, stride (1,2), sd=2");  // chay test 2

        // giong lop 18: 256 kenh -> sd 4, stride ngang 2
        // cau hinh test 3: MaxPool 3x3, stride ngang 2, sd 4
        gc_mode = 0; hin = 5; win = 10; cinw = 32; ocw = 8; kh = 3; kw = 3; sh = 1; sw = 2; sd = 4;
        hout = (hin - 3)/sh + 1; wout = (win - 3)/sw + 1; ostride = 8; goff = 0;  // tinh kich thuoc ra
        run_test("TEST 3: MaxPool 3x3, stride (1,2), sd=4");  // chay test 3

        // GCPOOL: tong cua so 5x5 stride 5 (giong nhanh f0/f1), ghi vao vung goff
        // cau hinh test 4: GCPOOL cua so 5x5, stride 5
        gc_mode = 1; hin = 10; win = 15; cinw = 2; ocw = 2; kh = 5; kw = 5; sh = 5; sw = 5; sd = 1;
        hout = 2; wout = 3; ostride = 7; goff = 3;               // dau ra 2x3, khoang cach 7 tu, goff 3
        run_test("TEST 4: GCPOOL cua so 5x5 stride 5, goff=3");  // chay test 4

        // GCPOOL cua so (4,10) stride (4,2) giong nhanh f2
        // cau hinh test 5: GCPOOL cua so 4x10, stride (4,2)
        gc_mode = 1; hin = 8; win = 20; cinw = 3; ocw = 3; kh = 4; kw = 10; sh = 4; sw = 2; sd = 1;
        hout = 2; wout = 6; ostride = 9; goff = 5;  // dau ra 2x6, khoang cach 9 tu, goff 5
        run_test("TEST 5: GCPOOL cua so 4x10 stride (4,2), goff=5");  // chay test 5

        $monitoroff;  // tat monitor
        $display("[POOL] ===============================================");  // dong ke
        if (total_err == 0) $display("[POOL] KET QUA: PASS tat ca 5 test");  // khong loi -> PASS
        else                $display("[POOL] KET QUA: FAIL (%0d loi)", total_err);  // co loi -> FAIL
        $display("[POOL] ===============================================");  // dong ke
        $finish;      // ket thuc mo phong
    end               // ket thuc khoi kich thich

    // ========================================================================
    // PHAN 7: CHONG TREO (TIMEOUT)
    // ========================================================================
    initial begin                    // khoi bao ve
        #5_000_000;                  // cho toi da 5 ms thoi gian mo phong
        $display("[POOL] TIMEOUT");  // bao het thoi gian
        $finish;                     // dung mo phong
    end                              // ket thuc khoi bao ve
endmodule                            // ket thuc module tb_lprnet_pool_engine
