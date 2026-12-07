module cnn_r3_gap_accumulator(
    input logic clk, rst_n, clear_i, valid_i,
    input logic [5:0] class_i,
    input logic signed [31:0] biased_i,
    input logic [5:0] read_class_i,
    output logic [63:0] score_o
);
    if (!cnn_r4_contract_pkg::CLASS_PROFILE_VALID) begin : g_invalid_class_profile
        $fatal(1, "Unsupported CNN class profile");
    end

    logic signed [63:0] sums[0:cnn_r4_contract_pkg::LOGICAL_CLASS_COUNT-1];

    always_ff @(posedge clk) begin
        if(!rst_n || clear_i) begin
            for(int c = 0; c < cnn_r4_contract_pkg::LOGICAL_CLASS_COUNT;c++) begin
                sums[c] <= 0;
            end
        end else if(valid_i && class_i < cnn_r4_contract_pkg::LOGICAL_CLASS_COUNT) begin
                sums[class_i] <= sums[class_i]+$signed({{32{biased_i[31]}}, biased_i});
            end
    end

    always_comb begin
        score_o = 0;
        if(read_class_i < cnn_r4_contract_pkg::LOGICAL_CLASS_COUNT) begin
            score_o = sums[read_class_i];
        end
    end
    // Sum,not average. All16 positions/class are scheduled externally.
    // Indices outside the compiled logical profile read as zero.
endmodule
