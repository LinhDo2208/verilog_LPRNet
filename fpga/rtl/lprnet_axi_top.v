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
`timescale 1ns / 1ps

module lprnet_axi_top #(
    parameter WEIGHT_FILE = "lprnet_weights.mem",
    parameter PARAM_FILE  = "lprnet_params.mem",
    parameter HEADW_FILE  = "lprnet_head_w.mem",
    parameter HEADP_FILE  = "lprnet_head_p.mem"
) (
    (* X_INTERFACE_PARAMETER = "ASSOCIATED_BUSIF s_axi, ASSOCIATED_RESET s_axi_aresetn" *)
    input  wire        s_axi_aclk,
    input  wire        s_axi_aresetn,
    input  wire [15:0] s_axi_awaddr,
    input  wire [2:0]  s_axi_awprot,
    input  wire        s_axi_awvalid,
    output reg         s_axi_awready,
    input  wire [31:0] s_axi_wdata,
    input  wire [3:0]  s_axi_wstrb,
    input  wire        s_axi_wvalid,
    output reg         s_axi_wready,
    output wire [1:0]  s_axi_bresp,
    output reg         s_axi_bvalid,
    input  wire        s_axi_bready,
    input  wire [15:0] s_axi_araddr,
    input  wire [2:0]  s_axi_arprot,
    input  wire        s_axi_arvalid,
    output reg         s_axi_arready,
    output reg  [31:0] s_axi_rdata,
    output wire [1:0]  s_axi_rresp,
    output reg         s_axi_rvalid,
    input  wire        s_axi_rready,
    (* X_INTERFACE_INFO = "xilinx.com:signal:interrupt:1.0 irq_done INTERRUPT" *)
    (* X_INTERFACE_PARAMETER = "SENSITIVITY LEVEL_HIGH" *)
    output wire        irq_done
);
    wire clk = s_axi_aclk;
    reg  rst;
    always @(posedge clk) rst <= ~s_axi_aresetn;

    assign s_axi_bresp = 2'b00;
    assign s_axi_rresp = 2'b00;

    // ------------------------------------------------------------------ core
    reg         start;
    wire        busy, done;
    wire [31:0] cycles;
    reg         img_we;
    reg  [11:0] img_addr;
    reg  [23:0] img_bgr;
    reg  [10:0] logit_raddr;
    wire [31:0] logit_rdata;
    wire [18*6-1:0] idx_flat, dec_flat;
    wire [4:0]  dec_len;

    lprnet_core #(.WEIGHT_FILE(WEIGHT_FILE), .PARAM_FILE(PARAM_FILE),
                  .HEADW_FILE(HEADW_FILE), .HEADP_FILE(HEADP_FILE)) u_core (
        .clk(clk), .rst(rst), .start(start), .busy(busy), .done(done), .cycles(cycles),
        .img_we(img_we), .img_addr(img_addr), .img_bgr(img_bgr),
        .logit_raddr(logit_raddr), .logit_rdata(logit_rdata),
        .idx_flat(idx_flat), .dec_flat(dec_flat), .dec_len(dec_len)
    );
    assign irq_done = done;

    // ------------------------------------------------------------------ kenh ghi
    always @(posedge clk) begin
        if (rst) begin
            s_axi_awready <= 1'b0; s_axi_wready <= 1'b0; s_axi_bvalid <= 1'b0;
            start <= 1'b0; img_we <= 1'b0;
        end else begin
            start  <= 1'b0;
            img_we <= 1'b0;
            s_axi_awready <= 1'b0;
            s_axi_wready  <= 1'b0;
            if (s_axi_bvalid && s_axi_bready) s_axi_bvalid <= 1'b0;
            if (s_axi_awvalid && s_axi_wvalid && !s_axi_awready && !s_axi_bvalid) begin
                s_axi_awready <= 1'b1;
                s_axi_wready  <= 1'b1;
                s_axi_bvalid  <= 1'b1;
                if (s_axi_awaddr[15]) begin
                    img_we   <= 1'b1;
                    img_addr <= s_axi_awaddr[13:2];
                    img_bgr  <= s_axi_wdata[23:0];
                end else if (s_axi_awaddr[15:2] == 14'd0) begin
                    start <= s_axi_wdata[0];
                end
            end
        end
    end

    // ------------------------------------------------------------------ kenh doc (tre 2 chu ky cho RAM logits)
    reg [15:0] raddr;
    reg [1:0]  rwait;
    reg        rpend;
    integer    ii;
    reg [5:0]  sel_dec, sel_idx;
    always @* begin
        sel_dec = 6'd0; sel_idx = 6'd0;
        for (ii = 0; ii < 18; ii = ii + 1) begin
            if (raddr[6:2] == ii) begin
                sel_dec = dec_flat[ii*6 +: 6];
                sel_idx = idx_flat[ii*6 +: 6];
            end
        end
    end

    always @(posedge clk) begin
        if (rst) begin
            s_axi_arready <= 1'b0; s_axi_rvalid <= 1'b0; rpend <= 1'b0; rwait <= 2'd0;
        end else begin
            s_axi_arready <= 1'b0;
            if (s_axi_rvalid && s_axi_rready) s_axi_rvalid <= 1'b0;
            if (s_axi_arvalid && !s_axi_arready && !rpend && !s_axi_rvalid) begin
                s_axi_arready <= 1'b1;
                raddr       <= s_axi_araddr;
                logit_raddr <= s_axi_araddr[12:2];
                rpend <= 1'b1; rwait <= 2'd2;
            end else if (rpend) begin
                if (rwait != 2'd0) rwait <= rwait - 2'd1;
                else begin
                    rpend <= 1'b0;
                    s_axi_rvalid <= 1'b1;
                    if (raddr[15:13] == 3'b001)          s_axi_rdata <= logit_rdata;
                    else if (raddr[15:8] == 8'h01)       s_axi_rdata <= (raddr[7:2] < 18) ? {26'd0, sel_dec} : 32'd0;
                    else if (raddr[15:8] == 8'h02)       s_axi_rdata <= (raddr[7:2] < 18) ? {26'd0, sel_idx} : 32'd0;
                    else case (raddr[7:0])
                        8'h00:   s_axi_rdata <= 32'd0;
                        8'h04:   s_axi_rdata <= {30'd0, done, busy};
                        8'h08:   s_axi_rdata <= cycles;
                        8'h0C:   s_axi_rdata <= {27'd0, dec_len};
                        8'h10:   s_axi_rdata <= 32'h4C505231;
                        default: s_axi_rdata <= 32'd0;
                    endcase
                end
            end
        end
    end
endmodule
