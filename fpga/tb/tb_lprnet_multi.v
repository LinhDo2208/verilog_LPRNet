// =============================================================================
// tb_lprnet_multi.v - Testbench NHIEU ANH: chay lan luot N anh qua AXI4-Lite
// va tinh DO CHINH XAC (so anh doan dung ca bien / tong so anh co nhan),
// giong evaluate_LPRNet_elec.py nhung tren RTL.
//
// File dau vao (tao boi fpga/python/make_test_set.py):
//   test_set_image.mem : N x 2256 pixel {00,R,G,B}
//   test_set_info.mem  : N, roi moi anh 38 dong (nhan + ket qua mong doi cua mo hinh so nguyen)
// Ket qua in ra:
//   [MULTI] k: RTL=... NHAN=... DUNG/SAI  (khop Python / KHAC Python)
//   [MULTI] Do chinh xac: dung/tong = xx.xx %
//   [MULTI] RTL khop mo hinh Python: m/N
// =============================================================================
`timescale 1ns / 1ps

module tb_lprnet_multi;
    parameter MAX_IMG = 64;               // = MAX_IMG trong make_test_set.py

    reg clk = 1'b0;
    reg aresetn = 1'b0;
    always #5 clk = ~clk;                 // 100 MHz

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

    // chi so ky tu -> chuoi ASCII ('Đ' in la "DD")
    function [15:0] ch;
        input [5:0] c;
        begin
            if (c < 10) ch = {8'h00, 8'h30 + c};
            else case (c)
                10: ch = "A"; 11: ch = "B"; 12: ch = "C"; 13: ch = "D"; 14: ch = "E"; 15: ch = "F";
                16: ch = "G"; 17: ch = "H"; 18: ch = "J"; 19: ch = "K"; 20: ch = "L"; 21: ch = "M";
                22: ch = "N"; 23: ch = "P"; 24: ch = "Q"; 25: ch = "R"; 26: ch = "S"; 27: ch = "T";
                28: ch = "U"; 29: ch = "V"; 30: ch = "W"; 31: ch = "X"; 32: ch = "Y"; 33: ch = "Z";
                34: ch = "I"; 35: ch = "O"; 36: ch = "DD"; default: ch = "-";
            endcase
        end
    endfunction

    reg [31:0] img  [0:MAX_IMG*2256-1];
    reg [31:0] info [0:1+MAX_IMG*38-1];
    reg [31:0] v, len, cyc;
    reg [5:0]  got [0:17];
    reg [8*40-1:0] s_rtl, s_lab;
    reg [15:0] cc;
    integer n, k, i, base, lab_len, exp_len;
    integer n_lab, n_ok, n_match, same_lab, same_exp;
    real    t_total;

    initial begin
        $readmemh("test_set_image.mem", img);
        $readmemh("test_set_info.mem", info);
        n = info[0];
        if (info[0] === 32'bx || n < 1) begin
            $display("[MULTI] Khong doc duoc test_set_info.mem - chay python make_test_set.py truoc");
            $finish;
        end
        if (n > MAX_IMG) n = MAX_IMG;
        n_lab = 0; n_ok = 0; n_match = 0; t_total = 0.0;

        repeat (10) @(posedge clk);
        aresetn = 1'b1;
        repeat (5) @(posedge clk);
        $display("[MULTI] Bat dau mo phong %0d anh", n);

        for (k = 0; k < n; k = k + 1) begin
            // 1) nap anh k
            for (i = 0; i < 2256; i = i + 1) axi_write(16'h8000 + i*4, img[k*2256 + i]);
            // 2) chay
            axi_write(16'h0000, 32'h1);
            v = 0;
            while (!v[1]) begin
                repeat (2000) @(posedge clk);
                axi_read(16'h0004, v);
            end
            axi_read(16'h0008, cyc);
            t_total = t_total + cyc;
            // 3) doc chuoi
            axi_read(16'h000C, len);
            for (i = 0; i < 18; i = i + 1) got[i] = 0;
            for (i = 0; i < len && i < 18; i = i + 1) begin
                axi_read(16'h0100 + i*4, v);
                got[i] = v[5:0];
            end
            // 4) so sanh voi nhan va voi mo hinh Python
            base    = 1 + k*38;
            lab_len = info[base];
            exp_len = info[base + 19];
            same_exp = (len == exp_len);
            for (i = 0; i < 18; i = i + 1)
                if (i < len && got[i] != info[base + 20 + i]) same_exp = 0;
            if (same_exp) n_match = n_match + 1;

            s_rtl = ""; s_lab = "";
            for (i = 0; i < len && i < 18; i = i + 1) begin
                cc = ch(got[i]);
                s_rtl = (cc[15:8] == 0) ? {s_rtl, cc[7:0]} : {s_rtl, cc};
            end
            if (info[base] !== 32'hffffffff) begin
                n_lab = n_lab + 1;
                same_lab = (len == lab_len);
                for (i = 0; i < 18; i = i + 1)
                    if (i < lab_len && got[i] != info[base + 1 + i]) same_lab = 0;
                if (same_lab) n_ok = n_ok + 1;
                for (i = 0; i < lab_len && i < 18; i = i + 1) begin
                    cc = ch(info[base + 1 + i]);
                    s_lab = (cc[15:8] == 0) ? {s_lab, cc[7:0]} : {s_lab, cc};
                end
                $display("[MULTI] %0d: RTL=%0s  NHAN=%0s  %0s  (%0s)  | dung %0d/%0d", k, s_rtl, s_lab,
                         same_lab ? "DUNG" : "SAI ", same_exp ? "khop Python" : "KHAC Python", n_ok, n_lab);
            end else begin
                $display("[MULTI] %0d: RTL=%0s  (khong co nhan hop le)  (%0s)", k, s_rtl,
                         same_exp ? "khop Python" : "KHAC Python");
            end
        end

        $display("[MULTI] ===============================================");
        $display("[MULTI] So anh             : %0d (co nhan: %0d)", n, n_lab);
        if (n_lab > 0)
            $display("[MULTI] Do chinh xac       : %0d/%0d = %0.2f %%", n_ok, n_lab, 100.0 * n_ok / n_lab);
        $display("[MULTI] RTL khop mo hinh Python: %0d/%0d", n_match, n);
        $display("[MULTI] Trung binh %0.0f chu ky/anh = %0.2f ms @100 MHz", t_total / n, t_total / n / 100000.0);
        $display("[MULTI] ===============================================");
        $finish;
    end
endmodule
