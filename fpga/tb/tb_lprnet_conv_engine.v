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
// =============================================================================
`timescale 1ns / 1ps

module tb_lprnet_conv_engine;
    reg clk = 1'b0;
    reg rst = 1'b1;
    always #5 clk = ~clk;                      // 100 MHz

    // ---------------- cau hinh lop (giu on dinh trong luc engine chay)
    reg        start = 1'b0;
    reg        in_signed;
    reg [6:0]  hin, win, hout, wout;
    reg [5:0]  cinw;
    reg [4:0]  coutg;
    reg [3:0]  kh, kw;
    reg [1:0]  ph, pw;
    reg [11:0] wbase;
    reg [6:0]  pbase;

    wire        busy, done;
    wire [14:0] fm_raddr;
    reg  [63:0] fm_rdata;
    wire [11:0] w_addr;
    reg  [1023:0] w_data;
    wire [6:0]  p_addr;
    reg  [1023:0] p_data;
    wire        fm_we;
    wire [14:0] fm_waddr;
    wire [63:0] fm_wdata;

    lprnet_conv_engine dut (
        .clk(clk), .rst(rst), .start(start),
        .in_signed(in_signed), .hin(hin), .win(win), .cinw(cinw), .hout(hout), .wout(wout),
        .coutg(coutg), .kh(kh), .kw(kw), .ph(ph), .pw(pw), .wbase(wbase), .pbase(pbase),
        .busy(busy), .done(done),
        .fm_raddr(fm_raddr), .fm_rdata(fm_rdata),
        .w_addr(w_addr), .w_data(w_data),
        .p_addr(p_addr), .p_data(p_data),
        .fm_we(fm_we), .fm_waddr(fm_waddr), .fm_wdata(fm_wdata)
    );

    // ---------------- bo nho mo phong (doc dong bo, tre 1 chu ky - giong lprnet_core)
    localparam NSRC = 1024, NW = 256, NP = 16, NDST = 2048;
    reg [63:0]   fsrc [0:NSRC-1];
    reg [1023:0] wmem [0:NW-1];
    reg [1023:0] pmem [0:NP-1];
    reg [63:0]   fdst [0:NDST-1];
    reg [63:0]   fexp [0:NDST-1];
    always @(posedge clk) begin
        fm_rdata <= fsrc[fm_raddr % NSRC];
        w_data   <= wmem[w_addr % NW];
        p_data   <= pmem[p_addr % NP];
        if (fm_we) fdst[fm_waddr % NDST] <= fm_wdata;
    end

    // so lan ghi (de kiem tra engine ghi dung so tu)
    integer n_wr;
    always @(posedge clk) if (fm_we) n_wr = n_wr + 1;

    // ---------------- tien ich
    integer seed = 2026;
    integer i, j, k, errors, total_err, cyc, t0;

    function integer rnd;                      // so ngau nhien trong [lo, hi]
        input integer lo, hi;
        begin
            rnd = lo + ({$random(seed)} % (hi - lo + 1));
        end
    endfunction

    // lay 8 bit lane cua tu feature map
    function [7:0] lane8;
        input [63:0] w64;
        input integer l;
        begin
            lane8 = w64[l*8 +: 8];
        end
    endfunction

    // ---------------- sinh du lieu ngau nhien cho lop hien tai
    task gen_data;
        integer a, og, o, sbase;
        begin
            for (a = 0; a < NSRC; a = a + 1)
                for (k = 0; k < 8; k = k + 1) fsrc[a][k*8 +: 8] = rnd(0, 255);
            for (a = 0; a < NW; a = a + 1)
                for (k = 0; k < 128; k = k + 1) wmem[a][k*8 +: 8] = rnd(-127, 127);
            // tham so: bias int32 nho, M trong [2^14, 2^15), S quanh muc lam dau ra phan bo 0..255
            sbase = (kh * kw * cinw > 8) ? 23 : 20;
            for (a = 0; a < NP; a = a + 1)
                for (o = 0; o < 16; o = o + 1) begin
                    pmem[a][o*64 +: 32]      = rnd(-60000, 60000);
                    pmem[a][o*64 + 32 +: 16] = rnd(16384, 32767);
                    pmem[a][o*64 + 48 +: 6]  = sbase + rnd(0, 3);
                    pmem[a][o*64 + 54 +: 10] = 10'd0;
                end
            for (a = 0; a < NDST; a = a + 1) begin fdst[a] = 64'hDEAD_BEEF_DEAD_BEEF; fexp[a] = 64'hDEAD_BEEF_DEAD_BEEF; end
        end
    endtask

    // ---------------- mo hinh tham chieu (bit-exact voi phan cung)
    task golden_conv;
        integer oh, ow, og, o, ky, kx, cw, ii, iy, ix, coutw, oa;
        reg signed [63:0] acc, prod, y, bias, mm;
        reg signed [31:0] sum32;
        reg signed [8:0]  av;
        reg signed [7:0]  wv;
        reg [5:0] s;
        reg [7:0] q;
        begin
            coutw = coutg * 2;
            for (oh = 0; oh < hout; oh = oh + 1)
            for (ow = 0; ow < wout; ow = ow + 1)
            for (og = 0; og < coutg; og = og + 1)
            for (o = 0; o < 16; o = o + 1) begin
                acc = 0;
                for (ky = 0; ky < kh; ky = ky + 1)
                for (kx = 0; kx < kw; kx = kx + 1)
                for (cw = 0; cw < cinw; cw = cw + 1) begin
                    iy = oh + ky - ph;
                    ix = ow + kx - pw;
                    if (iy >= 0 && iy < hin && ix >= 0 && ix < win)
                        for (ii = 0; ii < 8; ii = ii + 1) begin
                            av = {in_signed & fsrc[(iy*win + ix)*cinw + cw][ii*8+7],
                                  lane8(fsrc[(iy*win + ix)*cinw + cw], ii)};
                            wv = wmem[wbase + ((og*kh + ky)*kw + kx)*cinw + cw][(o*8+ii)*8 +: 8];
                            acc = acc + av * wv;
                        end
                end
                bias  = $signed(pmem[pbase + og][o*64 +: 32]);
                mm    = pmem[pbase + og][o*64 + 32 +: 16];
                s     = pmem[pbase + og][o*64 + 48 +: 6];
                sum32 = acc + bias;                       // phan cung cong 32 bit
                prod  = sum32 * mm;
                y     = (prod + (64'sd1 <<< (s - 1))) >>> s;
                if (y < 0) q = 8'd0; else if (y > 255) q = 8'd255; else q = y[7:0];
                oa = (oh*wout + ow)*coutw + og*2 + (o / 8);
                fexp[oa][(o % 8)*8 +: 8] = q;
            end
        end
    endtask

    // ---------------- chay 1 lop va so sanh
    task run_test;
        input [8*64-1:0] name;
        integer nout, oa, e, nsat0, nsat255, l, nmac;
        begin
            hout = hin + 2*ph - kh + 1;
            wout = win + 2*pw - kw + 1;
            gen_data;
            golden_conv;
            n_wr = 0;
            $display("[CONV] ---- %0s", name);
            $display("[CONV] hin=%0d win=%0d cinw=%0d (=%0d kenh vao) coutg=%0d (=%0d kenh ra) k=%0dx%0d pad=(%0d,%0d) signed=%0d -> hout=%0d wout=%0d",
                     hin, win, cinw, cinw*8, coutg, coutg*16, kh, kw, ph, pw, in_signed, hout, wout);
            @(posedge clk); start <= 1'b1;
            @(posedge clk); start <= 1'b0;
            t0 = $time;
            cyc = 0;
            while (!done) begin @(posedge clk); cyc = cyc + 1; end
            nout = hout * wout * coutg * 2;
            nmac = hout * wout * coutg;
            nmac = nmac * kh * kw * cinw;
            e = 0; nsat0 = 0; nsat255 = 0;
            for (oa = 0; oa < nout; oa = oa + 1) begin
                for (l = 0; l < 8; l = l + 1) begin
                    if (fexp[oa][l*8 +: 8] == 8'd0)   nsat0 = nsat0 + 1;
                    if (fexp[oa][l*8 +: 8] == 8'd255) nsat255 = nsat255 + 1;
                end
                if (fdst[oa] !== fexp[oa]) begin
                    if (e < 8) $display("[CONV]   SAI tu %0d: RTL=%h  mong doi=%h", oa, fdst[oa], fexp[oa]);
                    e = e + 1;
                end
            end
            if (n_wr != nout) begin
                $display("[CONV]   SAI so lan ghi: %0d (mong doi %0d)", n_wr, nout);
                e = e + 1;
            end
            $display("[CONV] %0d chu ky (= %0d chu ky MAC + do tre pipeline), %0d tu ra, %0d gia tri = 0 (ReLU/kep duoi), %0d gia tri = 255 (bao hoa)",
                     cyc, nmac, nout, nsat0, nsat255);
            if (e == 0) $display("[CONV] PASS: %0s", name);
            else        $display("[CONV] FAIL: %0s (%0d loi)", name, e);
            total_err = total_err + e;
            repeat (5) @(posedge clk);
        end
    endtask

    // ---------------- monitor: in moi khi engine bat dau / ket thuc
    initial $monitor("[CONV-MON] t=%0d ns  busy=%b done=%b", $time, busy, done);

    initial begin
        total_err = 0;
        repeat (5) @(posedge clk);
        rst = 1'b0;
        repeat (3) @(posedge clk);

        in_signed = 0; hin = 6; win = 7; cinw = 2; coutg = 2; kh = 3; kw = 3; ph = 1; pw = 1; wbase = 7; pbase = 3;
        run_test("TEST 1: conv 3x3 pad 1, 16 -> 32 kenh");

        in_signed = 1; hin = 5; win = 9; cinw = 1; coutg = 1; kh = 1; kw = 3; ph = 0; pw = 1; wbase = 0; pbase = 0;
        run_test("TEST 2: conv 1x3 pad (0,1), dau vao co dau");

        in_signed = 0; hin = 4; win = 6; cinw = 3; coutg = 3; kh = 3; kw = 1; ph = 1; pw = 0; wbase = 20; pbase = 9;
        run_test("TEST 3: conv 3x1 pad (1,0), 24 -> 48 kenh");

        $monitoroff;
        $display("[CONV] ===============================================");
        if (total_err == 0) $display("[CONV] KET QUA: PASS tat ca 3 test");
        else                $display("[CONV] KET QUA: FAIL (%0d loi)", total_err);
        $display("[CONV] ===============================================");
        $finish;
    end

    initial begin
        #5_000_000;
        $display("[CONV] TIMEOUT");
        $finish;
    end
endmodule
