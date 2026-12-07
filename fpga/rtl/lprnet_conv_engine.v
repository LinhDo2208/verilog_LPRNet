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
`timescale 1ns / 1ps

module lprnet_conv_engine (
    input  wire          clk,
    input  wire          rst,
    input  wire          start,
    // cau hinh lop (giu on dinh trong suot lop)
    input  wire          in_signed,
    input  wire [6:0]    hin,
    input  wire [6:0]    win,
    input  wire [5:0]    cinw,
    input  wire [6:0]    hout,
    input  wire [6:0]    wout,
    input  wire [4:0]    coutg,
    input  wire [3:0]    kh,
    input  wire [3:0]    kw,
    input  wire [1:0]    ph,
    input  wire [1:0]    pw,
    input  wire [11:0]   wbase,
    input  wire [6:0]    pbase,
    output reg           busy,
    output reg           done,
    // doc feature map nguon (tre 1 chu ky)
    output reg  [14:0]   fm_raddr,
    input  wire [63:0]   fm_rdata,
    // ROM trong so (tre 1 chu ky)
    output reg  [11:0]   w_addr,
    input  wire [1023:0] w_data,
    // ROM tham so requant (tre 1 chu ky)
    output wire [6:0]    p_addr,
    input  wire [1023:0] p_data,
    // ghi feature map dich
    output reg           fm_we,
    output reg  [14:0]   fm_waddr,
    output reg  [63:0]   fm_wdata
);
    // ------------------------------------------------------------------ S0: bo dem vong lap
    reg        run;
    reg [6:0]  oh, ow;
    reg [4:0]  og;
    reg [3:0]  ky, kx;
    reg [5:0]  cw;
    reg [7:0]  khkw;
    reg [5:0]  coutw;

    wire last_cw = (cw == cinw - 6'd1);
    wire last_kx = (kx == kw - 4'd1);
    wire last_ky = (ky == kh - 4'd1);
    wire last_og = (og == coutg - 5'd1);
    wire last_ow = (ow == wout - 7'd1);
    wire last_oh = (oh == hout - 7'd1);
    wire tap_first = (cw == 6'd0) && (kx == 4'd0) && (ky == 4'd0);
    wire tap_last  = last_cw && last_kx && last_ky;

    // ------------------------------------------------------------------ cac thanh ghi pipeline
    reg               v1, v2, v3, v4, v4b, v5;
    reg               f1, f2, f3, f4, f4b, f5;     // first (bat dau nhom og)
    reg               l1, l2, l3, l4, l4b, l5;     // last  (ket thuc nhom og)
    reg [63:0]        a_r;                         // du lieu bo nho da dang ky (cat duong timing)
    reg [1023:0]      w_r;
    reg [14:0]        s4b_oa;
    reg [4:0]         s4b_og;
    reg signed [9:0]  s1_iy, s1_ix;
    reg [11:0]        s1_wtap;
    reg [13:0]        s1_opix;
    reg [5:0]         s1_cw, s2_cw;
    reg [4:0]         s1_og, s2_og, s3_og, s4_og, s5_og;
    reg               s2_inb, s3_inb, s4_inb;
    reg [13:0]        s2_pix;
    reg [11:0]        s2_wa;
    reg [14:0]        s2_oa, s3_oa, s4_oa, s5_oa;
    reg [16*20-1:0]   s5_psum;
    reg [16*32-1:0]   acc;

    reg               res_v;
    reg [16*32-1:0]   res;
    reg [14:0]        res_oa;
    reg               q1_v, q2_v, q3_v, wr_hi;
    reg [16*32-1:0]   q1_sum;
    reg [16*16-1:0]   q1_m;
    reg [16*6-1:0]    q1_s, q2_s;
    reg [16*48-1:0]   q2_prod;
    reg [127:0]       q3_out;
    reg [14:0]        q1_oa, q2_oa, q3_oa;

    assign p_addr = pbase + {2'b00, s5_og};

    // ------------------------------------------------------------------ S4: 128 phep nhan
    // a = 9 bit co dau: anh vao (int8) mo rong dau, cac lop sau (uint8) mo rong 0.
    reg [16*20-1:0] psum_c;
    reg signed [19:0] t_sum;
    reg signed [8:0]  t_a;
    reg signed [7:0]  t_w;
    integer o, i;
    always @* begin
        psum_c = {16*20{1'b0}};
        for (o = 0; o < 16; o = o + 1) begin
            t_sum = 20'sd0;
            for (i = 0; i < 8; i = i + 1) begin
                t_a = {in_signed & a_r[i*8+7], a_r[i*8 +: 8]};
                t_w = w_r[(o*8+i)*8 +: 8];
                t_sum = t_sum + t_w * t_a;
            end
            psum_c[o*20 +: 20] = t_sum;
        end
    end

    // ------------------------------------------------------------------ Q3: lam tron + dich + clamp
    reg [127:0]        q3_c;
    reg signed [47:0]  t_p, t_r;
    reg [5:0]          t_s;
    always @* begin
        for (o = 0; o < 16; o = o + 1) begin
            t_p = q2_prod[o*48 +: 48];
            t_s = q2_s[o*6 +: 6];
            t_r = (t_p + ((48'sd1 <<< t_s) >>> 1)) >>> t_s;
            if (t_r < 0)          q3_c[o*8 +: 8] = 8'd0;
            else if (t_r > 255)   q3_c[o*8 +: 8] = 8'd255;
            else                  q3_c[o*8 +: 8] = t_r[7:0];
        end
    end

    wire pipe_busy = v1 | v2 | v3 | v4 | v4b | v5 | res_v | q1_v | q2_v | q3_v | wr_hi;

    always @(posedge clk) begin
        if (rst) begin
            run <= 1'b0; busy <= 1'b0; done <= 1'b0;
            v1 <= 0; v2 <= 0; v3 <= 0; v4 <= 0; v4b <= 0; v5 <= 0;
            res_v <= 0; q1_v <= 0; q2_v <= 0; q3_v <= 0; wr_hi <= 0; fm_we <= 0;
        end else begin
            done  <= 1'b0;
            fm_we <= 1'b0;

            // ---------------- S0: khoi dong / tang bo dem
            if (start && !busy) begin
                busy <= 1'b1; run <= 1'b1;
                oh <= 0; ow <= 0; og <= 0; ky <= 0; kx <= 0; cw <= 0;
                khkw  <= kh * kw;
                coutw <= {coutg, 1'b0};
            end else if (run) begin
                if (!last_cw) cw <= cw + 6'd1;
                else begin
                    cw <= 0;
                    if (!last_kx) kx <= kx + 4'd1;
                    else begin
                        kx <= 0;
                        if (!last_ky) ky <= ky + 4'd1;
                        else begin
                            ky <= 0;
                            if (!last_og) og <= og + 5'd1;
                            else begin
                                og <= 0;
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

            // ---------------- S1
            v1 <= run;
            f1 <= tap_first; l1 <= tap_last;
            s1_iy   <= $signed({3'b000, oh}) + $signed({6'b0, ky}) - $signed({8'b0, ph});
            s1_ix   <= $signed({3'b000, ow}) + $signed({6'b0, kx}) - $signed({8'b0, pw});
            s1_wtap <= og * khkw + ky * kw + kx;
            s1_opix <= oh * wout + ow;
            s1_cw   <= cw;
            s1_og   <= og;

            // ---------------- S2
            v2 <= v1; f2 <= f1; l2 <= l1;
            s2_inb <= (s1_iy >= 0) && (s1_iy < $signed({3'b0, hin})) &&
                      (s1_ix >= 0) && (s1_ix < $signed({3'b0, win}));
            s2_pix <= s1_iy[6:0] * win + s1_ix[6:0];
            s2_wa  <= wbase + s1_wtap * cinw + s1_cw;
            s2_oa  <= s1_opix * coutw + {s1_og, 1'b0};
            s2_cw  <= s1_cw;
            s2_og  <= s1_og;

            // ---------------- S3: dia chi bo nho
            v3 <= v2; f3 <= f2; l3 <= l2;
            fm_raddr <= s2_inb ? (s2_pix * cinw + s2_cw) : 15'd0;
            w_addr   <= s2_wa;
            s3_inb <= s2_inb; s3_oa <= s2_oa; s3_og <= s2_og;

            // ---------------- S4: du lieu bo nho co san (fm_rdata, w_data)
            v4 <= v3; f4 <= f3; l4 <= l3;
            s4_inb <= s3_inb; s4_oa <= s3_oa; s4_og <= s3_og;

            // ---------------- S4b: dang ky du lieu bo nho (pixel ngoai bien -> 0)
            v4b <= v4; f4b <= f4; l4b <= l4;
            a_r <= s4_inb ? fm_rdata : 64'd0;
            w_r <= w_data;
            s4b_oa <= s4_oa; s4b_og <= s4_og;

            // ---------------- S5: tong 8 tich cho 16 kenh ra
            v5 <= v4b; f5 <= f4b; l5 <= l4b;
            s5_psum <= psum_c;
            s5_oa <= s4b_oa; s5_og <= s4b_og;

            // ---------------- S6: cong don
            res_v <= 1'b0;
            if (v5) begin
                for (o = 0; o < 16; o = o + 1)
                    acc[o*32 +: 32] <= (f5 ? 32'sd0 : $signed(acc[o*32 +: 32])) + $signed(s5_psum[o*20 +: 20]);
                if (l5) begin
                    res_v  <= 1'b1;
                    res_oa <= s5_oa;
                    for (o = 0; o < 16; o = o + 1)
                        res[o*32 +: 32] <= (f5 ? 32'sd0 : $signed(acc[o*32 +: 32])) + $signed(s5_psum[o*20 +: 20]);
                end
            end

            // ---------------- Q1: + bias (p_data dang chua tham so cua nhom vua xong)
            q1_v <= res_v;
            if (res_v) begin
                q1_oa <= res_oa;
                for (o = 0; o < 16; o = o + 1) begin
                    q1_sum[o*32 +: 32] <= $signed(res[o*32 +: 32]) + $signed(p_data[o*64 +: 32]);
                    q1_m[o*16 +: 16]   <= p_data[o*64+32 +: 16];
                    q1_s[o*6 +: 6]     <= p_data[o*64+48 +: 6];
                end
            end

            // ---------------- Q2: * M
            q2_v <= q1_v;
            if (q1_v) begin
                q2_oa <= q1_oa;
                q2_s  <= q1_s;
                for (o = 0; o < 16; o = o + 1)
                    q2_prod[o*48 +: 48] <= $signed(q1_sum[o*32 +: 32]) * $signed({1'b0, q1_m[o*16 +: 16]});
            end

            // ---------------- Q3: lam tron, dich, clamp 0..255
            q3_v <= q2_v;
            if (q2_v) begin
                q3_oa  <= q2_oa;
                q3_out <= q3_c;
            end

            // ---------------- W: ghi 2 tu 64 bit
            wr_hi <= 1'b0;
            if (q3_v) begin
                fm_we    <= 1'b1;
                fm_waddr <= q3_oa;
                fm_wdata <= q3_out[63:0];
                wr_hi    <= 1'b1;
            end else if (wr_hi) begin
                fm_we    <= 1'b1;
                fm_waddr <= fm_waddr + 15'd1;
                fm_wdata <= q3_out[127:64];
            end
        end
    end
endmodule
