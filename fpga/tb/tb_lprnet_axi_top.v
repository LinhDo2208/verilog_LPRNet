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
// ============================================================================
// PHAN 0: THIET LAP CHUNG
// ============================================================================
`timescale 1ns / 1ps  // don vi thoi gian 1 ns, do phan giai 1 ps

// ============================================================================
// PHAN 1: CLOCK, RESET VA TIN HIEU BUS AXI4-LITE
// ============================================================================
module tb_lprnet_axi_top;  // testbench khong co cong vao/ra
    reg clk = 1'b0;        // clock bat dau o muc 0
    reg aresetn = 1'b0;    // ARESETN = 0: dang reset
    always #5 clk = ~clk;  // dao clock moi 5 ns -> 100 MHz

    reg  [15:0] awaddr = 0;  reg awvalid = 0; wire awready;    // kenh AW: dia chi, VALID (master) va READY (slave)
    reg  [31:0] wdata = 0;   reg wvalid = 0;  wire wready;     // kenh W: du lieu, VALID va READY
    wire [1:0]  bresp;       wire bvalid;     reg bready = 0;  // kenh B: ma phan hoi, VALID (slave) va READY (master)
    reg  [15:0] araddr = 0;  reg arvalid = 0; wire arready;    // kenh AR: dia chi doc, VALID va READY
    // kenh R: du lieu doc, ma phan hoi, VALID va READY
    wire [31:0] rdata;       wire [1:0] rresp; wire rvalid; reg rready = 0;
    wire        irq;                                           // tin hieu ngat bao xong

    lprnet_axi_top dut (                            // khoi tao top AXI can kiem tra
        .s_axi_aclk(clk), .s_axi_aresetn(aresetn),  // noi clock va reset
        // noi kenh AW (prot = 0)
        .s_axi_awaddr(awaddr), .s_axi_awprot(3'd0), .s_axi_awvalid(awvalid), .s_axi_awready(awready),
        // noi kenh W (strobe = 4'hf: ghi ca 4 byte)
        .s_axi_wdata(wdata), .s_axi_wstrb(4'hf), .s_axi_wvalid(wvalid), .s_axi_wready(wready),
        .s_axi_bresp(bresp), .s_axi_bvalid(bvalid), .s_axi_bready(bready),  // noi kenh B
        .s_axi_araddr(araddr), .s_axi_arprot(3'd0), .s_axi_arvalid(arvalid), .s_axi_arready(arready),  // noi kenh AR
        .s_axi_rdata(rdata), .s_axi_rresp(rresp), .s_axi_rvalid(rvalid), .s_axi_rready(rready),  // noi kenh R
        .irq_done(irq)                              // noi ngat
    );                                              // ket thuc instance dut

    integer errors, total_err, lat;  // so loi va do tre doc (chu ky)
    reg [31:0] v;                    // gia tri doc ve
    reg [1:0]  resp;                 // ma phan hoi cua giao dich gan nhat

    // ---------------- dem xung img_we / start ben trong (de kiem tra do rong xung)
    integer n_img_we, n_start;                    // so xung img_we va start ben trong DUT
    always @(posedge clk) begin                   // dem o moi canh len
        if (dut.img_we) n_img_we = n_img_we + 1;  // dem xung ghi pixel (nhin vao ben trong DUT)
        if (dut.start)  n_start  = n_start + 1;   // dem xung start
    end                                           // ket thuc khoi dem

    // ========================================================================
    // PHAN 2: MASTER AXI4-LITE DON GIAN (TASK GHI / DOC)
    //     Dat va lay mau tin hieu o canh xuong de tranh tranh chap voi DUT
    // ========================================================================
    // Tin hieu duoc dat va lay mau o CANH XUONG (giua chu ky) de tranh race voi DUT:
    // thay VALID && READY o canh xuong => handshake xay ra o canh len ngay sau do.
    reg hs_aw, hs_b, hs_ar, hs_r, aw_ok, b_ok;                   // co bat tay cua tung kenh va co da xong
    task axi_write(input [15:0] addr, input [31:0] data);        // task ghi 1 word: dia chi va du lieu
        begin                                                    // bat dau than task
            @(negedge clk);                                      // cho canh xuong
            // dat dia chi, du lieu, bat VALID cua AW/W va READY cua B
            awaddr = addr; awvalid = 1; wdata = data; wvalid = 1; bready = 1;
            aw_ok = 0; b_ok = 0;                                 // xoa co da xong
            while (!(aw_ok && b_ok)) begin                       // lap den khi xong ca AW/W va B
                hs_aw = awvalid && awready && wvalid && wready;  // bat tay AW+W xay ra o canh len ke tiep?
                hs_b  = bvalid && bready;                        // bat tay B xay ra o canh len ke tiep?
                if (hs_b) resp = bresp;                          // luu ma phan hoi ghi
                @(negedge clk);                                  // cho canh xuong ke tiep
                if (hs_aw) begin awvalid = 0; wvalid = 0; aw_ok = 1; end  // AW/W xong -> ha VALID
                if (hs_b)  begin bready = 0; b_ok = 1; end       // B xong -> ha READY
            end                                                  // ket thuc vong cho
        end                                                      // ket thuc than task
    endtask                                                      // ket thuc task

    task axi_read(input [15:0] addr, output [31:0] data);        // task doc 1 word: dia chi vao, du lieu ra
        begin                                                    // bat dau than task
            @(negedge clk);                                      // cho canh xuong
            araddr = addr; arvalid = 1; rready = 1; lat = 0;     // dat dia chi, bat ARVALID va RREADY, xoa bo dem tre
            hs_r = 0;                                            // xoa co bat tay R
            while (!hs_r) begin                                  // lap den khi nhan duoc du lieu
                hs_ar = arvalid && arready;                      // bat tay AR xay ra?
                hs_r  = rvalid && rready;                        // bat tay R xay ra?
                if (hs_r) begin data = rdata; resp = rresp; end  // lay du lieu va ma phan hoi
                @(negedge clk);                                  // cho canh xuong ke tiep
                if (hs_ar) arvalid = 0;                          // AR xong -> ha ARVALID
                if (hs_r)  rready = 0;                           // R xong -> ha RREADY
                else lat = lat + 1;                              // chua co du lieu -> tang bo dem tre
            end                                                  // ket thuc vong cho
        end                                                      // ket thuc than task
    endtask                                                      // ket thuc task

    // ========================================================================
    // PHAN 3: TASK SO SANH VA IN KET QUA
    // ========================================================================
    // task so sanh: ten, gia tri doc, gia tri mong doi
    task check(input [8*48-1:0] what, input [31:0] got, input [31:0] expv);
        begin                                                 // bat dau than task
            if (got !== expv) begin                           // khac nhau (so ca x, z)
                $display("[AXI]   SAI %0s: doc %h, mong doi %h", what, got, expv);  // in loi
                errors = errors + 1;                          // tang so loi
            end else                                          // bang nhau
                $display("[AXI]   ok  %0s = %h", what, got);  // in ok
        end                                                   // ket thuc than task
    endtask                                                   // ket thuc task

    // ========================================================================
    // PHAN 4: KICH BAN KIEM TRA
    // ========================================================================
    initial begin                                  // khoi kich thich chinh
        total_err = 0; n_img_we = 0; n_start = 0;  // xoa bo dem va so loi
        // bat monitor in bat tay cua 5 kenh
        $monitor("[AXI-MON] t=%0d ns  AW v/r=%b/%b  W v/r=%b/%b  B v/r=%b/%b | AR v/r=%b/%b  R v/r=%b/%b rdata=%h",
                 // (tiep) danh sach tin hieu duoc in
                 $time, awvalid, awready, wvalid, wready, bvalid, bready, arvalid, arready, rvalid, rready, rdata);

        repeat (10) @(posedge clk);  // giu reset 10 chu ky
        aresetn = 1'b1;              // nha reset
        repeat (5) @(posedge clk);   // cho them 5 chu ky

        // ====================================================================
        // TEST 1: DOC THANH GHI ID, STATUS, CTRL VA DIA CHI KHONG DUNG
        // ====================================================================
        errors = 0;                                             // xoa so loi cua test 1
        $display("[AXI] ---- TEST 1: doc thanh ghi");           // in tieu de
        axi_read(16'h0010, v); check("ID (0x10)", v, 32'h4C505231);  // doc ID, phai bang "LPR1"
        // in do tre doc va ma phan hoi
        $display("[AXI]   do tre doc = %0d chu ky tu ARVALID den RVALID, RRESP = %0d", lat, resp);
        if (resp !== 2'b00) errors = errors + 1;                // ma phan hoi phai OKAY
        axi_read(16'h0004, v); check("STATUS (0x04) sau reset", v, 32'h0);  // STATUS sau reset phai = 0
        axi_read(16'h0000, v); check("CTRL (0x00)", v, 32'h0);  // CTRL doc ve 0
        axi_read(16'h0014, v); check("dia chi khong dung (0x14)", v, 32'h0);  // dia chi khong dung doc ve 0
        // in ket qua test 1
        if (errors == 0) $display("[AXI] PASS: TEST 1"); else $display("[AXI] FAIL: TEST 1 (%0d loi)", errors);
        total_err = total_err + errors;                         // cong vao tong so loi

        // ====================================================================
        // TEST 2: GHI PIXEL QUA AXI VA KIEM TRA BUFFER A CUA LOI
        // ====================================================================
        errors = 0;                                   // xoa so loi cua test 2
        $display("[AXI] ---- TEST 2: ghi pixel 5 = {00,R,G,B} = 0x00112233 vao 0x8014");  // in tieu de
        n_img_we = 0;                                 // xoa bo dem xung ghi pixel
        axi_write(16'h8000 + 5*4, 32'h0011_2233);     // ghi pixel 5 = 0x00112233
        repeat (2) @(posedge clk); #1;                // cho 2 chu ky de du lieu vao RAM
        check("so xung img_we", n_img_we, 1);         // phai co dung 1 xung img_we
        check("img_addr", dut.img_addr, 5);           // dia chi pixel phai = 5
        // RAM phai luu R, G, B da dao MSB
        check("buffer A [5] (32 bit thap)", dut.u_core.u_fmap_a.mem[5][31:0], {8'h00, 8'h11 ^ 8'h80, 8'h22 ^ 8'h80, 8'h33 ^ 8'h80});
        check("BRESP", resp, 0);                      // phan hoi ghi phai OKAY
        n_img_we = 0;                                 // xoa bo dem
        axi_write(16'h8000 + 2255*4, 32'h00FF_0080);  // ghi pixel cuoi cung (chi so 2255)
        repeat (2) @(posedge clk); #1;                // cho 2 chu ky
        // kiem tra noi dung RAM: 0xFF -> 0x7F, 0x00 -> 0x80, 0x80 -> 0x00
        check("buffer A [2255] (32 bit thap)", dut.u_core.u_fmap_a.mem[2255][31:0], {8'h00, 8'h7F, 8'h80, 8'h00});
        // in ket qua test 2
        if (errors == 0) $display("[AXI] PASS: TEST 2"); else $display("[AXI] FAIL: TEST 2 (%0d loi)", errors);
        total_err = total_err + errors;               // cong vao tong so loi

        // ====================================================================
        // TEST 3: GHI VAO DIA CHI KHONG DUNG KHONG DUOC GAY TAC DUNG
        // ====================================================================
        errors = 0;                                            // xoa so loi cua test 3
        $display("[AXI] ---- TEST 3: ghi vao dia chi khong dung (0x0020)");  // in tieu de
        n_img_we = 0; n_start = 0;                             // xoa bo dem xung
        axi_write(16'h0020, 32'hFFFF_FFFF);                    // ghi vao 0x0020
        repeat (3) @(posedge clk); #1;                         // cho 3 chu ky
        check("so xung img_we", n_img_we, 0);                  // khong duoc co xung ghi pixel
        check("so xung start", n_start, 0);                    // khong duoc co xung start
        check("BRESP", resp, 0);                               // van phai tra OKAY
        axi_read(16'h0004, v); check("STATUS van = 0", v, 0);  // STATUS van phai = 0
        // in ket qua test 3
        if (errors == 0) $display("[AXI] PASS: TEST 3"); else $display("[AXI] FAIL: TEST 3 (%0d loi)", errors);
        total_err = total_err + errors;                        // cong vao tong so loi

        // ====================================================================
        // TEST 4: GHI CTRL.start = 1 VA KIEM TRA LOI BAT DAU CHAY
        // ====================================================================
        errors = 0;                                         // xoa so loi cua test 4
        $display("[AXI] ---- TEST 4: ghi CTRL.start = 1");  // in tieu de
        n_start = 0;                                        // xoa bo dem xung start
        axi_write(16'h0000, 32'h1);                         // ghi 1 vao CTRL
        repeat (3) @(posedge clk); #1;                      // cho 3 chu ky
        check("so xung start (dai 1 chu ky)", n_start, 1);  // phai co dung 1 xung start
        axi_read(16'h0004, v); check("STATUS = {done=0, busy=1}", v, 32'h1);  // STATUS phai bao busy = 1
        check("irq_done khi dang chay", irq, 0);            // dang chay thi chua co ngat
        axi_read(16'h0008, v);                              // doc CYCLES
        // in so chu ky va lenh dang chay
        $display("[AXI]   CYCLES dang dem = %0d (core dang chay lenh %0d)", v, dut.u_core.op_idx);
        // bo dem chu ky phai dang tang
        if (v == 0) begin $display("[AXI]   SAI: bo dem chu ky khong tang"); errors = errors + 1; end
        // in ket qua test 4
        if (errors == 0) $display("[AXI] PASS: TEST 4"); else $display("[AXI] FAIL: TEST 4 (%0d loi)", errors);
        total_err = total_err + errors;                     // cong vao tong so loi

        $monitoroff;  // tat monitor
        $display("[AXI] ===============================================");  // dong ke
        // khong loi -> PASS
        if (total_err == 0) $display("[AXI] KET QUA: PASS tat ca 4 test (khong chay het mang: xem tb_lprnet)");
        else                $display("[AXI] KET QUA: FAIL (%0d loi)", total_err);  // co loi -> FAIL
        $display("[AXI] ===============================================");  // dong ke
        $finish;      // ket thuc mo phong
    end               // ket thuc khoi kich thich

    // ========================================================================
    // PHAN 5: CHONG TREO (TIMEOUT)
    // ========================================================================
    initial begin                   // khoi bao ve
        #1_000_000;                 // cho toi da 1 ms
        $display("[AXI] TIMEOUT");  // bao het thoi gian
        $finish;                    // dung mo phong
    end                             // ket thuc khoi bao ve
endmodule                           // ket thuc module tb_lprnet_axi_top
