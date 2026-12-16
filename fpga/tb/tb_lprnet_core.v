// =============================================================================
// tb_lprnet_core.v - Testbench RIENG cho lprnet_core (KHONG qua AXI)
//
// Lai truc tiep cac cong cua core:
//   1) nap anh 94x24 qua img_we / img_addr / img_bgr (1 pixel / chu ky)
//   2) xung start 1 chu ky, doi done
//   3) doc idx_flat / dec_flat / dec_len va 38x18 logits qua logit_raddr
//   4) so sanh bit-exact voi test_expected.mem (mo hinh so nguyen Python)
// Monitor: moi khi FSM phat 1 lenh moi, in so thu tu lenh, loai lenh, kich thuoc
// va so chu ky lenh truoc da dung -> thay ro bo tang toc chay qua 24 lenh.
//
// Can trong thu muc mo phong: lprnet_weights.mem, lprnet_params.mem,
// lprnet_head_w.mem, lprnet_head_p.mem, test_image.mem, test_expected.mem
// (tao test_*.mem bang: python make_test_vector.py --image <anh>).
// Thoi gian mo phong ~1,62 trieu chu ky (16,2 ms) -> xsim mat vai phut.
// =============================================================================
`timescale 1ns / 1ps

module tb_lprnet_core;
    reg clk = 1'b0;
    reg rst = 1'b1;
    always #5 clk = ~clk;

    reg         start = 1'b0;
    wire        busy, done;
    wire [31:0] cycles;
    reg         img_we = 1'b0;
    reg  [11:0] img_addr = 12'd0;
    reg  [23:0] img_bgr = 24'd0;
    reg  [10:0] logit_raddr = 11'd0;
    wire [31:0] logit_rdata;
    wire [18*6-1:0] idx_flat, dec_flat;
    wire [4:0]  dec_len;

    lprnet_core dut (
        .clk(clk), .rst(rst), .start(start), .busy(busy), .done(done), .cycles(cycles),
        .img_we(img_we), .img_addr(img_addr), .img_bgr(img_bgr),
        .logit_raddr(logit_raddr), .logit_rdata(logit_rdata),
        .idx_flat(idx_flat), .dec_flat(dec_flat), .dec_len(dec_len)
    );

    reg [31:0] img [0:2255];
    reg [31:0] exp_mem [0:18+1+18+38*18-1];
    integer i, t, c, errors, n_logit_err;

    // ---------------- monitor theo lenh
    reg [31:0] last_cyc;
    reg [8*8-1:0] tname;
    always @(posedge clk) begin
        if (dut.cst == 2'd1) begin            // C_ISSUE: lenh op_idx bat dau
            case (dut.op_type)
                3'd0: tname = "CONV    ";
                3'd1: tname = "MAXPOOL ";
                3'd2: tname = "GCPOOL  ";
                3'd3: tname = "HEAD    ";
                default: tname = "END     ";
            endcase
            if (dut.op_idx != 0)
                $display("[CORE-MON]      ... lenh %0d xong sau %0d chu ky", dut.op_idx - 1, cycles - last_cyc);
            if (dut.op_type <= 3'd2)
                $display("[CORE-MON] chu ky %7d: lenh %2d %0s %0s->%0s  %0dx%0d (%0d tu/pixel) -> %0dx%0d",
                         cycles, dut.op_idx, tname, dut.op_src ? "B" : "A", dut.op_dst ? "B" : "A",
                         dut.op_hin, dut.op_win, dut.op_cinw, dut.op_hout, dut.op_wout);
            else
                $display("[CORE-MON] chu ky %7d: lenh %2d %0s", cycles, dut.op_idx, tname);
            if (dut.op_type == 3'd3)
                $display("[CORE-MON]      SS0..3 = %0d %0d %0d %0d", dut.ss0, dut.ss1, dut.ss2, dut.ss3);
            last_cyc = cycles;
        end
    end

    initial begin
        errors = 0; last_cyc = 0;
        $readmemh("test_image.mem", img);
        $readmemh("test_expected.mem", exp_mem);
        if (img[0] === 32'bx || exp_mem[0] === 32'bx) begin
            $display("[CORE] Khong doc duoc test_image.mem / test_expected.mem - chay python make_test_vector.py truoc");
            $finish;
        end
        repeat (5) @(posedge clk);
        rst = 1'b0;
        repeat (3) @(posedge clk);

        // 1) nap anh: moi chu ky 1 pixel (core chi nhan anh khi khong busy)
        $display("[CORE] Nap 2256 pixel qua cong img_we/img_addr/img_bgr");
        for (i = 0; i < 2256; i = i + 1) begin
            @(negedge clk); img_we = 1'b1; img_addr = i; img_bgr = img[i][23:0];
        end
        @(negedge clk); img_we = 1'b0;
        // kiem tra pixel dau da vao buffer A dung dang q = p - 128 (dao bit MSB)
        @(posedge clk); #1;
        if (dut.u_fmap_a.mem[0] !== {40'd0, img[0][23:16] ^ 8'h80, img[0][15:8] ^ 8'h80, img[0][7:0] ^ 8'h80}) begin
            $display("[CORE]   SAI: pixel 0 trong buffer A = %h", dut.u_fmap_a.mem[0]);
            errors = errors + 1;
        end

        // 2) start
        @(negedge clk); start = 1'b1;
        @(negedge clk); start = 1'b0;
        wait (done);
        @(posedge clk); #1;
        $display("[CORE] Xong: %0d chu ky = %0.2f ms @100 MHz, busy=%b done=%b", cycles, cycles / 100000.0, busy, done);

        // 3) so sanh argmax / chuoi
        $write("[CORE] argmax  :");
        for (t = 0; t < 18; t = t + 1) begin
            $write(" %0d", idx_flat[t*6 +: 6]);
            if (idx_flat[t*6 +: 6] !== exp_mem[t][5:0]) errors = errors + 1;
        end
        $write("\n[CORE] mong doi:");
        for (t = 0; t < 18; t = t + 1) $write(" %0d", exp_mem[t]);
        $write("\n[CORE] chuoi (%0d ky tu):", dec_len);
        for (t = 0; t < dec_len; t = t + 1) begin
            $write(" %0d", dec_flat[t*6 +: 6]);
            if (dec_flat[t*6 +: 6] !== exp_mem[19 + t][5:0]) errors = errors + 1;
        end
        $write("\n");
        if (dec_len !== exp_mem[18][4:0]) begin
            $display("[CORE]   SAI do dai chuoi: %0d (mong doi %0d)", dec_len, exp_mem[18]);
            errors = errors + 1;
        end

        // 4) doc 38x18 logits (RAM doc tre 1 chu ky)
        n_logit_err = 0;
        for (t = 0; t < 18; t = t + 1)
            for (c = 0; c < 38; c = c + 1) begin
                @(negedge clk); logit_raddr = t*64 + c;
                @(posedge clk); #1;
                if (logit_rdata !== exp_mem[37 + t*38 + c]) begin
                    if (n_logit_err < 10)
                        $display("[CORE]   SAI logit t=%0d c=%0d: RTL=%h  Python=%h", t, c, logit_rdata, exp_mem[37 + t*38 + c]);
                    n_logit_err = n_logit_err + 1;
                end
            end
        errors = errors + n_logit_err;
        $display("[CORE] logits: %0d/684 khop", 684 - n_logit_err);

        $display("[CORE] ===============================================");
        if (errors == 0) $display("[CORE] KET QUA: PASS - argmax, chuoi, logits khop bit-exact voi Python");
        else             $display("[CORE] KET QUA: FAIL (%0d loi)", errors);
        $display("[CORE] ===============================================");
        $finish;
    end

    initial begin
        #100_000_000;
        $display("[CORE] TIMEOUT");
        $finish;
    end
endmodule
