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
// ============================================================================
// PHAN 0: THIET LAP CHUNG
// ============================================================================
`timescale 1ns / 1ps  // don vi thoi gian 1 ns, do phan giai 1 ps

// ============================================================================
// PHAN 1: CLOCK, RESET VA TIN HIEU BUS AXI4-LITE
// ============================================================================
module tb_lprnet;        // testbench khong co cong vao/ra
    reg clk = 1'b0;      // clock bat dau o muc 0
    reg aresetn = 1'b0;  // ARESETN = 0: dang reset
    always #5 clk = ~clk;          // 100 MHz

    reg  [15:0] awaddr;  reg awvalid = 0; wire awready;    // kenh AW: dia chi, VALID va READY
    reg  [31:0] wdata;   reg wvalid = 0;  wire wready;     // kenh W: du lieu, VALID va READY
    wire [1:0]  bresp;   wire bvalid;     reg bready = 0;  // kenh B: ma phan hoi, VALID va READY
    reg  [15:0] araddr;  reg arvalid = 0; wire arready;    // kenh AR: dia chi doc, VALID va READY
    // kenh R: du lieu doc, ma phan hoi, VALID va READY
    wire [31:0] rdata;   wire [1:0] rresp; wire rvalid; reg rready = 0;
    wire        irq;                                       // tin hieu ngat bao xong

    lprnet_axi_top dut (                            // khoi tao top AXI (toan bo bo tang toc)
        .s_axi_aclk(clk), .s_axi_aresetn(aresetn),  // noi clock va reset
        .s_axi_awaddr(awaddr), .s_axi_awprot(3'd0), .s_axi_awvalid(awvalid), .s_axi_awready(awready),  // noi kenh AW
        // noi kenh W (ghi ca 4 byte)
        .s_axi_wdata(wdata), .s_axi_wstrb(4'hf), .s_axi_wvalid(wvalid), .s_axi_wready(wready),
        .s_axi_bresp(bresp), .s_axi_bvalid(bvalid), .s_axi_bready(bready),  // noi kenh B
        .s_axi_araddr(araddr), .s_axi_arprot(3'd0), .s_axi_arvalid(arvalid), .s_axi_arready(arready),  // noi kenh AR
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

    // bang ky tu (chi so 36 = 'Đ' in ra la 'D-')
    // ========================================================================
    // PHAN 3: HAM DOI CHI SO LOP SANG KY TU (2 BYTE DE IN)
    // ========================================================================
    function [15:0] ch;                                 // ham tra ve 2 ky tu ASCII
        input [5:0] c;                                  // chi so lop 0..37
        begin                                           // bat dau than ham
            if (c < 10)       ch = {8'h20, 8'h30 + c};  // 0..9 -> chu so
            else case (c)                               // con lai tra bang
                // 10..15 -> A..F
                10: ch = " A"; 11: ch = " B"; 12: ch = " C"; 13: ch = " D"; 14: ch = " E"; 15: ch = " F";
                // 16..21 -> G..M
                16: ch = " G"; 17: ch = " H"; 18: ch = " J"; 19: ch = " K"; 20: ch = " L"; 21: ch = " M";
                // 22..27 -> N..T (khong co O, I o day)
                22: ch = " N"; 23: ch = " P"; 24: ch = " Q"; 25: ch = " R"; 26: ch = " S"; 27: ch = " T";
                // 28..33 -> U..Z
                28: ch = " U"; 29: ch = " V"; 30: ch = " W"; 31: ch = " X"; 32: ch = " Y"; 33: ch = " Z";
                // 34 -> I, 35 -> O, 36 -> D- (Đ), lop khac -> '-'
                34: ch = " I"; 35: ch = " O"; 36: ch = "D-"; default: ch = " -";
            endcase                                     // ket thuc case
        end                                             // ket thuc than ham
    endfunction                                         // ket thuc ham

    reg [31:0] img [0:2255];                 // anh vao 2.256 pixel
    reg [31:0] exp_mem [0:18+1+18+38*18-1];  // ket qua mong doi: 18 argmax + 1 do dai + 18 ky tu + 684 logits
    reg [31:0] v, len;                       // gia tri doc ve va do dai chuoi
    integer i, t, c, errors, have_exp;       // bien chay, so loi, co co file ket qua mong doi
    reg [8*40-1:0] plate;                    // chuoi bien so de in (toi da 40 byte)
    reg [15:0] chs;                          // 2 ky tu tra ve tu ham ch

    // ========================================================================
    // PHAN 4: KICH BAN MO PHONG TOAN HE THONG
    // ========================================================================
    initial begin                                 // khoi kich thich chinh
        errors = 0;                               // xoa so loi
        $readmemh("test_image.mem", img);         // doc anh vao tu file
        have_exp = 1;                             // gia su co file ket qua mong doi
        $readmemh("test_expected.mem", exp_mem);  // doc ket qua mong doi
        if (exp_mem[0] === 32'bx) have_exp = 0;   // khong doc duoc thi chi chay, khong so sanh

        repeat (10) @(posedge clk);  // giu reset 10 chu ky
        aresetn = 1'b1;              // nha reset
        repeat (5) @(posedge clk);   // cho them 5 chu ky

        axi_read(16'h0010, v);                                    // doc thanh ghi ID
        $display("[TB] ID = %h", v);                              // in ID
        $display("[TB] Nap anh 94x24 (2256 pixel) qua AXI ...");  // in thong bao nap anh
        // ghi lan luot 2.256 pixel vao 0x8000 + 4*i
        for (i = 0; i < 2256; i = i + 1) axi_write(16'h8000 + i*4, img[i]);

        $display("[TB] Start @ %0d ns", $time);  // in thoi diem bat dau
        axi_write(16'h0000, 32'h1);              // ghi CTRL = 1 de bat dau
        v = 0;                                   // xoa gia tri STATUS
        while (!v[1]) begin                      // lap den khi STATUS.done = 1
            repeat (2000) @(posedge clk);        // moi 2.000 chu ky ...
            axi_read(16'h0004, v);               // ... doc STATUS mot lan (polling)
        end                                      // ket thuc vong cho
        axi_read(16'h0008, v);                   // doc CYCLES
        $display("[TB] Xong sau %0d chu ky (%0.2f ms @100 MHz)", v, v / 100000.0);  // in so chu ky va thoi gian

        axi_read(16'h000C, len);               // doc DEC_LEN
        plate = "";                            // xoa chuoi bien so
        for (i = 0; i < len; i = i + 1) begin  // lap qua cac ky tu
            axi_read(16'h0100 + i*4, v);       // doc ky tu thu i
            if (v[5:0] == 6'd36) plate = {plate, 16'hC490};      // 'Đ' (UTF-8)
            else begin chs = ch(v[5:0]); plate = {plate, chs[7:0]}; end  // ky tu khac: noi ky tu ASCII vao chuoi
            if (have_exp && v !== exp_mem[19+i]) errors = errors + 1;  // so voi ky tu mong doi
        end                                                       // ket thuc vong
        $display("[TB] BIEN SO = %0s  (%0d ky tu)", plate, len);  // in bien so doc duoc
        if (have_exp && len !== exp_mem[18]) errors = errors + 1;  // so sanh do dai chuoi

        $write("[TB] argmax:");               // in nhan argmax
        for (t = 0; t < 18; t = t + 1) begin  // lap 18 buoc
            axi_read(16'h0200 + t*4, v);      // doc argmax buoc t
            $write(" %0d", v);                // in argmax
            if (have_exp && v !== exp_mem[t]) errors = errors + 1;  // so voi gia tri mong doi
        end                                   // ket thuc vong
        $write("\n");                         // xuong dong

        if (have_exp) begin                                  // neu co ket qua mong doi
            for (t = 0; t < 18; t = t + 1)                   // lap 18 buoc
                for (c = 0; c < 38; c = c + 1) begin         // lap 38 lop
                    axi_read(16'h2000 + (t*64 + c)*4, v);    // doc logit qua AXI
                    if (v !== exp_mem[37 + t*38 + c]) begin  // so voi logit cua mo hinh Python
                        // in toi da 10 loi
                        if (errors < 10) $display("[TB] SAI logit t=%0d c=%0d: RTL=%h  Python=%h", t, c, v, exp_mem[37 + t*38 + c]);
                        errors = errors + 1;                 // tang so loi
                    end                                      // ket thuc if
                end                                          // ket thuc vong
            // khong loi -> PASS
            if (errors == 0) $display("[TB] PASS: logits/argmax/chuoi khop bit-exact voi mo hinh Python");
            else             $display("[TB] FAIL: %0d loi", errors);  // co loi -> FAIL
        end                                                  // ket thuc if
        $finish;                                             // ket thuc mo phong
    end                                                      // ket thuc khoi kich thich

    // gioi han thoi gian mo phong
    // ========================================================================
    // PHAN 5: CHONG TREO (TIMEOUT)
    // ========================================================================
    initial begin                  // khoi bao ve
        #200_000_000;              // cho toi da 200 ms
        $display("[TB] TIMEOUT");  // bao het thoi gian
        $finish;                   // dung mo phong
    end                            // ket thuc khoi bao ve
endmodule                          // ket thuc module tb_lprnet
