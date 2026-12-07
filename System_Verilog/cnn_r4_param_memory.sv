module cnn_r4_param_memory(
    input logic clk,write_i,
    input logic [9:0] write_word_i,
    input logic [63:0] write_data_i,
    input logic read_i,
    input logic [8:0] read_channel_i,
    output logic [127:0] record_o
);
    // Word0={multiplier,bias},word1={reserved,shift_config}; paired read in one edge.
    (* ram_style="block" *) logic [63:0] lower[0:415],upper[0:415];
    always_ff @(posedge clk) begin
        if(write_i && write_word_i<832) begin
            if(write_word_i[0]) upper[write_word_i>>1]<=write_data_i;
            else lower[write_word_i>>1]<=write_data_i;
        end
        if(read_i) begin
            if(read_channel_i<416) record_o<={upper[read_channel_i],lower[read_channel_i]};
            else record_o<=0;
        end
    end
    // No reset/init of RAM. Eligibility is owned by the complete-packet flags.
endmodule
