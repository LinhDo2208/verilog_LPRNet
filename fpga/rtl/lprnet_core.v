// =============================================================================
// lprnet_core.v - Bo tang toc LPRNet (toan bo mang chay tren PL)
//
//  - Anh dau vao 94x24 BGR (da cat bien so, da ghep 2 dong, da resize) duoc ghi
//    vao buffer A qua cong img_* (moi pixel 1 lan ghi, 3 byte B,G,R 0..255).
//  - start -> bo dieu khien chay lan luot 23 lenh trong lprnet_op_rom:
//      conv / maxpool / global-context pool / head
//  - Ket qua: logits (38 x 18, int32), argmax tung buoc, chuoi da giai ma CTC.
//
// Bo nho:
//   fmap A, B   : 2 x (32768 x 64 bit) feature map ping-pong (UltraRAM)
//   weights     : 2692 x 1024 bit trong so conv int8 (Block RAM, nap tu .mem)
//   params      : 93 x 1024 bit bias/M/S (Block RAM)
//   gc          : 4464 x 128 bit tong cua so cua 4 nhanh global-context
//   head_w      : 186 x 1024 bit trong so conv 1x1 "container"
//   logits      : 1152 x 32 bit (dia chi w*64 + c)
// =============================================================================
// ============================================================================
// PHAN 0: THIET LAP CHUNG
// ============================================================================
`timescale 1ns / 1ps  // don vi thoi gian 1 ns, do phan giai 1 ps (chi dung khi mo phong)

// ============================================================================
// PHAN 1: KHAI BAO MODULE, THAM SO VA CONG
//     Loi bo tang toc: nhan anh, chay 24 lenh, tra logits / argmax / chuoi ky tu
// ============================================================================
module lprnet_core #(                              // khai bao loi bo tang toc, co tham so
    parameter WEIGHT_FILE = "lprnet_weights.mem",  // file .mem trong so tich chap
    parameter PARAM_FILE  = "lprnet_params.mem",   // file .mem tham so requantization
    parameter HEADW_FILE  = "lprnet_head_w.mem",   // file .mem trong so Conv 1x1 cua Head
    parameter HEADP_FILE  = "lprnet_head_p.mem"    // file .mem hang so cua Head
) (                                                // ket thuc tham so, bat dau danh sach cong
    input  wire          clk,                      // clock he thong 100 MHz
    input  wire          rst,                      // reset tich cuc muc cao
    // dieu khien
    input  wire          start,  // xung bat dau xu ly 1 anh
    output reg           busy,   // 1 = dang xu ly
    output reg           done,          // giu muc 1 den lan start ke tiep
    output reg  [31:0]   cycles,        // so chu ky cua lan chay gan nhat
    // nap anh (chi khi khong busy)
    input  wire          img_we,  // xung ghi 1 pixel vao buffer A
    input  wire [11:0]   img_addr,      // h*94 + w
    input  wire [23:0]   img_bgr,       // {R, G, B} 0..255
    // doc ket qua
    input  wire [10:0]   logit_raddr,   // w*64 + c
    output wire [31:0]   logit_rdata,   // tre 1 chu ky
    output wire [18*6-1:0] idx_flat,  // argmax tai 18 vi tri, moi vi tri 6 bit
    output wire [18*6-1:0] dec_flat,  // chuoi da giai ma CTC, 18 o x 6 bit
    output wire [4:0]    dec_len      // so ky tu cua chuoi da giai ma
);                                    // ket thuc danh sach cong
    // ========================================================================
    // PHAN 2: BANG LENH (lprnet_op_rom)
    //     Lenh hien hanh op_idx duoc giai ma thanh cac truong op_* dung chung cho moi engine
    // ========================================================================
    reg  [4:0]  op_idx;                                     // chi so lenh hien hanh (0..23)
    wire [2:0]  op_type;                                    // loai lenh
    wire        op_src, op_dst, op_signed;                  // buffer nguon, buffer dich, dau vao co dau
    wire [6:0]  op_hin, op_win, op_hout, op_wout, op_outw;  // kich thuoc vao/ra va so nhom kenh ra
    wire [5:0]  op_cinw, op_goff;                           // so tu vao moi pixel; vi tri nhanh global context
    wire [3:0]  op_kh, op_kw;                               // kich thuoc kernel / cua so
    wire [1:0]  op_ph, op_pw, op_grp;                       // padding; so thu tu nhanh global context
    wire [2:0]  op_sh, op_sw, op_sd;                        // buoc nhay theo hang, cot, kenh
    wire [11:0] op_wbase;                                   // dia chi trong so dau tien cua lop
    wire [6:0]  op_pbase;                                   // dia chi tham so dau tien cua lop

    lprnet_op_rom u_ops (  // instance ROM lenh
        // noi chi so lenh, loai lenh, nguon/dich, kieu dau vao
        .idx(op_idx), .op_type(op_type), .src(op_src), .dst(op_dst), .in_signed(op_signed),
        // noi kich thuoc vao/ra
        .hin(op_hin), .win(op_win), .cinw(op_cinw), .hout(op_hout), .wout(op_wout), .outw(op_outw),
        // noi kernel, padding, buoc nhay
        .kh(op_kh), .kw(op_kw), .ph(op_ph), .pw(op_pw), .sh(op_sh), .sw(op_sw), .sd(op_sd),
        // noi dia chi trong so, tham so, thong tin global context
        .wbase(op_wbase), .pbase(op_pbase), .goff(op_goff), .grp(op_grp)
    );                     // ket thuc instance u_ops

    // ma cac loai lenh: CONV, MAXPOOL, GCPOOL, HEAD, END
    localparam T_CONV = 3'd0, T_MAX = 3'd1, T_GC = 3'd2, T_HEAD = 3'd3, T_END = 3'd4;

    // ========================================================================
    // PHAN 3: CAC KHOI BO NHO
    //     Feature map A/B (URAM), ROM trong so, ROM tham so, ROM trong so Head, RAM global context, RAM logits
    // ========================================================================
    wire [63:0]   fa_rdata, fb_rdata;                      // du lieu doc tu buffer A va buffer B
    reg           fa_we, fb_we;                            // cho phep ghi buffer A, B
    reg  [14:0]   fa_waddr, fb_waddr, f_raddr;             // dia chi ghi A, ghi B va dia chi doc dung chung
    reg  [63:0]   fa_wdata, fb_wdata;                      // du lieu ghi A, ghi B
    wire [63:0]   f_rdata = op_src ? fb_rdata : fa_rdata;  // chon du lieu doc theo buffer nguon cua lenh

    lprnet_fmap_ram #(.AW(15), .DW(64)) u_fmap_a (  // buffer A: 32.768 tu x 64 bit
        // noi cong ghi rieng va cong doc chung cua buffer A
        .clk(clk), .we(fa_we), .waddr(fa_waddr), .wdata(fa_wdata), .raddr(f_raddr), .rdata(fa_rdata));
    lprnet_fmap_ram #(.AW(15), .DW(64)) u_fmap_b (  // buffer B: 32.768 tu x 64 bit
        // noi cong ghi rieng va cong doc chung cua buffer B
        .clk(clk), .we(fb_we), .waddr(fb_waddr), .wdata(fb_wdata), .raddr(f_raddr), .rdata(fb_rdata));

    wire [11:0]   w_addr;                          // dia chi ROM trong so (do engine tich chap phat)
    wire [1023:0] w_data;                          // 1 tu trong so = 16 kenh ra x 8 kenh vao x 8 bit
    // ROM trong so 2.692 tu, nap tu WEIGHT_FILE
    lprnet_rom #(.AW(12), .DW(1024), .DEPTH(2692), .INIT_FILE(WEIGHT_FILE)) u_wrom (
        .clk(clk), .addr(w_addr), .data(w_data));  // noi clock, dia chi, du lieu

    wire [6:0]    p_addr;                          // dia chi ROM tham so
    wire [1023:0] p_data;                          // 1 tu tham so = 16 kenh x (bias, M, S)
    // ROM tham so 93 tu, nap tu PARAM_FILE
    lprnet_rom #(.AW(7), .DW(1024), .DEPTH(93), .INIT_FILE(PARAM_FILE)) u_prom (
        .clk(clk), .addr(p_addr), .data(p_data));  // noi clock, dia chi, du lieu

    wire [7:0]    hw_addr;                           // dia chi ROM trong so Head (do khoi Head phat)
    wire [1023:0] hw_data;                           // du lieu trong so Head
    // ROM trong so Head 186 tu, nap tu HEADW_FILE
    lprnet_rom #(.AW(8), .DW(1024), .DEPTH(186), .INIT_FILE(HEADW_FILE)) u_hwrom (
        .clk(clk), .addr(hw_addr), .data(hw_data));  // noi clock, dia chi, du lieu

    wire          gc_we;                        // cho phep ghi RAM global context
    wire [14:0]   gc_waddr;                     // dia chi ghi RAM global context
    wire [127:0]  gc_wdata;                     // du lieu ghi: 8 kenh x 16 bit tong cua so
    wire [12:0]   gc_raddr;                     // dia chi doc (do khoi Head phat)
    wire [127:0]  gc_rdata;                     // du lieu doc RAM global context
    lprnet_sdp_ram #(.AW(13), .DW(128)) u_gc (  // RAM global context 8.192 tu x 128 bit
        // noi cong ghi (lay 13 bit thap) va cong doc
        .clk(clk), .we(gc_we), .waddr(gc_waddr[12:0]), .wdata(gc_wdata), .raddr(gc_raddr), .rdata(gc_rdata));

    wire          lg_we;                           // cho phep ghi RAM logits
    wire [10:0]   lg_waddr;                        // dia chi ghi logits = w*64 + c
    wire [31:0]   lg_wdata;                        // logit INT32
    lprnet_sdp_ram #(.AW(11), .DW(32)) u_logits (  // RAM logits 2.048 tu x 32 bit
        // cong ghi tu Head, cong doc ra ngoai (AXI)
        .clk(clk), .we(lg_we), .waddr(lg_waddr), .wdata(lg_wdata), .raddr(logit_raddr), .rdata(logit_rdata));

    // ========================================================================
    // PHAN 4: CAC ENGINE TINH TOAN
    //     Engine tich chap, engine pooling / global context va khoi Head
    // ========================================================================
    reg  conv_start, pool_start, head_start;                     // xung khoi dong cho tung engine
    wire conv_busy, conv_done, pool_busy, pool_done, head_busy, head_done;  // co busy/done cua tung engine
    // dia chi doc/ghi feature map cua engine tich chap va pooling
    wire [14:0] conv_raddr, pool_raddr, conv_waddr, pool_waddr;
    wire        conv_we, pool_we;                                // cho phep ghi cua engine tich chap va pooling
    wire [63:0] conv_wdata, pool_wdata;                          // du lieu ghi cua engine tich chap va pooling
    wire        ss_valid;                                        // bao ss_add hop le
    wire [47:0] ss_add;                                          // tong binh phuong can cong vao SS
    reg  [47:0] ss0, ss1, ss2, ss3;                              // 4 thanh ghi SS cua 4 nhanh global context

    lprnet_conv_engine u_conv (                     // instance engine tich chap
        .clk(clk), .rst(rst), .start(conv_start),   // noi clock, reset, start
        // noi kieu dau vao va kich thuoc vao/ra
        .in_signed(op_signed), .hin(op_hin), .win(op_win), .cinw(op_cinw), .hout(op_hout), .wout(op_wout),
        .coutg(op_outw[4:0]), .kh(op_kh), .kw(op_kw), .ph(op_ph), .pw(op_pw),  // noi so nhom kenh ra, kernel, padding
        .wbase(op_wbase), .pbase(op_pbase),         // noi dia chi trong so va tham so dau tien
        .busy(conv_busy), .done(conv_done),         // noi co busy/done
        .fm_raddr(conv_raddr), .fm_rdata(f_rdata),  // noi cong doc feature map
        .w_addr(w_addr), .w_data(w_data),           // noi cong ROM trong so
        .p_addr(p_addr), .p_data(p_data),           // noi cong ROM tham so
        .fm_we(conv_we), .fm_waddr(conv_waddr), .fm_wdata(conv_wdata)  // noi cong ghi feature map
    );                                              // ket thuc instance u_conv

    wire is_gc = (op_type == T_GC);                 // 1 = lenh hien hanh la GCPOOL
    lprnet_pool_engine u_pool (                     // instance engine pooling
        // noi clock, reset, start; che do global context khi lenh la GCPOOL
        .clk(clk), .rst(rst), .start(pool_start), .gc_mode(is_gc),
        // so tu ra: GCPOOL tinh moi tu vao, MaxPool luon ra 8 tu (64 kenh)
        .win(op_win), .cinw(op_cinw), .ocw(is_gc ? op_cinw : 6'd8),
        // noi kich thuoc ra, khoang cach dia chi, vi tri nhanh
        .hout(op_hout), .wout(op_wout), .ostride(op_outw), .goff(op_goff),
        .kh(op_kh), .kw(op_kw), .sh(op_sh), .sw(op_sw), .sd(op_sd),  // noi cua so va buoc nhay
        .busy(pool_busy), .done(pool_done),         // noi co busy/done
        .fm_raddr(pool_raddr), .fm_rdata(f_rdata),  // noi cong doc feature map
        // noi cong ghi: MaxPool ve feature map, tong cua so ve RAM global context
        .out_we(pool_we), .out_waddr(pool_waddr), .out_wdata_max(pool_wdata), .out_wdata_gc(gc_wdata),
        .ss_valid(ss_valid), .ss_add(ss_add)        // noi tin hieu tong binh phuong
    );                                              // ket thuc instance u_pool
    assign gc_we    = pool_we & is_gc;              // chi ghi RAM global context khi lenh la GCPOOL
    assign gc_waddr = pool_waddr;                   // dia chi ghi RAM global context lay tu engine pooling

    lprnet_head #(.HP_FILE(HEADP_FILE)) u_head (                  // instance khoi Head, nap hang so tu HEADP_FILE
        .clk(clk), .rst(rst), .start(head_start),                 // noi clock, reset, start
        .ss0(ss0), .ss1(ss1), .ss2(ss2), .ss3(ss3),               // noi 4 tong binh phuong SS
        .busy(head_busy), .done(head_done),                       // noi co busy/done
        .gc_raddr(gc_raddr), .gc_rdata(gc_rdata),                 // noi cong doc RAM global context
        .hw_addr(hw_addr), .hw_data(hw_data),                     // noi cong ROM trong so Head
        .lg_we(lg_we), .lg_waddr(lg_waddr), .lg_wdata(lg_wdata),  // noi cong ghi RAM logits
        .idx_flat(idx_flat), .dec_flat(dec_flat), .dec_len(dec_len)  // noi ket qua argmax, chuoi, do dai
    );                                                            // ket thuc instance u_head

    // ========================================================================
    // PHAN 5: BO CHON (MUX) BO NHO FEATURE MAP
    //     Ranh: nap anh vao A. Dang chay: engine cua lenh hien hanh ghi vao buffer dich
    // ========================================================================
    wire conv_act = (op_type == T_CONV);                   // 1 = lenh hien hanh la CONV
    always @* begin                                        // mach to hop chon nguon ghi/doc
        f_raddr = conv_act ? conv_raddr : pool_raddr;      // dia chi doc lay tu engine dang chay
        fa_we = 1'b0; fa_waddr = 15'd0; fa_wdata = 64'd0;  // mac dinh khong ghi buffer A
        fb_we = 1'b0; fb_waddr = 15'd0; fb_wdata = 64'd0;  // mac dinh khong ghi buffer B
        if (!busy) begin                                   // khi ranh: cho phep nap anh
            // nap anh: q = p - 128  (dao bit MSB), kenh 0..2 = B,G,R, kenh 3..7 = 0
            fa_we    = img_we;                // ghi pixel khi co img_we
            fa_waddr = {3'b000, img_addr};    // dia chi pixel = h*94 + w
            // dao MSB cua R, G, B (UINT8 -> INT8), 5 kenh con lai = 0
            fa_wdata = {40'd0, img_bgr[23:16] ^ 8'h80, img_bgr[15:8] ^ 8'h80, img_bgr[7:0] ^ 8'h80};
        end else if (conv_act) begin          // dang chay lenh CONV
            // buffer dich B: noi cong ghi cua engine tich chap vao B
            if (op_dst) begin fb_we = conv_we; fb_waddr = conv_waddr; fb_wdata = conv_wdata; end
            // buffer dich A: noi cong ghi cua engine tich chap vao A
            else        begin fa_we = conv_we; fa_waddr = conv_waddr; fa_wdata = conv_wdata; end
        end else if (op_type == T_MAX) begin  // dang chay lenh MAXPOOL
            // buffer dich B: noi cong ghi cua engine pooling vao B
            if (op_dst) begin fb_we = pool_we; fb_waddr = pool_waddr; fb_wdata = pool_wdata; end
            // buffer dich A: noi cong ghi cua engine pooling vao A
            else        begin fa_we = pool_we; fa_waddr = pool_waddr; fa_wdata = pool_wdata; end
        end                                   // ket thuc re nhanh (GCPOOL ghi vao RAM global context, khong ghi A/B)
    end                                       // ket thuc mach to hop

    // ========================================================================
    // PHAN 6: BO DIEU KHIEN TUAN TU (FSM IDLE -> ISSUE -> WAIT)
    //     Chay lan luot cac lenh, dem chu ky, cong don SS cua 4 nhanh global context
    // ========================================================================
    // ma 3 trang thai: IDLE (ranh), ISSUE (phat lenh), WAIT (cho engine)
    localparam C_IDLE = 2'd0, C_ISSUE = 2'd1, C_WAIT = 2'd2;
    reg [1:0] cst;                                            // thanh ghi trang thai hien hanh
    wire eng_done = conv_done | pool_done | head_done;        // 1 = mot engine vua bao xong

    always @(posedge clk) begin                                 // khoi tuan tu theo canh len clock
        if (rst) begin                                          // khi reset
            // ve IDLE, ha busy/done, xoa chi so lenh va bo dem chu ky
            cst <= C_IDLE; busy <= 1'b0; done <= 1'b0; op_idx <= 5'd0; cycles <= 32'd0;
            conv_start <= 1'b0; pool_start <= 1'b0; head_start <= 1'b0;  // ha moi xung start
            ss0 <= 0; ss1 <= 0; ss2 <= 0; ss3 <= 0;             // xoa 4 thanh ghi SS
        end else begin                                          // khi hoat dong binh thuong
            conv_start <= 1'b0; pool_start <= 1'b0; head_start <= 1'b0;  // xung start chi keo dai 1 chu ky
            if (busy) cycles <= cycles + 32'd1;                 // dang chay thi tang bo dem chu ky
            if (ss_valid) begin                                 // co tong binh phuong moi tu engine pooling
                case (op_grp)                                   // cong vao SS cua nhanh hien hanh
                    2'd0: ss0 <= ss0 + ss_add;                  // nhanh 0
                    2'd1: ss1 <= ss1 + ss_add;                  // nhanh 1
                    2'd2: ss2 <= ss2 + ss_add;                  // nhanh 2
                    default: ss3 <= ss3 + ss_add;               // nhanh 3
                endcase                                         // ket thuc case nhanh
            end                                                 // ket thuc if ss_valid
            case (cst)                                          // may trang thai
            C_IDLE: if (start) begin                            // IDLE: cho lenh start
                // bat busy, ha done, bat dau tu lenh 0, xoa bo dem chu ky
                busy <= 1'b1; done <= 1'b0; op_idx <= 5'd0; cycles <= 32'd0;
                ss0 <= 0; ss1 <= 0; ss2 <= 0; ss3 <= 0;         // xoa 4 thanh ghi SS cho anh moi
                cst <= C_ISSUE;                                 // chuyen sang ISSUE
            end                                                 // ket thuc IDLE
            C_ISSUE: begin                                      // ISSUE: phat xung start cho engine tuong ung
                case (op_type)                                  // chon engine theo loai lenh
                    T_CONV:  conv_start <= 1'b1;                // CONV -> engine tich chap
                    T_MAX,                                      // MAXPOOL hoac ...
                    T_GC:    pool_start <= 1'b1;                // ... GCPOOL -> engine pooling
                    T_HEAD:  head_start <= 1'b1;                // HEAD -> khoi Head
                    default: ;                                  // END: khong khoi dong engine nao
                endcase                                         // ket thuc case loai lenh
                if (op_type == T_END) begin                     // neu la lenh END
                    busy <= 1'b0; done <= 1'b1; cst <= C_IDLE;  // ha busy, bat done, quay ve IDLE
                end else cst <= C_WAIT;                         // nguoc lai chuyen sang WAIT
            end                                                 // ket thuc ISSUE
            C_WAIT: if (eng_done) begin                         // WAIT: cho engine bao xong
                op_idx <= op_idx + 5'd1;                        // chuyen sang lenh ke tiep
                cst <= C_ISSUE;                                 // quay lai ISSUE
            end                                                 // ket thuc WAIT
            default: cst <= C_IDLE;                             // trang thai la -> ve IDLE
            endcase                                             // ket thuc may trang thai
        end                                                     // ket thuc nhanh hoat dong
    end                                                         // ket thuc khoi tuan tu
endmodule                                                       // ket thuc module lprnet_core
