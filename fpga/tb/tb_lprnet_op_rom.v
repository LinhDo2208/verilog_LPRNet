// =============================================================================
// tb_lprnet_op_rom.v - Testbench RIENG cho lprnet_op_rom (bang lenh 24 lop)
//
// Doc het 32 dia chi cua ROM lenh, in bang lenh ra Tcl Console va kiem tra
// tinh nhat quan cua ca chuoi lenh (khong can file .mem):
//   * thu tu loai lenh dung voi LPRNet (CONV / GCPOOL / MAXPOOL / HEAD / END)
//   * dia chi 24..31 tra ve END
//   * kich thuoc noi tiep: hin/win cua lenh = hout/wout cua lenh truoc (anh vao 24x94)
//   * so tu kenh vao cinw = so tu kenh ra cua lenh truoc (anh vao 1 tu)
//   * ping-pong: lenh doc dung buffer dang chua du lieu, ghi sang buffer con lai
//   * CONV: hout = hin + 2ph - kh + 1 ; MAXPOOL: kernel 3x3, sd thuoc {1,2,4}
//   * wbase / pbase cong don dung, tong = DEPTH cua ROM trong so (2692) / tham so (93)
//   * GCPOOL: ra 4x18, goff = 0, 8, 24, 56 cho nhanh 0..3, goff + cinw <= 62
// ============================================================================
// PHAN 0: THIET LAP CHUNG
// ============================================================================
`timescale 1ns / 1ps  // don vi thoi gian 1 ns, do phan giai 1 ps

// ============================================================================
// PHAN 1: HANG SO VA KHOI TAO DUT
// ============================================================================
module tb_lprnet_op_rom;  // testbench khong co cong vao/ra
    localparam T_CONV = 0, T_MAX = 1, T_GC = 2, T_HEAD = 3, T_END = 4;  // ma cac loai lenh (giong lprnet_core.v)
    localparam WMEM_WORDS = 2692, PMEM_WORDS = 93;   // = DEPTH trong lprnet_core.v

    reg  [4:0]  idx;                         // chi so lenh dua vao ROM
    wire [2:0]  op_type;                     // loai lenh doc ra
    wire        src, dst, in_signed;         // buffer nguon, dich, dau vao co dau
    wire [6:0]  hin, win, hout, wout, outw;  // kich thuoc vao/ra va so tu ra
    wire [5:0]  cinw, goff;                  // so tu vao; vi tri nhanh global context
    wire [3:0]  kh, kw;                      // kich thuoc kernel / cua so
    wire [1:0]  ph, pw, grp;                 // padding; so thu tu nhanh
    wire [2:0]  sh, sw, sd;                  // buoc nhay theo hang, cot, kenh
    wire [11:0] wbase;                       // dia chi trong so dau tien
    wire [6:0]  pbase;                       // dia chi tham so dau tien

    lprnet_op_rom dut (                                       // khoi tao ROM lenh can kiem tra
        // noi chi so, loai lenh, nguon/dich, kieu dau vao
        .idx(idx), .op_type(op_type), .src(src), .dst(dst), .in_signed(in_signed),
        .hin(hin), .win(win), .cinw(cinw), .hout(hout), .wout(wout), .outw(outw),  // noi kich thuoc vao/ra
        .kh(kh), .kw(kw), .ph(ph), .pw(pw), .sh(sh), .sw(sw), .sd(sd),  // noi kernel, padding, buoc nhay
        .wbase(wbase), .pbase(pbase), .goff(goff), .grp(grp)  // noi dia chi trong so, tham so, thong tin nhanh
    );                                                        // ket thuc instance dut

    // thu tu loai lenh mong doi (giong OPS trong lprnet_fpga.py)
    reg [2:0] exp_type [0:31];                                   // loai lenh mong doi cho 32 dia chi
    integer i, errors;                                           // bien chay va so loi
    // trang thai mo phong lai mang: buffer, kich thuoc, so tu, tong trong so/tham so, so nhanh GC
    integer cur_buf, cur_h, cur_w, cur_words, wsum, psum, n_gc;
    reg [8*8-1:0] tname;                                         // ten loai lenh de in (8 ky tu)

    // ========================================================================
    // PHAN 2: TASK BAO LOI
    //     In thong bao kem chi so lenh va tang so loi
    // ========================================================================
    task err;                                                   // task bao loi
        input [8*80-1:0] msg;                                   // noi dung thong bao (toi da 80 ky tu)
        begin                                                   // bat dau than task
            $display("[OPROM]   LOI lenh %0d: %0s", idx, msg);  // in loi kem chi so lenh hien hanh
            errors = errors + 1;                                // tang so loi
        end                                                     // ket thuc than task
    endtask                                                     // ket thuc task

    // ========================================================================
    // PHAN 3: DOC TUNG LENH VA KIEM TRA TINH NHAT QUAN
    // ========================================================================
    initial begin                                              // khoi kich thich chay 1 lan
        errors = 0;                                            // xoa so loi
        for (i = 0; i < 32; i = i + 1) exp_type[i] = T_END;    // mac dinh moi dia chi la END
        exp_type[0] = T_CONV;  exp_type[1] = T_GC;    exp_type[2] = T_MAX;  // lenh 0..2: CONV, GCPOOL, MAXPOOL
        for (i = 3; i <= 6; i = i + 1) exp_type[i] = T_CONV;   // lenh 3..6: Small Basic Block 1 (4 CONV)
        exp_type[7] = T_GC;    exp_type[8] = T_MAX;            // lenh 7, 8: GCPOOL, MAXPOOL
        for (i = 9; i <= 16; i = i + 1) exp_type[i] = T_CONV;  // lenh 9..16: Small Basic Block 2 va 3 (8 CONV)
        exp_type[17] = T_GC;   exp_type[18] = T_MAX;           // lenh 17, 18: GCPOOL, MAXPOOL
        exp_type[19] = T_CONV; exp_type[20] = T_CONV; exp_type[21] = T_GC;  // lenh 19..21: CONV 1x4, CONV 13x1, GCPOOL
        exp_type[22] = T_HEAD; exp_type[23] = T_END;           // lenh 22, 23: HEAD, END

        // trang thai ban dau: anh 24x94 trong buffer A, 1 tu/pixel
        cur_buf = 0; cur_h = 24; cur_w = 94; cur_words = 1; wsum = 0; psum = 0; n_gc = 0;

        // in dong tieu de bang lenh
        $display("[OPROM] idx loai     src dst sgn  hin x win  cinw -> hout x wout outw  k     pad  s     sd wbase pbase goff grp");
        for (i = 0; i < 32; i = i + 1) begin             // lap qua 32 dia chi
            idx = i;                                     // dat chi so lenh
            #10;                                         // cho 10 ns cho ROM to hop on dinh
            case (op_type)                               // doi loai lenh sang ten
                T_CONV: tname = "CONV    ";              // CONV
                T_MAX:  tname = "MAXPOOL ";              // MAXPOOL
                T_GC:   tname = "GCPOOL  ";              // GCPOOL
                T_HEAD: tname = "HEAD    ";              // HEAD
                T_END:  tname = "END     ";              // END
                default: tname = "??      ";             // ma la
            endcase                                      // ket thuc case
            if (op_type <= T_GC)                         // lenh co tham so (CONV, MAXPOOL, GCPOOL)
                // in day du cac truong cua lenh
                $display("[OPROM] %2d  %0s %0s   %0s   %0d   %3d x %3d   %2d  -> %3d x %3d  %3d  %0dx%0d  %0d,%0d  %0d,%0d   %0d  %4d  %3d   %2d   %0d",
                         // (tiep) cac gia tri can in
                         i, tname, src ? "B" : "A", dst ? "B" : "A", in_signed, hin, win, cinw, hout, wout, outw,
                         kh, kw, ph, pw, sh, sw, sd, wbase, pbase, goff, grp);  // (tiep)
            else                                         // lenh HEAD / END
                $display("[OPROM] %2d  %0s", i, tname);  // chi in ten lenh

            if (op_type !== exp_type[i]) err("sai loai lenh");  // kiem tra loai lenh

            if (op_type == T_CONV || op_type == T_MAX || op_type == T_GC) begin  // lenh doc feature map
                // phai doc dung buffer dang chua du lieu
                if (src != cur_buf)                    err("doc sai buffer (ping-pong)");
                // kich thuoc vao phai bang kich thuoc ra cua lenh truoc
                if (hin != cur_h || win != cur_w)      err("hin/win khong khop kich thuoc lenh truoc");
                // so tu vao phai bang so tu ra cua lenh truoc
                if (cinw != cur_words)                 err("cinw khong khop so tu ra cua lenh truoc");
            end                                       // ket thuc if
            if (op_type == T_CONV) begin              // kiem tra rieng cho CONV
                // khong duoc ghi de buffer nguon
                if (dst == src)                        err("CONV ghi de len buffer nguon");
                if (hout != hin + 2*ph - kh + 1)       err("hout CONV sai");  // hout = hin + 2*ph - kh + 1
                if (wout != win + 2*pw - kw + 1)       err("wout CONV sai");  // wout = win + 2*pw - kw + 1
                // engine tich chap chi ho tro stride 1
                if (sh != 1 || sw != 1)                err("conv engine chi ho tro stride 1");
                // trong so cua cac lop phai lien tiep
                if (wbase != wsum)                     err("wbase khong lien tuc");
                // tham so cua cac lop phai lien tiep
                if (pbase != psum)                     err("pbase khong lien tuc");
                // chi lenh 0 (anh vao) co dau
                if (in_signed != (i == 0))             err("chi lop dau (anh vao) co dau");
                wsum = wsum + outw * kh * kw * cinw;  // cong so tu trong so cua lop
                psum = psum + outw;                   // cong so tu tham so cua lop
                // cap nhat trang thai: buffer, kich thuoc, so tu ra = 2*so nhom
                cur_buf = dst; cur_h = hout; cur_w = wout; cur_words = outw * 2;
            end                                       // ket thuc if CONV
            if (op_type == T_MAX) begin               // kiem tra rieng cho MAXPOOL
                // khong duoc ghi de buffer nguon
                if (dst == src)                        err("MAXPOOL ghi de len buffer nguon");
                if (kh != 3 || kw != 3)                err("MaxPool phai 3x3");  // cua so phai 3x3
                if (sd != 1 && sd != 2 && sd != 4)     err("sd phai la 1, 2 hoac 4");  // buoc nhay kenh chi 1, 2 hoac 4
                if (hout != (hin - 3)/sh + 1)          err("hout MAXPOOL sai");  // hout = (hin - 3)/sh + 1
                if (wout != (win - 3)/sw + 1)          err("wout MAXPOOL sai");  // wout = (win - 3)/sw + 1
                // sau MaxPool3d phai con dung 64 kenh
                if (cinw != 8 * sd)                    err("MaxPool phai ra dung 64 kenh (cinw = 8*sd)");
                // cap nhat trang thai: buffer, kich thuoc, 8 tu/pixel
                cur_buf = dst; cur_h = hout; cur_w = wout; cur_words = 8;
            end                                       // ket thuc if MAXPOOL
            if (op_type == T_GC) begin                // kiem tra rieng cho GCPOOL
                if (hout != 4 || wout != 18)           err("GCPOOL phai ra 4x18");  // dau ra phai 4x18
                // nhanh phai theo thu tu 0, 1, 2, 3
                if (grp != n_gc)                       err("thu tu nhanh grp sai");
                // vi tri nhanh phai khop voi khoi Head
                if (goff != (n_gc == 0 ? 0 : n_gc == 1 ? 8 : n_gc == 2 ? 24 : 56)) err("goff khong khop head");
                if (goff + cinw > 62)                  err("vuot GC_WORDS = 62");  // khong vuot 62 tu moi diem
                // khoang cach dia chi = 62 tu
                if (outw != 62)                        err("ostride (outw) phai = GC_WORDS");
                n_gc = n_gc + 1;                      // dem so nhanh
            end                                       // ket thuc if GCPOOL (khong doi trang thai buffer)
        end                                           // ket thuc vong lap lenh

        // ====================================================================
        // PHAN 4: KIEM TRA TONG VA IN KET QUA
        // ====================================================================
        // in tong so tu trong so va tham so
        $display("[OPROM] tong tu trong so = %0d (DEPTH u_wrom = %0d), tong tu tham so = %0d (DEPTH u_prom = %0d), so nhanh GC = %0d",
                 wsum, WMEM_WORDS, psum, PMEM_WORDS, n_gc);  // (tiep) cac gia tri can in
        // tong trong so phai bang DEPTH ROM trong so
        if (wsum != WMEM_WORDS) begin $display("[OPROM]   LOI: tong trong so khac DEPTH"); errors = errors + 1; end
        // tong tham so phai bang DEPTH ROM tham so
        if (psum != PMEM_WORDS) begin $display("[OPROM]   LOI: tong tham so khac DEPTH");  errors = errors + 1; end
        // phai co dung 4 nhanh global context
        if (n_gc != 4)          begin $display("[OPROM]   LOI: phai co 4 nhanh GC");      errors = errors + 1; end

        $display("[OPROM] ===============================================");  // dong ke
        if (errors == 0) $display("[OPROM] KET QUA: PASS (24 lenh hop le, 24..31 = END)");  // khong loi -> PASS
        else             $display("[OPROM] KET QUA: FAIL (%0d loi)", errors);  // co loi -> FAIL
        $display("[OPROM] ===============================================");  // dong ke
        $finish;  // ket thuc mo phong
    end           // ket thuc khoi kich thich
endmodule         // ket thuc module tb_lprnet_op_rom
