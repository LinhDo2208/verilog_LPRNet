// SPECIFIED_NOT_GOLDEN_CHECKED. Two registered stages; no ready,valid/tag owner
// must hold its spatial/channel selection until the returned valid is consumed.
module cnn_r4_postproc(
    input logic clk,rst_n,valid_i,
    input logic signed [31:0] accumulator_i,bias_i,
    input logic [31:0] multiplier_i,
    input logic [5:0] shift_i,
    output logic valid_o,
    output logic signed [31:0] biased_o,
    output logic signed [7:0] value_o
);
    logic stage_valid;
    logic signed [31:0] biased_comb,biased_q;
    logic signed [63:0] product_q;
    logic [5:0] shift_q;
    logic [64:0] magnitude,half,rounded;
    logic signed [7:0] saturated;
    always_comb begin
        biased_comb=$signed(accumulator_i)+$signed(bias_i); // exactly32-bit wrap
        magnitude=product_q[63]?{1'b0,(~product_q)+64'd1}:{1'b0,product_q};
        half=65'd0;
        if(shift_q!=0) half=65'd1<<(shift_q-6'd1);
        rounded=(magnitude+half)>>shift_q;
        // Explicit signed INT8 saturation precedes ReLU. Magnitude65 also
        // represents abs(INT64_MIN);legal INT31 multipliers never overflow it.
        if(product_q[63]) begin
            if(rounded>=65'd128) saturated=-8'sd127-8'sd1;
            else saturated=-$signed(rounded[7:0]);
        end else if(rounded>65'd127) saturated=8'sd127;
        else saturated=$signed(rounded[7:0]);
    end
    always_ff @(posedge clk) begin
        if(!rst_n) begin
            stage_valid<=0;valid_o<=0;biased_q<=0;biased_o<=0;
            product_q<=0;shift_q<=0;value_o<=0;
        end else begin
            stage_valid<=valid_i;
            valid_o<=stage_valid;
            if(valid_i) begin
                biased_q<=biased_comb;
                product_q<=$signed(biased_comb)*$signed(multiplier_i);
                shift_q<=shift_i;
            end
            if(stage_valid) begin
                biased_o<=biased_q;
                value_o<=saturated[7]?8'sd0:saturated;
            end
        end
    end
endmodule
