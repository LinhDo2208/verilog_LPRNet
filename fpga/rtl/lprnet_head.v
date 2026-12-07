// =============================================================================
// lprnet_head.v - Phan "global context + container + mean + argmax + CTC"
//
// Trong LPRNet goc:
//   f_g  = AvgPool(feature_g)              (g = 0..3)
//   x_g  = f_g / mean(f_g^2)
//   y    = Conv1x1(cat(x_0..x_3)) ; logits = mean_h(y)    (38 lop x 18 buoc)
// Vi conv 1x1 la tuyen tinh nen:
//   logits[c,w] = b[c] + sum_g  K_g / SS_g * P_g[c,w]
//   P_g[c,w]    = sum_h sum_k Wq[c,k] * A_g[k,h,w]   (A = tong cua so, so nguyen)
// Phan cung:
//   1) R_g = min(Kfix_g / SS_g, 2^31-1)       (4 phep chia 64/48 bit, tuan tu)
//   2) Voi moi w (18), nhom lop cg (3 x 16 lop), nhanh g (4):
//        P[16] = sum_h sum_k ...                (16 lop x 8 kenh moi chu ky)
//        lacc[o] += (P[o] * R_g) >>> SH_g
//   3) logit = sat32(lacc) -> ghi RAM logits, argmax theo lop
//   4) Giai ma CTC greedy (bo lap, bo blank = 37)
//
// ROM tham so head (64 x 64 bit, file HP_FILE):
//   0..47 : HB[c] (bias da nhan 2^L), 48..51 : Kfix_g, 52..55 : SH_g
// =============================================================================
`timescale 1ns / 1ps

module lprnet_head #(
    parameter HP_FILE = "lprnet_head_p.mem"
) (
    input  wire          clk,
    input  wire          rst,
    input  wire          start,
    input  wire [47:0]   ss0,
    input  wire [47:0]   ss1,
    input  wire [47:0]   ss2,
    input  wire [47:0]   ss3,
    output reg           busy,
    output reg           done,
    // bo nho global-context (tre 1 chu ky)
    output reg  [12:0]   gc_raddr,
    input  wire [127:0]  gc_rdata,
    // ROM trong so head (tre 1 chu ky)
    output reg  [7:0]    hw_addr,
    input  wire [1023:0] hw_data,
    // ghi logits: dia chi = w*64 + c
    output reg           lg_we,
    output reg  [10:0]   lg_waddr,
    output reg  [31:0]   lg_wdata,
    // ket qua
    output reg  [18*6-1:0] idx_flat,   // argmax tai moi buoc w
    output reg  [18*6-1:0] dec_flat,   // chuoi da giai ma (chi so ky tu)
    output reg  [4:0]      dec_len
);
    localparam BLANK = 6'd37;
    localparam NCLS  = 6'd38;
    localparam GCW   = 7'd62;

    // ROM tham so nho (doc khong dong bo -> LUTRAM)
    reg [63:0] hp [0:63];
    initial $readmemh(HP_FILE, hp);
    reg  [5:0]  hp_addr;
    wire [63:0] hp_data = hp[hp_addr];

    localparam H_IDLE = 4'd0, H_DIV0 = 4'd1, H_DIV1 = 4'd2, H_DIV2 = 4'd3, H_INIT = 4'd4,
               H_MAC  = 4'd5, H_MACW = 4'd6, H_SCL0 = 4'd7, H_SCL1 = 4'd8, H_SCL2 = 4'd9,
               H_FIN  = 4'd10, H_CTC = 4'd11;
    reg [3:0] st;

    // ---------------- phep chia
    reg [63:0] num, quo;
    reg [48:0] rem;
    reg [47:0] den;
    reg [6:0]  bitc;
    reg [1:0]  g;
    reg [31:0] R0, R1, R2, R3;
    reg [5:0]  SH0, SH1, SH2, SH3;
    reg [47:0] ss_sel;
    always @* begin
        case (g)
            2'd0: ss_sel = ss0;
            2'd1: ss_sel = ss1;
            2'd2: ss_sel = ss2;
            default: ss_sel = ss3;
        endcase
    end
    wire [48:0] rem_sh  = {rem[47:0], num[63]};
    wire        rem_ge  = (rem_sh >= {1'b0, den});

    reg [31:0] r_cur;
    reg [5:0]  sh_cur;
    always @* begin
        case (g)
            2'd0: begin r_cur = R0; sh_cur = SH0; end
            2'd1: begin r_cur = R1; sh_cur = SH1; end
            2'd2: begin r_cur = R2; sh_cur = SH2; end
            default: begin r_cur = R3; sh_cur = SH3; end
        endcase
    end

    // ---------------- thong tin cac nhanh: offset tu va so tu
    reg [5:0] goff, gnw;
    always @* begin
        case (g)
            2'd0: begin goff = 6'd0;  gnw = 6'd8;  end
            2'd1: begin goff = 6'd8;  gnw = 6'd16; end
            2'd2: begin goff = 6'd24; gnw = 6'd32; end
            default: begin goff = 6'd56; gnw = 6'd6; end
        endcase
    end

    // ---------------- vong lap MAC
    reg [4:0]  w;        // 0..17
    reg [1:0]  cg;       // 0..2
    reg [1:0]  h;        // 0..3
    reg [5:0]  gw;       // 0..gnw-1
    reg        issuing;
    reg        v1, v2, v2b, v3, f1, f2, f2b, f3;
    reg [127:0]  gc_r;                // du lieu bo nho da dang ky
    reg [1023:0] hw_r;
    reg [16*28-1:0] p3;
    reg [16*40-1:0] P;
    reg [16*64-1:0] lacc;
    reg [4:0]  o;
    reg signed [72:0] prod;
    reg signed [72:0] prod2;

    // tich 16 lop x 8 kenh: Wh (int8) * A (uint16)
    reg [16*28-1:0] psum_c;
    reg signed [27:0] t_s;
    reg signed [7:0]  t_w;
    reg signed [16:0] t_a;
    integer k, i;
    always @* begin
        for (k = 0; k < 16; k = k + 1) begin
            t_s = 28'sd0;
            for (i = 0; i < 8; i = i + 1) begin
                t_w = hw_r[(k*8+i)*8 +: 8];
                t_a = {1'b0, gc_r[i*16 +: 16]};
                t_s = t_s + t_w * t_a;
            end
            psum_c[k*28 +: 28] = t_s;
        end
    end

    // argmax
    reg signed [31:0] best;
    reg [5:0]         bidx;
    wire [5:0]        cls = {cg, 4'b0} + o;
    wire signed [63:0] lcur = lacc[o*64 +: 64];
    wire signed [31:0] lsat = (lcur > 64'sd2147483647)  ? 32'sh7fffffff :
                              (lcur < -64'sd2147483648) ? 32'sh80000000 : lcur[31:0];
    // CTC
    reg [5:0] prev;
    wire [5:0] cur_idx = idx_flat[w*6 +: 6];

    always @(posedge clk) begin
        if (rst) begin
            st <= H_IDLE; busy <= 0; done <= 0; lg_we <= 0;
            v1 <= 0; v2 <= 0; v2b <= 0; v3 <= 0; issuing <= 0;
        end else begin
            done  <= 1'b0;
            lg_we <= 1'b0;

            // pipeline MAC (chay song song voi FSM)
            v2 <= v1; f2 <= f1;
            v2b <= v2; f2b <= f2;
            gc_r <= gc_rdata; hw_r <= hw_data;
            v3 <= v2b; f3 <= f2b;
            p3 <= psum_c;
            if (v3)
                for (k = 0; k < 16; k = k + 1)
                    P[k*40 +: 40] <= (f3 ? 40'sd0 : $signed(P[k*40 +: 40])) + $signed(p3[k*28 +: 28]);
            v1 <= 1'b0;

            case (st)
            H_IDLE: if (start) begin
                busy <= 1'b1; g <= 2'd0; st <= H_DIV0;
            end
            // ---- R_g = Kfix_g / SS_g
            H_DIV0: begin
                hp_addr <= 6'd48 + g;   // Kfix
                st <= H_DIV1;
            end
            H_DIV1: begin
                num <= hp_data; den <= ss_sel; rem <= 49'd0; quo <= 64'd0; bitc <= 7'd0;
                hp_addr <= 6'd52 + g;   // SH
                st <= H_DIV2;
            end
            H_DIV2: begin
                if (bitc == 7'd0) begin
                    case (g)
                        2'd0: SH0 <= hp_data[5:0];
                        2'd1: SH1 <= hp_data[5:0];
                        2'd2: SH2 <= hp_data[5:0];
                        default: SH3 <= hp_data[5:0];
                    endcase
                end
                if (bitc != 7'd64) begin
                    num  <= {num[62:0], 1'b0};
                    rem  <= rem_ge ? (rem_sh - {1'b0, den}) : rem_sh;
                    quo  <= {quo[62:0], rem_ge};
                    bitc <= bitc + 7'd1;
                end else begin
                    case (g)
                        2'd0: R0 <= (den == 0) ? 32'd0 : (quo > 64'h7fffffff) ? 32'h7fffffff : quo[31:0];
                        2'd1: R1 <= (den == 0) ? 32'd0 : (quo > 64'h7fffffff) ? 32'h7fffffff : quo[31:0];
                        2'd2: R2 <= (den == 0) ? 32'd0 : (quo > 64'h7fffffff) ? 32'h7fffffff : quo[31:0];
                        default: R3 <= (den == 0) ? 32'd0 : (quo > 64'h7fffffff) ? 32'h7fffffff : quo[31:0];
                    endcase
                    if (g == 2'd3) begin
                        w <= 5'd0; cg <= 2'd0; o <= 5'd0; st <= H_INIT;
                        hp_addr <= 6'd0;
                    end else begin
                        g <= g + 2'd1; st <= H_DIV0;
                    end
                end
            end
            // ---- lacc[o] = HB[cg*16+o]
            H_INIT: begin
                lacc[o*64 +: 64] <= hp_data;
                if (o == 5'd15) begin
                    o <= 5'd0; g <= 2'd0; h <= 2'd0; gw <= 6'd0; issuing <= 1'b1; st <= H_MAC;
                end else begin
                    o <= o + 5'd1;
                    hp_addr <= {cg, 4'b0} + o + 6'd1;
                end
            end
            // ---- P = sum_h sum_k Wh * A  (nhanh g)
            H_MAC: begin
                if (issuing) begin
                    gc_raddr <= ({2'b0, h} * 5'd18 + w) * GCW + goff + gw;
                    hw_addr  <= cg * GCW + goff + gw;
                    v1 <= 1'b1;
                    f1 <= (h == 2'd0) && (gw == 6'd0);
                    if (gw == gnw - 6'd1) begin
                        gw <= 6'd0;
                        if (h == 2'd3) issuing <= 1'b0;
                        else h <= h + 2'd1;
                    end else gw <= gw + 6'd1;
                end else if (!v1 && !v2 && !v2b && !v3) begin
                    st <= H_MACW;
                end
            end
            H_MACW: begin           // P da on dinh
                o <= 5'd0; st <= H_SCL0;
            end
            // ---- lacc[o] += (P[o]*R_g) >>> SH_g   (3 chu ky / lop, de dat timing)
            H_SCL0: begin
                prod <= $signed(P[o*40 +: 40]) * $signed({1'b0, r_cur});
                st <= H_SCL1;
            end
            H_SCL1: begin
                prod2 <= prod;
                st <= H_SCL2;
            end
            H_SCL2: begin
                lacc[o*64 +: 64] <= $signed(lacc[o*64 +: 64]) + (prod2 >>> sh_cur);
                if (o == 5'd15) begin
                    o <= 5'd0;
                    if (g == 2'd3) st <= H_FIN;
                    else begin
                        g <= g + 2'd1; h <= 2'd0; gw <= 6'd0; issuing <= 1'b1; st <= H_MAC;
                    end
                end else begin
                    o <= o + 5'd1; st <= H_SCL0;
                end
            end
            // ---- bao hoa 32 bit, ghi logits, argmax
            H_FIN: begin
                if (cls < NCLS) begin
                    lg_we    <= 1'b1;
                    lg_waddr <= {w, cls};
                    lg_wdata <= lsat;
                    if (cls == 6'd0 || lsat > best) begin
                        best <= lsat; bidx <= cls;
                    end
                end
                if (o == 5'd15) begin
                    o <= 5'd0;
                    if (cg == 2'd2) begin
                        idx_flat[w*6 +: 6] <= (bidx_final(cls, lsat, best, bidx));
                        cg <= 2'd0;
                        if (w == 5'd17) begin
                            w <= 5'd0; prev <= BLANK; dec_len <= 5'd0; dec_flat <= 0; st <= H_CTC;
                        end else begin
                            w <= w + 5'd1; hp_addr <= 6'd0; st <= H_INIT;
                        end
                    end else begin
                        cg <= cg + 2'd1; hp_addr <= {cg + 2'd1, 4'b0}; st <= H_INIT;
                    end
                end else o <= o + 5'd1;
            end
            // ---- giai ma CTC greedy
            H_CTC: begin
                if (cur_idx != prev && cur_idx != BLANK) begin
                    dec_flat[dec_len*6 +: 6] <= cur_idx;
                    dec_len <= dec_len + 5'd1;
                end
                prev <= cur_idx;
                if (w == 5'd17) begin
                    busy <= 1'b0; done <= 1'b1; st <= H_IDLE;
                end else w <= w + 5'd1;
            end
            default: st <= H_IDLE;
            endcase
        end
    end

    // argmax cuoi cung (tinh ca phan tu dang xet o chu ky nay, vi best/bidx cap nhat tre 1 nhip)
    function [5:0] bidx_final;
        input [5:0]        c;
        input signed [31:0] l;
        input signed [31:0] b;
        input [5:0]        bi;
        begin
            if (c < NCLS && (c == 6'd0 || l > b)) bidx_final = c;
            else bidx_final = bi;
        end
    endfunction
endmodule
