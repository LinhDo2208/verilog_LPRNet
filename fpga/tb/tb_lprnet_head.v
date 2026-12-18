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
// ============================================================================
// PHAN 0: THIET LAP CHUNG
// ============================================================================
`timescale 1ns / 1ps  // don vi thoi gian 1 ns, do phan giai 1 ps

// ============================================================================
// PHAN 1: HANG SO, CLOCK, RESET VA KHOI TAO DUT
// ============================================================================
module tb_lprnet_head;                                   // testbench khong co cong vao/ra
    localparam GCW = 62, T = 18, NCLS = 38, BLANK = 37;  // 62 tu/diem, 18 buoc, 38 lop, blank = 37

    reg clk = 1'b0;        // clock bat dau o muc 0
    reg rst = 1'b1;        // reset bat dau o muc 1
    always #5 clk = ~clk;  // dao clock moi 5 ns -> 100 MHz

    reg         start = 1'b0;            // xung start cho khoi Head
    reg  [47:0] ss0, ss1, ss2, ss3;      // 4 tong binh phuong SS dua vao Head
    wire        busy, done;              // co busy/done cua Head
    wire [12:0] gc_raddr;                // dia chi doc RAM global context do Head phat
    reg  [127:0] gc_rdata;               // du lieu RAM global context tra ve Head
    wire [7:0]  hw_addr;                 // dia chi ROM trong so do Head phat
    reg  [1023:0] hw_data;               // du lieu ROM trong so tra ve Head
    wire        lg_we;                   // cho phep ghi logits
    wire [10:0] lg_waddr;                // dia chi ghi logits
    wire [31:0] lg_wdata;                // logit ghi ra
    wire [18*6-1:0] idx_flat, dec_flat;  // argmax va chuoi da giai ma
    wire [4:0]  dec_len;                 // so ky tu cua chuoi

    lprnet_head #(.HP_FILE("lprnet_head_p.mem")) dut (            // khoi tao khoi Head can kiem tra, nap hang so that
        .clk(clk), .rst(rst), .start(start),                      // noi clock, reset, start
        .ss0(ss0), .ss1(ss1), .ss2(ss2), .ss3(ss3),               // noi 4 tong binh phuong
        .busy(busy), .done(done),                                 // noi co busy/done
        .gc_raddr(gc_raddr), .gc_rdata(gc_rdata),                 // noi cong RAM global context
        .hw_addr(hw_addr), .hw_data(hw_data),                     // noi cong ROM trong so
        .lg_we(lg_we), .lg_waddr(lg_waddr), .lg_wdata(lg_wdata),  // noi cong ghi logits
        .idx_flat(idx_flat), .dec_flat(dec_flat), .dec_len(dec_len)  // noi ket qua
    );                                                            // ket thuc instance dut

    // ========================================================================
    // PHAN 2: BO NHO MO PHONG VA THONG TIN CAC NHANH
    // ========================================================================
    reg [127:0]  gcmem [0:8191];                  // RAM global context mo phong
    reg [1023:0] hwmem [0:185];                   // ROM trong so Head (nap tu file that)
    reg [63:0]   hp    [0:63];                    // ROM hang so Head (nap tu file that)
    reg [31:0]   lg_rtl [0:2047];                 // logits do RTL ghi
    always @(posedge clk) begin                   // mo phong bo nho dong bo
        gc_rdata <= gcmem[gc_raddr];              // doc RAM global context tre 1 chu ky
        hw_data  <= hwmem[hw_addr];               // doc ROM trong so tre 1 chu ky
        if (lg_we) lg_rtl[lg_waddr] <= lg_wdata;  // luu logit khi Head ghi
    end                                           // ket thuc khoi bo nho

    // thong tin 4 nhanh: offset tu va so tu (giong GC_GROUPS trong lprnet_fpga.py)
    function integer goff_of; input integer g;  // ham tra ve vi tri tu dau tien cua nhanh g
        // nhanh 0..3 bat dau o tu 0, 8, 24, 56
        begin case (g) 0: goff_of = 0; 1: goff_of = 8; 2: goff_of = 24; default: goff_of = 56; endcase end
    endfunction                                 // ket thuc ham
    function integer gnw_of; input integer g;   // ham tra ve so tu cua nhanh g
        // nhanh 0..3 co 8, 16, 32, 6 tu
        begin case (g) 0: gnw_of = 8; 1: gnw_of = 16; 2: gnw_of = 32; default: gnw_of = 6; endcase end
    endfunction                                 // ket thuc ham

    integer seed = 99;    // hat giong cho $random
    integer total_err;    // tong so loi
    reg [47:0] SS [0:3];  // SS mong doi cua 4 nhanh

    // ========================================================================
    // PHAN 3: TASK SINH DU LIEU GLOBAL CONTEXT NGAU NHIEN VA TINH SS
    // ========================================================================
    task gen_data;                                               // task sinh du lieu
        integer g, h, w, gw, i, a;                               // bien vong lap
        reg [15:0] v;                                            // gia tri tong cua so 16 bit
        begin                                                    // bat dau than task
            for (a = 0; a < 8192; a = a + 1) gcmem[a] = 128'd0;  // xoa toan bo RAM global context
            for (g = 0; g < 4; g = g + 1) begin                  // lap qua 4 nhanh
                SS[g] = 0;                                       // xoa SS cua nhanh
                for (h = 0; h < 4; h = h + 1)                    // lap 4 hang
                for (w = 0; w < T; w = w + 1)                    // lap 18 cot
                for (gw = 0; gw < gnw_of(g); gw = gw + 1)        // lap cac tu cua nhanh
                for (i = 0; i < 8; i = i + 1) begin              // lap 8 kenh trong tu
                    v = {$random(seed)} % 3000;                  // gia tri ngau nhien 0..2999
                    // ghi vao RAM tai dia chi (h*18 + w)*62 + goff + gw
                    gcmem[(h*T + w)*GCW + goff_of(g) + gw][i*16 +: 16] = v;
                    SS[g] = SS[g] + v*v;                         // cong binh phuong vao SS
                end                                              // ket thuc vong kenh
            end                                                  // ket thuc vong nhanh
        end                                                      // ket thuc than task
    endtask                                                      // ket thuc task

    // ========================================================================
    // PHAN 4: MO HINH THAM CHIEU (GOLDEN)
    //     Tinh R_g, logits, argmax va chuoi CTC theo dung phep tinh cua phan cung
    // ========================================================================
    reg signed [31:0] lg_exp [0:2047];                       // logits mong doi
    reg [5:0]  idx_exp [0:T-1];                              // argmax mong doi
    reg [5:0]  dec_exp [0:T-1];                              // chuoi mong doi
    integer    len_exp;                                      // do dai chuoi mong doi
    task golden;                                             // task mo hinh tham chieu
        integer g, w, c, h, gw, i, cg, o;                    // bien vong lap
        reg [63:0]  quo;                                     // thuong cua phep chia
        reg [31:0]  R [0:3];                                 // R cua 4 nhanh
        reg [5:0]   SH [0:3];                                // SH cua 4 nhanh
        reg signed [63:0]  P, lacc, best;                    // tong P, bo cong don logit, logit lon nhat
        reg signed [127:0] pp;                               // tich P*R (du rong de khong tran)
        reg signed [31:0]  ls;                               // logit da bao hoa 32 bit
        reg signed [7:0]   wv;                               // trong so INT8
        reg [5:0] prev, bi;                                  // ky tu truoc va chi so lop lon nhat
        begin                                                // bat dau than task
            for (g = 0; g < 4; g = g + 1) begin              // lap qua 4 nhanh
                if (SS[g] == 0) R[g] = 0;                    // SS = 0 thi R = 0
                else begin                                   // SS khac 0
                    quo = hp[48 + g] / SS[g];                // thuong = Kfix_g / SS_g
                    R[g] = (quo > 64'h7fffffff) ? 32'h7fffffff : quo[31:0];  // bao hoa ve 2^31-1
                end                                          // ket thuc if
                SH[g] = hp[52 + g][5:0];                     // doc SH cua nhanh
            end                                              // ket thuc vong nhanh
            for (w = 0; w < T; w = w + 1) begin              // lap qua 18 buoc
                best = 0; bi = 0;                            // xoa argmax
                for (c = 0; c < NCLS; c = c + 1) begin       // lap qua 38 lop
                    cg = c / 16; o = c % 16;                 // nhom lop va vi tri trong nhom
                    lacc = hp[c];                            // khoi tao bang bias HB[c]
                    for (g = 0; g < 4; g = g + 1) begin      // lap qua 4 nhanh
                        P = 0;                               // xoa P
                        for (h = 0; h < 4; h = h + 1)        // lap 4 hang
                        for (gw = 0; gw < gnw_of(g); gw = gw + 1)  // lap cac tu cua nhanh
                        for (i = 0; i < 8; i = i + 1) begin  // lap 8 kenh
                            wv = hwmem[cg*GCW + goff_of(g) + gw][(o*8 + i)*8 +: 8];  // lay trong so lop c, kenh i
                            // P += trong so * tong cua so
                            P = P + wv * $signed({1'b0, gcmem[(h*T + w)*GCW + goff_of(g) + gw][i*16 +: 16]});
                        end                                  // ket thuc vong
                        pp = P * $signed({1'b0, R[g]});      // nhan voi R
                        pp = pp >>> SH[g];                   // dich phai so hoc SH bit
                        lacc = lacc + pp[63:0];              // cong vao bo cong don logit
                    end                                      // ket thuc vong nhanh
                    ls = (lacc > 64'sd2147483647) ? 32'sh7fffffff :  // bao hoa 32 bit: tran tren ...
                         // ... tran duoi, con lai lay 32 bit thap
                         (lacc < -64'sd2147483648) ? 32'sh80000000 : lacc[31:0];
                    lg_exp[w*64 + c] = ls;                   // luu logit mong doi tai dia chi w*64 + c
                    // cap nhat argmax (bang nhau thi giu lop nho)
                    if (c == 0 || ls > best) begin best = ls; bi = c; end
                end                                          // ket thuc vong lop
                idx_exp[w] = bi;                             // luu argmax cua buoc w
            end                                              // ket thuc vong buoc
            len_exp = 0; prev = BLANK;                       // chuan bi giai ma CTC
            for (w = 0; w < T; w = w + 1) begin              // lap qua 18 buoc
                if (idx_exp[w] != prev && idx_exp[w] != BLANK) begin  // khac ky tu truoc va khong phai blank
                    dec_exp[len_exp] = idx_exp[w];           // them vao chuoi
                    len_exp = len_exp + 1;                   // tang do dai
                end                                          // ket thuc if
                prev = idx_exp[w];                           // nho ky tu cua buoc nay
            end                                              // ket thuc vong
            // in R va SH de tham khao
            $display("[HEAD] R = %0d %0d %0d %0d   SH = %0d %0d %0d %0d", R[0], R[1], R[2], R[3], SH[0], SH[1], SH[2], SH[3]);
        end                                                  // ket thuc than task
    endtask                                                  // ket thuc task

    // ========================================================================
    // PHAN 5: TASK CHAY 1 TEST VA SO SANH
    // ========================================================================
    task run_test;                                               // task chay 1 test
        input [8*64-1:0] name;                                   // ten test de in
        integer w, c, e, cyc;                                    // bien cuc bo
        begin                                                    // bat dau than task
            $display("[HEAD] ---- %0s", name);                   // in ten test
            golden;                                              // tinh ket qua mong doi
            for (w = 0; w < 2048; w = w + 1) lg_rtl[w] = 32'hDEAD_BEEF;  // xoa logits RTL bang mau DEADBEEF
            ss0 = SS[0]; ss1 = SS[1]; ss2 = SS[2]; ss3 = SS[3];  // dua SS vao Head
            $display("[HEAD] SS = %0d %0d %0d %0d", ss0, ss1, ss2, ss3);  // in 4 gia tri SS
            @(posedge clk); start <= 1'b1;                       // phat xung start
            @(posedge clk); start <= 1'b0;                       // ha start o chu ky sau
            cyc = 0;                                             // xoa bo dem chu ky
            while (!done) begin @(posedge clk); cyc = cyc + 1; end  // cho done, dem chu ky
            e = 0;                                               // xoa so loi
            for (w = 0; w < T; w = w + 1)                        // lap qua 18 buoc
                for (c = 0; c < NCLS; c = c + 1)                 // lap qua 38 lop
                    if (lg_rtl[w*64 + c] !== lg_exp[w*64 + c]) begin  // so sanh logit RTL voi mong doi
                        if (e < 8) $display("[HEAD]   SAI logit w=%0d c=%0d: RTL=%0d  mong doi=%0d",  // in toi da 8 loi
                                            // (tiep) cac gia tri can in
                                            w, c, $signed(lg_rtl[w*64 + c]), lg_exp[w*64 + c]);
                        e = e + 1;                               // tang so loi
                    end                                          // ket thuc if
            $write("[HEAD] argmax RTL     :");                   // in argmax cua RTL
            for (w = 0; w < T; w = w + 1) $write(" %0d", idx_flat[w*6 +: 6]);  // lap 18 buoc va in
            $write("\n[HEAD] argmax mong doi:");                 // in argmax mong doi
            for (w = 0; w < T; w = w + 1) begin                  // lap 18 buoc
                $write(" %0d", idx_exp[w]);                      // in gia tri mong doi
                if (idx_flat[w*6 +: 6] !== idx_exp[w]) e = e + 1;  // so sanh argmax
            end                                                  // ket thuc vong
            $write("\n[HEAD] chuoi RTL (%0d ky tu)     :", dec_len);  // in chuoi cua RTL
            for (w = 0; w < dec_len; w = w + 1) $write(" %0d", dec_flat[w*6 +: 6]);  // lap va in tung ky tu
            $write("\n[HEAD] chuoi mong doi (%0d ky tu):", len_exp);  // in chuoi mong doi
            for (w = 0; w < len_exp; w = w + 1) begin            // lap qua chuoi mong doi
                $write(" %0d", dec_exp[w]);                      // in ky tu mong doi
                if (dec_flat[w*6 +: 6] !== dec_exp[w]) e = e + 1;  // so sanh tung ky tu
            end                                                  // ket thuc vong
            $write("\n");                                        // xuong dong
            if (dec_len !== len_exp) e = e + 1;                  // so sanh do dai chuoi
            $display("[HEAD] %0d chu ky", cyc);                  // in so chu ky
            if (e == 0) $display("[HEAD] PASS: %0s", name);      // khong loi -> PASS
            else        $display("[HEAD] FAIL: %0s (%0d loi)", name, e);  // co loi -> FAIL
            total_err = total_err + e;                           // cong vao tong so loi
            repeat (5) @(posedge clk);                           // nghi 5 chu ky
        end                                                      // ket thuc than task
    endtask                                                      // ket thuc task

    // monitor: theo doi trang thai FSM cua head (0 IDLE, 1-3 DIV, 4 INIT, 5 MAC, 6 MACW, 7-9 SCL, 10 FIN, 11 CTC)
    // chi in cac moc chinh: bat dau chia, bat dau MAC (H_INIT lan dau), giai ma CTC, ve IDLE
    // ========================================================================
    // PHAN 6: MONITOR THEO DOI MAY TRANG THAI CUA HEAD
    // ========================================================================
    reg [3:0] st_prev = 4'd15;        // trang thai cu (15 = chua co)
    always @(posedge clk)             // khoi theo doi moi canh len clock
        if (dut.st != st_prev) begin  // khi trang thai doi
            st_prev <= dut.st;        // luu trang thai moi
            // chi in cac moc: bat dau chia, bat dau MAC, ...
            if ((dut.st == 4'd1 && st_prev == 4'd0) || (dut.st == 4'd4 && st_prev == 4'd3) ||
                dut.st == 4'd11 || (dut.st == 4'd0 && st_prev != 4'd15))  // ... giai ma CTC, ve IDLE
                // in thoi gian, trang thai, w, cg, busy
                $display("[HEAD-MON] t=%0d ns  st=%0d  w=%0d  cg=%0d  busy=%b", $time, dut.st, dut.w, dut.cg, busy);
        end                           // ket thuc if

    // ========================================================================
    // PHAN 7: KICH BAN KIEM TRA
    // ========================================================================
    initial begin                               // khoi kich thich chinh
        total_err = 0;                          // xoa tong so loi
        $readmemh("lprnet_head_w.mem", hwmem);  // nap trong so Head that
        $readmemh("lprnet_head_p.mem", hp);     // nap hang so Head that
        if (hp[48] === 64'bx) begin             // neu khong doc duoc file
            // bao loi thieu file
            $display("[HEAD] Khong doc duoc lprnet_head_p.mem / lprnet_head_w.mem (chay export_fpga.py, add fpga/mem/*.mem vao project)");
            $finish;                            // dung mo phong
        end                                     // ket thuc if
        repeat (5) @(posedge clk);              // giu reset 5 chu ky
        rst = 1'b0;                             // nha reset
        repeat (3) @(posedge clk);              // cho them 3 chu ky

        gen_data;  // sinh du lieu ngau nhien
        run_test("TEST 1: du lieu ngau nhien, SS tinh tu du lieu");  // test 1: SS dung

        SS[3] = 0;                                              // ep SS cua nhanh 3 = 0
        run_test("TEST 2: ep SS3 = 0 (chia cho 0 -> R3 = 0)");  // test 2: kiem tra chia cho 0

        $display("[HEAD] ===============================================");  // dong ke
        if (total_err == 0) $display("[HEAD] KET QUA: PASS tat ca 2 test");  // khong loi -> PASS
        else                $display("[HEAD] KET QUA: FAIL (%0d loi)", total_err);  // co loi -> FAIL
        $display("[HEAD] ===============================================");  // dong ke
        $finish;  // ket thuc mo phong
    end           // ket thuc khoi kich thich

    // ========================================================================
    // PHAN 8: CHONG TREO (TIMEOUT)
    // ========================================================================
    initial begin                    // khoi bao ve
        #10_000_000;                 // cho toi da 10 ms
        $display("[HEAD] TIMEOUT");  // bao het thoi gian
        $finish;                     // dung mo phong
    end                              // ket thuc khoi bao ve
endmodule                            // ket thuc module tb_lprnet_head
