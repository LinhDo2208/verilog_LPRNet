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
// =============================================================================
`timescale 1ns / 1ps

module tb_lprnet_mem;
    reg clk = 1'b0;
    always #5 clk = ~clk;

    integer seed = 11;
    integer i, errors, total_err;

    // ---------------- DUT 1: fmap RAM
    reg         f_we = 0;
    reg  [5:0]  f_waddr = 0, f_raddr = 0;
    reg  [63:0] f_wdata = 0;
    wire [63:0] f_rdata;
    lprnet_fmap_ram #(.AW(6), .DW(64)) u_fmap (
        .clk(clk), .we(f_we), .waddr(f_waddr), .wdata(f_wdata), .raddr(f_raddr), .rdata(f_rdata));

    // ---------------- DUT 2: SDP RAM
    reg         s_we = 0;
    reg  [4:0]  s_waddr = 0, s_raddr = 0;
    reg  [31:0] s_wdata = 0;
    wire [31:0] s_rdata;
    lprnet_sdp_ram #(.AW(5), .DW(32)) u_sdp (
        .clk(clk), .we(s_we), .waddr(s_waddr), .wdata(s_wdata), .raddr(s_raddr), .rdata(s_rdata));

    // ---------------- DUT 3: ROM tham so
    reg  [6:0]    r_addr = 0;
    wire [1023:0] r_data;
    lprnet_rom #(.AW(7), .DW(1024), .DEPTH(93), .INIT_FILE("lprnet_params.mem")) u_rom (
        .clk(clk), .addr(r_addr), .data(r_data));

    reg [63:0]   ref64 [0:63];
    reg [31:0]   ref32 [0:31];
    reg [1023:0] refrom [0:92];
    reg [63:0]   old64;

    initial begin
        total_err = 0;
        repeat (3) @(posedge clk);

        // ================= TEST 1: fmap RAM
        errors = 0;
        $display("[MEM] ---- TEST 1: lprnet_fmap_ram (64 x 64 bit)");
        for (i = 0; i < 64; i = i + 1) begin
            ref64[i] = {$random(seed), $random(seed)};
            @(negedge clk); f_we = 1; f_waddr = i; f_wdata = ref64[i];
        end
        @(negedge clk); f_we = 0;
        // doc tung dia chi: dat raddr o canh xuong, du lieu phai co sau canh len ke tiep
        for (i = 0; i < 64; i = i + 1) begin
            @(negedge clk); f_raddr = i;
            @(posedge clk); #1;
            if (f_rdata !== ref64[i]) begin
                if (errors < 5) $display("[MEM]   SAI dia chi %0d: doc %h, mong doi %h", i, f_rdata, ref64[i]);
                errors = errors + 1;
            end
        end
        // vai chu ky cho monitor in ra: ghi dia chi 3 dong thoi doc dia chi 3
        // ($monitor in 1 dong moi khi mot tin hieu trong danh sach thay doi)
        $monitor("[MEM-MON] t=%0d ns  we=%b waddr=%0d wdata=%h | raddr=%0d rdata=%h",
                 $time, f_we, f_waddr, f_wdata, f_raddr, f_rdata);
        old64 = ref64[3];
        @(negedge clk); f_we = 1; f_waddr = 3; f_wdata = 64'h0123_4567_89AB_CDEF; f_raddr = 3;
        @(posedge clk); #1;
        if (f_rdata !== old64) begin
            $display("[MEM]   SAI read-first: doc %h, mong doi gia tri cu %h", f_rdata, old64);
            errors = errors + 1;
        end
        @(negedge clk); f_we = 0;
        @(posedge clk); #1;
        if (f_rdata !== 64'h0123_4567_89AB_CDEF) begin
            $display("[MEM]   SAI sau khi ghi: doc %h", f_rdata);
            errors = errors + 1;
        end
        @(negedge clk);
        $monitoroff;
        if (errors == 0) $display("[MEM] PASS: TEST 1 (doc tre 1 chu ky, read-first)");
        else             $display("[MEM] FAIL: TEST 1 (%0d loi)", errors);
        total_err = total_err + errors;

        // ================= TEST 2: SDP RAM
        errors = 0;
        $display("[MEM] ---- TEST 2: lprnet_sdp_ram (32 x 32 bit)");
        for (i = 0; i < 32; i = i + 1) begin
            ref32[i] = $random(seed);
            @(negedge clk); s_we = 1; s_waddr = i; s_wdata = ref32[i];
        end
        @(negedge clk); s_we = 0;
        for (i = 0; i < 32; i = i + 1) begin
            @(negedge clk); s_raddr = 31 - i;
            @(posedge clk); #1;
            if (s_rdata !== ref32[31 - i]) begin
                if (errors < 5) $display("[MEM]   SAI dia chi %0d: doc %h, mong doi %h", 31 - i, s_rdata, ref32[31 - i]);
                errors = errors + 1;
            end
        end
        if (errors == 0) $display("[MEM] PASS: TEST 2");
        else             $display("[MEM] FAIL: TEST 2 (%0d loi)", errors);
        total_err = total_err + errors;

        // ================= TEST 3: ROM nap tu file
        errors = 0;
        $display("[MEM] ---- TEST 3: lprnet_rom nap lprnet_params.mem (93 x 1024 bit)");
        $readmemh("lprnet_params.mem", refrom);
        if (refrom[0] === 1024'bx) begin
            $display("[MEM]   Khong doc duoc lprnet_params.mem -> bo qua TEST 3 (add fpga/mem/*.mem vao project)");
            errors = errors + 1;
        end else begin
            for (i = 0; i < 93; i = i + 1) begin
                @(negedge clk); r_addr = i;
                @(posedge clk); #1;
                if (r_data !== refrom[i]) begin
                    if (errors < 5) $display("[MEM]   SAI tu %0d", i);
                    errors = errors + 1;
                end
            end
            $display("[MEM]   tu 0, kenh 0: bias=%0d M=%0d S=%0d (giai ma tu bo cuc {S,M,bias})",
                     $signed(refrom[0][31:0]), refrom[0][47:32], refrom[0][53:48]);
        end
        if (errors == 0) $display("[MEM] PASS: TEST 3");
        else             $display("[MEM] FAIL: TEST 3 (%0d loi)", errors);
        total_err = total_err + errors;

        $display("[MEM] ===============================================");
        if (total_err == 0) $display("[MEM] KET QUA: PASS tat ca 3 test");
        else                $display("[MEM] KET QUA: FAIL (%0d loi)", total_err);
        $display("[MEM] ===============================================");
        $finish;
    end
endmodule
