module cnn_r3_psum_bank(
    input logic clk,rst_n,clear_i,
    output logic clear_ready_o,clear_done_o,
    input logic update_valid_i,
    input logic [3:0] update_position_i,
    input logic [303:0] dots_i,
    input logic [3:0] read_position_i,
    output wire [511:0] sums_o
);
    logic signed [31:0] sums[0:15][0:15];
    assign clear_ready_o=!update_valid_i;
    // 256 registers,not a fictitious multiport SRAM. Same-position updates on
    // consecutive edges consume the value committed on the preceding edge.
    // Fixed CNN unbiased bound=9*128*16384=18874368,well within signedINT32.
    // Addition is ordinary two's-complement32-bit arithmetic; bias is elsewhere.
    always_ff @(posedge clk) begin
        if(!rst_n) begin
            clear_done_o<=0;
            for(int p=0;p<16;p++) begin
                for(int lane=0;lane<16;lane++) begin
                    sums[p][lane]<=0;
                end
            end
        end else begin
            clear_done_o<=0;
            if(clear_i && clear_ready_o) begin
                for(int p=0;p<16;p++) begin
                    for(int lane=0;lane<16;lane++) begin
                        sums[p][lane]<=0;
                    end
                end
                clear_done_o<=1;
            end else if(update_valid_i) begin
                for(int lane=0;lane<16;lane++) begin
                    sums[update_position_i][lane]<=sums[update_position_i][lane]+
                        $signed({{13{dots_i[lane*19+18]}},dots_i[lane*19+:19]});
                end
            end
        end
    end

    for(genvar lane=0;lane<16;lane++) begin:g_read
        assign sums_o[lane*32+:32]=sums[read_position_i][lane];
    end
endmodule
