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
`timescale 1ns / 1ps

module lprnet_core #(
    parameter WEIGHT_FILE = "lprnet_weights.mem",
    parameter PARAM_FILE  = "lprnet_params.mem",
    parameter HEADW_FILE  = "lprnet_head_w.mem",
    parameter HEADP_FILE  = "lprnet_head_p.mem"
) (
    input  wire          clk,
    input  wire          rst,
    // dieu khien
    input  wire          start,
    output reg           busy,
    output reg           done,          // giu muc 1 den lan start ke tiep
    output reg  [31:0]   cycles,        // so chu ky cua lan chay gan nhat
    // nap anh (chi khi khong busy)
    input  wire          img_we,
    input  wire [11:0]   img_addr,      // h*94 + w
    input  wire [23:0]   img_bgr,       // {R, G, B} 0..255
    // doc ket qua
    input  wire [10:0]   logit_raddr,   // w*64 + c
    output wire [31:0]   logit_rdata,   // tre 1 chu ky
    output wire [18*6-1:0] idx_flat,
    output wire [18*6-1:0] dec_flat,
    output wire [4:0]    dec_len
);
    // ------------------------------------------------------------------ bang lenh
    reg  [4:0]  op_idx;
    wire [2:0]  op_type;
    wire        op_src, op_dst, op_signed;
    wire [6:0]  op_hin, op_win, op_hout, op_wout, op_outw;
    wire [5:0]  op_cinw, op_goff;
    wire [3:0]  op_kh, op_kw;
    wire [1:0]  op_ph, op_pw, op_grp;
    wire [2:0]  op_sh, op_sw, op_sd;
    wire [11:0] op_wbase;
    wire [6:0]  op_pbase;

    lprnet_op_rom u_ops (
        .idx(op_idx), .op_type(op_type), .src(op_src), .dst(op_dst), .in_signed(op_signed),
        .hin(op_hin), .win(op_win), .cinw(op_cinw), .hout(op_hout), .wout(op_wout), .outw(op_outw),
        .kh(op_kh), .kw(op_kw), .ph(op_ph), .pw(op_pw), .sh(op_sh), .sw(op_sw), .sd(op_sd),
        .wbase(op_wbase), .pbase(op_pbase), .goff(op_goff), .grp(op_grp)
    );

    localparam T_CONV = 3'd0, T_MAX = 3'd1, T_GC = 3'd2, T_HEAD = 3'd3, T_END = 3'd4;

    // ------------------------------------------------------------------ bo nho
    wire [63:0]   fa_rdata, fb_rdata;
    reg           fa_we, fb_we;
    reg  [14:0]   fa_waddr, fb_waddr, f_raddr;
    reg  [63:0]   fa_wdata, fb_wdata;
    wire [63:0]   f_rdata = op_src ? fb_rdata : fa_rdata;

    lprnet_fmap_ram #(.AW(15), .DW(64)) u_fmap_a (
        .clk(clk), .we(fa_we), .waddr(fa_waddr), .wdata(fa_wdata), .raddr(f_raddr), .rdata(fa_rdata));
    lprnet_fmap_ram #(.AW(15), .DW(64)) u_fmap_b (
        .clk(clk), .we(fb_we), .waddr(fb_waddr), .wdata(fb_wdata), .raddr(f_raddr), .rdata(fb_rdata));

    wire [11:0]   w_addr;
    wire [1023:0] w_data;
    lprnet_rom #(.AW(12), .DW(1024), .DEPTH(2692), .INIT_FILE(WEIGHT_FILE)) u_wrom (
        .clk(clk), .addr(w_addr), .data(w_data));

    wire [6:0]    p_addr;
    wire [1023:0] p_data;
    lprnet_rom #(.AW(7), .DW(1024), .DEPTH(93), .INIT_FILE(PARAM_FILE)) u_prom (
        .clk(clk), .addr(p_addr), .data(p_data));

    wire [7:0]    hw_addr;
    wire [1023:0] hw_data;
    lprnet_rom #(.AW(8), .DW(1024), .DEPTH(186), .INIT_FILE(HEADW_FILE)) u_hwrom (
        .clk(clk), .addr(hw_addr), .data(hw_data));

    wire          gc_we;
    wire [14:0]   gc_waddr;
    wire [127:0]  gc_wdata;
    wire [12:0]   gc_raddr;
    wire [127:0]  gc_rdata;
    lprnet_sdp_ram #(.AW(13), .DW(128)) u_gc (
        .clk(clk), .we(gc_we), .waddr(gc_waddr[12:0]), .wdata(gc_wdata), .raddr(gc_raddr), .rdata(gc_rdata));

    wire          lg_we;
    wire [10:0]   lg_waddr;
    wire [31:0]   lg_wdata;
    lprnet_sdp_ram #(.AW(11), .DW(32)) u_logits (
        .clk(clk), .we(lg_we), .waddr(lg_waddr), .wdata(lg_wdata), .raddr(logit_raddr), .rdata(logit_rdata));

    // ------------------------------------------------------------------ engines
    reg  conv_start, pool_start, head_start;
    wire conv_busy, conv_done, pool_busy, pool_done, head_busy, head_done;
    wire [14:0] conv_raddr, pool_raddr, conv_waddr, pool_waddr;
    wire        conv_we, pool_we;
    wire [63:0] conv_wdata, pool_wdata;
    wire        ss_valid;
    wire [47:0] ss_add;
    reg  [47:0] ss0, ss1, ss2, ss3;

    lprnet_conv_engine u_conv (
        .clk(clk), .rst(rst), .start(conv_start),
        .in_signed(op_signed), .hin(op_hin), .win(op_win), .cinw(op_cinw), .hout(op_hout), .wout(op_wout),
        .coutg(op_outw[4:0]), .kh(op_kh), .kw(op_kw), .ph(op_ph), .pw(op_pw),
        .wbase(op_wbase), .pbase(op_pbase),
        .busy(conv_busy), .done(conv_done),
        .fm_raddr(conv_raddr), .fm_rdata(f_rdata),
        .w_addr(w_addr), .w_data(w_data),
        .p_addr(p_addr), .p_data(p_data),
        .fm_we(conv_we), .fm_waddr(conv_waddr), .fm_wdata(conv_wdata)
    );

    wire is_gc = (op_type == T_GC);
    lprnet_pool_engine u_pool (
        .clk(clk), .rst(rst), .start(pool_start), .gc_mode(is_gc),
        .win(op_win), .cinw(op_cinw), .ocw(is_gc ? op_cinw : 6'd8),
        .hout(op_hout), .wout(op_wout), .ostride(op_outw), .goff(op_goff),
        .kh(op_kh), .kw(op_kw), .sh(op_sh), .sw(op_sw), .sd(op_sd),
        .busy(pool_busy), .done(pool_done),
        .fm_raddr(pool_raddr), .fm_rdata(f_rdata),
        .out_we(pool_we), .out_waddr(pool_waddr), .out_wdata_max(pool_wdata), .out_wdata_gc(gc_wdata),
        .ss_valid(ss_valid), .ss_add(ss_add)
    );
    assign gc_we    = pool_we & is_gc;
    assign gc_waddr = pool_waddr;

    lprnet_head #(.HP_FILE(HEADP_FILE)) u_head (
        .clk(clk), .rst(rst), .start(head_start),
        .ss0(ss0), .ss1(ss1), .ss2(ss2), .ss3(ss3),
        .busy(head_busy), .done(head_done),
        .gc_raddr(gc_raddr), .gc_rdata(gc_rdata),
        .hw_addr(hw_addr), .hw_data(hw_data),
        .lg_we(lg_we), .lg_waddr(lg_waddr), .lg_wdata(lg_wdata),
        .idx_flat(idx_flat), .dec_flat(dec_flat), .dec_len(dec_len)
    );

    // ------------------------------------------------------------------ mux bo nho feature map
    wire conv_act = (op_type == T_CONV);
    always @* begin
        f_raddr = conv_act ? conv_raddr : pool_raddr;
        fa_we = 1'b0; fa_waddr = 15'd0; fa_wdata = 64'd0;
        fb_we = 1'b0; fb_waddr = 15'd0; fb_wdata = 64'd0;
        if (!busy) begin
            // nap anh: q = p - 128  (dao bit MSB), kenh 0..2 = B,G,R, kenh 3..7 = 0
            fa_we    = img_we;
            fa_waddr = {3'b000, img_addr};
            fa_wdata = {40'd0, img_bgr[23:16] ^ 8'h80, img_bgr[15:8] ^ 8'h80, img_bgr[7:0] ^ 8'h80};
        end else if (conv_act) begin
            if (op_dst) begin fb_we = conv_we; fb_waddr = conv_waddr; fb_wdata = conv_wdata; end
            else        begin fa_we = conv_we; fa_waddr = conv_waddr; fa_wdata = conv_wdata; end
        end else if (op_type == T_MAX) begin
            if (op_dst) begin fb_we = pool_we; fb_waddr = pool_waddr; fb_wdata = pool_wdata; end
            else        begin fa_we = pool_we; fa_waddr = pool_waddr; fa_wdata = pool_wdata; end
        end
    end

    // ------------------------------------------------------------------ bo dieu khien tuan tu
    localparam C_IDLE = 2'd0, C_ISSUE = 2'd1, C_WAIT = 2'd2;
    reg [1:0] cst;
    wire eng_done = conv_done | pool_done | head_done;

    always @(posedge clk) begin
        if (rst) begin
            cst <= C_IDLE; busy <= 1'b0; done <= 1'b0; op_idx <= 5'd0; cycles <= 32'd0;
            conv_start <= 1'b0; pool_start <= 1'b0; head_start <= 1'b0;
            ss0 <= 0; ss1 <= 0; ss2 <= 0; ss3 <= 0;
        end else begin
            conv_start <= 1'b0; pool_start <= 1'b0; head_start <= 1'b0;
            if (busy) cycles <= cycles + 32'd1;
            if (ss_valid) begin
                case (op_grp)
                    2'd0: ss0 <= ss0 + ss_add;
                    2'd1: ss1 <= ss1 + ss_add;
                    2'd2: ss2 <= ss2 + ss_add;
                    default: ss3 <= ss3 + ss_add;
                endcase
            end
            case (cst)
            C_IDLE: if (start) begin
                busy <= 1'b1; done <= 1'b0; op_idx <= 5'd0; cycles <= 32'd0;
                ss0 <= 0; ss1 <= 0; ss2 <= 0; ss3 <= 0;
                cst <= C_ISSUE;
            end
            C_ISSUE: begin
                case (op_type)
                    T_CONV:  conv_start <= 1'b1;
                    T_MAX,
                    T_GC:    pool_start <= 1'b1;
                    T_HEAD:  head_start <= 1'b1;
                    default: ;
                endcase
                if (op_type == T_END) begin
                    busy <= 1'b0; done <= 1'b1; cst <= C_IDLE;
                end else cst <= C_WAIT;
            end
            C_WAIT: if (eng_done) begin
                op_idx <= op_idx + 5'd1;
                cst <= C_ISSUE;
            end
            default: cst <= C_IDLE;
            endcase
        end
    end
endmodule
