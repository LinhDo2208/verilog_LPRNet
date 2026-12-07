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
`timescale 1ns / 1ps

module lprnet_pool_engine (
    input  wire          clk,
    input  wire          rst,
    input  wire          start,
    input  wire          gc_mode,
    input  wire [6:0]    win,
    input  wire [5:0]    cinw,      // so tu (8 kenh) moi pixel o dau vao
    input  wire [5:0]    ocw,       // so tu ra moi pixel can tinh
    input  wire [6:0]    hout,
    input  wire [6:0]    wout,
    input  wire [6:0]    ostride,   // khoang cach dia chi giua 2 pixel ra
    input  wire [5:0]    goff,
    input  wire [3:0]    kh,
    input  wire [3:0]    kw,
    input  wire [2:0]    sh,
    input  wire [2:0]    sw,
    input  wire [2:0]    sd,
    output reg           busy,
    output reg           done,
    output reg  [14:0]   fm_raddr,
    input  wire [63:0]   fm_rdata,
    output reg           out_we,
    output reg  [14:0]   out_waddr,
    output reg  [63:0]   out_wdata_max,
    output reg  [127:0]  out_wdata_gc,
    output reg           ss_valid,
    output reg  [47:0]   ss_add
);
    reg        run;
    reg [6:0]  oh, ow;
    reg [5:0]  cwo;
    reg [3:0]  ky, kx;
    reg [2:0]  sub;

    wire last_sub = (sub == sd - 3'd1);
    wire last_kx  = (kx == kw - 4'd1);
    wire last_ky  = (ky == kh - 4'd1);
    wire last_cwo = (cwo == ocw - 6'd1);
    wire last_ow  = (ow == wout - 7'd1);
    wire last_oh  = (oh == hout - 7'd1);
    wire win_first = (sub == 3'd0) && (kx == 4'd0) && (ky == 4'd0);
    wire win_last  = last_sub && last_kx && last_ky;

    reg        v1, v2, v3, v4, v5, o_v;
    reg        f1, f2, f3, f4, f5;
    reg        l1, l2, l3, l4, l5;
    reg [63:0] d_r;                 // du lieu bo nho da dang ky
    reg [2:0]  s5_sub;
    reg [14:0] s5_oa;
    reg [6:0]  s1_iy, s1_ix;
    reg [7:0]  s1_wsel, s2_wsel;
    reg [13:0] s1_opix;
    reg [5:0]  s1_cwo;
    reg [2:0]  s1_sub, s2_sub, s3_sub, s4_sub;
    reg [13:0] s2_pix;
    reg [14:0] s2_oa, s3_oa, s4_oa;

    reg [63:0]  acc_max;
    reg [127:0] acc_sum;

    // ---------------- S4: ket hop du lieu moi doc vao bo tich luy
    reg [63:0]  max_c;
    reg [127:0] sum_c;
    reg [7:0]   cand;
    reg         cv;
    reg [7:0]   cur;
    integer j;
    always @* begin
        for (j = 0; j < 8; j = j + 1) begin
            // chon lane cua kenh (cwo*8+j)*sd trong tu vua doc
            case (sd)
                3'd2:    begin cv = (s5_sub == (j >> 2)); cand = d_r[((2*j) % 8)*8 +: 8]; end
                3'd4:    begin cv = (s5_sub == (j >> 1)); cand = d_r[((4*j) % 8)*8 +: 8]; end
                default: begin cv = 1'b1;                 cand = d_r[j*8 +: 8];           end
            endcase
            if (!cv) cand = 8'd0;
            cur = f5 ? 8'd0 : acc_max[j*8 +: 8];
            max_c[j*8 +: 8]  = (cand > cur) ? cand : cur;
            sum_c[j*16 +: 16] = (f5 ? 16'd0 : acc_sum[j*16 +: 16]) + {8'd0, d_r[j*8 +: 8]};
        end
    end

    // ---------------- tong binh phuong cho SS
    reg [47:0] sq_c;
    always @* begin
        sq_c = 48'd0;
        for (j = 0; j < 8; j = j + 1)
            sq_c = sq_c + out_wdata_gc[j*16 +: 16] * out_wdata_gc[j*16 +: 16];
    end

    wire pipe_busy = v1 | v2 | v3 | v4 | v5 | o_v | out_we;

    always @(posedge clk) begin
        if (rst) begin
            run <= 0; busy <= 0; done <= 0;
            v1 <= 0; v2 <= 0; v3 <= 0; v4 <= 0; v5 <= 0; o_v <= 0; out_we <= 0; ss_valid <= 0;
        end else begin
            done <= 1'b0;
            if (start && !busy) begin
                busy <= 1'b1; run <= 1'b1;
                oh <= 0; ow <= 0; cwo <= 0; ky <= 0; kx <= 0; sub <= 0;
            end else if (run) begin
                if (!last_sub) sub <= sub + 3'd1;
                else begin
                    sub <= 0;
                    if (!last_kx) kx <= kx + 4'd1;
                    else begin
                        kx <= 0;
                        if (!last_ky) ky <= ky + 4'd1;
                        else begin
                            ky <= 0;
                            if (!last_cwo) cwo <= cwo + 6'd1;
                            else begin
                                cwo <= 0;
                                if (!last_ow) ow <= ow + 7'd1;
                                else begin
                                    ow <= 0;
                                    if (!last_oh) oh <= oh + 7'd1;
                                    else run <= 1'b0;
                                end
                            end
                        end
                    end
                end
            end else if (busy && !pipe_busy && !start) begin
                busy <= 1'b0; done <= 1'b1;
            end

            // S1
            v1 <= run; f1 <= win_first; l1 <= win_last;
            s1_iy   <= oh * sh + ky;
            s1_ix   <= ow * sw + kx;
            s1_wsel <= cwo * sd + sub;
            s1_opix <= oh * wout + ow;
            s1_cwo  <= cwo;
            s1_sub  <= sub;
            // S2
            v2 <= v1; f2 <= f1; l2 <= l1;
            s2_pix  <= s1_iy * win + s1_ix;
            s2_oa   <= s1_opix * ostride + goff + s1_cwo;
            s2_wsel <= s1_wsel;
            s2_sub  <= s1_sub;
            // S3: dia chi bo nho
            v3 <= v2; f3 <= f2; l3 <= l2;
            fm_raddr <= s2_pix * cinw + s2_wsel;
            s3_oa  <= s2_oa;
            s3_sub <= s2_sub;
            // S4: du lieu co san
            v4 <= v3; f4 <= f3; l4 <= l3;
            s4_oa  <= s3_oa;
            s4_sub <= s3_sub;
            // S5: dang ky du lieu bo nho
            v5 <= v4; f5 <= f4; l5 <= l4;
            d_r    <= fm_rdata;
            s5_oa  <= s4_oa;
            s5_sub <= s4_sub;
            // S6: tich luy, ghi khi het cua so
            o_v    <= 1'b0;
            out_we <= 1'b0;
            if (v5) begin
                acc_max <= max_c;
                acc_sum <= sum_c;
                if (l5) begin
                    out_we        <= 1'b1;
                    out_waddr     <= s5_oa;
                    out_wdata_max <= max_c;
                    out_wdata_gc  <= sum_c;
                    o_v           <= gc_mode;
                end
            end
            // S7: SS += sum(A^2)
            ss_valid <= o_v;
            ss_add   <= sq_c;
        end
    end
endmodule
