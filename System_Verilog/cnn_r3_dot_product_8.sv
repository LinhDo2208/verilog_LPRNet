// A registered eight-term signed dot product. No ready; every valid edge is accepted.
module cnn_r3_dot_product_8(
    input logic clk,rst_n,
    input logic valid_i,
    input logic [3:0] position_i,
    input logic [63:0] activations_i,weights_i,
    output logic valid_o,
    output logic [3:0] position_o,
    output logic signed [18:0] dot_o
);
    logic signed [15:0] products[0:7];
    logic signed [16:0] pairs[0:3];
    logic signed [17:0] quads[0:1];
    logic signed [18:0] total;

    for(genvar n=0;n<8;n++) begin:g_products
        wire signed [7:0] activation=$signed(activations_i[n*8+:8]);
        wire signed [7:0] weight=$signed(weights_i[n*8+:8]);
        assign products[n]=activation*weight;
    end

    for(genvar n=0;n<4;n++) begin:g_pairs
        assign pairs[n]=$signed({products[2*n][15],products[2*n]})+
                        $signed({products[2*n+1][15],products[2*n+1]});
    end

    for(genvar n=0;n<2;n++) begin:g_quads
        assign quads[n]=$signed({pairs[2*n][16],pairs[2*n]})+
                        $signed({pairs[2*n+1][16],pairs[2*n+1]});
    end

    assign total=$signed({quads[0][17],quads[0]})+$signed({quads[1][17],quads[1]});

    // Product range [-16256,16384]; eight products [-130048,131072].
    // Signed18 max is 131071, so the reduction requires19 signed bits.

    always_ff @(posedge clk) begin
        if(!rst_n) begin
            valid_o<=0;
            position_o<=0;
            dot_o<=0;
        end else begin
            valid_o<=valid_i;
            if(valid_i) begin
                dot_o<=total;
                position_o<=position_i;
            end
        end
    end
endmodule
