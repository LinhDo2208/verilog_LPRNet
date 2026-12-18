// =============================================================================
// tb_lprnet_mem.v - Testbench RIENG cho 3 khoi bo nho trong lprnet_mem.v
//
//   TEST 1 lprnet_fmap_ram (ban nho AW=6, DW=64): ghi 64 tu ngau nhien, doc lai,
//          kiem tra du lieu ra DUNG 1 chu ky sau khi dat dia chi (doc dong bo),
//          va doc-trong-luc-ghi cung dia chi tra ve gia tri CU (read-first).
//   TEST 2 lprnet_sdp_ram  (AW=5, DW=32): nhu tren.
//   TEST 3 lprnet_rom (DEPTH=93, DW=1024, nap lprnet_params.mem): doc het 93 tu,
//          so voi noi dung file do testbench tu doc bang $readmemh.
//
// TEST 3 can lprnet_params.mem trong thu muc mo phong (sim_only.tcl da add).
// ============================================================================
// PHAN 0: THIET LAP CHUNG
// ============================================================================
`timescale 1ns / 1ps  // don vi thoi gian 1 ns, do phan giai 1 ps

// ============================================================================
// PHAN 1: CLOCK VA BIEN DUNG CHUNG
// ============================================================================
module tb_lprnet_mem;      // testbench khong co cong vao/ra
    reg clk = 1'b0;        // clock bat dau o muc 0
    always #5 clk = ~clk;  // dao clock moi 5 ns -> chu ky 10 ns = 100 MHz

    integer seed = 11;             // hat giong cho ham $random (ket qua lap lai duoc)
    integer i, errors, total_err;  // bien chay, so loi cua tung test va tong so loi

    // ========================================================================
    // PHAN 2: KHOI TAO 3 DUT (DEVICE UNDER TEST)
    //     DUT 1 = RAM feature map, DUT 2 = RAM 2 cong nho, DUT 3 = ROM tham so nap tu file
    // ========================================================================
    reg         f_we = 0;                        // cho phep ghi cua DUT 1
    reg  [5:0]  f_waddr = 0, f_raddr = 0;        // dia chi ghi va dia chi doc cua DUT 1 (6 bit -> 64 tu)
    reg  [63:0] f_wdata = 0;                     // du lieu ghi cua DUT 1
    wire [63:0] f_rdata;                         // du lieu doc cua DUT 1
    lprnet_fmap_ram #(.AW(6), .DW(64)) u_fmap (  // RAM feature map thu nho: 64 tu x 64 bit
        // noi cong ghi va cong doc
        .clk(clk), .we(f_we), .waddr(f_waddr), .wdata(f_wdata), .raddr(f_raddr), .rdata(f_rdata));

    // ---------------- DUT 2: SDP RAM
    reg         s_we = 0;                      // cho phep ghi cua DUT 2
    reg  [4:0]  s_waddr = 0, s_raddr = 0;      // dia chi ghi va doc cua DUT 2 (5 bit -> 32 tu)
    reg  [31:0] s_wdata = 0;                   // du lieu ghi cua DUT 2
    wire [31:0] s_rdata;                       // du lieu doc cua DUT 2
    lprnet_sdp_ram #(.AW(5), .DW(32)) u_sdp (  // RAM 2 cong: 32 tu x 32 bit
        // noi cong ghi va cong doc
        .clk(clk), .we(s_we), .waddr(s_waddr), .wdata(s_wdata), .raddr(s_raddr), .rdata(s_rdata));

    // ---------------- DUT 3: ROM tham so
    reg  [6:0]    r_addr = 0;                      // dia chi doc ROM
    wire [1023:0] r_data;                          // du lieu doc ROM (1.024 bit)
    // ROM tham so that: 93 tu, nap lprnet_params.mem
    lprnet_rom #(.AW(7), .DW(1024), .DEPTH(93), .INIT_FILE("lprnet_params.mem")) u_rom (
        .clk(clk), .addr(r_addr), .data(r_data));  // noi clock, dia chi, du lieu

    reg [63:0]   ref64 [0:63];   // gia tri mong doi cua DUT 1
    reg [31:0]   ref32 [0:31];   // gia tri mong doi cua DUT 2
    reg [1023:0] refrom [0:92];  // noi dung mong doi cua ROM (testbench tu doc file)
    reg [63:0]   old64;          // gia tri cu cua o nho truoc khi ghi de

    // ========================================================================
    // PHAN 3: KICH THICH VA KIEM TRA
    // ========================================================================
    initial begin                   // khoi kich thich chay 1 lan
        total_err = 0;              // xoa tong so loi
        repeat (3) @(posedge clk);  // cho 3 chu ky truoc khi bat dau

        // ====================================================================
        // TEST 1: lprnet_fmap_ram - ghi 64 tu, doc lai, kiem tra doc tre 1 chu ky va read-first
        // ====================================================================
        errors = 0;                                     // xoa so loi cua test 1
        $display("[MEM] ---- TEST 1: lprnet_fmap_ram (64 x 64 bit)");  // in tieu de test 1
        for (i = 0; i < 64; i = i + 1) begin            // lap qua 64 dia chi
            ref64[i] = {$random(seed), $random(seed)};  // tao du lieu ngau nhien 64 bit
            @(negedge clk); f_we = 1; f_waddr = i; f_wdata = ref64[i];  // o canh xuong: dat lenh ghi tu i
        end                                             // ket thuc vong ghi
        @(negedge clk); f_we = 0;                       // ngung ghi
        // doc tung dia chi: dat raddr o canh xuong, du lieu phai co sau canh len ke tiep
        for (i = 0; i < 64; i = i + 1) begin  // lap qua 64 dia chi
            @(negedge clk); f_raddr = i;      // dat dia chi doc o canh xuong
            @(posedge clk); #1;               // cho canh len, them 1 ns de du lieu on dinh
            if (f_rdata !== ref64[i]) begin   // so sanh voi gia tri mong doi (=== so ca x, z)
                // in toi da 5 loi dau tien
                if (errors < 5) $display("[MEM]   SAI dia chi %0d: doc %h, mong doi %h", i, f_rdata, ref64[i]);
                errors = errors + 1;          // tang so loi
            end                               // ket thuc if
        end                                   // ket thuc vong doc
        // vai chu ky cho monitor in ra: ghi dia chi 3 dong thoi doc dia chi 3
        // ($monitor in 1 dong moi khi mot tin hieu trong danh sach thay doi)
        // bat monitor in moi khi tin hieu doi
        $monitor("[MEM-MON] t=%0d ns  we=%b waddr=%0d wdata=%h | raddr=%0d rdata=%h",
                 $time, f_we, f_waddr, f_wdata, f_raddr, f_rdata);  // (tiep) danh sach tin hieu duoc in
        old64 = ref64[3];                               // nho gia tri cu cua dia chi 3
        // ghi dia chi 3 va doc dia chi 3 trong cung chu ky
        @(negedge clk); f_we = 1; f_waddr = 3; f_wdata = 64'h0123_4567_89AB_CDEF; f_raddr = 3;
        @(posedge clk); #1;                             // cho canh len
        if (f_rdata !== old64) begin                    // phai doc ra gia tri CU (read-first)
            $display("[MEM]   SAI read-first: doc %h, mong doi gia tri cu %h", f_rdata, old64);  // in loi read-first
            errors = errors + 1;                        // tang so loi
        end                                             // ket thuc if
        @(negedge clk); f_we = 0;                       // ngung ghi
        @(posedge clk); #1;                             // chu ky sau
        if (f_rdata !== 64'h0123_4567_89AB_CDEF) begin  // luc nay phai doc ra gia tri MOI
            $display("[MEM]   SAI sau khi ghi: doc %h", f_rdata);  // in loi
            errors = errors + 1;                        // tang so loi
        end                                             // ket thuc if
        @(negedge clk);                                 // cho canh xuong
        $monitoroff;                                    // tat monitor
        // in ket qua test 1 neu khong loi
        if (errors == 0) $display("[MEM] PASS: TEST 1 (doc tre 1 chu ky, read-first)");
        else             $display("[MEM] FAIL: TEST 1 (%0d loi)", errors);  // in so loi neu co
        total_err = total_err + errors;                 // cong vao tong so loi

        // ====================================================================
        // TEST 2: lprnet_sdp_ram - ghi 32 tu, doc nguoc thu tu
        // ====================================================================
        errors = 0;                                       // xoa so loi cua test 2
        $display("[MEM] ---- TEST 2: lprnet_sdp_ram (32 x 32 bit)");  // in tieu de test 2
        for (i = 0; i < 32; i = i + 1) begin              // lap qua 32 dia chi
            ref32[i] = $random(seed);                     // du lieu ngau nhien 32 bit
            @(negedge clk); s_we = 1; s_waddr = i; s_wdata = ref32[i];  // ghi tu i
        end                                               // ket thuc vong ghi
        @(negedge clk); s_we = 0;                         // ngung ghi
        for (i = 0; i < 32; i = i + 1) begin              // doc nguoc tu dia chi 31 ve 0
            @(negedge clk); s_raddr = 31 - i;             // dat dia chi doc
            @(posedge clk); #1;                           // cho canh len
            if (s_rdata !== ref32[31 - i]) begin          // so sanh voi gia tri mong doi
                // in toi da 5 loi
                if (errors < 5) $display("[MEM]   SAI dia chi %0d: doc %h, mong doi %h", 31 - i, s_rdata, ref32[31 - i]);
                errors = errors + 1;                      // tang so loi
            end                                           // ket thuc if
        end                                               // ket thuc vong doc
        if (errors == 0) $display("[MEM] PASS: TEST 2");  // in ket qua test 2 neu khong loi
        else             $display("[MEM] FAIL: TEST 2 (%0d loi)", errors);  // in so loi neu co
        total_err = total_err + errors;                   // cong vao tong so loi

        // ====================================================================
        // TEST 3: lprnet_rom - doc het 93 tu, so voi noi dung file lprnet_params.mem
        // ====================================================================
        errors = 0;                                       // xoa so loi cua test 3
        $display("[MEM] ---- TEST 3: lprnet_rom nap lprnet_params.mem (93 x 1024 bit)");  // in tieu de test 3
        $readmemh("lprnet_params.mem", refrom);           // testbench tu doc file de lam gia tri mong doi
        if (refrom[0] === 1024'bx) begin                  // neu khong doc duoc file (tu 0 toan x)
            // bao khong tim thay file
            $display("[MEM]   Khong doc duoc lprnet_params.mem -> bo qua TEST 3 (add fpga/mem/*.mem vao project)");
            errors = errors + 1;                          // tinh la 1 loi
        end else begin                                    // doc duoc file
            for (i = 0; i < 93; i = i + 1) begin          // lap qua 93 tu
                @(negedge clk); r_addr = i;               // dat dia chi doc
                @(posedge clk); #1;                       // cho canh len
                if (r_data !== refrom[i]) begin           // so sanh tu doc ra voi file
                    if (errors < 5) $display("[MEM]   SAI tu %0d", i);  // in toi da 5 loi
                    errors = errors + 1;                  // tang so loi
                end                                       // ket thuc if
            end                                           // ket thuc vong doc
            // in thu tham so cua kenh 0 de kiem tra bo cuc
            $display("[MEM]   tu 0, kenh 0: bias=%0d M=%0d S=%0d (giai ma tu bo cuc {S,M,bias})",
                     // bias 32 bit co dau, M 16 bit, S 6 bit
                     $signed(refrom[0][31:0]), refrom[0][47:32], refrom[0][53:48]);
        end                                               // ket thuc if
        if (errors == 0) $display("[MEM] PASS: TEST 3");  // in ket qua test 3 neu khong loi
        else             $display("[MEM] FAIL: TEST 3 (%0d loi)", errors);  // in so loi neu co
        total_err = total_err + errors;                   // cong vao tong so loi

        // ====================================================================
        // PHAN 4: TONG KET
        // ====================================================================
        $display("[MEM] ===============================================");  // dong ke
        if (total_err == 0) $display("[MEM] KET QUA: PASS tat ca 3 test");  // khong co loi -> PASS
        else                $display("[MEM] KET QUA: FAIL (%0d loi)", total_err);  // co loi -> FAIL kem so loi
        $display("[MEM] ===============================================");  // dong ke
        $finish;  // ket thuc mo phong
    end           // ket thuc khoi kich thich
endmodule         // ket thuc module tb_lprnet_mem
