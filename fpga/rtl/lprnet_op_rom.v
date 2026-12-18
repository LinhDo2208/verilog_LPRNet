// File nay duoc SINH TU DONG boi fpga/python/gen_op_rom.py tu bang OPS trong lprnet_fpga.py.
// Khong sua tay - sua OPS trong Python roi chay lai gen_op_rom.py.
//
// Bang lenh cua bo tang toc: moi dong la 1 lop (conv / maxpool / global-context pool / head).
// op_type: 0=CONV 1=MAXPOOL 2=GCPOOL 3=HEAD 4=END ; src/dst: 0=buffer A, 1=buffer B
// ============================================================================
// PHAN 0: THIET LAP CHUNG
// ============================================================================
`timescale 1ns / 1ps  // don vi thoi gian 1 ns, do phan giai 1 ps (chi dung khi mo phong)
// ============================================================================
// PHAN 1: KHAI BAO MODULE VA CAC CONG
//     Dau vao: chi so lenh idx. Dau ra: toan bo truong cua lenh do (mach to hop, khong co clock)
// ============================================================================
module lprnet_op_rom (                // ROM lenh dang mach to hop: idx -> cac truong cua lenh
    input  wire [4:0]  idx,           // chi so lenh hien hanh (0..23) do bo dieu khien dua vao
    output reg  [2:0]  op_type,       // loai lenh: 0=CONV 1=MAXPOOL 2=GCPOOL 3=HEAD 4=END
    output reg         src,           // buffer nguon: 0 = A, 1 = B
    output reg         dst,           // buffer dich: 0 = A, 1 = B
    output reg         in_signed,     // 1 = dau vao co dau (anh goc INT8), 0 = UINT8 sau ReLU
    output reg  [6:0]  hin,           // chieu cao feature map vao
    output reg  [6:0]  win,           // chieu rong feature map vao
    output reg  [5:0]  cinw,          // so tu 64 bit (nhom 8 kenh) moi pixel vao
    output reg  [6:0]  hout,          // chieu cao dau ra
    output reg  [6:0]  wout,          // chieu rong dau ra
    output reg  [6:0]  outw,          // CONV: so nhom 16 kenh ra; pool: so tu ra moi pixel
    output reg  [3:0]  kh,            // chieu cao kernel / cua so
    output reg  [3:0]  kw,            // chieu rong kernel / cua so
    output reg  [1:0]  ph,            // padding theo chieu cao
    output reg  [1:0]  pw,            // padding theo chieu rong
    output reg  [2:0]  sh,            // buoc nhay (stride) theo chieu cao (pooling)
    output reg  [2:0]  sw,            // buoc nhay theo chieu rong (pooling)
    output reg  [2:0]  sd,            // buoc nhay theo kenh cua MaxPool3d (1, 2 hoac 4)
    output reg  [11:0] wbase,         // dia chi tu trong so dau tien cua lop trong ROM trong so
    output reg  [6:0]  pbase,         // dia chi tu tham so requantization dau tien cua lop
    output reg  [5:0]  goff,          // GCPOOL: vi tri tu bat dau cua nhanh trong RAM global context
    output reg  [1:0]  grp            // GCPOOL: so thu tu nhanh global context (0..3)
);                                    // ket thuc danh sach cong
    // ========================================================================
    // PHAN 2: GIAI MA LENH
    //     Mac dinh moi truong = 0 va op_type = END; case chon dung dong lenh theo idx
    // ========================================================================
    always @* begin                   // khoi to hop: dau ra doi ngay khi idx doi
        // gan mac dinh 0 cho moi truong de khong suy ra latch
        {op_type,src,dst,in_signed,hin,win,cinw,hout,wout,outw,kh,kw,ph,pw,sh,sw,sd,wbase,pbase,goff,grp} = 0;
        op_type = 3'd4;               // mac dinh la lenh END (dung lai)
        case (idx)                    // chon lenh theo chi so idx
        // lenh 0 - CONV 3x3  8x24x94 -> 64x22x92: doc buffer A, ghi buffer B, trong so tu tu 0, tham so tu tu 0
        5'd0 : begin op_type=3'd0; src=1'b0; dst=1'b1; in_signed=1'b1; hin=7'd24; win=7'd94; cinw=6'd1; hout=7'd22; wout=7'd92; outw=7'd4; kh=4'd3; kw=4'd3; ph=2'd0; pw=2'd0; sh=3'd1; sw=3'd1; sd=3'd1; wbase=12'd0; pbase=7'd0; goff=6'd0; grp=2'd0; end
        // lenh 1 - GCPOOL nhanh 0, cua so 5x5: doc buffer B, ghi tong cua so vao RAM global context tu tu 0
        5'd1 : begin op_type=3'd2; src=1'b1; dst=1'b0; in_signed=1'b0; hin=7'd22; win=7'd92; cinw=6'd8; hout=7'd4; wout=7'd18; outw=7'd62; kh=4'd5; kw=4'd5; ph=2'd0; pw=2'd0; sh=3'd5; sw=3'd5; sd=3'd1; wbase=12'd0; pbase=7'd0; goff=6'd0; grp=2'd0; end
        // lenh 2 - MAXPOOL3x3 s(1,1) ch/1 -> 64x20x90: doc buffer B, ghi buffer A
        5'd2 : begin op_type=3'd1; src=1'b1; dst=1'b0; in_signed=1'b0; hin=7'd22; win=7'd92; cinw=6'd8; hout=7'd20; wout=7'd90; outw=7'd8; kh=4'd3; kw=4'd3; ph=2'd0; pw=2'd0; sh=3'd1; sw=3'd1; sd=3'd1; wbase=12'd0; pbase=7'd0; goff=6'd0; grp=2'd0; end
        // lenh 3 - CONV 1x1  64x20x90 -> 32x20x90: doc buffer A, ghi buffer B, trong so tu tu 36, tham so tu tu 4
        5'd3 : begin op_type=3'd0; src=1'b0; dst=1'b1; in_signed=1'b0; hin=7'd20; win=7'd90; cinw=6'd8; hout=7'd20; wout=7'd90; outw=7'd2; kh=4'd1; kw=4'd1; ph=2'd0; pw=2'd0; sh=3'd1; sw=3'd1; sd=3'd1; wbase=12'd36; pbase=7'd4; goff=6'd0; grp=2'd0; end
        // lenh 4 - CONV 3x1  32x20x90 -> 32x20x90: doc buffer B, ghi buffer A, trong so tu tu 52, tham so tu tu 6
        5'd4 : begin op_type=3'd0; src=1'b1; dst=1'b0; in_signed=1'b0; hin=7'd20; win=7'd90; cinw=6'd4; hout=7'd20; wout=7'd90; outw=7'd2; kh=4'd3; kw=4'd1; ph=2'd1; pw=2'd0; sh=3'd1; sw=3'd1; sd=3'd1; wbase=12'd52; pbase=7'd6; goff=6'd0; grp=2'd0; end
        // lenh 5 - CONV 1x3  32x20x90 -> 32x20x90: doc buffer A, ghi buffer B, trong so tu tu 76, tham so tu tu 8
        5'd5 : begin op_type=3'd0; src=1'b0; dst=1'b1; in_signed=1'b0; hin=7'd20; win=7'd90; cinw=6'd4; hout=7'd20; wout=7'd90; outw=7'd2; kh=4'd1; kw=4'd3; ph=2'd0; pw=2'd1; sh=3'd1; sw=3'd1; sd=3'd1; wbase=12'd76; pbase=7'd8; goff=6'd0; grp=2'd0; end
        // lenh 6 - CONV 1x1  32x20x90 -> 128x20x90: doc buffer B, ghi buffer A, trong so tu tu 100, tham so tu tu 10
        5'd6 : begin op_type=3'd0; src=1'b1; dst=1'b0; in_signed=1'b0; hin=7'd20; win=7'd90; cinw=6'd4; hout=7'd20; wout=7'd90; outw=7'd8; kh=4'd1; kw=4'd1; ph=2'd0; pw=2'd0; sh=3'd1; sw=3'd1; sd=3'd1; wbase=12'd100; pbase=7'd10; goff=6'd0; grp=2'd0; end
        // lenh 7 - GCPOOL nhanh 1, cua so 5x5: doc buffer A, ghi tong cua so vao RAM global context tu tu 8
        5'd7 : begin op_type=3'd2; src=1'b0; dst=1'b0; in_signed=1'b0; hin=7'd20; win=7'd90; cinw=6'd16; hout=7'd4; wout=7'd18; outw=7'd62; kh=4'd5; kw=4'd5; ph=2'd0; pw=2'd0; sh=3'd5; sw=3'd5; sd=3'd1; wbase=12'd0; pbase=7'd0; goff=6'd8; grp=2'd1; end
        // lenh 8 - MAXPOOL3x3 s(1,2) ch/2 -> 64x18x44: doc buffer A, ghi buffer B
        5'd8 : begin op_type=3'd1; src=1'b0; dst=1'b1; in_signed=1'b0; hin=7'd20; win=7'd90; cinw=6'd16; hout=7'd18; wout=7'd44; outw=7'd8; kh=4'd3; kw=4'd3; ph=2'd0; pw=2'd0; sh=3'd1; sw=3'd2; sd=3'd2; wbase=12'd0; pbase=7'd0; goff=6'd0; grp=2'd0; end
        // lenh 9 - CONV 1x1  64x18x44 -> 64x18x44: doc buffer B, ghi buffer A, trong so tu tu 132, tham so tu tu 18
        5'd9 : begin op_type=3'd0; src=1'b1; dst=1'b0; in_signed=1'b0; hin=7'd18; win=7'd44; cinw=6'd8; hout=7'd18; wout=7'd44; outw=7'd4; kh=4'd1; kw=4'd1; ph=2'd0; pw=2'd0; sh=3'd1; sw=3'd1; sd=3'd1; wbase=12'd132; pbase=7'd18; goff=6'd0; grp=2'd0; end
        // lenh 10 - CONV 3x1  64x18x44 -> 64x18x44: doc buffer A, ghi buffer B, trong so tu tu 164, tham so tu tu 22
        5'd10: begin op_type=3'd0; src=1'b0; dst=1'b1; in_signed=1'b0; hin=7'd18; win=7'd44; cinw=6'd8; hout=7'd18; wout=7'd44; outw=7'd4; kh=4'd3; kw=4'd1; ph=2'd1; pw=2'd0; sh=3'd1; sw=3'd1; sd=3'd1; wbase=12'd164; pbase=7'd22; goff=6'd0; grp=2'd0; end
        // lenh 11 - CONV 1x3  64x18x44 -> 64x18x44: doc buffer B, ghi buffer A, trong so tu tu 260, tham so tu tu 26
        5'd11: begin op_type=3'd0; src=1'b1; dst=1'b0; in_signed=1'b0; hin=7'd18; win=7'd44; cinw=6'd8; hout=7'd18; wout=7'd44; outw=7'd4; kh=4'd1; kw=4'd3; ph=2'd0; pw=2'd1; sh=3'd1; sw=3'd1; sd=3'd1; wbase=12'd260; pbase=7'd26; goff=6'd0; grp=2'd0; end
        // lenh 12 - CONV 1x1  64x18x44 -> 256x18x44: doc buffer A, ghi buffer B, trong so tu tu 356, tham so tu tu 30
        5'd12: begin op_type=3'd0; src=1'b0; dst=1'b1; in_signed=1'b0; hin=7'd18; win=7'd44; cinw=6'd8; hout=7'd18; wout=7'd44; outw=7'd16; kh=4'd1; kw=4'd1; ph=2'd0; pw=2'd0; sh=3'd1; sw=3'd1; sd=3'd1; wbase=12'd356; pbase=7'd30; goff=6'd0; grp=2'd0; end
        // lenh 13 - CONV 1x1  256x18x44 -> 64x18x44: doc buffer B, ghi buffer A, trong so tu tu 484, tham so tu tu 46
        5'd13: begin op_type=3'd0; src=1'b1; dst=1'b0; in_signed=1'b0; hin=7'd18; win=7'd44; cinw=6'd32; hout=7'd18; wout=7'd44; outw=7'd4; kh=4'd1; kw=4'd1; ph=2'd0; pw=2'd0; sh=3'd1; sw=3'd1; sd=3'd1; wbase=12'd484; pbase=7'd46; goff=6'd0; grp=2'd0; end
        // lenh 14 - CONV 3x1  64x18x44 -> 64x18x44: doc buffer A, ghi buffer B, trong so tu tu 612, tham so tu tu 50
        5'd14: begin op_type=3'd0; src=1'b0; dst=1'b1; in_signed=1'b0; hin=7'd18; win=7'd44; cinw=6'd8; hout=7'd18; wout=7'd44; outw=7'd4; kh=4'd3; kw=4'd1; ph=2'd1; pw=2'd0; sh=3'd1; sw=3'd1; sd=3'd1; wbase=12'd612; pbase=7'd50; goff=6'd0; grp=2'd0; end
        // lenh 15 - CONV 1x3  64x18x44 -> 64x18x44: doc buffer B, ghi buffer A, trong so tu tu 708, tham so tu tu 54
        5'd15: begin op_type=3'd0; src=1'b1; dst=1'b0; in_signed=1'b0; hin=7'd18; win=7'd44; cinw=6'd8; hout=7'd18; wout=7'd44; outw=7'd4; kh=4'd1; kw=4'd3; ph=2'd0; pw=2'd1; sh=3'd1; sw=3'd1; sd=3'd1; wbase=12'd708; pbase=7'd54; goff=6'd0; grp=2'd0; end
        // lenh 16 - CONV 1x1  64x18x44 -> 256x18x44: doc buffer A, ghi buffer B, trong so tu tu 804, tham so tu tu 58
        5'd16: begin op_type=3'd0; src=1'b0; dst=1'b1; in_signed=1'b0; hin=7'd18; win=7'd44; cinw=6'd8; hout=7'd18; wout=7'd44; outw=7'd16; kh=4'd1; kw=4'd1; ph=2'd0; pw=2'd0; sh=3'd1; sw=3'd1; sd=3'd1; wbase=12'd804; pbase=7'd58; goff=6'd0; grp=2'd0; end
        // lenh 17 - GCPOOL nhanh 2, cua so 4x10: doc buffer B, ghi tong cua so vao RAM global context tu tu 24
        5'd17: begin op_type=3'd2; src=1'b1; dst=1'b0; in_signed=1'b0; hin=7'd18; win=7'd44; cinw=6'd32; hout=7'd4; wout=7'd18; outw=7'd62; kh=4'd4; kw=4'd10; ph=2'd0; pw=2'd0; sh=3'd4; sw=3'd2; sd=3'd1; wbase=12'd0; pbase=7'd0; goff=6'd24; grp=2'd2; end
        // lenh 18 - MAXPOOL3x3 s(1,2) ch/4 -> 64x16x21: doc buffer B, ghi buffer A
        5'd18: begin op_type=3'd1; src=1'b1; dst=1'b0; in_signed=1'b0; hin=7'd18; win=7'd44; cinw=6'd32; hout=7'd16; wout=7'd21; outw=7'd8; kh=4'd3; kw=4'd3; ph=2'd0; pw=2'd0; sh=3'd1; sw=3'd2; sd=3'd4; wbase=12'd0; pbase=7'd0; goff=6'd0; grp=2'd0; end
        // lenh 19 - CONV 1x4  64x16x21 -> 256x16x18: doc buffer A, ghi buffer B, trong so tu tu 932, tham so tu tu 74
        5'd19: begin op_type=3'd0; src=1'b0; dst=1'b1; in_signed=1'b0; hin=7'd16; win=7'd21; cinw=6'd8; hout=7'd16; wout=7'd18; outw=7'd16; kh=4'd1; kw=4'd4; ph=2'd0; pw=2'd0; sh=3'd1; sw=3'd1; sd=3'd1; wbase=12'd932; pbase=7'd74; goff=6'd0; grp=2'd0; end
        // lenh 20 - CONV 13x1  256x16x18 -> 48x4x18: doc buffer B, ghi buffer A, trong so tu tu 1444, tham so tu tu 90
        5'd20: begin op_type=3'd0; src=1'b1; dst=1'b0; in_signed=1'b0; hin=7'd16; win=7'd18; cinw=6'd32; hout=7'd4; wout=7'd18; outw=7'd3; kh=4'd13; kw=4'd1; ph=2'd0; pw=2'd0; sh=3'd1; sw=3'd1; sd=3'd1; wbase=12'd1444; pbase=7'd90; goff=6'd0; grp=2'd0; end
        // lenh 21 - GCPOOL nhanh 3, cua so 1x1: doc buffer A, ghi tong cua so vao RAM global context tu tu 56
        5'd21: begin op_type=3'd2; src=1'b0; dst=1'b0; in_signed=1'b0; hin=7'd4; win=7'd18; cinw=6'd6; hout=7'd4; wout=7'd18; outw=7'd62; kh=4'd1; kw=4'd1; ph=2'd0; pw=2'd0; sh=3'd1; sw=3'd1; sd=3'd1; wbase=12'd0; pbase=7'd0; goff=6'd56; grp=2'd3; end
        5'd22: op_type = 3'd3;   // lenh 22 - HEAD: chay khoi Head: chuan hoa global context, Conv 1x1, ArgMax, CTC
        5'd23: op_type = 3'd4;   // lenh 23 - END: ket thuc mang: bo dieu khien bat co done
        default: op_type = 3'd4;      // idx ngoai bang lenh -> coi nhu END
        endcase                       // ket thuc case chon lenh
    end                               // ket thuc khoi to hop
endmodule                             // ket thuc module lprnet_op_rom
