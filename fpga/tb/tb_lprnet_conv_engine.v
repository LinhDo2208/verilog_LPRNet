// =============================================================================
// tb_lprnet_conv_engine.v - Testbench RIENG cho lprnet_conv_engine
//
// Testbench tu tao feature map, trong so, tham so requant NGAU NHIEN cho mot lop
// conv nho, cho engine chay, roi so tung tu ket qua voi mo hinh tham chieu
// (viet lai dung cong thuc cua phan cung trong task golden_conv):
//     acc = sum(w * a)  (pixel ngoai bien = 0, a co dau neu in_signed)
//     out = clamp(((acc + bias) * M + 2^(S-1)) >>> S, 0, 255)
//
// 3 cau hinh duoc thu (giong cac lop that cua LPRNet nhung nho hon):
//   TEST 1: conv 3x3, pad 1, 16 kenh vao -> 32 kenh ra, dau vao khong dau
//   TEST 2: conv 1x3, pad (0,1), 8 kenh vao (co dau, giong lop dau)  -> 16 kenh ra
//   TEST 3: conv 3x1, pad (1,0), 24 kenh vao -> 48 kenh ra
//
// Ket qua: dong [CONV] ... PASS / FAIL tren Tcl Console (monitor) va waveform.
// Khong can file .mem.
// ============================================================================
// PHAN 0: THIET LAP CHUNG
// ============================================================================
`timescale 1ns / 1ps  // don vi thoi gian 1 ns, do phan giai 1 ps

// ============================================================================
// PHAN 1: CLOCK, RESET VA CAU HINH LOP
// ============================================================================
module tb_lprnet_conv_engine;  // testbench khong co cong vao/ra
    reg clk = 1'b0;            // clock bat dau o muc 0
    reg rst = 1'b1;            // reset bat dau o muc 1 (dang reset)
    always #5 clk = ~clk;                      // 100 MHz

    // ---------------- cau hinh lop (giu on dinh trong luc engine chay)
    reg        start = 1'b0;          // xung start cho engine
    reg        in_signed;             // 1 = dau vao co dau
    reg [6:0]  hin, win, hout, wout;  // kich thuoc vao/ra
    reg [5:0]  cinw;                  // so tu 64 bit moi pixel vao
    reg [4:0]  coutg;                 // so nhom 16 kenh ra
    reg [3:0]  kh, kw;                // kich thuoc kernel
    reg [1:0]  ph, pw;                // padding
    reg [11:0] wbase;                 // dia chi trong so dau tien
    reg [6:0]  pbase;                 // dia chi tham so dau tien

    // ========================================================================
    // PHAN 2: KHOI TAO DUT VA BO NHO MO PHONG
    // ========================================================================
    wire        busy, done;  // co busy/done cua engine
    wire [14:0] fm_raddr;    // dia chi doc feature map do engine phat
    reg  [63:0] fm_rdata;    // du lieu feature map tra ve engine
    wire [11:0] w_addr;      // dia chi trong so do engine phat
    reg  [1023:0] w_data;    // du lieu trong so tra ve engine
    wire [6:0]  p_addr;      // dia chi tham so do engine phat
    reg  [1023:0] p_data;    // du lieu tham so tra ve engine
    wire        fm_we;       // cho phep ghi ket qua cua engine
    wire [14:0] fm_waddr;    // dia chi ghi ket qua
    wire [63:0] fm_wdata;    // du lieu ghi ket qua

    lprnet_conv_engine dut (                                     // khoi tao engine tich chap can kiem tra
        .clk(clk), .rst(rst), .start(start),                     // noi clock, reset, start
        // noi kieu dau vao va kich thuoc
        .in_signed(in_signed), .hin(hin), .win(win), .cinw(cinw), .hout(hout), .wout(wout),
        // noi so nhom ra, kernel, padding, dia chi trong so/tham so
        .coutg(coutg), .kh(kh), .kw(kw), .ph(ph), .pw(pw), .wbase(wbase), .pbase(pbase),
        .busy(busy), .done(done),                                // noi co busy/done
        .fm_raddr(fm_raddr), .fm_rdata(fm_rdata),                // noi cong doc feature map
        .w_addr(w_addr), .w_data(w_data),                        // noi cong trong so
        .p_addr(p_addr), .p_data(p_data),                        // noi cong tham so
        .fm_we(fm_we), .fm_waddr(fm_waddr), .fm_wdata(fm_wdata)  // noi cong ghi ket qua
    );                                                           // ket thuc instance dut

    // ---------------- bo nho mo phong (doc dong bo, tre 1 chu ky - giong lprnet_core)
    localparam NSRC = 1024, NW = 256, NP = 16, NDST = 2048;  // kich thuoc cac bo nho mo phong
    reg [63:0]   fsrc [0:NSRC-1];                            // feature map nguon
    reg [1023:0] wmem [0:NW-1];                              // bo nho trong so
    reg [1023:0] pmem [0:NP-1];                              // bo nho tham so
    reg [63:0]   fdst [0:NDST-1];                            // feature map dich (RTL ghi vao)
    reg [63:0]   fexp [0:NDST-1];                            // feature map mong doi (mo hinh tham chieu tinh)
    always @(posedge clk) begin                              // mo phong bo nho dong bo theo canh len
        fm_rdata <= fsrc[fm_raddr % NSRC];                   // doc feature map tre 1 chu ky
        w_data   <= wmem[w_addr % NW];                       // doc trong so tre 1 chu ky
        p_data   <= pmem[p_addr % NP];                       // doc tham so tre 1 chu ky
        if (fm_we) fdst[fm_waddr % NDST] <= fm_wdata;        // ghi ket qua cua engine vao feature map dich
    end                                                      // ket thuc khoi bo nho

    // so lan ghi (de kiem tra engine ghi dung so tu)
    integer n_wr;                                      // dem so lan engine ghi
    always @(posedge clk) if (fm_we) n_wr = n_wr + 1;  // moi lan fm_we = 1 thi tang bo dem

    // ========================================================================
    // PHAN 3: HAM TIEN ICH
    // ========================================================================
    integer seed = 2026;                          // hat giong cho $random
    integer i, j, k, errors, total_err, cyc, t0;  // bien chay, so loi, bo dem chu ky, thoi diem bat dau

    function integer rnd;                                  // ham tra ve so ngau nhien trong [lo, hi]
        input integer lo, hi;                              // hai gioi han
        begin                                              // bat dau than ham
            rnd = lo + ({$random(seed)} % (hi - lo + 1));  // lay so khong dau tu $random roi chia lay du
        end                                                // ket thuc than ham
    endfunction                                            // ket thuc ham

    // lay 8 bit lane cua tu feature map
    function [7:0] lane8;           // ham lay 8 bit cua lane l trong tu 64 bit
        input [63:0] w64;           // tu 64 bit
        input integer l;            // chi so lane (0..7)
        begin                       // bat dau than ham
            lane8 = w64[l*8 +: 8];  // cat 8 bit cua lane l
        end                         // ket thuc than ham
    endfunction                     // ket thuc ham

    // ========================================================================
    // PHAN 4: TASK SINH DU LIEU NGAU NHIEN
    //     Feature map UINT8, trong so INT8 [-127, 127], bias / M / S trong mien gia tri hop ly
    // ========================================================================
    task gen_data;                            // task sinh du lieu cho lop hien tai
        integer a, og, o, sbase;              // bien cuc bo cua task
        begin                                 // bat dau than task
            for (a = 0; a < NSRC; a = a + 1)  // lap qua moi tu feature map nguon
                for (k = 0; k < 8; k = k + 1) fsrc[a][k*8 +: 8] = rnd(0, 255);  // moi lane 1 gia tri 0..255
            for (a = 0; a < NW; a = a + 1)    // lap qua moi tu trong so
                for (k = 0; k < 128; k = k + 1) wmem[a][k*8 +: 8] = rnd(-127, 127);  // 128 trong so INT8 moi tu
            // tham so: bias int32 nho, M trong [2^14, 2^15), S quanh muc lam dau ra phan bo 0..255
            sbase = (kh * kw * cinw > 8) ? 23 : 20;    // chon S lon hon khi so tich nhieu (tong lon)
            for (a = 0; a < NP; a = a + 1)             // lap qua moi tu tham so
                for (o = 0; o < 16; o = o + 1) begin   // lap qua 16 kenh trong tu
                    pmem[a][o*64 +: 32]      = rnd(-60000, 60000);  // bias 32 bit
                    pmem[a][o*64 + 32 +: 16] = rnd(16384, 32767);  // M 16 bit trong [2^14, 2^15)
                    pmem[a][o*64 + 48 +: 6]  = sbase + rnd(0, 3);  // S 6 bit
                    pmem[a][o*64 + 54 +: 10] = 10'd0;  // 10 bit con lai = 0
                end                                    // ket thuc vong kenh
            // xoa feature map dich va mong doi bang mau DEADBEEF
            for (a = 0; a < NDST; a = a + 1) begin fdst[a] = 64'hDEAD_BEEF_DEAD_BEEF; fexp[a] = 64'hDEAD_BEEF_DEAD_BEEF; end
        end                                            // ket thuc than task
    endtask                                            // ket thuc task

    // ========================================================================
    // PHAN 5: MO HINH THAM CHIEU (GOLDEN)
    //     Tinh lai dung cong thuc cua phan cung de so sanh tung bit
    // ========================================================================
    task golden_conv;                                            // task mo hinh tham chieu
        integer oh, ow, og, o, ky, kx, cw, ii, iy, ix, coutw, oa;  // bien vong lap va chi so
        reg signed [63:0] acc, prod, y, bias, mm;                // bo cong don, tich, ket qua, bias, M (64 bit co dau)
        reg signed [31:0] sum32;                                 // tong 32 bit sau khi cong bias
        reg signed [8:0]  av;                                    // kich hoat 9 bit co dau
        reg signed [7:0]  wv;                                    // trong so 8 bit co dau
        reg [5:0] s;                                             // so bit dich
        reg [7:0] q;                                             // ket qua UINT8
        begin                                                    // bat dau than task
            coutw = coutg * 2;                                   // so tu ra moi pixel = 2 * so nhom
            for (oh = 0; oh < hout; oh = oh + 1)                 // lap hang ra
            for (ow = 0; ow < wout; ow = ow + 1)                 // lap cot ra
            for (og = 0; og < coutg; og = og + 1)                // lap nhom 16 kenh ra
            for (o = 0; o < 16; o = o + 1) begin                 // lap 16 kenh trong nhom
                acc = 0;                                         // xoa bo cong don
                for (ky = 0; ky < kh; ky = ky + 1)               // lap hang kernel
                for (kx = 0; kx < kw; kx = kx + 1)               // lap cot kernel
                for (cw = 0; cw < cinw; cw = cw + 1) begin       // lap nhom 8 kenh vao
                    iy = oh + ky - ph;                           // hang diem vao
                    ix = ow + kx - pw;                           // cot diem vao
                    // chi cong khi diem vao nam trong anh (padding = 0)
                    if (iy >= 0 && iy < hin && ix >= 0 && ix < win)
                        for (ii = 0; ii < 8; ii = ii + 1) begin  // lap 8 kenh vao trong tu
                            // kich hoat: mo rong dau neu in_signed ...
                            av = {in_signed & fsrc[(iy*win + ix)*cinw + cw][ii*8+7],
                                  lane8(fsrc[(iy*win + ix)*cinw + cw], ii)};  // ... ghep voi 8 bit cua lane
                            // trong so tuong ung trong ROM
                            wv = wmem[wbase + ((og*kh + ky)*kw + kx)*cinw + cw][(o*8+ii)*8 +: 8];
                            acc = acc + av * wv;                 // cong tich vao bo cong don
                        end                                      // ket thuc vong kenh vao
                end                                              // ket thuc vong kernel
                bias  = $signed(pmem[pbase + og][o*64 +: 32]);   // lay bias cua kenh o
                mm    = pmem[pbase + og][o*64 + 32 +: 16];       // lay M cua kenh o
                s     = pmem[pbase + og][o*64 + 48 +: 6];        // lay S cua kenh o
                sum32 = acc + bias;                       // phan cung cong 32 bit
                prod  = sum32 * mm;                           // nhan voi M
                y     = (prod + (64'sd1 <<< (s - 1))) >>> s;  // lam tron roi dich phai S bit
                if (y < 0) q = 8'd0; else if (y > 255) q = 8'd255; else q = y[7:0];  // bao hoa ve 0..255
                oa = (oh*wout + ow)*coutw + og*2 + (o / 8);   // dia chi tu ra cua kenh o
                fexp[oa][(o % 8)*8 +: 8] = q;                 // ghi vao lane tuong ung cua ket qua mong doi
            end                                               // ket thuc vong kenh ra
        end                                                   // ket thuc than task
    endtask                                                   // ket thuc task

    // ========================================================================
    // PHAN 6: TASK CHAY 1 LOP VA SO SANH
    // ========================================================================
    task run_test;                                           // task chay 1 test
        input [8*64-1:0] name;                               // ten test de in
        integer nout, oa, e, nsat0, nsat255, l, nmac;        // bien cuc bo
        begin                                                // bat dau than task
            hout = hin + 2*ph - kh + 1;                      // tinh chieu cao ra
            wout = win + 2*pw - kw + 1;                      // tinh chieu rong ra
            gen_data;                                        // sinh du lieu
            golden_conv;                                     // tinh ket qua mong doi
            n_wr = 0;                                        // xoa bo dem lan ghi
            $display("[CONV] ---- %0s", name);               // in ten test
            // in cau hinh lop
            $display("[CONV] hin=%0d win=%0d cinw=%0d (=%0d kenh vao) coutg=%0d (=%0d kenh ra) k=%0dx%0d pad=(%0d,%0d) signed=%0d -> hout=%0d wout=%0d",
                     // (tiep) cac gia tri can in
                     hin, win, cinw, cinw*8, coutg, coutg*16, kh, kw, ph, pw, in_signed, hout, wout);
            @(posedge clk); start <= 1'b1;                   // phat xung start
            @(posedge clk); start <= 1'b0;                   // ha start o chu ky sau
            t0 = $time;                                      // ghi nho thoi diem bat dau
            cyc = 0;                                         // xoa bo dem chu ky
            while (!done) begin @(posedge clk); cyc = cyc + 1; end  // cho done, dem so chu ky
            nout = hout * wout * coutg * 2;                  // so tu ket qua phai co
            nmac = hout * wout * coutg;                      // so chu ky MAC ly thuyet = hout*wout*coutg ...
            nmac = nmac * kh * kw * cinw;                    // ... * kh*kw*cinw
            e = 0; nsat0 = 0; nsat255 = 0;                   // xoa cac bo dem
            for (oa = 0; oa < nout; oa = oa + 1) begin       // duyet moi tu ket qua
                for (l = 0; l < 8; l = l + 1) begin          // duyet 8 lane
                    if (fexp[oa][l*8 +: 8] == 8'd0)   nsat0 = nsat0 + 1;  // dem gia tri bi kep ve 0
                    if (fexp[oa][l*8 +: 8] == 8'd255) nsat255 = nsat255 + 1;  // dem gia tri bi bao hoa 255
                end                                          // ket thuc vong lane
                if (fdst[oa] !== fexp[oa]) begin             // so sanh tu RTL voi tu mong doi
                    // in toi da 8 loi
                    if (e < 8) $display("[CONV]   SAI tu %0d: RTL=%h  mong doi=%h", oa, fdst[oa], fexp[oa]);
                    e = e + 1;                               // tang so loi
                end                                          // ket thuc if
            end                                              // ket thuc vong tu
            if (n_wr != nout) begin                          // engine phai ghi dung so tu
                $display("[CONV]   SAI so lan ghi: %0d (mong doi %0d)", n_wr, nout);  // in loi so lan ghi
                e = e + 1;                                   // tang so loi
            end                                              // ket thuc if
            // in thong ke chu ky va bao hoa
            $display("[CONV] %0d chu ky (= %0d chu ky MAC + do tre pipeline), %0d tu ra, %0d gia tri = 0 (ReLU/kep duoi), %0d gia tri = 255 (bao hoa)",
                     cyc, nmac, nout, nsat0, nsat255);       // (tiep) cac gia tri can in
            if (e == 0) $display("[CONV] PASS: %0s", name);  // khong loi -> PASS
            else        $display("[CONV] FAIL: %0s (%0d loi)", name, e);  // co loi -> FAIL
            total_err = total_err + e;                       // cong vao tong so loi
            repeat (5) @(posedge clk);                       // nghi 5 chu ky truoc test sau
        end                                                  // ket thuc than task
    endtask                                                  // ket thuc task

    // ---------------- monitor: in moi khi engine bat dau / ket thuc
    initial $monitor("[CONV-MON] t=%0d ns  busy=%b done=%b", $time, busy, done);  // monitor in busy/done moi khi doi

    // ========================================================================
    // PHAN 7: KICH BAN KIEM TRA (3 CAU HINH LOP)
    // ========================================================================
    initial begin                   // khoi kich thich chinh
        total_err = 0;              // xoa tong so loi
        repeat (5) @(posedge clk);  // giu reset 5 chu ky
        rst = 1'b0;                 // nha reset
        repeat (3) @(posedge clk);  // cho them 3 chu ky

        // cau hinh test 1: 6x7, 16 kenh vao, 32 kenh ra, kernel 3x3, pad 1
        in_signed = 0; hin = 6; win = 7; cinw = 2; coutg = 2; kh = 3; kw = 3; ph = 1; pw = 1; wbase = 7; pbase = 3;
        run_test("TEST 1: conv 3x3 pad 1, 16 -> 32 kenh");  // chay test 1

        // cau hinh test 2: 5x9, 8 kenh vao co dau, 16 kenh ra, kernel 1x3
        in_signed = 1; hin = 5; win = 9; cinw = 1; coutg = 1; kh = 1; kw = 3; ph = 0; pw = 1; wbase = 0; pbase = 0;
        run_test("TEST 2: conv 1x3 pad (0,1), dau vao co dau");  // chay test 2

        // cau hinh test 3: 4x6, 24 kenh vao, 48 kenh ra, kernel 3x1
        in_signed = 0; hin = 4; win = 6; cinw = 3; coutg = 3; kh = 3; kw = 1; ph = 1; pw = 0; wbase = 20; pbase = 9;
        run_test("TEST 3: conv 3x1 pad (1,0), 24 -> 48 kenh");  // chay test 3

        $monitoroff;  // tat monitor
        $display("[CONV] ===============================================");  // dong ke
        if (total_err == 0) $display("[CONV] KET QUA: PASS tat ca 3 test");  // khong loi -> PASS
        else                $display("[CONV] KET QUA: FAIL (%0d loi)", total_err);  // co loi -> FAIL
        $display("[CONV] ===============================================");  // dong ke
        $finish;      // ket thuc mo phong
    end               // ket thuc khoi kich thich

    // ========================================================================
    // PHAN 8: CHONG TREO (TIMEOUT)
    // ========================================================================
    initial begin                    // khoi bao ve
        #5_000_000;                  // cho toi da 5 ms thoi gian mo phong
        $display("[CONV] TIMEOUT");  // bao het thoi gian
        $finish;                     // dung mo phong
    end                              // ket thuc khoi bao ve
endmodule                            // ket thuc module tb_lprnet_conv_engine
