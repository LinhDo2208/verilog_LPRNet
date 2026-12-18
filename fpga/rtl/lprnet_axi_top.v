// =============================================================================
// lprnet_axi_top.v - Wrapper AXI4-Lite cho bo tang toc LPRNet (top de dua vao
// Block Design cua Vivado, ket noi voi Zynq UltraScale+ MPSoC tren ZCU104).
//
// Ban do thanh ghi (offset byte, du lieu 32 bit):
//   0x0000  CTRL    (W)  bit0 = start (tu xoa)
//   0x0004  STATUS  (R)  bit0 = busy, bit1 = done
//   0x0008  CYCLES  (R)  so chu ky clock cua lan chay gan nhat
//   0x000C  DEC_LEN (R)  so ky tu cua bien so da giai ma
//   0x0010  ID      (R)  0x4C505231 ("LPR1")
//   0x0100 + 4*i    (R)  ky tu thu i (chi so trong bang CHARS), i = 0..17
//   0x0200 + 4*t    (R)  argmax tai buoc t (t = 0..17), 37 = blank
//   0x2000 + 4*(t*64 + c) (R) logit int32 cua lop c tai buoc t (c = 0..37)
//   0x8000 + 4*p    (W)  pixel p = h*94 + w : {8'h00, R, G, B}
// =============================================================================
// ============================================================================
// PHAN 0: THIET LAP CHUNG
// ============================================================================
`timescale 1ns / 1ps  // don vi thoi gian 1 ns, do phan giai 1 ps (chi dung khi mo phong)

// ============================================================================
// PHAN 1: KHAI BAO MODULE, THAM SO VA CONG AXI4-LITE
//     Ten cong theo dung quy uoc AXI de Vivado tu nhan la giao tiep s_axi
// ============================================================================
module lprnet_axi_top #(                                    // module top dua vao Block Design, co tham so
    parameter WEIGHT_FILE = "lprnet_weights.mem",           // file .mem chua trong so tich chap (nap vao ROM)
    parameter PARAM_FILE  = "lprnet_params.mem",            // file .mem chua tham so requantization (bias, M, S)
    parameter HEADW_FILE  = "lprnet_head_w.mem",            // file .mem chua trong so Conv 1x1 cua khoi Head
    parameter HEADP_FILE  = "lprnet_head_p.mem"             // file .mem chua hang so cua khoi Head (HB, Kfix, SH)
) (                                                         // ket thuc tham so, bat dau danh sach cong
    // bao cho Vivado: clock nay thuoc bus s_axi, reset la s_axi_aresetn
    (* X_INTERFACE_PARAMETER = "ASSOCIATED_BUSIF s_axi, ASSOCIATED_RESET s_axi_aresetn" *)
    input  wire        s_axi_aclk,                          // ACLK - clock chung cua bus va bo tang toc (100 MHz)
    input  wire        s_axi_aresetn,                       // ARESETN - reset tich cuc muc thap
    input  wire [15:0] s_axi_awaddr,                        // kenh AW: dia chi ghi (offset byte trong dai 64 KB)
    input  wire [2:0]  s_axi_awprot,                        // kenh AW: thong tin bao ve (khong dung)
    input  wire        s_axi_awvalid,                       // kenh AW: master bao dia chi ghi hop le
    output reg         s_axi_awready,                       // kenh AW: slave bao da nhan dia chi ghi
    input  wire [31:0] s_axi_wdata,                         // kenh W: du lieu ghi 32 bit
    input  wire [3:0]  s_axi_wstrb,                         // kenh W: byte nao hop le (khong dung, luon ghi ca word)
    input  wire        s_axi_wvalid,                        // kenh W: master bao du lieu ghi hop le
    output reg         s_axi_wready,                        // kenh W: slave bao da nhan du lieu ghi
    output wire [1:0]  s_axi_bresp,                         // kenh B: ma phan hoi ghi (luon OKAY)
    output reg         s_axi_bvalid,                        // kenh B: slave bao phan hoi ghi hop le
    input  wire        s_axi_bready,                        // kenh B: master san sang nhan phan hoi
    input  wire [15:0] s_axi_araddr,                        // kenh AR: dia chi doc
    input  wire [2:0]  s_axi_arprot,                        // kenh AR: thong tin bao ve (khong dung)
    input  wire        s_axi_arvalid,                       // kenh AR: master bao dia chi doc hop le
    output reg         s_axi_arready,                       // kenh AR: slave bao da nhan dia chi doc
    output reg  [31:0] s_axi_rdata,                         // kenh R: du lieu doc 32 bit tra ve ARM
    output wire [1:0]  s_axi_rresp,                         // kenh R: ma phan hoi doc (luon OKAY)
    output reg         s_axi_rvalid,                        // kenh R: slave bao du lieu doc hop le
    input  wire        s_axi_rready,                        // kenh R: master san sang nhan du lieu doc
    // bao cho Vivado day la tin hieu ngat
    (* X_INTERFACE_INFO = "xilinx.com:signal:interrupt:1.0 irq_done INTERRUPT" *)
    (* X_INTERFACE_PARAMETER = "SENSITIVITY LEVEL_HIGH" *)  // ngat tich cuc muc cao
    output wire        irq_done                             // ngat bao xu ly xong, noi vao pl_ps_irq cua PS
);                                                          // ket thuc danh sach cong
    // ========================================================================
    // PHAN 2: CLOCK, RESET VA PHAN HOI CO DINH
    // ========================================================================
    wire clk = s_axi_aclk;                        // dat ten ngan clk cho clock cua bus
    reg  rst;                                     // reset noi bo tich cuc muc cao
    always @(posedge clk) rst <= ~s_axi_aresetn;  // dong bo reset: dao ARESETN va chot qua 1 flip-flop

    assign s_axi_bresp = 2'b00;  // phan hoi ghi luon OKAY (2'b00)
    assign s_axi_rresp = 2'b00;  // phan hoi doc luon OKAY (2'b00)

    // ========================================================================
    // PHAN 3: KET NOI LOI BO TANG TOC (lprnet_core)
    //     Khai bao tin hieu noi giua khoi giao tiep AXI va loi tinh toan
    // ========================================================================
    reg         start;                   // xung start 1 chu ky gui cho loi
    wire        busy, done;              // busy = dang chay, done = da xong (tu loi)
    wire [31:0] cycles;                  // so chu ky cua lan chay gan nhat (tu loi)
    reg         img_we;                  // cho phep ghi 1 pixel vao bo dem anh
    reg  [11:0] img_addr;                // dia chi pixel = h*94 + w
    reg  [23:0] img_bgr;                 // gia tri pixel {R, G, B}
    reg  [10:0] logit_raddr;             // dia chi doc RAM logits = t*64 + c
    wire [31:0] logit_rdata;             // logit INT32 doc ra tu loi
    wire [18*6-1:0] idx_flat, dec_flat;  // argmax va chuoi da giai ma, 18 vi tri x 6 bit
    wire [4:0]  dec_len;                 // so ky tu cua chuoi sau giai ma CTC

    lprnet_core #(.WEIGHT_FILE(WEIGHT_FILE), .PARAM_FILE(PARAM_FILE),  // goi loi bo tang toc, truyen ten 4 file .mem
                  // (tiep) file trong so/hang so cua Head; ten instance u_core
                  .HEADW_FILE(HEADW_FILE), .HEADP_FILE(HEADP_FILE)) u_core (
        // noi clock, reset, start va cac co trang thai
        .clk(clk), .rst(rst), .start(start), .busy(busy), .done(done), .cycles(cycles),
        .img_we(img_we), .img_addr(img_addr), .img_bgr(img_bgr),  // noi cong nap anh
        .logit_raddr(logit_raddr), .logit_rdata(logit_rdata),     // noi cong doc logits
        .idx_flat(idx_flat), .dec_flat(dec_flat), .dec_len(dec_len)  // noi ket qua argmax, chuoi va do dai chuoi
    );                                                            // ket thuc instance u_core
    assign irq_done = done;                                       // ngat = co done cua loi

    // ========================================================================
    // PHAN 4: KENH GHI AXI (AW + W + B)
    //     Nhan pixel vao bo dem anh (dia chi >= 0x8000) hoac lenh start (dia chi 0x0000)
    // ========================================================================
    always @(posedge clk) begin                                  // khoi tuan tu xu ly ghi, theo canh len clock
        if (rst) begin                                           // khi reset
            // ha tat ca tin hieu bat tay cua kenh ghi
            s_axi_awready <= 1'b0; s_axi_wready <= 1'b0; s_axi_bvalid <= 1'b0;
            start <= 1'b0; img_we <= 1'b0;                       // ha xung start va xung ghi pixel
        end else begin                                           // khi hoat dong binh thuong
            start  <= 1'b0;                                      // mac dinh start chi keo dai 1 chu ky
            img_we <= 1'b0;                                      // mac dinh khong ghi pixel
            s_axi_awready <= 1'b0;                               // mac dinh ha AWREADY
            s_axi_wready  <= 1'b0;                               // mac dinh ha WREADY
            if (s_axi_bvalid && s_axi_bready) s_axi_bvalid <= 1'b0;  // master da nhan phan hoi -> ha BVALID
            // co dia chi va du lieu ghi, chua bat tay, khong con phan hoi treo
            if (s_axi_awvalid && s_axi_wvalid && !s_axi_awready && !s_axi_bvalid) begin
                s_axi_awready <= 1'b1;                           // nhan dia chi ghi
                s_axi_wready  <= 1'b1;                           // nhan du lieu ghi
                // bao phan hoi ghi (luu y: bat cung chu ky voi AWREADY/WREADY)
                s_axi_bvalid  <= 1'b1;
                if (s_axi_awaddr[15]) begin                      // bit 15 = 1 -> vung bo dem anh (0x8000..0xFFFF)
                    img_we   <= 1'b1;                            // phat xung ghi 1 pixel
                    img_addr <= s_axi_awaddr[13:2];              // chi so pixel = offset byte / 4
                    img_bgr  <= s_axi_wdata[23:0];               // lay 24 bit thap la {R, G, B}
                end else if (s_axi_awaddr[15:2] == 14'd0) begin  // dia chi 0x0000 -> thanh ghi CTRL
                    start <= s_axi_wdata[0];                     // bit 0 cua du lieu = lenh start
                end                                              // ket thuc re nhanh theo dia chi
            end                                                  // ket thuc xu ly giao dich ghi
        end                                                      // ket thuc nhanh hoat dong
    end                                                          // ket thuc khoi kenh ghi

    // ========================================================================
    // PHAN 5: KENH DOC AXI (AR + R)
    //     Giai ma dia chi doc; doi them 2 chu ky vi RAM logits co do tre doc
    // ========================================================================
    reg [15:0] raddr;                             // chot dia chi doc cua giao dich hien hanh
    reg [1:0]  rwait;                             // bo dem cho du lieu RAM logits san sang
    reg        rpend;                             // co: dang co 1 giao dich doc chua tra ket qua
    integer    ii;                                // bien chay cua vong for (chi dung trong mach to hop)
    reg [5:0]  sel_dec, sel_idx;                  // ky tu giai ma / argmax duoc chon theo dia chi
    always @* begin                               // mach to hop chon phan tu thu i trong idx_flat / dec_flat
        sel_dec = 6'd0; sel_idx = 6'd0;           // mac dinh chon 0
        for (ii = 0; ii < 18; ii = ii + 1) begin  // duyet 18 vi tri
            if (raddr[6:2] == ii) begin           // neu chi so word cua dia chi doc trung vi tri ii
                sel_dec = dec_flat[ii*6 +: 6];    // lay 6 bit ky tu da giai ma tai vi tri ii
                sel_idx = idx_flat[ii*6 +: 6];    // lay 6 bit argmax tai vi tri ii
            end                                   // ket thuc if
        end                                       // ket thuc vong for
    end                                           // ket thuc mach to hop chon

    always @(posedge clk) begin                                // khoi tuan tu xu ly doc
        if (rst) begin                                         // khi reset
            // ha bat tay kenh doc va xoa trang thai cho
            s_axi_arready <= 1'b0; s_axi_rvalid <= 1'b0; rpend <= 1'b0; rwait <= 2'd0;
        end else begin                                         // khi hoat dong binh thuong
            s_axi_arready <= 1'b0;                             // mac dinh ha ARREADY
            if (s_axi_rvalid && s_axi_rready) s_axi_rvalid <= 1'b0;  // master da nhan du lieu -> ha RVALID
            // co dia chi doc moi va khong co giao dich doc nao dang treo
            if (s_axi_arvalid && !s_axi_arready && !rpend && !s_axi_rvalid) begin
                s_axi_arready <= 1'b1;                         // nhan dia chi doc
                raddr       <= s_axi_araddr;                   // luu dia chi doc
                logit_raddr <= s_axi_araddr[12:2];             // dua dia chi word vao RAM logits ngay (bu do tre doc)
                rpend <= 1'b1; rwait <= 2'd2;                  // bat co cho va dat bo dem cho 2 chu ky
            end else if (rpend) begin                          // dang cho du lieu
                if (rwait != 2'd0) rwait <= rwait - 2'd1;      // chua het thoi gian cho thi giam bo dem
                else begin                                     // het thoi gian cho
                    rpend <= 1'b0;                             // xoa co cho
                    s_axi_rvalid <= 1'b1;                      // bao du lieu doc hop le
                    // vung 0x2000..0x3FFF -> tra logit INT32
                    if (raddr[15:13] == 3'b001)          s_axi_rdata <= logit_rdata;
                    // vung 0x01xx -> tra ky tu da giai ma thu i (i < 18)
                    else if (raddr[15:8] == 8'h01)       s_axi_rdata <= (raddr[7:2] < 18) ? {26'd0, sel_dec} : 32'd0;
                    // vung 0x02xx -> tra argmax tai buoc t (t < 18)
                    else if (raddr[15:8] == 8'h02)       s_axi_rdata <= (raddr[7:2] < 18) ? {26'd0, sel_idx} : 32'd0;
                    else case (raddr[7:0])                     // con lai: cac thanh ghi dieu khien/trang thai
                        8'h00:   s_axi_rdata <= 32'd0;         // CTRL doc ve 0
                        8'h04:   s_axi_rdata <= {30'd0, done, busy};  // STATUS: bit1 = done, bit0 = busy
                        8'h08:   s_axi_rdata <= cycles;        // CYCLES: so chu ky lan chay gan nhat
                        8'h0C:   s_axi_rdata <= {27'd0, dec_len};  // DEC_LEN: so ky tu cua chuoi
                        8'h10:   s_axi_rdata <= 32'h4C505231;  // ID: hang 0x4C505231 = "LPR1"
                        default: s_axi_rdata <= 32'd0;         // dia chi khac -> tra 0
                    endcase                                    // ket thuc case thanh ghi
                end                                            // ket thuc nhanh het thoi gian cho
            end                                                // ket thuc xu ly giao dich doc
        end                                                    // ket thuc nhanh hoat dong
    end                                                        // ket thuc khoi kenh doc
endmodule                                                      // ket thuc module lprnet_axi_top
