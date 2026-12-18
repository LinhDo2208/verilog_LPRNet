// =============================================================================
// lprnet_mem.v - Cac khoi bo nho dung trong bo tang toc LPRNet
//   * lprnet_fmap_ram : RAM 2 cong (1 ghi, 1 doc) cho feature map, doc tre 1 chu ky.
//                       Mac dinh dung UltraRAM tren ZCU104 (XCZU7EV co 96 URAM).
//   * lprnet_rom      : ROM dong bo (doc tre 1 chu ky), nap noi dung bang $readmemh
//                       (trong so duoc nap vao bitstream -> dung Block RAM).
//   * lprnet_sdp_ram  : RAM nho 2 cong (Block RAM) cho global-context / logits.
// =============================================================================
// ============================================================================
// PHAN 0: THIET LAP CHUNG
//     Don vi thoi gian mo phong / do chinh xac dung cho tat ca module ben duoi
// ============================================================================
`timescale 1ns / 1ps  // don vi thoi gian 1 ns, do phan giai 1 ps (chi dung khi mo phong)

// ============================================================================
// PHAN 1: lprnet_fmap_ram - RAM feature map (ping-pong A/B)
//     1 cong ghi + 1 cong doc, doc tre 1 chu ky, mac dinh suy ra UltraRAM
// ============================================================================
module lprnet_fmap_ram #(        // khai bao module RAM feature map, co tham so
    parameter AW = 15,           // AW = so bit dia chi -> RAM co 2^AW tu (mac dinh 32.768 tu)
    parameter DW = 64            // DW = do rong moi tu = 64 bit = 8 kenh x 8 bit
) (                              // ket thuc danh sach tham so, bat dau danh sach cong
    input  wire          clk,    // clock he thong, moi thao tac xay ra o canh len
    input  wire          we,     // cho phep ghi: 1 = ghi wdata vao dia chi waddr
    input  wire [AW-1:0] waddr,  // dia chi ghi
    input  wire [DW-1:0] wdata,  // du lieu can ghi (8 kenh UINT8)
    input  wire [AW-1:0] raddr,  // dia chi doc
    output reg  [DW-1:0] rdata   // du lieu doc ra, xuat hien sau 1 chu ky (thanh ghi)
);                               // ket thuc danh sach cong
    // Neu Vivado bao loi suy ra URAM, doi "ultra" thanh "block".
    // mang nho 2^AW tu x DW bit; thuoc tinh ep Vivado dung UltraRAM
    (* ram_style = "ultra" *) reg [DW-1:0] mem [0:(1<<AW)-1];

    always @(posedge clk) begin       // khoi ghi dong bo theo canh len clock
        if (we) mem[waddr] <= wdata;  // neu we = 1 thi ghi du lieu vao o nho waddr
    end                               // ket thuc khoi ghi

    always @(posedge clk) begin  // khoi doc dong bo theo canh len clock
        rdata <= mem[raddr];     // chot du lieu o raddr vao thanh ghi ra -> tre doc 1 chu ky
    end                          // ket thuc khoi doc
endmodule                        // ket thuc module lprnet_fmap_ram


// ============================================================================
// PHAN 2: lprnet_rom - ROM trong so / tham so
//     Noi dung nap tu file .mem khi cau hinh FPGA, doc tre 1 chu ky, suy ra Block RAM
// ============================================================================
module lprnet_rom #(                                         // khai bao module ROM dong bo, co tham so
    parameter AW        = 12,                                // AW = so bit dia chi
    // DW = do rong moi tu (mac dinh 1.024 bit = 16 kenh ra x 8 kenh vao x 8 bit)
    parameter DW        = 1024,
    parameter DEPTH     = 4096,                              // DEPTH = so tu that su cua ROM
    parameter INIT_FILE = "lprnet_weights.mem"               // ten file .mem (hex) chua noi dung ROM
) (                                                          // ket thuc tham so, bat dau danh sach cong
    input  wire          clk,                                // clock he thong
    input  wire [AW-1:0] addr,                               // dia chi doc
    output reg  [DW-1:0] data                                // du lieu doc ra, tre 1 chu ky
);                                                           // ket thuc danh sach cong
    // mang nho DEPTH tu x DW bit; thuoc tinh ep Vivado dung Block RAM
    (* rom_style = "block" *) reg [DW-1:0] mem [0:DEPTH-1];

    initial begin                   // khoi khoi tao chi chay 1 lan (luc tong hop/mo phong)
        $readmemh(INIT_FILE, mem);  // nap noi dung file hex INIT_FILE vao mang mem
    end                             // ket thuc khoi khoi tao

    always @(posedge clk) begin  // khoi doc dong bo theo canh len clock
        data <= mem[addr];       // chot tu o dia chi addr vao thanh ghi data
    end                          // ket thuc khoi doc
endmodule                        // ket thuc module lprnet_rom


// ============================================================================
// PHAN 3: lprnet_sdp_ram - RAM nho 2 cong (global context, logits)
//     1 cong ghi + 1 cong doc, doc tre 1 chu ky, suy ra Block RAM
// ============================================================================
module lprnet_sdp_ram #(                                       // khai bao module RAM 2 cong don gian (simple dual-port)
    parameter AW = 13,                                         // AW = so bit dia chi
    // DW = do rong moi tu (mac dinh 128 bit = 8 kenh x 16 bit)
    parameter DW = 128
) (                                                            // ket thuc tham so, bat dau danh sach cong
    input  wire          clk,                                  // clock he thong
    input  wire          we,                                   // cho phep ghi
    input  wire [AW-1:0] waddr,                                // dia chi ghi
    input  wire [DW-1:0] wdata,                                // du lieu ghi
    input  wire [AW-1:0] raddr,                                // dia chi doc
    output reg  [DW-1:0] rdata                                 // du lieu doc ra, tre 1 chu ky
);                                                             // ket thuc danh sach cong
    (* ram_style = "block" *) reg [DW-1:0] mem [0:(1<<AW)-1];  // mang nho 2^AW tu x DW bit; ep Vivado dung Block RAM

    always @(posedge clk) begin       // khoi ghi dong bo
        if (we) mem[waddr] <= wdata;  // neu we = 1 thi ghi wdata vao o waddr
    end                               // ket thuc khoi ghi

    always @(posedge clk) begin  // khoi doc dong bo
        rdata <= mem[raddr];     // chot du lieu o raddr vao thanh ghi ra
    end                          // ket thuc khoi doc
endmodule                        // ket thuc module lprnet_sdp_ram
