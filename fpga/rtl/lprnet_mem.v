// =============================================================================
// lprnet_mem.v - Cac khoi bo nho dung trong bo tang toc LPRNet
//   * lprnet_fmap_ram : RAM 2 cong (1 ghi, 1 doc) cho feature map, doc tre 1 chu ky.
//                       Mac dinh dung UltraRAM tren ZCU104 (XCZU7EV co 96 URAM).
//   * lprnet_rom      : ROM dong bo (doc tre 1 chu ky), nap noi dung bang $readmemh
//                       (trong so duoc nap vao bitstream -> dung Block RAM).
//   * lprnet_sdp_ram  : RAM nho 2 cong (Block RAM) cho global-context / logits.
// =============================================================================
`timescale 1ns / 1ps

module lprnet_fmap_ram #(
    parameter AW = 15,
    parameter DW = 64
) (
    input  wire          clk,
    input  wire          we,
    input  wire [AW-1:0] waddr,
    input  wire [DW-1:0] wdata,
    input  wire [AW-1:0] raddr,
    output reg  [DW-1:0] rdata
);
    // Neu Vivado bao loi suy ra URAM, doi "ultra" thanh "block".
    (* ram_style = "ultra" *) reg [DW-1:0] mem [0:(1<<AW)-1];

    always @(posedge clk) begin
        if (we) mem[waddr] <= wdata;
    end

    always @(posedge clk) begin
        rdata <= mem[raddr];
    end
endmodule


module lprnet_rom #(
    parameter AW        = 12,
    parameter DW        = 1024,
    parameter DEPTH     = 4096,
    parameter INIT_FILE = "lprnet_weights.mem"
) (
    input  wire          clk,
    input  wire [AW-1:0] addr,
    output reg  [DW-1:0] data
);
    (* rom_style = "block" *) reg [DW-1:0] mem [0:DEPTH-1];

    initial begin
        $readmemh(INIT_FILE, mem);
    end

    always @(posedge clk) begin
        data <= mem[addr];
    end
endmodule


module lprnet_sdp_ram #(
    parameter AW = 13,
    parameter DW = 128
) (
    input  wire          clk,
    input  wire          we,
    input  wire [AW-1:0] waddr,
    input  wire [DW-1:0] wdata,
    input  wire [AW-1:0] raddr,
    output reg  [DW-1:0] rdata
);
    (* ram_style = "block" *) reg [DW-1:0] mem [0:(1<<AW)-1];

    always @(posedge clk) begin
        if (we) mem[waddr] <= wdata;
    end

    always @(posedge clk) begin
        rdata <= mem[raddr];
    end
endmodule
