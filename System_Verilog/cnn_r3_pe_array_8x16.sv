module cnn_r3_pe_array_8x16(
    input logic clk,rst_n,valid_i,
    input logic [3:0] position_i,
    input logic [63:0] activations_i,
    input logic [1023:0] weights_i,
    output wire valid_o,
    output wire [3:0] position_o,
    output wire [303:0] dots_o
);
    wire [15:0] lane_valid;
    wire [3:0] lane_position[0:15];

    for(genvar lane=0;lane<16;lane++) begin:g_lane
        cnn_r3_dot_product_8 dot(
            .clk(clk),
            .rst_n(rst_n),
            .valid_i(valid_i),
            .position_i(position_i),
            .activations_i(activations_i),
            .weights_i(weights_i[lane*64+:64]),
            .valid_o(lane_valid[lane]),
            .position_o(lane_position[lane]),
            .dot_o(dots_o[lane*19+:19])
        );
    end
    // Every lane has the same one-register valid/tag pipeline and shared reset.
    assign valid_o=lane_valid[0];
    assign position_o=lane_position[0];
endmodule
