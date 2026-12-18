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
// ============================================================================
// PHAN 0: THIET LAP CHUNG
// ============================================================================
`timescale 1ns / 1ps  // don vi thoi gian 1 ns, do phan giai 1 ps

// ============================================================================
// PHAN 1: THAM SO, CLOCK, RESET VA TIN HIEU BUS AXI4-LITE
// ============================================================================
module tb_lprnet_multi;      // testbench khong co cong vao/ra
    parameter MAX_IMG = 64;  // so anh toi da nap duoc (= MAX_IMG trong make_test_set.py)

    reg clk = 1'b0;        // clock bat dau o muc 0
    reg aresetn = 1'b0;    // ARESETN = 0: dang reset
    always #5 clk = ~clk;  // dao clock moi 5 ns -> chu ky 10 ns = 100 MHz

    reg  [15:0] awaddr;  reg awvalid = 0; wire awready;    // kenh AW: dia chi, VALID va READY
    reg  [31:0] wdata;   reg wvalid = 0;  wire wready;     // kenh W: du lieu, VALID va READY
    wire [1:0]  bresp;   wire bvalid;     reg bready = 0;  // kenh B: ma phan hoi, VALID va READY
    reg  [15:0] araddr;  reg arvalid = 0; wire arready;    // kenh AR: dia chi doc, VALID va READY
    // kenh R: du lieu doc, ma phan hoi, VALID va READY
    wire [31:0] rdata;   wire [1:0] rresp; wire rvalid; reg rready = 0;
    wire        irq;                                       // tin hieu ngat bao xong

    lprnet_axi_top dut (                            // khoi tao top AXI (toan bo bo tang toc)
        .s_axi_aclk(clk), .s_axi_aresetn(aresetn),  // noi clock va reset
        // noi kenh AW (prot = 0)
        .s_axi_awaddr(awaddr), .s_axi_awprot(3'd0), .s_axi_awvalid(awvalid), .s_axi_awready(awready),
        // noi kenh W (ghi ca 4 byte)
        .s_axi_wdata(wdata), .s_axi_wstrb(4'hf), .s_axi_wvalid(wvalid), .s_axi_wready(wready),
        .s_axi_bresp(bresp), .s_axi_bvalid(bvalid), .s_axi_bready(bready),  // noi kenh B
        // noi kenh AR (prot = 0)
        .s_axi_araddr(araddr), .s_axi_arprot(3'd0), .s_axi_arvalid(arvalid), .s_axi_arready(arready),
        .s_axi_rdata(rdata), .s_axi_rresp(rresp), .s_axi_rvalid(rvalid), .s_axi_rready(rready),  // noi kenh R
        .irq_done(irq)                              // noi ngat
    );                                              // ket thuc instance dut

    // ========================================================================
    // PHAN 2: TASK MASTER AXI4-LITE (GHI / DOC 1 WORD)
    // ========================================================================
    task axi_write(input [15:0] addr, input [31:0] data);  // task ghi 1 word
        begin                                              // bat dau than task
            @(posedge clk);                                // cho canh len
            // dat dia chi, du lieu, bat VALID cua AW/W va READY cua B
            awaddr <= addr; wdata <= data; awvalid <= 1'b1; wvalid <= 1'b1; bready <= 1'b1;
            @(posedge clk);                                // cho them 1 chu ky
            while (!(awready && wready)) @(posedge clk);   // cho slave nhan dia chi va du lieu
            awvalid <= 1'b0; wvalid <= 1'b0;               // ha VALID cua AW/W
            while (!bvalid) @(posedge clk);                // cho phan hoi ghi
            @(posedge clk);                                // cho them 1 chu ky
            bready <= 1'b0;                                // ha BREADY
        end                                                // ket thuc than task
    endtask                                                // ket thuc task

    task axi_read(input [15:0] addr, output [31:0] data);     // task doc 1 word
        begin                                                 // bat dau than task
            @(posedge clk);                                   // cho canh len
            araddr <= addr; arvalid <= 1'b1; rready <= 1'b1;  // dat dia chi doc, bat ARVALID va RREADY
            @(posedge clk);                                   // cho them 1 chu ky
            while (!arready) @(posedge clk);                  // cho slave nhan dia chi doc
            arvalid <= 1'b0;                                  // ha ARVALID
            while (!rvalid) @(posedge clk);                   // cho du lieu doc hop le
            data = rdata;                                     // lay du lieu doc
            @(posedge clk);                                   // cho them 1 chu ky
            rready <= 1'b0;                                   // ha RREADY
        end                                                   // ket thuc than task
    endtask                                                   // ket thuc task

    // chi so ky tu -> chuoi ASCII ('Đ' in la "DD")
    // ========================================================================
    // PHAN 3: HAM DOI CHI SO LOP SANG KY TU ASCII
    // ========================================================================
    function [15:0] ch;                           // ham tra ve toi da 2 ky tu
        input [5:0] c;                            // chi so lop 0..37
        begin                                     // bat dau than ham
            if (c < 10) ch = {8'h00, 8'h30 + c};  // 0..9 -> chu so '0'..'9' (byte cao = 0)
            else case (c)                         // con lai tra bang
                10: ch = "A"; 11: ch = "B"; 12: ch = "C"; 13: ch = "D"; 14: ch = "E"; 15: ch = "F";  // 10..15 -> A..F
                16: ch = "G"; 17: ch = "H"; 18: ch = "J"; 19: ch = "K"; 20: ch = "L"; 21: ch = "M";  // 16..21 -> G..M
                22: ch = "N"; 23: ch = "P"; 24: ch = "Q"; 25: ch = "R"; 26: ch = "S"; 27: ch = "T";  // 22..27 -> N..T
                28: ch = "U"; 29: ch = "V"; 30: ch = "W"; 31: ch = "X"; 32: ch = "Y"; 33: ch = "Z";  // 28..33 -> U..Z
                // 34 -> I, 35 -> O, 36 -> "DD" (Đ), lop khac -> '-'
                34: ch = "I"; 35: ch = "O"; 36: ch = "DD"; default: ch = "-";
            endcase                               // ket thuc case
        end                                       // ket thuc than ham
    endfunction                                   // ket thuc ham

    // ========================================================================
    // PHAN 4: BO NHO VA BIEN CUA TESTBENCH
    // ========================================================================
    reg [31:0] img  [0:MAX_IMG*2256-1];                // anh vao cua toi da MAX_IMG anh, moi anh 2.256 pixel
    reg [31:0] info [0:1+MAX_IMG*38-1];                // so anh + 38 word thong tin cho moi anh
    reg [31:0] v, len, cyc;                            // gia tri doc ve, do dai chuoi, so chu ky
    reg [5:0]  got [0:17];                             // 18 ky tu RTL doc duoc
    reg [8*40-1:0] s_rtl, s_lab;                       // chuoi RTL va chuoi nhan de in
    reg [15:0] cc;                                     // 2 ky tu tra ve tu ham ch
    // so anh, chi so anh, bien chay, vi tri trong info, do dai nhan/mong doi
    integer n, k, i, base, lab_len, exp_len;
    integer n_lab, n_ok, n_match, same_lab, same_exp;  // so anh co nhan, so anh dung, so anh khop Python, co so sanh
    real    t_total;                                   // tong so chu ky de tinh trung binh

    // ========================================================================
    // PHAN 5: KICH BAN CHAY LAN LUOT N ANH
    // ========================================================================
    initial begin                                         // khoi kich thich chinh
        $readmemh("test_set_image.mem", img);             // doc tat ca anh vao
        $readmemh("test_set_info.mem", info);             // doc nhan va ket qua mong doi
        n = info[0];                                      // word dau tien = so anh N
        if (info[0] === 32'bx || n < 1) begin             // khong doc duoc file hoac N < 1
            // bao loi va huong dan
            $display("[MULTI] Khong doc duoc test_set_info.mem - chay python make_test_set.py truoc");
            $finish;                                      // dung mo phong
        end                                               // ket thuc if
        if (n > MAX_IMG) n = MAX_IMG;                     // gioi han N theo kich thuoc bo nho
        n_lab = 0; n_ok = 0; n_match = 0; t_total = 0.0;  // xoa cac bo dem

        repeat (10) @(posedge clk);                       // giu reset 10 chu ky
        aresetn = 1'b1;                                   // nha reset
        repeat (5) @(posedge clk);                        // cho them 5 chu ky
        $display("[MULTI] Bat dau mo phong %0d anh", n);  // in so anh se chay

        for (k = 0; k < n; k = k + 1) begin  // lap qua tung anh k
            // 1) nap anh k
            // ghi 2.256 pixel cua anh k vao 0x8000 + 4*i
            for (i = 0; i < 2256; i = i + 1) axi_write(16'h8000 + i*4, img[k*2256 + i]);
            // 2) chay
            axi_write(16'h0000, 32'h1);        // ghi CTRL = 1 de bat dau
            v = 0;                             // xoa gia tri STATUS
            while (!v[1]) begin                // lap den khi STATUS.done = 1
                repeat (2000) @(posedge clk);  // moi 2.000 chu ky ...
                axi_read(16'h0004, v);         // ... doc STATUS mot lan (polling)
            end                                // ket thuc vong cho
            axi_read(16'h0008, cyc);           // doc CYCLES cua anh nay
            t_total = t_total + cyc;           // cong don so chu ky
            // 3) doc chuoi
            axi_read(16'h000C, len);                         // doc DEC_LEN
            for (i = 0; i < 18; i = i + 1) got[i] = 0;       // xoa 18 o ky tu
            for (i = 0; i < len && i < 18; i = i + 1) begin  // lap qua cac ky tu (toi da 18)
                axi_read(16'h0100 + i*4, v);                 // doc ky tu thu i
                got[i] = v[5:0];                             // giu 6 bit chi so lop
            end                                              // ket thuc vong
            // 4) so sanh voi nhan va voi mo hinh Python
            base    = 1 + k*38;                   // vi tri cua anh k trong info (38 word moi anh)
            lab_len = info[base];                 // word 0: do dai nhan
            exp_len = info[base + 19];            // word 19: do dai chuoi mo hinh Python
            same_exp = (len == exp_len);          // so sanh do dai voi Python
            for (i = 0; i < 18; i = i + 1)        // lap 18 vi tri
                // ky tu khac Python (word 20..37) -> khong khop
                if (i < len && got[i] != info[base + 20 + i]) same_exp = 0;
            if (same_exp) n_match = n_match + 1;  // khop Python -> tang bo dem

            s_rtl = ""; s_lab = "";                          // xoa hai chuoi in
            for (i = 0; i < len && i < 18; i = i + 1) begin  // lap qua cac ky tu RTL
                cc = ch(got[i]);                             // doi chi so lop sang ky tu
                s_rtl = (cc[15:8] == 0) ? {s_rtl, cc[7:0]} : {s_rtl, cc};  // noi 1 hoac 2 byte vao chuoi RTL
            end                                              // ket thuc vong
            if (info[base] !== 32'hffffffff) begin           // anh co nhan hop le (khong phai 0xFFFFFFFF)
                n_lab = n_lab + 1;                           // tang so anh co nhan
                same_lab = (len == lab_len);                 // so sanh do dai voi nhan
                for (i = 0; i < 18; i = i + 1)               // lap 18 vi tri
                    // ky tu khac nhan (word 1..18) -> sai
                    if (i < lab_len && got[i] != info[base + 1 + i]) same_lab = 0;
                if (same_lab) n_ok = n_ok + 1;               // dung ca bien -> tang so anh dung
                for (i = 0; i < lab_len && i < 18; i = i + 1) begin  // lap qua cac ky tu cua nhan
                    cc = ch(info[base + 1 + i]);             // doi chi so nhan sang ky tu
                    s_lab = (cc[15:8] == 0) ? {s_lab, cc[7:0]} : {s_lab, cc};  // noi vao chuoi nhan
                end                                          // ket thuc vong
                // in ket qua anh k: chuoi RTL, nhan ...
                $display("[MULTI] %0d: RTL=%0s  NHAN=%0s  %0s  (%0s)  | dung %0d/%0d", k, s_rtl, s_lab,
                         // ... DUNG/SAI, khop Python hay khong, do chinh xac tich luy
                         same_lab ? "DUNG" : "SAI ", same_exp ? "khop Python" : "KHAC Python", n_ok, n_lab);
            end else begin                                   // anh khong co nhan
                $display("[MULTI] %0d: RTL=%0s  (khong co nhan hop le)  (%0s)", k, s_rtl,  // chi in chuoi RTL ...
                         same_exp ? "khop Python" : "KHAC Python");  // ... va ket qua so voi Python
            end                                              // ket thuc if
        end                                                  // ket thuc vong lap anh

        // ====================================================================
        // PHAN 6: TONG KET DO CHINH XAC
        // ====================================================================
        $display("[MULTI] ===============================================");  // dong ke
        $display("[MULTI] So anh             : %0d (co nhan: %0d)", n, n_lab);  // in so anh va so anh co nhan
        if (n_lab > 0)  // co nhan thi ...
            // ... in do chinh xac theo phan tram
            $display("[MULTI] Do chinh xac       : %0d/%0d = %0.2f %%", n_ok, n_lab, 100.0 * n_ok / n_lab);
        $display("[MULTI] RTL khop mo hinh Python: %0d/%0d", n_match, n);  // in so anh RTL khop mo hinh Python
        // in so chu ky trung binh va thoi gian o 100 MHz
        $display("[MULTI] Trung binh %0.0f chu ky/anh = %0.2f ms @100 MHz", t_total / n, t_total / n / 100000.0);
        $display("[MULTI] ===============================================");  // dong ke
        $finish;        // ket thuc mo phong
    end                 // ket thuc khoi kich thich
endmodule               // ket thuc module tb_lprnet_multi
