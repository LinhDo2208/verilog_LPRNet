// =============================================================================
// lprnet_conv_engine.v - Engine tich chap tong quat (stride 1, co padding)
//
// Moi chu ky: doc 1 tu feature map (8 kenh vao, 8 bit) + 1 tu trong so
// (16 kenh ra x 8 kenh vao x int8 = 1024 bit) -> 128 phep nhan-cong (MAC).
//
// Thu tu vong lap:  oh -> ow -> og (nhom 16 kenh ra) -> ky -> kx -> cw (nhom 8 kenh vao)
// Dia chi feature map : ((iy*win + ix)*cinw + cw)          (bo cuc [h][w][c/8])
// Dia chi trong so    : wbase + ((og*kh + ky)*kw + kx)*cinw + cw
// Dia chi tham so     : pbase + og  (16 x {S[5:0], M[15:0], bias[31:0]})
//
// Ket thuc 1 nhom og: out = clamp((acc + bias) * M + 2^(S-1)) >>> S, 0..255)
// (ReLU nam trong phep clamp) -> ghi 2 tu (kenh 0-7, 8-15) vao feature map dich.
//
// Pipeline:
//  S0 bo dem | S1 iy,ix,tap | S2 pix,dia chi trong so | S3 dia chi bo nho
//  S4 du lieu bo nho -> thanh ghi | S4b nhan + tong 8 tich | S5 | S6 cong don
//  Q1 +bias | Q2 *M | Q3 lam tron/dich/clamp | W ghi 2 tu
// =============================================================================
// ============================================================================
// PHAN 0: THIET LAP CHUNG
// ============================================================================
`timescale 1ns / 1ps  // don vi thoi gian 1 ns, do phan giai 1 ps (chi dung khi mo phong)

// ============================================================================
// PHAN 1: KHAI BAO MODULE VA CAC CONG
//     Cau hinh lop tu bang lenh; cong doc feature map, ROM trong so, ROM tham so; cong ghi ket qua
// ============================================================================
module lprnet_conv_engine (      // khai bao engine tich chap
    input  wire          clk,    // clock he thong
    input  wire          rst,    // reset tich cuc muc cao
    input  wire          start,  // xung bat dau tinh 1 lop
    // cau hinh lop (giu on dinh trong suot lop)
    input  wire          in_signed,  // 1 = dau vao co dau (anh goc INT8), 0 = UINT8
    input  wire [6:0]    hin,        // chieu cao feature map vao
    input  wire [6:0]    win,        // chieu rong feature map vao
    input  wire [5:0]    cinw,       // so tu 64 bit (nhom 8 kenh) moi pixel vao
    input  wire [6:0]    hout,       // chieu cao dau ra
    input  wire [6:0]    wout,       // chieu rong dau ra
    input  wire [4:0]    coutg,      // so nhom 16 kenh ra
    input  wire [3:0]    kh,         // chieu cao kernel
    input  wire [3:0]    kw,         // chieu rong kernel
    input  wire [1:0]    ph,         // padding theo chieu cao
    input  wire [1:0]    pw,         // padding theo chieu rong
    input  wire [11:0]   wbase,      // dia chi trong so dau tien cua lop
    input  wire [6:0]    pbase,      // dia chi tham so dau tien cua lop
    output reg           busy,       // 1 = engine dang chay
    output reg           done,       // xung 1 chu ky bao da xong lop
    // doc feature map nguon (tre 1 chu ky)
    output reg  [14:0]   fm_raddr,  // dia chi doc feature map nguon
    input  wire [63:0]   fm_rdata,  // 1 tu feature map = 8 kenh x 8 bit
    // ROM trong so (tre 1 chu ky)
    output reg  [11:0]   w_addr,  // dia chi ROM trong so
    input  wire [1023:0] w_data,  // 1 tu trong so = 16 kenh ra x 8 kenh vao x INT8
    // ROM tham so requant (tre 1 chu ky)
    output wire [6:0]    p_addr,  // dia chi ROM tham so (to hop tu pbase va nhom og)
    input  wire [1023:0] p_data,  // 1 tu tham so = 16 kenh x {S, M, bias}
    // ghi feature map dich
    output reg           fm_we,     // cho phep ghi ket qua
    output reg  [14:0]   fm_waddr,  // dia chi ghi ket qua
    output reg  [63:0]   fm_wdata   // du lieu ghi: 8 kenh UINT8
);                                  // ket thuc danh sach cong
    // ========================================================================
    // PHAN 2: S0 - BO DEM VONG LAP
    //     Thu tu oh -> ow -> og -> ky -> kx -> cw; cac co last_* bao bien cua tung vong
    // ========================================================================
    reg        run;     // co: bo dem vong lap dang chay
    reg [6:0]  oh, ow;  // hang / cot cua diem ra
    reg [4:0]  og;      // nhom 16 kenh ra hien hanh
    reg [3:0]  ky, kx;  // hang / cot trong kernel
    reg [5:0]  cw;      // nhom 8 kenh vao hien hanh
    reg [7:0]  khkw;    // kh*kw, tinh 1 lan khi bat dau lop
    reg [5:0]  coutw;   // so tu ra moi pixel = 2 * so nhom og

    wire last_cw = (cw == cinw - 6'd1);              // cw da den nhom kenh vao cuoi
    wire last_kx = (kx == kw - 4'd1);                // kx da den cot cuoi cua kernel
    wire last_ky = (ky == kh - 4'd1);                // ky da den hang cuoi cua kernel
    wire last_og = (og == coutg - 5'd1);             // og da den nhom kenh ra cuoi
    wire last_ow = (ow == wout - 7'd1);              // ow da den cot ra cuoi
    wire last_oh = (oh == hout - 7'd1);              // oh da den hang ra cuoi
    wire tap_first = (cw == 6'd0) && (kx == 4'd0) && (ky == 4'd0);  // tap dau tien cua 1 nhom og (de xoa bo cong don)
    wire tap_last  = last_cw && last_kx && last_ky;  // tap cuoi cung cua 1 nhom og (de lay ket qua)

    // ========================================================================
    // PHAN 3: THANH GHI PIPELINE
    //     v = hop le, f = tap dau, l = tap cuoi; s*_ = du lieu di kem o tung tang; q* = cac tang requantization
    // ========================================================================
    reg               v1, v2, v3, v4, v4b, v5;  // co hop le cua cac tang S1..S5
    reg               f1, f2, f3, f4, f4b, f5;     // first (bat dau nhom og)
    reg               l1, l2, l3, l4, l4b, l5;     // last  (ket thuc nhom og)
    reg [63:0]        a_r;                         // du lieu bo nho da dang ky (cat duong timing)
    reg [1023:0]      w_r;                                // trong so da dang ky (1.024 bit)
    reg [14:0]        s4b_oa;                             // dia chi ghi o tang S4b
    reg [4:0]         s4b_og;                             // nhom og o tang S4b
    reg signed [9:0]  s1_iy, s1_ix;                       // toa do diem vao (co dau, co the am do padding)
    reg [11:0]        s1_wtap;                            // chi so tap trong so (chua nhan cinw)
    reg [13:0]        s1_opix;                            // chi so pixel ra
    reg [5:0]         s1_cw, s2_cw;                       // nhom kenh vao o tang S1, S2
    reg [4:0]         s1_og, s2_og, s3_og, s4_og, s5_og;  // nhom og o cac tang S1..S5
    reg               s2_inb, s3_inb, s4_inb;             // co "diem vao nam trong anh" o cac tang S2..S4
    reg [13:0]        s2_pix;                             // chi so pixel vao o tang S2
    reg [11:0]        s2_wa;                              // dia chi trong so o tang S2
    reg [14:0]        s2_oa, s3_oa, s4_oa, s5_oa;         // dia chi ghi o cac tang S2..S5
    reg [16*20-1:0]   s5_psum;                            // 16 tong 8 tich, moi tong 20 bit
    reg [16*32-1:0]   acc;                                // 16 bo cong don INT32

    reg               res_v;                    // co: co ket qua cua 1 nhom og
    reg [16*32-1:0]   res;                      // 16 tong INT32 cua nhom og vua xong
    reg [14:0]        res_oa;                   // dia chi ghi cua ket qua
    reg               q1_v, q2_v, q3_v, wr_hi;  // co hop le cua Q1, Q2, Q3 va co ghi tu thu 2
    reg [16*32-1:0]   q1_sum;                   // Q1: tong + bias (INT32)
    reg [16*16-1:0]   q1_m;                     // Q1: he so M cua 16 kenh
    reg [16*6-1:0]    q1_s, q2_s;               // Q1, Q2: so bit dich S cua 16 kenh
    reg [16*48-1:0]   q2_prod;                  // Q2: tich (tong + bias) * M, 48 bit
    reg [127:0]       q3_out;                   // Q3: 16 kenh UINT8 ket qua
    reg [14:0]        q1_oa, q2_oa, q3_oa;      // dia chi ghi o cac tang Q1..Q3

    assign p_addr = pbase + {2'b00, s5_og};  // dia chi tham so = pbase + nhom og cua ket qua sap ra

    // ------------------------------------------------------------------ S4: 128 phep nhan
    // a = 9 bit co dau: anh vao (int8) mo rong dau, cac lop sau (uint8) mo rong 0.
    // ========================================================================
    // PHAN 4: MANG 128 BO NHAN (to hop, dung o tang S5)
    //     16 kenh ra x 8 kenh vao; moi kenh ra cong 8 tich thanh 1 tong 20 bit
    // ========================================================================
    reg [16*20-1:0] psum_c;                                     // 16 tong tam, moi tong 20 bit
    reg signed [19:0] t_sum;                                    // tong tam cua 1 kenh ra
    reg signed [8:0]  t_a;                                      // kich hoat mo rong 9 bit co dau
    reg signed [7:0]  t_w;                                      // trong so INT8
    integer o, i;                                               // bien chay: o = kenh ra, i = kenh vao
    always @* begin                                             // mach to hop
        psum_c = {16*20{1'b0}};                                 // xoa toan bo tong tam
        for (o = 0; o < 16; o = o + 1) begin                    // lap qua 16 kenh ra
            t_sum = 20'sd0;                                     // bat dau tong = 0
            for (i = 0; i < 8; i = i + 1) begin                 // lap qua 8 kenh vao
                t_a = {in_signed & a_r[i*8+7], a_r[i*8 +: 8]};  // mo rong dau (lop dau) hoac mo rong 0 (cac lop sau)
                t_w = w_r[(o*8+i)*8 +: 8];                      // lay trong so kenh ra o, kenh vao i
                t_sum = t_sum + t_w * t_a;                      // cong tich vao tong
            end                                                 // ket thuc vong kenh vao
            psum_c[o*20 +: 20] = t_sum;                         // luu tong cua kenh ra o
        end                                                     // ket thuc vong kenh ra
    end                                                         // ket thuc mach to hop

    // ========================================================================
    // PHAN 5: Q3 - LAM TRON, DICH PHAI VA BAO HOA (to hop)
    //     out = clamp((P + 2^(S-1)) >>> S, 0, 255); bao hoa ve 0 cung chinh la ReLU
    // ========================================================================
    reg [127:0]        q3_c;                                  // 16 kenh x 8 bit ket qua
    reg signed [47:0]  t_p, t_r;                              // tich P va ket qua sau dich
    reg [5:0]          t_s;                                   // so bit dich S
    always @* begin                                           // mach to hop
        for (o = 0; o < 16; o = o + 1) begin                  // lap qua 16 kenh
            t_p = q2_prod[o*48 +: 48];                        // lay tich 48 bit cua kenh o
            t_s = q2_s[o*6 +: 6];                             // lay so bit dich cua kenh o
            t_r = (t_p + ((48'sd1 <<< t_s) >>> 1)) >>> t_s;   // cong 2^(S-1) de lam tron roi dich phai so hoc S bit
            if (t_r < 0)          q3_c[o*8 +: 8] = 8'd0;      // am -> 0 (ReLU)
            else if (t_r > 255)   q3_c[o*8 +: 8] = 8'd255;    // lon hon 255 -> 255
            else                  q3_c[o*8 +: 8] = t_r[7:0];  // con lai giu 8 bit thap
        end                                                   // ket thuc vong for
    end                                                       // ket thuc mach to hop

    // 1 = con du lieu dang di trong pipeline
    wire pipe_busy = v1 | v2 | v3 | v4 | v4b | v5 | res_v | q1_v | q2_v | q3_v | wr_hi;

    // ========================================================================
    // PHAN 6: MACH TUAN TU CHINH
    //     Gom cac tang S0..S6, Q1..Q3 va W, moi tang cach nhau 1 chu ky clock
    // ========================================================================
    always @(posedge clk) begin                       // khoi tuan tu theo canh len clock
        if (rst) begin                                // khi reset
            run <= 1'b0; busy <= 1'b0; done <= 1'b0;  // dung bo dem, ha busy va done
            v1 <= 0; v2 <= 0; v3 <= 0; v4 <= 0; v4b <= 0; v5 <= 0;  // xoa co hop le cua cac tang S1..S5
            // xoa co hop le cua cac tang sau va ha cong ghi
            res_v <= 0; q1_v <= 0; q2_v <= 0; q3_v <= 0; wr_hi <= 0; fm_we <= 0;
        end else begin                                // khi hoat dong binh thuong
            done  <= 1'b0;                            // done chi la xung 1 chu ky
            fm_we <= 1'b0;                            // mac dinh khong ghi

            // ================================================================
            // S0 - KHOI DONG VA TANG BO DEM VONG LAP
            // ================================================================
            if (start && !busy) begin                           // co start va engine dang ranh
                busy <= 1'b1; run <= 1'b1;                      // bat busy va bat dau dem
                oh <= 0; ow <= 0; og <= 0; ky <= 0; kx <= 0; cw <= 0;  // dat moi bo dem vong lap ve 0
                khkw  <= kh * kw;                               // tinh truoc kh*kw
                coutw <= {coutg, 1'b0};                         // so tu ra moi pixel = 2 * coutg
            end else if (run) begin                             // dang dem
                if (!last_cw) cw <= cw + 6'd1;                  // tang cw neu chua het
                else begin                                      // cw da het
                    cw <= 0;                                    // quay cw ve 0
                    if (!last_kx) kx <= kx + 4'd1;              // tang kx neu chua het
                    else begin                                  // kx da het
                        kx <= 0;                                // quay kx ve 0
                        if (!last_ky) ky <= ky + 4'd1;          // tang ky neu chua het
                        else begin                              // ky da het
                            ky <= 0;                            // quay ky ve 0
                            if (!last_og) og <= og + 5'd1;      // tang og neu chua het
                            else begin                          // og da het
                                og <= 0;                        // quay og ve 0
                                if (!last_ow) ow <= ow + 7'd1;  // tang ow neu chua het
                                else begin                      // ow da het
                                    ow <= 0;                    // quay ow ve 0
                                    if (!last_oh) oh <= oh + 7'd1;  // tang oh neu chua het
                                    else run <= 1'b0;           // het hang ra cuoi -> dung bo dem
                                end                             // ket thuc nhanh ow
                            end                                 // ket thuc nhanh og
                        end                                     // ket thuc nhanh ky
                    end                                         // ket thuc nhanh kx
                end                                             // ket thuc nhanh cw
            end else if (busy && !pipe_busy && !start) begin    // bo dem da dung va pipeline da rong
                busy <= 1'b0; done <= 1'b1;                     // ha busy, phat xung done
            end                                                 // ket thuc dieu khien

            // ================================================================
            // S1..S5 - SINH DIA CHI, DOC BO NHO VA NHAN
            //     S1 toa do, S2 chi so/dia chi, S3 dia chi bo nho, S4 cho du lieu, S4b dang ky, S5 tong 8 tich
            // ================================================================
            v1 <= run;                            // S1: tang 1 hop le khi bo dem dang chay
            f1 <= tap_first; l1 <= tap_last;      // day co tap dau/cuoi vao tang 1
            // hang diem vao iy = oh + ky - ph (co the am)
            s1_iy   <= $signed({3'b000, oh}) + $signed({6'b0, ky}) - $signed({8'b0, ph});
            // cot diem vao ix = ow + kx - pw (co the am)
            s1_ix   <= $signed({3'b000, ow}) + $signed({6'b0, kx}) - $signed({8'b0, pw});
            s1_wtap <= og * khkw + ky * kw + kx;  // chi so tap = og*kh*kw + ky*kw + kx
            s1_opix <= oh * wout + ow;            // chi so pixel ra = oh*wout + ow
            s1_cw   <= cw;                        // chuyen cw sang tang S1
            s1_og   <= og;                        // chuyen og sang tang S1

            // ---------------- S2
            v2 <= v1; f2 <= f1; l2 <= l1;               // S2: day co sang tang 2
            // kiem tra diem vao nam trong anh theo hang ...
            s2_inb <= (s1_iy >= 0) && (s1_iy < $signed({3'b0, hin})) &&
                      (s1_ix >= 0) && (s1_ix < $signed({3'b0, win}));  // ... va theo cot
            s2_pix <= s1_iy[6:0] * win + s1_ix[6:0];    // chi so pixel vao = iy*win + ix
            s2_wa  <= wbase + s1_wtap * cinw + s1_cw;   // dia chi trong so = wbase + tap*cinw + cw
            s2_oa  <= s1_opix * coutw + {s1_og, 1'b0};  // dia chi ghi = pixel ra * so tu ra + 2*og
            s2_cw  <= s1_cw;                            // chuyen cw sang tang S2
            s2_og  <= s1_og;                            // chuyen og sang tang S2

            // ---------------- S3: dia chi bo nho
            v3 <= v2; f3 <= f2; l3 <= l2;                      // S3: day co sang tang 3
            // dia chi feature map = pixel*cinw + cw (ngoai bien thi doc dia chi 0)
            fm_raddr <= s2_inb ? (s2_pix * cinw + s2_cw) : 15'd0;
            w_addr   <= s2_wa;                                 // dua dia chi trong so vao ROM
            s3_inb <= s2_inb; s3_oa <= s2_oa; s3_og <= s2_og;  // chuyen co trong bien, dia chi ghi, og sang tang S3

            // ---------------- S4: du lieu bo nho co san (fm_rdata, w_data)
            v4 <= v3; f4 <= f3; l4 <= l3;                      // S4: day co sang tang 4 (cho bo nho tra du lieu)
            s4_inb <= s3_inb; s4_oa <= s3_oa; s4_og <= s3_og;  // chuyen co trong bien, dia chi ghi, og sang tang S4

            // ---------------- S4b: dang ky du lieu bo nho (pixel ngoai bien -> 0)
            v4b <= v4; f4b <= f4; l4b <= l4;   // S4b: day co sang tang 4b
            a_r <= s4_inb ? fm_rdata : 64'd0;  // dang ky du lieu feature map; diem ngoai bien thay bang 0 (padding)
            w_r <= w_data;                     // dang ky trong so
            s4b_oa <= s4_oa; s4b_og <= s4_og;  // chuyen dia chi ghi va og sang tang S4b

            // ---------------- S5: tong 8 tich cho 16 kenh ra
            v5 <= v4b; f5 <= f4b; l5 <= l4b;   // S5: day co sang tang 5
            s5_psum <= psum_c;                 // luu 16 tong 8 tich tu mang nhan
            s5_oa <= s4b_oa; s5_og <= s4b_og;  // chuyen dia chi ghi va og sang tang S5

            // ================================================================
            // S6 - CONG DON INT32
            //     Cong don qua kh*kw*cinw chu ky; o tap cuoi chep tong sang thanh ghi ket qua
            // ================================================================
            res_v <= 1'b0;                          // mac dinh chua co ket qua
            if (v5) begin                           // neu tang S5 hop le
                for (o = 0; o < 16; o = o + 1)      // lap qua 16 kenh ra
                    // tap dau: acc = tong moi; tap sau: acc = acc + tong moi
                    acc[o*32 +: 32] <= (f5 ? 32'sd0 : $signed(acc[o*32 +: 32])) + $signed(s5_psum[o*20 +: 20]);
                if (l5) begin                       // neu la tap cuoi cua nhom og
                    res_v  <= 1'b1;                 // bao co ket qua
                    res_oa <= s5_oa;                // luu dia chi ghi cua ket qua
                    for (o = 0; o < 16; o = o + 1)  // lap qua 16 kenh ra
                        // ket qua = gia tri cong don cuoi cung
                        res[o*32 +: 32] <= (f5 ? 32'sd0 : $signed(acc[o*32 +: 32])) + $signed(s5_psum[o*20 +: 20]);
                end                                 // ket thuc if tap cuoi
            end                                     // ket thuc if hop le

            // ================================================================
            // Q1..Q3 - REQUANTIZATION VE UINT8
            //     Q1 cong bias, Q2 nhan M, Q3 lam tron/dich/bao hoa (mach to hop o PHAN 5)
            // ================================================================
            q1_v <= res_v;                                        // Q1: day co hop le
            if (res_v) begin                                      // neu co ket qua moi
                q1_oa <= res_oa;                                  // chuyen dia chi ghi sang Q1
                for (o = 0; o < 16; o = o + 1) begin              // lap qua 16 kenh
                    // cong bias 32 bit cua kenh o
                    q1_sum[o*32 +: 32] <= $signed(res[o*32 +: 32]) + $signed(p_data[o*64 +: 32]);
                    q1_m[o*16 +: 16]   <= p_data[o*64+32 +: 16];  // lay he so M 16 bit cua kenh o
                    q1_s[o*6 +: 6]     <= p_data[o*64+48 +: 6];   // lay so bit dich S 6 bit cua kenh o
                end                                               // ket thuc vong for
            end                                                   // ket thuc if

            // ---------------- Q2: * M
            q2_v <= q1_v;                       // Q2: day co hop le
            if (q1_v) begin                     // neu Q1 hop le
                q2_oa <= q1_oa;                 // chuyen dia chi ghi sang Q2
                q2_s  <= q1_s;                  // chuyen so bit dich sang Q2
                for (o = 0; o < 16; o = o + 1)  // lap qua 16 kenh
                    // nhan tong (co dau) voi M (khong dau) -> 48 bit
                    q2_prod[o*48 +: 48] <= $signed(q1_sum[o*32 +: 32]) * $signed({1'b0, q1_m[o*16 +: 16]});
            end                                 // ket thuc if

            // ---------------- Q3: lam tron, dich, clamp 0..255
            q3_v <= q2_v;         // Q3: day co hop le
            if (q2_v) begin       // neu Q2 hop le
                q3_oa  <= q2_oa;  // chuyen dia chi ghi sang Q3
                q3_out <= q3_c;   // luu 16 kenh UINT8 tu mach to hop
            end                   // ket thuc if

            // ================================================================
            // W - GHI KET QUA
            //     Ghi 2 tu 64 bit lien tiep: kenh 0-7 roi kenh 8-15
            // ================================================================
            wr_hi <= 1'b0;                     // mac dinh khong ghi tu thu 2
            if (q3_v) begin                    // neu Q3 hop le: ghi tu thu nhat
                fm_we    <= 1'b1;              // bat cho phep ghi
                fm_waddr <= q3_oa;             // dia chi ghi tu thu nhat
                fm_wdata <= q3_out[63:0];      // kenh 0..7
                wr_hi    <= 1'b1;              // hen ghi tu thu 2 o chu ky sau
            end else if (wr_hi) begin          // chu ky sau: ghi tu thu 2
                fm_we    <= 1'b1;              // bat cho phep ghi
                fm_waddr <= fm_waddr + 15'd1;  // dia chi ke tiep
                fm_wdata <= q3_out[127:64];    // kenh 8..15
            end                                // ket thuc ghi
        end                                    // ket thuc nhanh hoat dong
    end                                        // ket thuc khoi tuan tu
endmodule                                      // ket thuc module lprnet_conv_engine
