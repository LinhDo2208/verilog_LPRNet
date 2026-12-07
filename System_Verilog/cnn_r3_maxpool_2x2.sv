module cnn_r3_maxpool_2x2(
    input logic clk, rst_n, valid_i,
    input logic [1:0] sample_index_i,
    input logic signed [7:0] sample_i,
    output logic valid_o,
    output logic signed [7:0] maximum_o
);
    logic signed [7:0] working;

    always_ff @(posedge clk) begin
        if(!rst_n) begin
            working <= 0;
            valid_o <= 0;
            maximum_o <= 0;
        end
        else begin
            valid_o <= 0;
            if(valid_i) begin
                if(sample_index_i == 0) begin
                    working <= sample_i;
                end else if(sample_i > working) begin
                        working <= sample_i;
                    end

                if(sample_index_i == 3) begin
                    maximum_o <= (sample_i > working) ? sample_i : working;
                    valid_o <= 1;
                end
            end
        end
    end
    // Samples must arrive in0,1,2,3 order for one channel/window. Gaps are legal.
endmodule
