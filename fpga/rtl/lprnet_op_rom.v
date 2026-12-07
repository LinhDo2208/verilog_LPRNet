// File nay duoc SINH TU DONG boi fpga/python/gen_op_rom.py tu bang OPS trong lprnet_fpga.py.
// Khong sua tay - sua OPS trong Python roi chay lai gen_op_rom.py.
//
// Bang lenh cua bo tang toc: moi dong la 1 lop (conv / maxpool / global-context pool / head).
// op_type: 0=CONV 1=MAXPOOL 2=GCPOOL 3=HEAD 4=END ; src/dst: 0=buffer A, 1=buffer B
`timescale 1ns / 1ps
module lprnet_op_rom (
    input  wire [4:0]  idx,
    output reg  [2:0]  op_type,
    output reg         src,
    output reg         dst,
    output reg         in_signed,
    output reg  [6:0]  hin,
    output reg  [6:0]  win,
    output reg  [5:0]  cinw,
    output reg  [6:0]  hout,
    output reg  [6:0]  wout,
    output reg  [6:0]  outw,
    output reg  [3:0]  kh,
    output reg  [3:0]  kw,
    output reg  [1:0]  ph,
    output reg  [1:0]  pw,
    output reg  [2:0]  sh,
    output reg  [2:0]  sw,
    output reg  [2:0]  sd,
    output reg  [11:0] wbase,
    output reg  [6:0]  pbase,
    output reg  [5:0]  goff,
    output reg  [1:0]  grp
);
    always @* begin
        {op_type,src,dst,in_signed,hin,win,cinw,hout,wout,outw,kh,kw,ph,pw,sh,sw,sd,wbase,pbase,goff,grp} = 0;
        op_type = 3'd4;
        case (idx)
        // CONV 3x3  8x24x94 -> 64x22x92
        5'd0 : begin op_type=3'd0; src=1'b0; dst=1'b1; in_signed=1'b1; hin=7'd24; win=7'd94; cinw=6'd1; hout=7'd22; wout=7'd92; outw=7'd4; kh=4'd3; kw=4'd3; ph=2'd0; pw=2'd0; sh=3'd1; sw=3'd1; sd=3'd1; wbase=12'd0; pbase=7'd0; goff=6'd0; grp=2'd0; end
        // GCPOOL nhanh 0, cua so 5x5
        5'd1 : begin op_type=3'd2; src=1'b1; dst=1'b0; in_signed=1'b0; hin=7'd22; win=7'd92; cinw=6'd8; hout=7'd4; wout=7'd18; outw=7'd62; kh=4'd5; kw=4'd5; ph=2'd0; pw=2'd0; sh=3'd5; sw=3'd5; sd=3'd1; wbase=12'd0; pbase=7'd0; goff=6'd0; grp=2'd0; end
        // MAXPOOL3x3 s(1,1) ch/1 -> 64x20x90
        5'd2 : begin op_type=3'd1; src=1'b1; dst=1'b0; in_signed=1'b0; hin=7'd22; win=7'd92; cinw=6'd8; hout=7'd20; wout=7'd90; outw=7'd8; kh=4'd3; kw=4'd3; ph=2'd0; pw=2'd0; sh=3'd1; sw=3'd1; sd=3'd1; wbase=12'd0; pbase=7'd0; goff=6'd0; grp=2'd0; end
        // CONV 1x1  64x20x90 -> 32x20x90
        5'd3 : begin op_type=3'd0; src=1'b0; dst=1'b1; in_signed=1'b0; hin=7'd20; win=7'd90; cinw=6'd8; hout=7'd20; wout=7'd90; outw=7'd2; kh=4'd1; kw=4'd1; ph=2'd0; pw=2'd0; sh=3'd1; sw=3'd1; sd=3'd1; wbase=12'd36; pbase=7'd4; goff=6'd0; grp=2'd0; end
        // CONV 3x1  32x20x90 -> 32x20x90
        5'd4 : begin op_type=3'd0; src=1'b1; dst=1'b0; in_signed=1'b0; hin=7'd20; win=7'd90; cinw=6'd4; hout=7'd20; wout=7'd90; outw=7'd2; kh=4'd3; kw=4'd1; ph=2'd1; pw=2'd0; sh=3'd1; sw=3'd1; sd=3'd1; wbase=12'd52; pbase=7'd6; goff=6'd0; grp=2'd0; end
        // CONV 1x3  32x20x90 -> 32x20x90
        5'd5 : begin op_type=3'd0; src=1'b0; dst=1'b1; in_signed=1'b0; hin=7'd20; win=7'd90; cinw=6'd4; hout=7'd20; wout=7'd90; outw=7'd2; kh=4'd1; kw=4'd3; ph=2'd0; pw=2'd1; sh=3'd1; sw=3'd1; sd=3'd1; wbase=12'd76; pbase=7'd8; goff=6'd0; grp=2'd0; end
        // CONV 1x1  32x20x90 -> 128x20x90
        5'd6 : begin op_type=3'd0; src=1'b1; dst=1'b0; in_signed=1'b0; hin=7'd20; win=7'd90; cinw=6'd4; hout=7'd20; wout=7'd90; outw=7'd8; kh=4'd1; kw=4'd1; ph=2'd0; pw=2'd0; sh=3'd1; sw=3'd1; sd=3'd1; wbase=12'd100; pbase=7'd10; goff=6'd0; grp=2'd0; end
        // GCPOOL nhanh 1, cua so 5x5
        5'd7 : begin op_type=3'd2; src=1'b0; dst=1'b0; in_signed=1'b0; hin=7'd20; win=7'd90; cinw=6'd16; hout=7'd4; wout=7'd18; outw=7'd62; kh=4'd5; kw=4'd5; ph=2'd0; pw=2'd0; sh=3'd5; sw=3'd5; sd=3'd1; wbase=12'd0; pbase=7'd0; goff=6'd8; grp=2'd1; end
        // MAXPOOL3x3 s(1,2) ch/2 -> 64x18x44
        5'd8 : begin op_type=3'd1; src=1'b0; dst=1'b1; in_signed=1'b0; hin=7'd20; win=7'd90; cinw=6'd16; hout=7'd18; wout=7'd44; outw=7'd8; kh=4'd3; kw=4'd3; ph=2'd0; pw=2'd0; sh=3'd1; sw=3'd2; sd=3'd2; wbase=12'd0; pbase=7'd0; goff=6'd0; grp=2'd0; end
        // CONV 1x1  64x18x44 -> 64x18x44
        5'd9 : begin op_type=3'd0; src=1'b1; dst=1'b0; in_signed=1'b0; hin=7'd18; win=7'd44; cinw=6'd8; hout=7'd18; wout=7'd44; outw=7'd4; kh=4'd1; kw=4'd1; ph=2'd0; pw=2'd0; sh=3'd1; sw=3'd1; sd=3'd1; wbase=12'd132; pbase=7'd18; goff=6'd0; grp=2'd0; end
        // CONV 3x1  64x18x44 -> 64x18x44
        5'd10: begin op_type=3'd0; src=1'b0; dst=1'b1; in_signed=1'b0; hin=7'd18; win=7'd44; cinw=6'd8; hout=7'd18; wout=7'd44; outw=7'd4; kh=4'd3; kw=4'd1; ph=2'd1; pw=2'd0; sh=3'd1; sw=3'd1; sd=3'd1; wbase=12'd164; pbase=7'd22; goff=6'd0; grp=2'd0; end
        // CONV 1x3  64x18x44 -> 64x18x44
        5'd11: begin op_type=3'd0; src=1'b1; dst=1'b0; in_signed=1'b0; hin=7'd18; win=7'd44; cinw=6'd8; hout=7'd18; wout=7'd44; outw=7'd4; kh=4'd1; kw=4'd3; ph=2'd0; pw=2'd1; sh=3'd1; sw=3'd1; sd=3'd1; wbase=12'd260; pbase=7'd26; goff=6'd0; grp=2'd0; end
        // CONV 1x1  64x18x44 -> 256x18x44
        5'd12: begin op_type=3'd0; src=1'b0; dst=1'b1; in_signed=1'b0; hin=7'd18; win=7'd44; cinw=6'd8; hout=7'd18; wout=7'd44; outw=7'd16; kh=4'd1; kw=4'd1; ph=2'd0; pw=2'd0; sh=3'd1; sw=3'd1; sd=3'd1; wbase=12'd356; pbase=7'd30; goff=6'd0; grp=2'd0; end
        // CONV 1x1  256x18x44 -> 64x18x44
        5'd13: begin op_type=3'd0; src=1'b1; dst=1'b0; in_signed=1'b0; hin=7'd18; win=7'd44; cinw=6'd32; hout=7'd18; wout=7'd44; outw=7'd4; kh=4'd1; kw=4'd1; ph=2'd0; pw=2'd0; sh=3'd1; sw=3'd1; sd=3'd1; wbase=12'd484; pbase=7'd46; goff=6'd0; grp=2'd0; end
        // CONV 3x1  64x18x44 -> 64x18x44
        5'd14: begin op_type=3'd0; src=1'b0; dst=1'b1; in_signed=1'b0; hin=7'd18; win=7'd44; cinw=6'd8; hout=7'd18; wout=7'd44; outw=7'd4; kh=4'd3; kw=4'd1; ph=2'd1; pw=2'd0; sh=3'd1; sw=3'd1; sd=3'd1; wbase=12'd612; pbase=7'd50; goff=6'd0; grp=2'd0; end
        // CONV 1x3  64x18x44 -> 64x18x44
        5'd15: begin op_type=3'd0; src=1'b1; dst=1'b0; in_signed=1'b0; hin=7'd18; win=7'd44; cinw=6'd8; hout=7'd18; wout=7'd44; outw=7'd4; kh=4'd1; kw=4'd3; ph=2'd0; pw=2'd1; sh=3'd1; sw=3'd1; sd=3'd1; wbase=12'd708; pbase=7'd54; goff=6'd0; grp=2'd0; end
        // CONV 1x1  64x18x44 -> 256x18x44
        5'd16: begin op_type=3'd0; src=1'b0; dst=1'b1; in_signed=1'b0; hin=7'd18; win=7'd44; cinw=6'd8; hout=7'd18; wout=7'd44; outw=7'd16; kh=4'd1; kw=4'd1; ph=2'd0; pw=2'd0; sh=3'd1; sw=3'd1; sd=3'd1; wbase=12'd804; pbase=7'd58; goff=6'd0; grp=2'd0; end
        // GCPOOL nhanh 2, cua so 4x10
        5'd17: begin op_type=3'd2; src=1'b1; dst=1'b0; in_signed=1'b0; hin=7'd18; win=7'd44; cinw=6'd32; hout=7'd4; wout=7'd18; outw=7'd62; kh=4'd4; kw=4'd10; ph=2'd0; pw=2'd0; sh=3'd4; sw=3'd2; sd=3'd1; wbase=12'd0; pbase=7'd0; goff=6'd24; grp=2'd2; end
        // MAXPOOL3x3 s(1,2) ch/4 -> 64x16x21
        5'd18: begin op_type=3'd1; src=1'b1; dst=1'b0; in_signed=1'b0; hin=7'd18; win=7'd44; cinw=6'd32; hout=7'd16; wout=7'd21; outw=7'd8; kh=4'd3; kw=4'd3; ph=2'd0; pw=2'd0; sh=3'd1; sw=3'd2; sd=3'd4; wbase=12'd0; pbase=7'd0; goff=6'd0; grp=2'd0; end
        // CONV 1x4  64x16x21 -> 256x16x18
        5'd19: begin op_type=3'd0; src=1'b0; dst=1'b1; in_signed=1'b0; hin=7'd16; win=7'd21; cinw=6'd8; hout=7'd16; wout=7'd18; outw=7'd16; kh=4'd1; kw=4'd4; ph=2'd0; pw=2'd0; sh=3'd1; sw=3'd1; sd=3'd1; wbase=12'd932; pbase=7'd74; goff=6'd0; grp=2'd0; end
        // CONV 13x1  256x16x18 -> 48x4x18
        5'd20: begin op_type=3'd0; src=1'b1; dst=1'b0; in_signed=1'b0; hin=7'd16; win=7'd18; cinw=6'd32; hout=7'd4; wout=7'd18; outw=7'd3; kh=4'd13; kw=4'd1; ph=2'd0; pw=2'd0; sh=3'd1; sw=3'd1; sd=3'd1; wbase=12'd1444; pbase=7'd90; goff=6'd0; grp=2'd0; end
        // GCPOOL nhanh 3, cua so 1x1
        5'd21: begin op_type=3'd2; src=1'b0; dst=1'b0; in_signed=1'b0; hin=7'd4; win=7'd18; cinw=6'd6; hout=7'd4; wout=7'd18; outw=7'd62; kh=4'd1; kw=4'd1; ph=2'd0; pw=2'd0; sh=3'd1; sw=3'd1; sd=3'd1; wbase=12'd0; pbase=7'd0; goff=6'd56; grp=2'd3; end
        5'd22: op_type = 3'd3;   // HEAD
        5'd23: op_type = 3'd4;   // END
        default: op_type = 3'd4;
        endcase
    end
endmodule
