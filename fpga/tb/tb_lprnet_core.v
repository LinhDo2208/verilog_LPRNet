// =============================================================================
// tb_lprnet_core.v - Testbench RIENG cho lprnet_core (KHONG qua AXI)
//
// Lai truc tiep cac cong cua core:
//   1) nap anh 94x24 qua img_we / img_addr / img_bgr (1 pixel / chu ky)
//   2) xung start 1 chu ky, doi done
//   3) doc idx_flat / dec_flat / dec_len va 38x18 logits qua logit_raddr
//   4) so sanh bit-exact voi test_expected.mem (mo hinh so nguyen Python)
// Monitor: moi khi FSM phat 1 lenh moi, in so thu tu lenh, loai lenh, kich thuoc
// va so chu ky lenh truoc da dung -> thay ro bo tang toc chay qua 24 lenh.
//
// Can trong thu muc mo phong: lprnet_weights.mem, lprnet_params.mem,
// lprnet_head_w.mem, lprnet_head_p.mem, test_image.mem, test_expected.mem
// (tao test_*.mem bang: python make_test_vector.py --image <anh>).
// Thoi gian mo phong ~1,62 trieu chu ky (16,2 ms) -> xsim mat vai phut.
// ============================================================================
// PHAN 0: THIET LAP CHUNG
// ============================================================================
`timescale 1ns / 1ps  // don vi thoi gian 1 ns, do phan giai 1 ps

// ============================================================================
// PHAN 1: CLOCK, RESET VA KHOI TAO DUT
// ============================================================================
module tb_lprnet_core;     // testbench khong co cong vao/ra
    reg clk = 1'b0;        // clock bat dau o muc 0
    reg rst = 1'b1;        // reset bat dau o muc 1
    always #5 clk = ~clk;  // dao clock moi 5 ns -> 100 MHz

    reg         start = 1'b0;            // xung start cho loi
    wire        busy, done;              // co busy/done cua loi
    wire [31:0] cycles;                  // so chu ky cua lan chay
    reg         img_we = 1'b0;           // xung ghi 1 pixel
    reg  [11:0] img_addr = 12'd0;        // dia chi pixel
    reg  [23:0] img_bgr = 24'd0;         // gia tri pixel {R, G, B}
    reg  [10:0] logit_raddr = 11'd0;     // dia chi doc logits
    wire [31:0] logit_rdata;             // logit doc ra
    wire [18*6-1:0] idx_flat, dec_flat;  // argmax va chuoi da giai ma
    wire [4:0]  dec_len;                 // so ky tu cua chuoi

    lprnet_core dut (                                             // khoi tao loi bo tang toc can kiem tra
        // noi clock, reset, start va co trang thai
        .clk(clk), .rst(rst), .start(start), .busy(busy), .done(done), .cycles(cycles),
        .img_we(img_we), .img_addr(img_addr), .img_bgr(img_bgr),  // noi cong nap anh
        .logit_raddr(logit_raddr), .logit_rdata(logit_rdata),     // noi cong doc logits
        .idx_flat(idx_flat), .dec_flat(dec_flat), .dec_len(dec_len)  // noi ket qua
    );                                                            // ket thuc instance dut

    reg [31:0] img [0:2255];                 // anh vao 2.256 pixel doc tu file
    reg [31:0] exp_mem [0:18+1+18+38*18-1];  // ket qua mong doi: 18 argmax + 1 do dai + 18 ky tu + 684 logits
    integer i, t, c, errors, n_logit_err;    // bien chay va so loi

    // ========================================================================
    // PHAN 2: MONITOR THEO LENH
    //     Moi khi FSM phat lenh moi: in so thu tu, loai, kich thuoc va so chu ky cua lenh truoc
    // ========================================================================
    reg [31:0] last_cyc;         // so chu ky luc lenh truoc bat dau
    reg [8*8-1:0] tname;         // ten loai lenh de in
    always @(posedge clk) begin  // khoi theo doi moi canh len clock
        if (dut.cst == 2'd1) begin            // C_ISSUE: lenh op_idx bat dau
            case (dut.op_type)                // doi loai lenh sang ten
                3'd0: tname = "CONV    ";     // CONV
                3'd1: tname = "MAXPOOL ";     // MAXPOOL
                3'd2: tname = "GCPOOL  ";     // GCPOOL
                3'd3: tname = "HEAD    ";     // HEAD
                default: tname = "END     ";  // END
            endcase                           // ket thuc case
            if (dut.op_idx != 0)              // tu lenh 1 tro di ...
                // ... in so chu ky lenh truoc da dung
                $display("[CORE-MON]      ... lenh %0d xong sau %0d chu ky", dut.op_idx - 1, cycles - last_cyc);
            if (dut.op_type <= 3'd2)          // lenh co tham so
                // in loai lenh, buffer nguon/dich va kich thuoc
                $display("[CORE-MON] chu ky %7d: lenh %2d %0s %0s->%0s  %0dx%0d (%0d tu/pixel) -> %0dx%0d",
                         // (tiep) cac gia tri can in
                         cycles, dut.op_idx, tname, dut.op_src ? "B" : "A", dut.op_dst ? "B" : "A",
                         dut.op_hin, dut.op_win, dut.op_cinw, dut.op_hout, dut.op_wout);  // (tiep)
            else                              // lenh HEAD / END
                $display("[CORE-MON] chu ky %7d: lenh %2d %0s", cycles, dut.op_idx, tname);  // chi in ten lenh
            if (dut.op_type == 3'd3)          // truoc khi chay Head ...
                // ... in 4 tong binh phuong SS
                $display("[CORE-MON]      SS0..3 = %0d %0d %0d %0d", dut.ss0, dut.ss1, dut.ss2, dut.ss3);
            last_cyc = cycles;                // nho so chu ky luc lenh nay bat dau
        end                                   // ket thuc if
    end                                       // ket thuc khoi theo doi

    // ========================================================================
    // PHAN 3: KICH BAN KIEM TRA
    // ========================================================================
    initial begin                                            // khoi kich thich chinh
        errors = 0; last_cyc = 0;                            // xoa so loi va moc chu ky
        $readmemh("test_image.mem", img);                    // doc anh vao tu file
        $readmemh("test_expected.mem", exp_mem);             // doc ket qua mong doi tu file
        if (img[0] === 32'bx || exp_mem[0] === 32'bx) begin  // neu khong doc duoc file
            // bao loi thieu file
            $display("[CORE] Khong doc duoc test_image.mem / test_expected.mem - chay python make_test_vector.py truoc");
            $finish;                                         // dung mo phong
        end                                                  // ket thuc if
        repeat (5) @(posedge clk);                           // giu reset 5 chu ky
        rst = 1'b0;                                          // nha reset
        repeat (3) @(posedge clk);                           // cho them 3 chu ky

        // 1) nap anh: moi chu ky 1 pixel (core chi nhan anh khi khong busy)
        // ====================================================================
        // BUOC 1: NAP ANH (1 PIXEL MOI CHU KY)
        // ====================================================================
        $display("[CORE] Nap 2256 pixel qua cong img_we/img_addr/img_bgr");  // in thong bao
        for (i = 0; i < 2256; i = i + 1) begin  // lap qua 2.256 pixel
            @(negedge clk); img_we = 1'b1; img_addr = i; img_bgr = img[i][23:0];  // o canh xuong: dat lenh ghi pixel i
        end                                     // ket thuc vong
        @(negedge clk); img_we = 1'b0;          // ngung ghi
        // kiem tra pixel dau da vao buffer A dung dang q = p - 128 (dao bit MSB)
        @(posedge clk); #1;       // cho canh len
        // pixel 0 trong buffer A phai la R, G, B da dao MSB
        if (dut.u_fmap_a.mem[0] !== {40'd0, img[0][23:16] ^ 8'h80, img[0][15:8] ^ 8'h80, img[0][7:0] ^ 8'h80}) begin
            $display("[CORE]   SAI: pixel 0 trong buffer A = %h", dut.u_fmap_a.mem[0]);  // in loi
            errors = errors + 1;  // tang so loi
        end                       // ket thuc if

        // 2) start
        // ====================================================================
        // BUOC 2: PHAT START VA CHO DONE
        // ====================================================================
        @(negedge clk); start = 1'b1;  // bat start o canh xuong
        @(negedge clk); start = 1'b0;  // ha start sau 1 chu ky
        wait (done);                   // cho den khi done = 1
        @(posedge clk); #1;            // cho canh len
        // in so chu ky va thoi gian o 100 MHz
        $display("[CORE] Xong: %0d chu ky = %0.2f ms @100 MHz, busy=%b done=%b", cycles, cycles / 100000.0, busy, done);

        // 3) so sanh argmax / chuoi
        // ====================================================================
        // BUOC 3: SO SANH ARGMAX VA CHUOI KY TU
        // ====================================================================
        $write("[CORE] argmax  :");                      // in nhan argmax
        for (t = 0; t < 18; t = t + 1) begin             // lap 18 buoc
            $write(" %0d", idx_flat[t*6 +: 6]);          // in argmax cua RTL
            if (idx_flat[t*6 +: 6] !== exp_mem[t][5:0]) errors = errors + 1;  // so voi gia tri mong doi
        end                                              // ket thuc vong
        $write("\n[CORE] mong doi:");                    // in nhan gia tri mong doi
        for (t = 0; t < 18; t = t + 1) $write(" %0d", exp_mem[t]);  // in 18 argmax mong doi
        $write("\n[CORE] chuoi (%0d ky tu):", dec_len);  // in nhan chuoi
        for (t = 0; t < dec_len; t = t + 1) begin        // lap qua cac ky tu
            $write(" %0d", dec_flat[t*6 +: 6]);          // in ky tu cua RTL
            if (dec_flat[t*6 +: 6] !== exp_mem[19 + t][5:0]) errors = errors + 1;  // so voi ky tu mong doi
        end                                              // ket thuc vong
        $write("\n");                                    // xuong dong
        if (dec_len !== exp_mem[18][4:0]) begin          // so sanh do dai chuoi
            $display("[CORE]   SAI do dai chuoi: %0d (mong doi %0d)", dec_len, exp_mem[18]);  // in loi do dai
            errors = errors + 1;                         // tang so loi
        end                                              // ket thuc if

        // 4) doc 38x18 logits (RAM doc tre 1 chu ky)
        // ====================================================================
        // BUOC 4: DOC 38 x 18 LOGITS VA SO SANH BIT-EXACT
        // ====================================================================
        n_logit_err = 0;                                 // xoa so loi logits
        for (t = 0; t < 18; t = t + 1)                   // lap 18 buoc
            for (c = 0; c < 38; c = c + 1) begin         // lap 38 lop
                @(negedge clk); logit_raddr = t*64 + c;  // dat dia chi doc logit
                @(posedge clk); #1;                      // cho canh len
                if (logit_rdata !== exp_mem[37 + t*38 + c]) begin  // so voi logit cua mo hinh Python
                    if (n_logit_err < 10)                // chi in toi da 10 loi
                        // in loi
                        $display("[CORE]   SAI logit t=%0d c=%0d: RTL=%h  Python=%h", t, c, logit_rdata, exp_mem[37 + t*38 + c]);
                    n_logit_err = n_logit_err + 1;       // tang so loi logits
                end                                      // ket thuc if
            end                                          // ket thuc vong
        errors = errors + n_logit_err;                   // cong vao tong so loi
        $display("[CORE] logits: %0d/684 khop", 684 - n_logit_err);  // in so logits khop

        $display("[CORE] ===============================================");  // dong ke
        // khong loi -> PASS
        if (errors == 0) $display("[CORE] KET QUA: PASS - argmax, chuoi, logits khop bit-exact voi Python");
        else             $display("[CORE] KET QUA: FAIL (%0d loi)", errors);  // co loi -> FAIL
        $display("[CORE] ===============================================");  // dong ke
        $finish;  // ket thuc mo phong
    end           // ket thuc khoi kich thich

    // ========================================================================
    // PHAN 4: CHONG TREO (TIMEOUT)
    // ========================================================================
    initial begin                    // khoi bao ve
        #100_000_000;                // cho toi da 100 ms
        $display("[CORE] TIMEOUT");  // bao het thoi gian
        $finish;                     // dung mo phong
    end                              // ket thuc khoi bao ve
endmodule                            // ket thuc module tb_lprnet_core
