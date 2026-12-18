// =============================================================================
// lprnet_pool_engine.v - Engine pooling, 2 che do:
//
//  gc_mode = 0 : MaxPool3d(kernel (1,3,3), stride (sd, sh, sw)) cua LPRNet.
//                Voi tensor 4D, MaxPool3d coi so kenh la chieu "D" -> lay cac kenh
//                0, sd, 2sd, ... roi max 3x3. Ket qua: 64 kenh (8 tu) / pixel.
//  gc_mode = 1 : Tong cua so (= AvgPool2d * dien tich) cho nhanh global-context,
//                ket qua 16 bit / kenh ghi vao bo nho GC, dong thoi tinh
//                SS = sum(A^2) (dung de chuan hoa f / mean(f^2)).
//
// Thu tu vong lap: oh -> ow -> cwo (tu ra) -> ky -> kx -> sub (0..sd-1)
// Dia chi doc : ((oh*sh+ky)*win + (ow*sw+kx))*cinw + cwo*sd + sub
// Dia chi ghi : (oh*wout+ow)*ostride + goff + cwo
// =============================================================================
// ============================================================================
// PHAN 0: THIET LAP CHUNG
// ============================================================================
`timescale 1ns / 1ps  // don vi thoi gian 1 ns, do phan giai 1 ps (chi dung khi mo phong)

// ============================================================================
// PHAN 1: KHAI BAO MODULE VA CAC CONG
//     Tham so cua lop lay tu bang lenh; cong doc feature map va cong ghi ket qua
// ============================================================================
module lprnet_pool_engine (        // khai bao engine pooling
    input  wire          clk,      // clock he thong
    input  wire          rst,      // reset tich cuc muc cao
    input  wire          start,    // xung bat dau 1 lop pooling
    input  wire          gc_mode,  // 0 = MaxPool, 1 = tong cua so cho global context
    input  wire [6:0]    win,      // chieu rong feature map vao
    input  wire [5:0]    cinw,      // so tu (8 kenh) moi pixel o dau vao
    input  wire [5:0]    ocw,   // so tu ra moi pixel can tinh
    input  wire [6:0]    hout,  // chieu cao dau ra
    input  wire [6:0]    wout,  // chieu rong dau ra
    input  wire [6:0]    ostride,   // khoang cach dia chi giua 2 pixel ra
    input  wire [5:0]    goff,           // vi tri tu bat dau cua nhanh trong RAM global context
    input  wire [3:0]    kh,             // chieu cao cua so
    input  wire [3:0]    kw,             // chieu rong cua so
    input  wire [2:0]    sh,             // buoc nhay theo chieu cao
    input  wire [2:0]    sw,             // buoc nhay theo chieu rong
    input  wire [2:0]    sd,             // buoc nhay theo kenh (MaxPool3d): 1, 2 hoac 4
    output reg           busy,           // 1 = engine dang chay
    output reg           done,           // xung 1 chu ky bao da xong lop
    output reg  [14:0]   fm_raddr,       // dia chi doc feature map nguon
    input  wire [63:0]   fm_rdata,       // du lieu doc tu feature map (8 kenh x 8 bit), tre 1 chu ky
    output reg           out_we,         // cho phep ghi ket qua
    output reg  [14:0]   out_waddr,      // dia chi ghi ket qua
    output reg  [63:0]   out_wdata_max,  // ket qua MaxPool: 8 kenh x 8 bit
    output reg  [127:0]  out_wdata_gc,   // ket qua tong cua so: 8 kenh x 16 bit
    output reg           ss_valid,       // bao ss_add hop le (chi o che do global context)
    output reg  [47:0]   ss_add          // tong binh phuong cua tu vua ghi, cong vao SS cua nhanh
);                                       // ket thuc danh sach cong
    // ========================================================================
    // PHAN 2: BO DEM VONG LAP
    //     Thu tu oh -> ow -> cwo -> ky -> kx -> sub, cac co last_* bao bien cua tung vong
    // ========================================================================
    reg        run;     // co: bo dem vong lap dang chay
    reg [6:0]  oh, ow;  // hang / cot cua diem ra
    reg [5:0]  cwo;     // tu ra hien hanh (nhom 8 kenh ra)
    reg [3:0]  ky, kx;  // hang / cot trong cua so
    reg [2:0]  sub;     // tu con trong buoc nhay kenh (0..sd-1)

    wire last_sub = (sub == sd - 3'd1);               // sub da den gia tri cuoi
    wire last_kx  = (kx == kw - 4'd1);                // kx da den cot cuoi cua cua so
    wire last_ky  = (ky == kh - 4'd1);                // ky da den hang cuoi cua cua so
    wire last_cwo = (cwo == ocw - 6'd1);              // cwo da den tu ra cuoi
    wire last_ow  = (ow == wout - 7'd1);              // ow da den cot ra cuoi
    wire last_oh  = (oh == hout - 7'd1);              // oh da den hang ra cuoi
    wire win_first = (sub == 3'd0) && (kx == 4'd0) && (ky == 4'd0);  // phan tu dau tien cua cua so (de xoa bo tich luy)
    wire win_last  = last_sub && last_kx && last_ky;  // phan tu cuoi cung cua cua so (de ghi ket qua)

    // ========================================================================
    // PHAN 3: THANH GHI PIPELINE
    //     v = hop le, f = dau cua so, l = cuoi cua so; s*_ = du lieu di kem o tung tang
    // ========================================================================
    reg        v1, v2, v3, v4, v5, o_v;  // co hop le cua cac tang S1..S5 va tang ghi SS
    reg        f1, f2, f3, f4, f5;       // co "dau cua so" di theo pipeline
    reg        l1, l2, l3, l4, l5;       // co "cuoi cua so" di theo pipeline
    reg [63:0] d_r;                 // du lieu bo nho da dang ky
    reg [2:0]  s5_sub;                          // tu con (sub) o tang S5
    reg [14:0] s5_oa;                           // dia chi ghi o tang S5
    reg [6:0]  s1_iy, s1_ix;                    // toa do diem vao (hang, cot) o tang S1
    reg [7:0]  s1_wsel, s2_wsel;                // chi so tu can doc trong pixel o tang S1, S2
    reg [13:0] s1_opix;                         // chi so pixel ra o tang S1
    reg [5:0]  s1_cwo;                          // tu ra cwo o tang S1
    reg [2:0]  s1_sub, s2_sub, s3_sub, s4_sub;  // tu con sub o cac tang S1..S4
    reg [13:0] s2_pix;                          // chi so pixel vao o tang S2
    reg [14:0] s2_oa, s3_oa, s4_oa;             // dia chi ghi o cac tang S2..S4

    reg [63:0]  acc_max;  // bo tich luy max cua cua so hien hanh (8 kenh)
    reg [127:0] acc_sum;  // bo tich luy tong cua cua so hien hanh (8 kenh x 16 bit)

    // ========================================================================
    // PHAN 4: MACH TO HOP KET HOP DU LIEU MOI VOI BO TICH LUY
    //     Tinh max moi va tong moi cho 8 kenh; voi sd = 2 hoac 4 chi lay dung lane kenh can thiet
    // ========================================================================
    reg [63:0]  max_c;                       // gia tri max moi cua 8 kenh
    reg [127:0] sum_c;                       // gia tri tong moi cua 8 kenh
    reg [7:0]   cand;                        // byte ung vien cua kenh j
    reg         cv;                          // ung vien co thuoc tu con hien hanh khong
    reg [7:0]   cur;                         // gia tri max cu cua kenh j
    integer j;                               // bien chay vong for
    always @* begin                          // mach to hop
        for (j = 0; j < 8; j = j + 1) begin  // lap qua 8 kenh cua tu ra
            // chon lane cua kenh (cwo*8+j)*sd trong tu vua doc
            case (sd)                                      // chon lane theo buoc nhay kenh sd
                // sd = 2: lay kenh chan; kenh j nam o tu con j/4, lane (2j mod 8)
                3'd2:    begin cv = (s5_sub == (j >> 2)); cand = d_r[((2*j) % 8)*8 +: 8]; end
                // sd = 4: lay kenh cach 4; kenh j nam o tu con j/2, lane (4j mod 8)
                3'd4:    begin cv = (s5_sub == (j >> 1)); cand = d_r[((4*j) % 8)*8 +: 8]; end
                // sd = 1: lay thang lane j
                default: begin cv = 1'b1;                 cand = d_r[j*8 +: 8];           end
            endcase                                        // ket thuc case
            // lane khong thuoc tu con nay -> ung vien = 0 (khong anh huong max vi du lieu >= 0)
            if (!cv) cand = 8'd0;
            cur = f5 ? 8'd0 : acc_max[j*8 +: 8];           // dau cua so thi max cu = 0, nguoc lai lay bo tich luy
            max_c[j*8 +: 8]  = (cand > cur) ? cand : cur;  // max moi = lon hon giua ung vien va max cu
            // tong moi = tong cu (0 neu dau cua so) + byte vua doc
            sum_c[j*16 +: 16] = (f5 ? 16'd0 : acc_sum[j*16 +: 16]) + {8'd0, d_r[j*8 +: 8]};
        end                                                // ket thuc vong for
    end                                                    // ket thuc mach to hop

    // ========================================================================
    // PHAN 5: TONG BINH PHUONG CHO SS
    //     sq_c = tong 8 binh phuong cua tu global context vua ghi
    // ========================================================================
    reg [47:0] sq_c;                   // tong binh phuong 48 bit
    always @* begin                    // mach to hop
        sq_c = 48'd0;                  // khoi tao 0
        for (j = 0; j < 8; j = j + 1)  // lap qua 8 kenh
            // cong binh phuong tong cua so cua kenh j
            sq_c = sq_c + out_wdata_gc[j*16 +: 16] * out_wdata_gc[j*16 +: 16];
    end                                // ket thuc mach to hop

    wire pipe_busy = v1 | v2 | v3 | v4 | v5 | o_v | out_we;  // 1 = con du lieu dang di trong pipeline

    // ========================================================================
    // PHAN 6: MACH TUAN TU CHINH
    //     Dieu khien bat dau/ket thuc, tang bo dem vong lap va day du lieu qua cac tang S1..S7
    // ========================================================================
    always @(posedge clk) begin                                 // khoi tuan tu theo canh len clock
        if (rst) begin                                          // khi reset
            run <= 0; busy <= 0; done <= 0;                     // dung bo dem, ha busy va done
            // xoa moi co hop le cua pipeline
            v1 <= 0; v2 <= 0; v3 <= 0; v4 <= 0; v5 <= 0; o_v <= 0; out_we <= 0; ss_valid <= 0;
        end else begin                                          // khi hoat dong binh thuong
            done <= 1'b0;                                       // done chi la xung 1 chu ky
            if (start && !busy) begin                           // co start va engine dang ranh
                busy <= 1'b1; run <= 1'b1;                      // bat busy va bat dau dem
                oh <= 0; ow <= 0; cwo <= 0; ky <= 0; kx <= 0; sub <= 0;  // dat moi bo dem vong lap ve 0
            end else if (run) begin                             // dang dem
                if (!last_sub) sub <= sub + 3'd1;               // tang sub neu chua het
                else begin                                      // sub da het
                    sub <= 0;                                   // quay sub ve 0
                    if (!last_kx) kx <= kx + 4'd1;              // tang kx neu chua het
                    else begin                                  // kx da het
                        kx <= 0;                                // quay kx ve 0
                        if (!last_ky) ky <= ky + 4'd1;          // tang ky neu chua het
                        else begin                              // ky da het
                            ky <= 0;                            // quay ky ve 0
                            if (!last_cwo) cwo <= cwo + 6'd1;   // tang cwo neu chua het
                            else begin                          // cwo da het
                                cwo <= 0;                       // quay cwo ve 0
                                if (!last_ow) ow <= ow + 7'd1;  // tang ow neu chua het
                                else begin                      // ow da het
                                    ow <= 0;                    // quay ow ve 0
                                    if (!last_oh) oh <= oh + 7'd1;  // tang oh neu chua het
                                    else run <= 1'b0;           // het hang ra cuoi -> dung bo dem
                                end                             // ket thuc nhanh ow
                            end                                 // ket thuc nhanh cwo
                        end                                     // ket thuc nhanh ky
                    end                                         // ket thuc nhanh kx
                end                                             // ket thuc nhanh sub
            end else if (busy && !pipe_busy && !start) begin    // bo dem da dung va pipeline da rong
                busy <= 1'b0; done <= 1'b1;                     // ha busy, phat xung done
            end                                                 // ket thuc dieu khien

            // S1
            v1 <= run; f1 <= win_first; l1 <= win_last;  // S1: day co hop le/dau/cuoi vao tang 1
            s1_iy   <= oh * sh + ky;                     // hang diem vao = oh*sh + ky
            s1_ix   <= ow * sw + kx;                     // cot diem vao = ow*sw + kx
            s1_wsel <= cwo * sd + sub;                   // tu can doc trong pixel = cwo*sd + sub
            s1_opix <= oh * wout + ow;                   // chi so pixel ra = oh*wout + ow
            s1_cwo  <= cwo;                              // chuyen cwo sang tang S1
            s1_sub  <= sub;                              // chuyen sub sang tang S1
            // S2
            v2 <= v1; f2 <= f1; l2 <= l1;                  // S2: day co sang tang 2
            s2_pix  <= s1_iy * win + s1_ix;                // chi so pixel vao = iy*win + ix
            s2_oa   <= s1_opix * ostride + goff + s1_cwo;  // dia chi ghi = pixel ra * ostride + goff + cwo
            s2_wsel <= s1_wsel;                            // chuyen chi so tu sang tang S2
            s2_sub  <= s1_sub;                             // chuyen sub sang tang S2
            // S3: dia chi bo nho
            v3 <= v2; f3 <= f2; l3 <= l2;         // S3: day co sang tang 3
            fm_raddr <= s2_pix * cinw + s2_wsel;  // dia chi doc feature map = pixel*cinw + tu
            s3_oa  <= s2_oa;                      // chuyen dia chi ghi sang tang S3
            s3_sub <= s2_sub;                     // chuyen sub sang tang S3
            // S4: du lieu co san
            v4 <= v3; f4 <= f3; l4 <= l3;  // S4: day co sang tang 4 (cho RAM tra du lieu)
            s4_oa  <= s3_oa;               // chuyen dia chi ghi sang tang S4
            s4_sub <= s3_sub;              // chuyen sub sang tang S4
            // S5: dang ky du lieu bo nho
            v5 <= v4; f5 <= f4; l5 <= l4;  // S5: day co sang tang 5
            d_r    <= fm_rdata;            // dang ky du lieu RAM (cat duong timing)
            s5_oa  <= s4_oa;               // chuyen dia chi ghi sang tang S5
            s5_sub <= s4_sub;              // chuyen sub sang tang S5
            // S6: tich luy, ghi khi het cua so
            o_v    <= 1'b0;                    // mac dinh khong co yeu cau tinh SS
            out_we <= 1'b0;                    // mac dinh khong ghi
            if (v5) begin                      // neu tang S5 hop le
                acc_max <= max_c;              // cap nhat bo tich luy max
                acc_sum <= sum_c;              // cap nhat bo tich luy tong
                if (l5) begin                  // neu la phan tu cuoi cua cua so
                    out_we        <= 1'b1;     // ghi ket qua
                    out_waddr     <= s5_oa;    // dia chi ghi
                    out_wdata_max <= max_c;    // du lieu MaxPool
                    out_wdata_gc  <= sum_c;    // du lieu tong cua so
                    o_v           <= gc_mode;  // o che do global context thi tinh SS o chu ky sau
                end                            // ket thuc if cuoi cua so
            end                                // ket thuc if hop le
            // S7: SS += sum(A^2)
            ss_valid <= o_v;   // S7: bao ss_add hop le
            ss_add   <= sq_c;  // tong binh phuong cua tu vua ghi
        end                    // ket thuc nhanh hoat dong
    end                        // ket thuc khoi tuan tu
endmodule                      // ket thuc module lprnet_pool_engine
