// =============================================================================
// tb_lprnet_axi_top.v - Testbench RIENG cho lprnet_axi_top (giao tiep AXI4-Lite)
//
// Chi kiem tra lop giao tiep (KHONG chay het mang - viec do la cua tb_lprnet.v):
//   TEST 1  doc ID (0x10) = 0x4C505231, STATUS (0x04) = 0 sau reset, CTRL (0x00) = 0,
//           dia chi khong dung (0x14) = 0, RRESP = OKAY, do tre doc
//   TEST 2  ghi 1 pixel vao 0x8000 + 4*p: kiem tra xung img_we 1 chu ky, img_addr = p,
//           du lieu vao buffer A cua core o dang q = p - 128 (dao bit MSB), BRESP = OKAY
//   TEST 3  ghi dia chi khong dung (0x0020): khong sinh start / img_we
//   TEST 4  ghi CTRL.start = 1: xung start dai 1 chu ky, STATUS.busy len 1, irq_done = 0
//
// Monitor ($monitor) in moi khi cac tin hieu handshake AXI thay doi -> doc tren
// Tcl Console de thay thu tu VALID/READY cua tung kenh.
//
// Core ben trong van nap ROM trong so -> can 4 file lprnet_*.mem trong thu muc mo phong.
// =============================================================================
`timescale 1ns / 1ps

module tb_lprnet_axi_top;
    reg clk = 1'b0;
    reg aresetn = 1'b0;
    always #5 clk = ~clk;

    reg  [15:0] awaddr = 0;  reg awvalid = 0; wire awready;
    reg  [31:0] wdata = 0;   reg wvalid = 0;  wire wready;
    wire [1:0]  bresp;       wire bvalid;     reg bready = 0;
    reg  [15:0] araddr = 0;  reg arvalid = 0; wire arready;
    wire [31:0] rdata;       wire [1:0] rresp; wire rvalid; reg rready = 0;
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

    integer errors, total_err, lat;
    reg [31:0] v;
    reg [1:0]  resp;

    // ---------------- dem xung img_we / start ben trong (de kiem tra do rong xung)
    integer n_img_we, n_start;
    always @(posedge clk) begin
        if (dut.img_we) n_img_we = n_img_we + 1;
        if (dut.start)  n_start  = n_start + 1;
    end

    // ---------------- master AXI4-Lite don gian
    // Tin hieu duoc dat va lay mau o CANH XUONG (giua chu ky) de tranh race voi DUT:
    // thay VALID && READY o canh xuong => handshake xay ra o canh len ngay sau do.
    reg hs_aw, hs_b, hs_ar, hs_r, aw_ok, b_ok;
    task axi_write(input [15:0] addr, input [31:0] data);
        begin
            @(negedge clk);
            awaddr = addr; awvalid = 1; wdata = data; wvalid = 1; bready = 1;
            aw_ok = 0; b_ok = 0;
            while (!(aw_ok && b_ok)) begin
                hs_aw = awvalid && awready && wvalid && wready;
                hs_b  = bvalid && bready;
                if (hs_b) resp = bresp;
                @(negedge clk);
                if (hs_aw) begin awvalid = 0; wvalid = 0; aw_ok = 1; end
                if (hs_b)  begin bready = 0; b_ok = 1; end
            end
        end
    endtask

    task axi_read(input [15:0] addr, output [31:0] data);
        begin
            @(negedge clk);
            araddr = addr; arvalid = 1; rready = 1; lat = 0;
            hs_r = 0;
            while (!hs_r) begin
                hs_ar = arvalid && arready;
                hs_r  = rvalid && rready;
                if (hs_r) begin data = rdata; resp = rresp; end
                @(negedge clk);
                if (hs_ar) arvalid = 0;
                if (hs_r)  rready = 0;
                else lat = lat + 1;
            end
        end
    endtask

    task check(input [8*48-1:0] what, input [31:0] got, input [31:0] expv);
        begin
            if (got !== expv) begin
                $display("[AXI]   SAI %0s: doc %h, mong doi %h", what, got, expv);
                errors = errors + 1;
            end else
                $display("[AXI]   ok  %0s = %h", what, got);
        end
    endtask

    initial begin
        total_err = 0; n_img_we = 0; n_start = 0;
        $monitor("[AXI-MON] t=%0d ns  AW v/r=%b/%b  W v/r=%b/%b  B v/r=%b/%b | AR v/r=%b/%b  R v/r=%b/%b rdata=%h",
                 $time, awvalid, awready, wvalid, wready, bvalid, bready, arvalid, arready, rvalid, rready, rdata);

        repeat (10) @(posedge clk);
        aresetn = 1'b1;
        repeat (5) @(posedge clk);

        // ================= TEST 1
        errors = 0;
        $display("[AXI] ---- TEST 1: doc thanh ghi");
        axi_read(16'h0010, v); check("ID (0x10)", v, 32'h4C505231);
        $display("[AXI]   do tre doc = %0d chu ky tu ARVALID den RVALID, RRESP = %0d", lat, resp);
        if (resp !== 2'b00) errors = errors + 1;
        axi_read(16'h0004, v); check("STATUS (0x04) sau reset", v, 32'h0);
        axi_read(16'h0000, v); check("CTRL (0x00)", v, 32'h0);
        axi_read(16'h0014, v); check("dia chi khong dung (0x14)", v, 32'h0);
        if (errors == 0) $display("[AXI] PASS: TEST 1"); else $display("[AXI] FAIL: TEST 1 (%0d loi)", errors);
        total_err = total_err + errors;

        // ================= TEST 2
        errors = 0;
        $display("[AXI] ---- TEST 2: ghi pixel 5 = {00,R,G,B} = 0x00112233 vao 0x8014");
        n_img_we = 0;
        axi_write(16'h8000 + 5*4, 32'h0011_2233);
        repeat (2) @(posedge clk); #1;
        check("so xung img_we", n_img_we, 1);
        check("img_addr", dut.img_addr, 5);
        check("buffer A [5] (32 bit thap)", dut.u_core.u_fmap_a.mem[5][31:0], {8'h00, 8'h11 ^ 8'h80, 8'h22 ^ 8'h80, 8'h33 ^ 8'h80});
        check("BRESP", resp, 0);
        n_img_we = 0;
        axi_write(16'h8000 + 2255*4, 32'h00FF_0080);   // pixel cuoi cung (h=23, w=93)
        repeat (2) @(posedge clk); #1;
        check("buffer A [2255] (32 bit thap)", dut.u_core.u_fmap_a.mem[2255][31:0], {8'h00, 8'h7F, 8'h80, 8'h00});
        if (errors == 0) $display("[AXI] PASS: TEST 2"); else $display("[AXI] FAIL: TEST 2 (%0d loi)", errors);
        total_err = total_err + errors;

        // ================= TEST 3
        errors = 0;
        $display("[AXI] ---- TEST 3: ghi vao dia chi khong dung (0x0020)");
        n_img_we = 0; n_start = 0;
        axi_write(16'h0020, 32'hFFFF_FFFF);
        repeat (3) @(posedge clk); #1;
        check("so xung img_we", n_img_we, 0);
        check("so xung start", n_start, 0);
        check("BRESP", resp, 0);
        axi_read(16'h0004, v); check("STATUS van = 0", v, 0);
        if (errors == 0) $display("[AXI] PASS: TEST 3"); else $display("[AXI] FAIL: TEST 3 (%0d loi)", errors);
        total_err = total_err + errors;

        // ================= TEST 4
        errors = 0;
        $display("[AXI] ---- TEST 4: ghi CTRL.start = 1");
        n_start = 0;
        axi_write(16'h0000, 32'h1);
        repeat (3) @(posedge clk); #1;
        check("so xung start (dai 1 chu ky)", n_start, 1);
        axi_read(16'h0004, v); check("STATUS = {done=0, busy=1}", v, 32'h1);
        check("irq_done khi dang chay", irq, 0);
        axi_read(16'h0008, v);
        $display("[AXI]   CYCLES dang dem = %0d (core dang chay lenh %0d)", v, dut.u_core.op_idx);
        if (v == 0) begin $display("[AXI]   SAI: bo dem chu ky khong tang"); errors = errors + 1; end
        if (errors == 0) $display("[AXI] PASS: TEST 4"); else $display("[AXI] FAIL: TEST 4 (%0d loi)", errors);
        total_err = total_err + errors;

        $monitoroff;
        $display("[AXI] ===============================================");
        if (total_err == 0) $display("[AXI] KET QUA: PASS tat ca 4 test (khong chay het mang: xem tb_lprnet)");
        else                $display("[AXI] KET QUA: FAIL (%0d loi)", total_err);
        $display("[AXI] ===============================================");
        $finish;
    end

    initial begin
        #1_000_000;
        $display("[AXI] TIMEOUT");
        $finish;
    end
endmodule
