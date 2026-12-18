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
// ============================================================================
// PHAN 0: THIET LAP CHUNG
// ============================================================================
`timescale 1ns / 1ps  // don vi thoi gian 1 ns, do phan giai 1 ps (chi dung khi mo phong)

// ============================================================================
// PHAN 1: KHAI BAO MODULE VA CAC CONG
//     Dau vao: 4 tong binh phuong SS, RAM global context, ROM trong so Head. Dau ra: logits, argmax, chuoi
// ============================================================================
module lprnet_head #(                        // khai bao khoi Head, co tham so
    parameter HP_FILE = "lprnet_head_p.mem"  // file .mem chua hang so Head (HB, Kfix, SH)
) (                                          // ket thuc tham so, bat dau danh sach cong
    input  wire          clk,                // clock he thong
    input  wire          rst,                // reset tich cuc muc cao
    input  wire          start,              // xung bat dau chay khoi Head
    input  wire [47:0]   ss0,                // tong binh phuong SS cua nhanh 0
    input  wire [47:0]   ss1,                // tong binh phuong SS cua nhanh 1
    input  wire [47:0]   ss2,                // tong binh phuong SS cua nhanh 2
    input  wire [47:0]   ss3,                // tong binh phuong SS cua nhanh 3
    output reg           busy,               // 1 = dang chay
    output reg           done,               // xung 1 chu ky bao da xong
    // bo nho global-context (tre 1 chu ky)
    output reg  [12:0]   gc_raddr,  // dia chi doc RAM global context
    input  wire [127:0]  gc_rdata,  // du lieu doc: 8 kenh x 16 bit tong cua so
    // ROM trong so head (tre 1 chu ky)
    output reg  [7:0]    hw_addr,  // dia chi ROM trong so Head
    input  wire [1023:0] hw_data,  // 1 tu = 16 lop x 8 kenh x INT8
    // ghi logits: dia chi = w*64 + c
    output reg           lg_we,     // cho phep ghi RAM logits
    output reg  [10:0]   lg_waddr,  // dia chi ghi logits = {w, c}
    output reg  [31:0]   lg_wdata,  // logit INT32
    // ket qua
    output reg  [18*6-1:0] idx_flat,   // argmax tai moi buoc w
    output reg  [18*6-1:0] dec_flat,   // chuoi da giai ma (chi so ky tu)
    output reg  [4:0]      dec_len  // so ky tu cua chuoi da giai ma
);                                  // ket thuc danh sach cong
    // ========================================================================
    // PHAN 2: HANG SO, ROM THAM SO NHO VA MA TRANG THAI
    // ========================================================================
    localparam BLANK = 6'd37;  // chi so lop blank cua CTC
    localparam NCLS  = 6'd38;  // so lop ky tu (gom blank)
    localparam GCW   = 7'd62;  // so tu global context moi diem (8+16+32+6 = 62)

    // ROM tham so nho (doc khong dong bo -> LUTRAM)
    reg [63:0] hp [0:63];               // ROM 64 tu x 64 bit (doc khong dong bo -> LUTRAM)
    initial $readmemh(HP_FILE, hp);     // nap noi dung tu HP_FILE luc khoi tao
    reg  [5:0]  hp_addr;                // dia chi doc ROM tham so
    wire [63:0] hp_data = hp[hp_addr];  // du lieu doc ROM tham so (to hop)

    // ma trang thai: ranh, 3 buoc chia, khoi tao bo cong don, ...
    localparam H_IDLE = 4'd0, H_DIV0 = 4'd1, H_DIV1 = 4'd2, H_DIV2 = 4'd3, H_INIT = 4'd4,
               // ... nhan-cong, cho pipeline, 3 buoc nhan he so ...
               H_MAC  = 4'd5, H_MACW = 4'd6, H_SCL0 = 4'd7, H_SCL1 = 4'd8, H_SCL2 = 4'd9,
               H_FIN  = 4'd10, H_CTC = 4'd11;  // ... ghi logits/argmax, giai ma CTC
    reg [3:0] st;                              // thanh ghi trang thai hien hanh

    // ========================================================================
    // PHAN 3: PHEP CHIA R_g = Kfix_g / SS_g
    //     Bo chia dich-tru 64 bit, moi chu ky tinh 1 bit thuong; dung chung cho 4 nhanh
    // ========================================================================
    reg [63:0] num, quo;                            // so bi chia (dich trai dan) va thuong
    reg [48:0] rem;                                 // so du
    reg [47:0] den;                                 // so chia = SS cua nhanh
    reg [6:0]  bitc;                                // dem so bit da tinh (0..64)
    reg [1:0]  g;                                   // nhanh global context hien hanh
    reg [31:0] R0, R1, R2, R3;                      // he so R cua 4 nhanh
    reg [5:0]  SH0, SH1, SH2, SH3;                  // so bit dich SH cua 4 nhanh
    reg [47:0] ss_sel;                              // SS cua nhanh hien hanh
    always @* begin                                 // mach to hop chon SS theo g
        case (g)                                    // chon theo nhanh
            2'd0: ss_sel = ss0;                     // nhanh 0
            2'd1: ss_sel = ss1;                     // nhanh 1
            2'd2: ss_sel = ss2;                     // nhanh 2
            default: ss_sel = ss3;                  // nhanh 3
        endcase                                     // ket thuc case
    end                                             // ket thuc mach to hop
    wire [48:0] rem_sh  = {rem[47:0], num[63]};     // so du dich trai 1 bit, dua bit cao cua so bi chia vao
    wire        rem_ge  = (rem_sh >= {1'b0, den});  // so du dich >= so chia thi bit thuong = 1

    reg [31:0] r_cur;                                     // R cua nhanh hien hanh
    reg [5:0]  sh_cur;                                    // SH cua nhanh hien hanh
    always @* begin                                       // mach to hop chon R, SH theo g
        case (g)                                          // chon theo nhanh
            2'd0: begin r_cur = R0; sh_cur = SH0; end     // nhanh 0
            2'd1: begin r_cur = R1; sh_cur = SH1; end     // nhanh 1
            2'd2: begin r_cur = R2; sh_cur = SH2; end     // nhanh 2
            default: begin r_cur = R3; sh_cur = SH3; end  // nhanh 3
        endcase                                           // ket thuc case
    end                                                   // ket thuc mach to hop

    // ========================================================================
    // PHAN 4: THONG TIN CAC NHANH GLOBAL CONTEXT
    //     goff = vi tri tu dau tien cua nhanh, gnw = so tu cua nhanh
    // ========================================================================
    reg [5:0] goff, gnw;                                  // vi tri tu va so tu cua nhanh hien hanh
    always @* begin                                       // mach to hop
        case (g)                                          // chon theo nhanh
            2'd0: begin goff = 6'd0;  gnw = 6'd8;  end    // nhanh 0: 64 kenh = 8 tu
            2'd1: begin goff = 6'd8;  gnw = 6'd16; end    // nhanh 1: 128 kenh = 16 tu
            2'd2: begin goff = 6'd24; gnw = 6'd32; end    // nhanh 2: 256 kenh = 32 tu
            default: begin goff = 6'd56; gnw = 6'd6; end  // nhanh 3: 48 kenh = 6 tu
        endcase                                           // ket thuc case
    end                                                   // ket thuc mach to hop

    // ========================================================================
    // PHAN 5: THANH GHI CUA VONG LAP NHAN-CONG (MAC) VA PIPELINE
    // ========================================================================
    reg [4:0]  w;        // 0..17
    reg [1:0]  cg;       // 0..2
    reg [1:0]  h;        // 0..3
    reg [5:0]  gw;       // 0..gnw-1
    reg        issuing;                           // 1 = dang phat dia chi doc
    reg        v1, v2, v2b, v3, f1, f2, f2b, f3;  // co hop le (v) va co phan tu dau (f) cua cac tang pipeline
    reg [127:0]  gc_r;                // du lieu bo nho da dang ky
    reg [1023:0] hw_r;        // trong so Head da dang ky
    reg [16*28-1:0] p3;       // 16 tong 8 tich o tang 3
    reg [16*40-1:0] P;        // 16 bo cong don P (40 bit) cua nhanh hien hanh
    reg [16*64-1:0] lacc;     // 16 bo cong don logit (64 bit)
    reg [4:0]  o;             // chi so lop trong nhom 16 lop
    reg signed [72:0] prod;   // tich P * R
    reg signed [72:0] prod2;  // tich da dang ky them 1 tang (de dat timing)

    // tich 16 lop x 8 kenh: Wh (int8) * A (uint16)
    // ========================================================================
    // PHAN 6: MANG NHAN 16 LOP x 8 KENH (to hop)
    //     Trong so Head INT8 x tong cua so UINT16, cong 8 tich cho moi lop
    // ========================================================================
    reg [16*28-1:0] psum_c;                      // 16 tong tam, moi tong 28 bit
    reg signed [27:0] t_s;                       // tong tam cua 1 lop
    reg signed [7:0]  t_w;                       // trong so INT8
    reg signed [16:0] t_a;                       // tong cua so mo rong 17 bit co dau
    integer k, i;                                // bien chay: k = lop, i = kenh
    always @* begin                              // mach to hop
        for (k = 0; k < 16; k = k + 1) begin     // lap qua 16 lop
            t_s = 28'sd0;                        // bat dau tong = 0
            for (i = 0; i < 8; i = i + 1) begin  // lap qua 8 kenh
                t_w = hw_r[(k*8+i)*8 +: 8];      // trong so lop k, kenh i
                t_a = {1'b0, gc_r[i*16 +: 16]};  // tong cua so kenh i (khong dau)
                t_s = t_s + t_w * t_a;           // cong tich vao tong
            end                                  // ket thuc vong kenh
            psum_c[k*28 +: 28] = t_s;            // luu tong cua lop k
        end                                      // ket thuc vong lop
    end                                          // ket thuc mach to hop

    // argmax
    // ========================================================================
    // PHAN 7: TIN HIEU PHU CHO ARGMAX VA CTC
    // ========================================================================
    reg signed [31:0] best;                      // logit lon nhat hien tai
    reg [5:0]         bidx;                      // chi so lop cua logit lon nhat
    wire [5:0]        cls = {cg, 4'b0} + o;      // chi so lop tuyet doi = 16*cg + o
    wire signed [63:0] lcur = lacc[o*64 +: 64];  // bo cong don logit cua lop o
    // bao hoa ve 32 bit: lon hon gioi han tren -> 0x7FFFFFFF ...
    wire signed [31:0] lsat = (lcur > 64'sd2147483647)  ? 32'sh7fffffff :
                              // ... nho hon gioi han duoi -> 0x80000000, con lai lay 32 bit thap
                              (lcur < -64'sd2147483648) ? 32'sh80000000 : lcur[31:0];
    // CTC
    reg [5:0] prev;                           // ky tu cua buoc truoc (de bo ky tu lap)
    wire [5:0] cur_idx = idx_flat[w*6 +: 6];  // argmax tai buoc w

    // ========================================================================
    // PHAN 8: MACH TUAN TU CHINH (PIPELINE MAC + MAY TRANG THAI)
    // ========================================================================
    always @(posedge clk) begin                                 // khoi tuan tu theo canh len clock
        if (rst) begin                                          // khi reset
            st <= H_IDLE; busy <= 0; done <= 0; lg_we <= 0;     // ve IDLE, ha busy, done, cong ghi
            v1 <= 0; v2 <= 0; v2b <= 0; v3 <= 0; issuing <= 0;  // xoa co hop le cua pipeline
        end else begin                                          // khi hoat dong binh thuong
            done  <= 1'b0;                                      // done chi la xung 1 chu ky
            lg_we <= 1'b0;                                      // mac dinh khong ghi logits

            // pipeline MAC (chay song song voi FSM)
            v2 <= v1; f2 <= f1;                 // day co sang tang 2
            v2b <= v2; f2b <= f2;               // day co sang tang 2b
            gc_r <= gc_rdata; hw_r <= hw_data;  // dang ky du lieu RAM global context va ROM trong so
            v3 <= v2b; f3 <= f2b;               // day co sang tang 3
            p3 <= psum_c;                       // luu 16 tong 8 tich
            if (v3)                             // neu tang 3 hop le
                for (k = 0; k < 16; k = k + 1)  // lap qua 16 lop
                    // phan tu dau: P = tong moi; con lai: P = P + tong moi
                    P[k*40 +: 40] <= (f3 ? 40'sd0 : $signed(P[k*40 +: 40])) + $signed(p3[k*28 +: 28]);
            v1 <= 1'b0;                         // mac dinh khong phat du lieu moi

            case (st)                                   // may trang thai
            H_IDLE: if (start) begin                    // IDLE: cho start
                busy <= 1'b1; g <= 2'd0; st <= H_DIV0;  // bat busy, bat dau tu nhanh 0, sang buoc chia
            end                                         // ket thuc IDLE
            // ================================================================
            // TRANG THAI H_DIV0..H_DIV2: TINH R_g = Kfix_g / SS_g CHO 4 NHANH
            // ================================================================
            H_DIV0: begin                              // DIV0: doc Kfix cua nhanh g
                hp_addr <= 6'd48 + g;                  // dia chi Kfix_g = 48 + g
                st <= H_DIV1;                          // sang DIV1
            end                                        // ket thuc DIV0
            H_DIV1: begin                              // DIV1: nap so bi chia, so chia; xoa so du, thuong, bo dem bit
                num <= hp_data; den <= ss_sel; rem <= 49'd0; quo <= 64'd0; bitc <= 7'd0;  // num = Kfix_g, den = SS_g
                hp_addr <= 6'd52 + g;                  // doc SH_g (dia chi 52 + g)
                st <= H_DIV2;                          // sang DIV2
            end                                        // ket thuc DIV1
            H_DIV2: begin                              // DIV2: lap 64 lan, moi lan 1 bit thuong
                if (bitc == 7'd0) begin                // chu ky dau: SH da doc xong
                    case (g)                           // luu SH cua nhanh g
                        2'd0: SH0 <= hp_data[5:0];     // nhanh 0
                        2'd1: SH1 <= hp_data[5:0];     // nhanh 1
                        2'd2: SH2 <= hp_data[5:0];     // nhanh 2
                        default: SH3 <= hp_data[5:0];  // nhanh 3
                    endcase                            // ket thuc case
                end                                    // ket thuc if
                if (bitc != 7'd64) begin               // chua du 64 bit
                    num  <= {num[62:0], 1'b0};         // dich so bi chia sang trai
                    rem  <= rem_ge ? (rem_sh - {1'b0, den}) : rem_sh;  // neu du >= so chia thi tru, khong thi giu
                    quo  <= {quo[62:0], rem_ge};       // dua bit thuong moi vao
                    bitc <= bitc + 7'd1;               // tang bo dem bit
                end else begin                         // da du 64 bit
                    case (g)                           // luu R cua nhanh g
                        // R0 = 0 neu SS = 0, bao hoa ve 2^31-1, con lai lay 32 bit thap
                        2'd0: R0 <= (den == 0) ? 32'd0 : (quo > 64'h7fffffff) ? 32'h7fffffff : quo[31:0];
                        // R1 = Kfix_1 / SS_1, cung quy tac (0 neu SS = 0, bao hoa 2^31-1)
                        2'd1: R1 <= (den == 0) ? 32'd0 : (quo > 64'h7fffffff) ? 32'h7fffffff : quo[31:0];
                        // R2 = Kfix_2 / SS_2, cung quy tac
                        2'd2: R2 <= (den == 0) ? 32'd0 : (quo > 64'h7fffffff) ? 32'h7fffffff : quo[31:0];
                        // R3 = Kfix_3 / SS_3, cung quy tac
                        default: R3 <= (den == 0) ? 32'd0 : (quo > 64'h7fffffff) ? 32'h7fffffff : quo[31:0];
                    endcase                            // ket thuc case
                    if (g == 2'd3) begin               // neu da chia xong nhanh 3
                        // bat dau vong MAC: buoc w = 0, nhom lop 0, lop 0
                        w <= 5'd0; cg <= 2'd0; o <= 5'd0; st <= H_INIT;
                        hp_addr <= 6'd0;               // doc HB cua lop 0
                    end else begin                     // con nhanh tiep theo
                        g <= g + 2'd1; st <= H_DIV0;   // sang nhanh ke tiep va chia lai
                    end                                // ket thuc if
                end                                    // ket thuc if
            end                                        // ket thuc DIV2
            // ================================================================
            // TRANG THAI H_INIT: KHOI TAO lacc[o] = HB[16*cg + o] (bias cua Head)
            // ================================================================
            H_INIT: begin                              // INIT: nap bias cho 16 lop cua nhom cg
                lacc[o*64 +: 64] <= hp_data;           // lacc cua lop o = HB vua doc
                if (o == 5'd15) begin                  // da nap du 16 lop
                    // bat dau phat dia chi cho nhanh 0
                    o <= 5'd0; g <= 2'd0; h <= 2'd0; gw <= 6'd0; issuing <= 1'b1; st <= H_MAC;
                end else begin                         // chua du 16 lop
                    o <= o + 5'd1;                     // sang lop ke tiep
                    hp_addr <= {cg, 4'b0} + o + 6'd1;  // doc HB cua lop ke tiep
                end                                    // ket thuc if
            end                                        // ket thuc INIT
            // ================================================================
            // TRANG THAI H_MAC, H_MACW: P = TONG THEO h, k CUA Wh * A (nhanh g)
            //     Moi chu ky doc 1 tu global context va 1 tu trong so
            // ================================================================
            H_MAC: begin                                       // MAC: phat dia chi doc
                if (issuing) begin                             // dang phat dia chi
                    // dia chi RAM global context = (h*18 + w)*62 + goff + gw
                    gc_raddr <= ({2'b0, h} * 5'd18 + w) * GCW + goff + gw;
                    hw_addr  <= cg * GCW + goff + gw;          // dia chi trong so Head = cg*62 + goff + gw
                    v1 <= 1'b1;                                // bao du lieu hop le vao pipeline
                    f1 <= (h == 2'd0) && (gw == 6'd0);         // phan tu dau cua nhanh khi h = 0 va gw = 0
                    if (gw == gnw - 6'd1) begin                // het cac tu cua nhanh
                        gw <= 6'd0;                            // quay gw ve 0
                        if (h == 2'd3) issuing <= 1'b0;        // het 4 hang -> ngung phat
                        else h <= h + 2'd1;                    // sang hang ke tiep
                    end else gw <= gw + 6'd1;                  // con tu thi tang gw
                end else if (!v1 && !v2 && !v2b && !v3) begin  // da ngung phat va pipeline da rong
                    st <= H_MACW;                              // sang MACW
                end                                            // ket thuc if
            end                                                // ket thuc MAC
            H_MACW: begin                                      // MACW: cho them 1 chu ky de P on dinh
                o <= 5'd0; st <= H_SCL0;                       // bat dau nhan he so tu lop 0
            end                                                // ket thuc MACW
            // ================================================================
            // TRANG THAI H_SCL0..H_SCL2: lacc[o] += (P[o] * R_g) >>> SH_g
            //     Chia 3 chu ky cho moi lop de dat timing
            // ================================================================
            H_SCL0: begin                         // SCL0: nhan P cua lop o voi R_g
                prod <= $signed(P[o*40 +: 40]) * $signed({1'b0, r_cur});  // tich co dau 73 bit
                st <= H_SCL1;                     // sang SCL1
            end                                   // ket thuc SCL0
            H_SCL1: begin                         // SCL1: dang ky tich them 1 tang
                prod2 <= prod;                    // chep tich
                st <= H_SCL2;                     // sang SCL2
            end                                   // ket thuc SCL1
            H_SCL2: begin                         // SCL2: dich va cong vao bo cong don logit
                // lacc[o] = lacc[o] + (tich >>> SH_g)
                lacc[o*64 +: 64] <= $signed(lacc[o*64 +: 64]) + (prod2 >>> sh_cur);
                if (o == 5'd15) begin             // da xu ly 16 lop
                    o <= 5'd0;                    // quay lop ve 0
                    if (g == 2'd3) st <= H_FIN;   // da xong nhanh 3 -> sang ghi logits
                    else begin                    // con nhanh
                        // sang nhanh ke tiep, phat lai dia chi
                        g <= g + 2'd1; h <= 2'd0; gw <= 6'd0; issuing <= 1'b1; st <= H_MAC;
                    end                           // ket thuc if
                end else begin                    // chua xong 16 lop
                    o <= o + 5'd1; st <= H_SCL0;  // sang lop ke tiep
                end                               // ket thuc if
            end                                   // ket thuc SCL2
            // ================================================================
            // TRANG THAI H_FIN: BAO HOA 32 BIT, GHI LOGITS VA TIM ARGMAX
            // ================================================================
            H_FIN: begin                                   // FIN: xu ly lop o cua nhom cg
                if (cls < NCLS) begin                      // chi xet 38 lop that (bo cac lop dem)
                    lg_we    <= 1'b1;                      // ghi logit
                    lg_waddr <= {w, cls};                  // dia chi = {w, c} = w*64 + c
                    lg_wdata <= lsat;                      // gia tri da bao hoa 32 bit
                    if (cls == 6'd0 || lsat > best) begin  // lop dau hoac logit lon hon -> cap nhat argmax
                        best <= lsat; bidx <= cls;         // luu logit lon nhat va chi so lop
                    end                                    // ket thuc if
                end                                        // ket thuc if
                if (o == 5'd15) begin                      // da xu ly 16 lop cua nhom
                    o <= 5'd0;                             // quay lop ve 0
                    if (cg == 2'd2) begin                  // da xong nhom lop cuoi (cg = 2)
                        // luu argmax cua buoc w (tinh ca lop dang xet o chu ky nay)
                        idx_flat[w*6 +: 6] <= (bidx_final(cls, lsat, best, bidx));
                        cg <= 2'd0;                        // quay nhom lop ve 0
                        if (w == 5'd17) begin              // da xong buoc cuoi (w = 17)
                            // chuan bi giai ma CTC: w = 0, prev = blank, xoa chuoi
                            w <= 5'd0; prev <= BLANK; dec_len <= 5'd0; dec_flat <= 0; st <= H_CTC;
                        end else begin                     // con buoc
                            w <= w + 5'd1; hp_addr <= 6'd0; st <= H_INIT;  // sang buoc ke tiep, doc lai HB tu lop 0
                        end                                // ket thuc if
                    end else begin                         // con nhom lop
                        // sang nhom lop ke tiep, doc HB cua nhom do
                        cg <= cg + 2'd1; hp_addr <= {cg + 2'd1, 4'b0}; st <= H_INIT;
                    end                                    // ket thuc if
                end else o <= o + 5'd1;                    // con lop trong nhom -> tang o
            end                                            // ket thuc FIN
            // ================================================================
            // TRANG THAI H_CTC: GIAI MA CTC THAM LAM
            //     Bo ky tu lap lien ke va blank (37), moi chu ky xet 1 buoc
            // ================================================================
            H_CTC: begin                                        // CTC: xet buoc w
                if (cur_idx != prev && cur_idx != BLANK) begin  // khac ky tu truoc va khong phai blank
                    dec_flat[dec_len*6 +: 6] <= cur_idx;        // them ky tu vao chuoi
                    dec_len <= dec_len + 5'd1;                  // tang do dai chuoi
                end                                             // ket thuc if
                prev <= cur_idx;                                // nho ky tu cua buoc nay
                if (w == 5'd17) begin                           // da xet buoc cuoi
                    busy <= 1'b0; done <= 1'b1; st <= H_IDLE;   // ha busy, bat done, ve IDLE
                end else w <= w + 5'd1;                         // con buoc thi tang w
            end                                                 // ket thuc CTC
            default: st <= H_IDLE;                              // trang thai la -> ve IDLE
            endcase                                             // ket thuc may trang thai
        end                                                     // ket thuc nhanh hoat dong
    end                                                         // ket thuc khoi tuan tu

    // argmax cuoi cung (tinh ca phan tu dang xet o chu ky nay, vi best/bidx cap nhat tre 1 nhip)
    // ========================================================================
    // PHAN 9: HAM ARGMAX CUOI CUNG
    //     Xet ca lop dang xu ly o chu ky hien tai vi best/bidx cap nhat tre 1 nhip
    // ========================================================================
    function [5:0] bidx_final;     // ham tra ve chi so lop lon nhat 6 bit
        input [5:0]        c;      // chi so lop dang xet
        input signed [31:0] l;     // logit cua lop dang xet
        input signed [31:0] b;     // logit lon nhat truoc do
        input [5:0]        bi;     // chi so lop lon nhat truoc do
        begin                      // bat dau than ham
            // lop dang xet hop le va (la lop dau hoac lon hon) -> chon no
            if (c < NCLS && (c == 6'd0 || l > b)) bidx_final = c;
            else bidx_final = bi;  // nguoc lai giu ket qua cu
        end                        // ket thuc than ham
    endfunction                    // ket thuc ham
endmodule                          // ket thuc module lprnet_head
