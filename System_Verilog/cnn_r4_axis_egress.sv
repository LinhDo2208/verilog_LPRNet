module cnn_r4_axis_egress(
    input logic clk,rst_n,abort_i,start_i,
    output logic [5:0] score_index_o,
    input logic [63:0] score_i,
    output logic active_o,done_o,
    output logic [31:0] tdata_o,
    output logic [3:0] tstrb_o,
    output logic tvalid_o,tlast_o,
    input logic tready_i
);
    logic high_half;
    assign tdata_o=high_half?score_i[63:32]:score_i[31:0];
    assign tstrb_o=4'hf;
    assign tvalid_o=active_o && rst_n && !abort_i;
    assign tlast_o=(score_index_o==47 && high_half);
    always_ff @(posedge clk) begin
        if(!rst_n || abort_i) begin high_half<=0;score_index_o<=0;active_o<=0;done_o<=0;end
        else begin
            done_o<=0;
            if(start_i && !active_o) begin high_half<=0;score_index_o<=0;active_o<=1;end
            else if(active_o && tready_i) begin
                if(!high_half) high_half<=1;
                else if(score_index_o==47) begin active_o<=0;done_o<=1;end
                else begin high_half<=0;score_index_o<=score_index_o+6'd1;end
            end
        end
    end
    // Core must hold score storage immutable from start through final handshake.
    // No index or half-state moves during backpressure,including final beat95.
endmodule
