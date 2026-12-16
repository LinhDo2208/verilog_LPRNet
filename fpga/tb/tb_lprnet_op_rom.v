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
// =============================================================================
`timescale 1ns / 1ps

module tb_lprnet_op_rom;
    localparam T_CONV = 0, T_MAX = 1, T_GC = 2, T_HEAD = 3, T_END = 4;
    localparam WMEM_WORDS = 2692, PMEM_WORDS = 93;   // = DEPTH trong lprnet_core.v

    reg  [4:0]  idx;
    wire [2:0]  op_type;
    wire        src, dst, in_signed;
    wire [6:0]  hin, win, hout, wout, outw;
    wire [5:0]  cinw, goff;
    wire [3:0]  kh, kw;
    wire [1:0]  ph, pw, grp;
    wire [2:0]  sh, sw, sd;
    wire [11:0] wbase;
    wire [6:0]  pbase;

    lprnet_op_rom dut (
        .idx(idx), .op_type(op_type), .src(src), .dst(dst), .in_signed(in_signed),
        .hin(hin), .win(win), .cinw(cinw), .hout(hout), .wout(wout), .outw(outw),
        .kh(kh), .kw(kw), .ph(ph), .pw(pw), .sh(sh), .sw(sw), .sd(sd),
        .wbase(wbase), .pbase(pbase), .goff(goff), .grp(grp)
    );

    // thu tu loai lenh mong doi (giong OPS trong lprnet_fpga.py)
    reg [2:0] exp_type [0:31];
    integer i, errors;
    integer cur_buf, cur_h, cur_w, cur_words, wsum, psum, n_gc;
    reg [8*8-1:0] tname;

    task err;
        input [8*80-1:0] msg;
        begin
            $display("[OPROM]   LOI lenh %0d: %0s", idx, msg);
            errors = errors + 1;
        end
    endtask

    initial begin
        errors = 0;
        for (i = 0; i < 32; i = i + 1) exp_type[i] = T_END;
        exp_type[0] = T_CONV;  exp_type[1] = T_GC;    exp_type[2] = T_MAX;
        for (i = 3; i <= 6; i = i + 1) exp_type[i] = T_CONV;
        exp_type[7] = T_GC;    exp_type[8] = T_MAX;
        for (i = 9; i <= 16; i = i + 1) exp_type[i] = T_CONV;
        exp_type[17] = T_GC;   exp_type[18] = T_MAX;
        exp_type[19] = T_CONV; exp_type[20] = T_CONV; exp_type[21] = T_GC;
        exp_type[22] = T_HEAD; exp_type[23] = T_END;

        cur_buf = 0; cur_h = 24; cur_w = 94; cur_words = 1; wsum = 0; psum = 0; n_gc = 0;

        $display("[OPROM] idx loai     src dst sgn  hin x win  cinw -> hout x wout outw  k     pad  s     sd wbase pbase goff grp");
        for (i = 0; i < 32; i = i + 1) begin
            idx = i;
            #10;
            case (op_type)
                T_CONV: tname = "CONV    ";
                T_MAX:  tname = "MAXPOOL ";
                T_GC:   tname = "GCPOOL  ";
                T_HEAD: tname = "HEAD    ";
                T_END:  tname = "END     ";
                default: tname = "??      ";
            endcase
            if (op_type <= T_GC)
                $display("[OPROM] %2d  %0s %0s   %0s   %0d   %3d x %3d   %2d  -> %3d x %3d  %3d  %0dx%0d  %0d,%0d  %0d,%0d   %0d  %4d  %3d   %2d   %0d",
                         i, tname, src ? "B" : "A", dst ? "B" : "A", in_signed, hin, win, cinw, hout, wout, outw,
                         kh, kw, ph, pw, sh, sw, sd, wbase, pbase, goff, grp);
            else
                $display("[OPROM] %2d  %0s", i, tname);

            if (op_type !== exp_type[i]) err("sai loai lenh");

            if (op_type == T_CONV || op_type == T_MAX || op_type == T_GC) begin
                if (src != cur_buf)                    err("doc sai buffer (ping-pong)");
                if (hin != cur_h || win != cur_w)      err("hin/win khong khop kich thuoc lenh truoc");
                if (cinw != cur_words)                 err("cinw khong khop so tu ra cua lenh truoc");
            end
            if (op_type == T_CONV) begin
                if (dst == src)                        err("CONV ghi de len buffer nguon");
                if (hout != hin + 2*ph - kh + 1)       err("hout CONV sai");
                if (wout != win + 2*pw - kw + 1)       err("wout CONV sai");
                if (sh != 1 || sw != 1)                err("conv engine chi ho tro stride 1");
                if (wbase != wsum)                     err("wbase khong lien tuc");
                if (pbase != psum)                     err("pbase khong lien tuc");
                if (in_signed != (i == 0))             err("chi lop dau (anh vao) co dau");
                wsum = wsum + outw * kh * kw * cinw;
                psum = psum + outw;
                cur_buf = dst; cur_h = hout; cur_w = wout; cur_words = outw * 2;
            end
            if (op_type == T_MAX) begin
                if (dst == src)                        err("MAXPOOL ghi de len buffer nguon");
                if (kh != 3 || kw != 3)                err("MaxPool phai 3x3");
                if (sd != 1 && sd != 2 && sd != 4)     err("sd phai la 1, 2 hoac 4");
                if (hout != (hin - 3)/sh + 1)          err("hout MAXPOOL sai");
                if (wout != (win - 3)/sw + 1)          err("wout MAXPOOL sai");
                if (cinw != 8 * sd)                    err("MaxPool phai ra dung 64 kenh (cinw = 8*sd)");
                cur_buf = dst; cur_h = hout; cur_w = wout; cur_words = 8;
            end
            if (op_type == T_GC) begin
                if (hout != 4 || wout != 18)           err("GCPOOL phai ra 4x18");
                if (grp != n_gc)                       err("thu tu nhanh grp sai");
                if (goff != (n_gc == 0 ? 0 : n_gc == 1 ? 8 : n_gc == 2 ? 24 : 56)) err("goff khong khop head");
                if (goff + cinw > 62)                  err("vuot GC_WORDS = 62");
                if (outw != 62)                        err("ostride (outw) phai = GC_WORDS");
                n_gc = n_gc + 1;
            end
        end

        $display("[OPROM] tong tu trong so = %0d (DEPTH u_wrom = %0d), tong tu tham so = %0d (DEPTH u_prom = %0d), so nhanh GC = %0d",
                 wsum, WMEM_WORDS, psum, PMEM_WORDS, n_gc);
        if (wsum != WMEM_WORDS) begin $display("[OPROM]   LOI: tong trong so khac DEPTH"); errors = errors + 1; end
        if (psum != PMEM_WORDS) begin $display("[OPROM]   LOI: tong tham so khac DEPTH");  errors = errors + 1; end
        if (n_gc != 4)          begin $display("[OPROM]   LOI: phai co 4 nhanh GC");      errors = errors + 1; end

        $display("[OPROM] ===============================================");
        if (errors == 0) $display("[OPROM] KET QUA: PASS (24 lenh hop le, 24..31 = END)");
        else             $display("[OPROM] KET QUA: FAIL (%0d loi)", errors);
        $display("[OPROM] ===============================================");
        $finish;
    end
endmodule
