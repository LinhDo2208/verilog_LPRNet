// =============================================================================
// tb_lprnet.v - Testbench mo phong toan bo bo tang toc qua giao tiep AXI4-Lite
//
// 1) Doc anh tu test_image.mem (tao boi fpga/python/make_test_vector.py)
// 2) Ghi 2256 pixel vao 0x8000.. qua AXI, ghi CTRL.start
// 3) Doi STATUS.done, doc ket qua (chuoi bien so, argmax, logits)
// 4) So sanh voi test_expected.mem (mo hinh so nguyen Python, bit-exact)
//
// Cac file .mem phai nam trong thu muc chay mo phong (Vivado tu copy neu
// cac file .mem duoc add vao project; voi Icarus: chay trong fpga/mem).
// =============================================================================
`timescale 1ns / 1ps

module tb_lprnet;
    reg clk = 1'b0;
    reg aresetn = 1'b0;
    always #5 clk = ~clk;          // 100 MHz

    reg  [15:0] awaddr;  reg awvalid = 0; wire awready;
    reg  [31:0] wdata;   reg wvalid = 0;  wire wready;
    wire [1:0]  bresp;   wire bvalid;     reg bready = 0;
    reg  [15:0] araddr;  reg arvalid = 0; wire arready;
    wire [31:0] rdata;   wire [1:0] rresp; wire rvalid; reg rready = 0;
    wire        irq;

    lprnet_axi_top dut (
        .s_axi_aclk(clk), .s_axi_aresetn(aresetn),
        .s_axi_awaddr(awaddr), .s_axi_awprot(3'd0), .s_axi_awvalid(awvalid), .s_axi_awready(awready),
        .s_axi_wdata(wdata), .s_axi_wstrb(4'hf), .s_axi_wvalid(wvalid), .s_axi_wready(wready),
        .s_axi_bresp(bresp), .s_axi_bvalid(bvalid), .s_axi_bready(bready),
        .s_axi_araddr(araddr), .s_axi_arprot(3'd0), .s_axi_arvalid(arvalid), .s_axi_arready(arready),
        .s_axi_rdata(rdata), .s_axi_rresp(rresp), .s_axi_rvalid(rvalid), .s_axi_rready(rready),
        .irq_done(irq)
    );

    task axi_write(input [15:0] addr, input [31:0] data);
        begin
            @(posedge clk);
            awaddr <= addr; wdata <= data; awvalid <= 1'b1; wvalid <= 1'b1; bready <= 1'b1;
            @(posedge clk);
            while (!(awready && wready)) @(posedge clk);
            awvalid <= 1'b0; wvalid <= 1'b0;
            while (!bvalid) @(posedge clk);
            @(posedge clk);
            bready <= 1'b0;
        end
    endtask

    task axi_read(input [15:0] addr, output [31:0] data);
        begin
            @(posedge clk);
            araddr <= addr; arvalid <= 1'b1; rready <= 1'b1;
            @(posedge clk);
            while (!arready) @(posedge clk);
            arvalid <= 1'b0;
            while (!rvalid) @(posedge clk);
            data = rdata;
            @(posedge clk);
            rready <= 1'b0;
        end
    endtask

    // bang ky tu (chi so 36 = 'Đ' in ra la 'D-')
    function [15:0] ch;
        input [5:0] c;
        begin
            if (c < 10)       ch = {8'h20, 8'h30 + c};
            else case (c)
                10: ch = " A"; 11: ch = " B"; 12: ch = " C"; 13: ch = " D"; 14: ch = " E"; 15: ch = " F";
                16: ch = " G"; 17: ch = " H"; 18: ch = " J"; 19: ch = " K"; 20: ch = " L"; 21: ch = " M";
                22: ch = " N"; 23: ch = " P"; 24: ch = " Q"; 25: ch = " R"; 26: ch = " S"; 27: ch = " T";
                28: ch = " U"; 29: ch = " V"; 30: ch = " W"; 31: ch = " X"; 32: ch = " Y"; 33: ch = " Z";
                34: ch = " I"; 35: ch = " O"; 36: ch = "D-"; default: ch = " -";
            endcase
        end
    endfunction

    reg [31:0] img [0:2255];
    reg [31:0] exp_mem [0:18+1+18+38*18-1];
    reg [31:0] v, len;
    integer i, t, c, errors, have_exp;
    reg [8*40-1:0] plate;
    reg [15:0] chs;

    initial begin
        errors = 0;
        $readmemh("test_image.mem", img);
        have_exp = 1;
        $readmemh("test_expected.mem", exp_mem);
        if (exp_mem[0] === 32'bx) have_exp = 0;

        repeat (10) @(posedge clk);
        aresetn = 1'b1;
        repeat (5) @(posedge clk);

        axi_read(16'h0010, v);
        $display("[TB] ID = %h", v);
        $display("[TB] Nap anh 94x24 (2256 pixel) qua AXI ...");
        for (i = 0; i < 2256; i = i + 1) axi_write(16'h8000 + i*4, img[i]);

        $display("[TB] Start @ %0d ns", $time);
        axi_write(16'h0000, 32'h1);
        v = 0;
        while (!v[1]) begin
            repeat (2000) @(posedge clk);
            axi_read(16'h0004, v);
        end
        axi_read(16'h0008, v);
        $display("[TB] Xong sau %0d chu ky (%0.2f ms @100 MHz)", v, v / 100000.0);

        axi_read(16'h000C, len);
        plate = "";
        for (i = 0; i < len; i = i + 1) begin
            axi_read(16'h0100 + i*4, v);
            if (v[5:0] == 6'd36) plate = {plate, 16'hC490};      // 'Đ' (UTF-8)
            else begin chs = ch(v[5:0]); plate = {plate, chs[7:0]}; end
            if (have_exp && v !== exp_mem[19+i]) errors = errors + 1;
        end
        $display("[TB] BIEN SO = %0s  (%0d ky tu)", plate, len);
        if (have_exp && len !== exp_mem[18]) errors = errors + 1;

        $write("[TB] argmax:");
        for (t = 0; t < 18; t = t + 1) begin
            axi_read(16'h0200 + t*4, v);
            $write(" %0d", v);
            if (have_exp && v !== exp_mem[t]) errors = errors + 1;
        end
        $write("\n");

        if (have_exp) begin
            for (t = 0; t < 18; t = t + 1)
                for (c = 0; c < 38; c = c + 1) begin
                    axi_read(16'h2000 + (t*64 + c)*4, v);
                    if (v !== exp_mem[37 + t*38 + c]) begin
                        if (errors < 10) $display("[TB] SAI logit t=%0d c=%0d: RTL=%h  Python=%h", t, c, v, exp_mem[37 + t*38 + c]);
                        errors = errors + 1;
                    end
                end
            if (errors == 0) $display("[TB] PASS: logits/argmax/chuoi khop bit-exact voi mo hinh Python");
            else             $display("[TB] FAIL: %0d loi", errors);
        end
        $finish;
    end

    // gioi han thoi gian mo phong
    initial begin
        #200_000_000;
        $display("[TB] TIMEOUT");
        $finish;
    end
endmodule
