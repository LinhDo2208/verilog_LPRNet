// One reusable convolution engine for a complete selected layer. All loop state
// is local;RAM contents and final class sums are owned by the shared core.
module cnn_r4_tile_controller(
    input logic clk,rst_n,start_i,
    input logic [2:0] layer_i,
    input logic read_bank_i,
    output logic active_o,done_o,address_fault_o,
    output logic weight_read_o,
    output logic [11:0] weight_address_o,
    input logic [1023:0] weight_data_i,
    output logic parameter_read_o,
    output logic [8:0] parameter_channel_o,
    input logic [127:0] parameter_record_i,
    output logic feature_read_o,feature_read_bank_o,
    output logic [13:0] feature_read_address_o,
    input logic [63:0] feature_read_data_i,
    output logic feature_write_o,feature_write_bank_o,
    output logic [13:0] feature_write_address_o,
    output logic [63:0] feature_write_data_o,
    output logic gap_valid_o,
    output logic [5:0] gap_class_o,
    output logic signed [31:0] gap_value_o
);
    import cnn_r3_geometry_pkg::*;
    import cnn_r4_contract_pkg::*;
    typedef enum logic [4:0] {
        IDLE,
        CLEAR_TILE,
        HALO_REQUEST,
        HALO_WAIT,
        WEIGHT_REQUEST,
        WEIGHT_CAPTURE,
        ISSUE,
        ADVANCE_GROUP,
        DRAIN,
        PARAMETER_REQUEST,
        PARAMETER_CAPTURE,
        POST_REQUEST,
        POST_WAIT,
        POOL_CAPTURE,
        WRITE_POOL,
        ADVANCE_TILE,
        LAYER_DONE,
        FAULT} state_t;

    state_t state;
    logic [2:0] layer_q;
    logic bank_q;
    logic [7:0] ytile,xtile,width;
    logic [3:0] mtile,ntile,position,lane,columns,write_word;
    logic [1:0] kh,kw,pcol,pool_sample,inflight;
    logic halo_ready,halo_done,weight_ok,feature_ok;
    logic issue,pe_valid,clear_ready,clear_done,clear_psums;
    wire [3:0] pe_position;
    wire [303:0] dots;
    wire [511:0] sums;
    logic [3:0] read_position,next_position;
    logic last_position;
    logic [63:0] activation;
    logic [1023:0] weight_q;
    logic [127:0] parameter_q;
    logic post_valid,pool_valid;
    logic signed [7:0] post_value,pool_value;
    logic signed [31:0] biased;
    logic [127:0] pooled[0:3];
    logic [7:0] output_width,output_y,output_x;
    logic [4:0] output_groups,output_group;
    logic internal_address_fault;

    assign width=8'(conv_width(layer_q));
    assign columns=(width-xtile>=8)?4'd8:4'(width-xtile);
    assign last_position=position[3] && position[2:0]==columns-4'd1;
    assign next_position=(!position[3] && position[2:0]==columns-4'd1)?4'd8:position+4'd1;
    assign active_o=(state!=IDLE);
    assign feature_read_bank_o=bank_q;
    assign feature_write_bank_o=!bank_q;
    assign issue=(state==ISSUE);
    assign clear_psums=(state==CLEAR_TILE && inflight==0 && !pe_valid);
    assign parameter_channel_o=9'(parameter_base(layer_q)+int'(mtile)*16+int'(lane));
    assign parameter_read_o=(state==PARAMETER_REQUEST && parameter_channel_o<416);
    assign weight_read_o=(state==WEIGHT_REQUEST && weight_ok);

    cnn_r3_weight_addr weights_address(
        .layer_i(layer_q),
        .mtile_i(mtile),
        .ntile_i(ntile),
        .kh_i(kh),
        .kw_i(kw),
        .address_o(weight_address_o),
        .in_range_o(weight_ok)
    );

    cnn_r3_input_tile halo(
        .clk(clk),
        .rst_n(rst_n),
        .request_i(state==HALO_REQUEST && halo_ready),
        .request_ready_o(halo_ready),
        .complete_o(halo_done),
        .width_i(width),
        .tile_y_i(ytile),
        .tile_x_i(xtile),
        .channel_groups_i(5'(input_groups(layer_q))),
        .channel_group_i({1'b0,ntile}),
        .rgb_i(layer_q==0),
        .memory_read_o(feature_read_o),
        .memory_address_o(feature_read_address_o),
        .memory_data_i(feature_read_data_i),
        .position_i(position),
        .kh_i(kh),
        .kw_i(kw),
        .activation_o(activation)
    );

    cnn_r3_pe_array_8x16 pe(
        .clk(clk),
        .rst_n(rst_n),
        .valid_i(issue),
        .position_i(position),
        .activations_i(activation),
        .weights_i(weight_q),
        .valid_o(pe_valid),
        .position_o(pe_position),
        .dots_o(dots)
    );

    cnn_r3_psum_bank psums(
        .clk(clk),
        .rst_n(rst_n),
        .clear_i(clear_psums),
        .clear_ready_o(clear_ready),
        .clear_done_o(clear_done),
        .update_valid_i(pe_valid),
        .update_position_i(pe_position),
        .dots_i(dots),
        .read_position_i(read_position),
        .sums_o(sums)
    );

    // PE's registered valid is exactly the psum update accepted on this edge.
    // A distinct pending-operation count prevents clear/read before commit.
    always_ff @(posedge clk) begin
        if(!rst_n) inflight<=0;
        else case({issue,pe_valid})
            2'b10:inflight<=inflight+2'd1;
            2'b01:inflight<=inflight-2'd1;
            default:inflight<=inflight;
        endcase
    end

    always_comb begin
        if(layer_q==5) read_position=position;
        else read_position={pool_sample[1],3'b000}+{1'b0,pcol,1'b0}+{3'b000,pool_sample[0]};
    end

    cnn_r4_postproc post(
        .clk(clk),
        .rst_n(rst_n),
        .valid_i(state==POST_REQUEST),
        .accumulator_i($signed(sums[lane*32+:32])),
        .bias_i($signed(parameter_q[31:0])),
        .multiplier_i(parameter_q[63:32]),
        .shift_i(parameter_q[69:64]),
        .valid_o(post_valid),
        .biased_o(biased),
        .value_o(post_value)
    );

    cnn_r3_maxpool_2x2 pool(
        .clk(clk),
        .rst_n(rst_n),
        .valid_i(state==POST_WAIT && post_valid && layer_q!=5),
        .sample_index_i(pool_sample),
        .sample_i(post_value),
        .valid_o(pool_valid),
        .maximum_o(pool_value)
    );

    assign gap_valid_o=(state==POST_WAIT && post_valid && layer_q==5);
    assign gap_class_o=6'(int'(mtile)*16+int'(lane));
    assign gap_value_o=biased;
    assign output_width=width>>1;
    assign output_y=ytile>>1;
    assign output_x=(xtile>>1)+8'(write_word>>1);
    assign output_groups=5'(output_tiles(layer_q)*2);
    assign output_group=5'(int'(mtile)*2+int'(write_word[0]));

    cnn_r3_feature_addr pooled_address(
        .width_i(output_width),
        .y_i(output_y),
        .x_i(output_x),
        .groups_i(output_groups),
        .group_i(output_group),
        .address_o(feature_write_address_o),
        .in_range_o(feature_ok)
    );

    assign feature_write_o=(state==WRITE_POOL && feature_ok);
    assign feature_write_data_o=pooled[write_word>>1][write_word[0]*64+:64];
    assign internal_address_fault=(state==WEIGHT_REQUEST && !weight_ok) ||
        (state==PARAMETER_REQUEST && parameter_channel_o>=416) || (state==WRITE_POOL && !feature_ok);
    always_ff @(posedge clk) begin
        if(!rst_n) begin
            state<=IDLE;
            done_o<=0;
            address_fault_o<=0;
            layer_q<=0;
            bank_q<=0;
            ytile<=0;
            xtile<=0;
            mtile<=0;
            ntile<=0;
            position<=0;
            lane<=0;
            kh<=0;
            kw<=0;
            pcol<=0;
            pool_sample<=0;
            write_word<=0;
            weight_q<=0;
            parameter_q<=0;
        end else begin
            done_o<=0;
            address_fault_o<=0;
            if(internal_address_fault) begin state<=FAULT;address_fault_o<=1;end
            else case(state)
                IDLE: begin
                    if(start_i) begin
                        layer_q<=layer_i;
                        bank_q<=read_bank_i;
                        mtile<=0;
                        ytile<=0;
                        xtile<=0;
                        state<=CLEAR_TILE;
                    end
                end
                CLEAR_TILE: begin
                    if(clear_ready && inflight==0 && !pe_valid) begin
                        ntile<=0;
                        kh<=0;
                        kw<=0;
                        position<=0;
                        state<=HALO_REQUEST;
                    end
                end
                HALO_REQUEST:begin
                    if(halo_ready) begin
                        state<=HALO_WAIT;
                    end
                end

                HALO_WAIT:begin
                    if(halo_done) begin
                        state<=WEIGHT_REQUEST;
                    end
                end

                WEIGHT_REQUEST: begin
                    state<=WEIGHT_CAPTURE;
                end

                WEIGHT_CAPTURE: begin
                        weight_q<=weight_data_i;
                        position<=0;
                        state<=ISSUE;
                    end

                ISSUE: begin
                    if(last_position) begin
                        state<=ADVANCE_GROUP;
                    end else begin
                        position<=next_position;
                    end
                end
                ADVANCE_GROUP:begin
                    if(kw<2) begin
                        kw<=kw+2'd1;
                        state<=WEIGHT_REQUEST;
                    end else if(kh<2) begin
                            kh<=kh+2'd1;
                            kw<=0;
                            state<=WEIGHT_REQUEST;
                        end else begin
                            if(int'(ntile)+1<input_groups(layer_q)) begin
                                ntile<=ntile+4'd1;
                                kh<=0;
                                kw<=0;
                                state<=HALO_REQUEST;
                            end else begin
                                state<=DRAIN;
                            end
                    end
                end

                DRAIN:  begin
                    if(inflight==0 && !pe_valid) begin
                        lane<=0;
                        pcol<=0;
                        pool_sample<=0;
                        position<=0;
                        state<=PARAMETER_REQUEST;
                    end
                end

                PARAMETER_REQUEST: begin
                    state<=PARAMETER_CAPTURE;
                end

                PARAMETER_CAPTURE:  begin
                    parameter_q<=parameter_record_i;
                    state<=POST_REQUEST;
                end

                POST_REQUEST:   begin
                    state<=POST_WAIT;
                end

                POST_WAIT:  begin
                    if(post_valid) begin
                        if(layer_q==5) begin
                            if(!last_position) begin
                                position<=next_position;
                                state<=POST_REQUEST;
                            end else if(lane<15) begin
                                    lane<=lane+4'd1;
                                    position<=0;
                                    state<=PARAMETER_REQUEST;
                                end else begin
                                    state<=ADVANCE_TILE;
                                end
                        end else if(pool_sample==3) begin
                                state<=POOL_CAPTURE;
                            end else begin
                                pool_sample<=pool_sample+2'd1;
                                state<=POST_REQUEST;
                            end
                    end
                end

                POOL_CAPTURE:if(pool_valid) begin
                    pooled[pcol][lane*8+:8]<=pool_value;
                    pool_sample<=0;

                    if(int'(pcol)+1<int'(columns)/2) begin
                        pcol<=pcol+2'd1;
                        state<=POST_REQUEST;
                    end else if(lane<15) begin
                            lane<=lane+4'd1;
                            pcol<=0;
                            state<=PARAMETER_REQUEST;
                        end else begin
                            write_word <= 0;
                            state<=WRITE_POOL;
                        end
                end

                WRITE_POOL:begin
                    if(write_word==columns-4'd1) begin
                        state<=ADVANCE_TILE;
                    end else begin
                        write_word<=write_word+4'd1;
                        end
                end

                ADVANCE_TILE:begin
                    if(int'(xtile)+8<int'(width)) begin
                        xtile<=xtile+8'd8;
                        state<=CLEAR_TILE;
                    end else begin
                            if(int'(ytile)+2<int'(width)) begin
                                xtile<=0;
                                ytile<=ytile+8'd2;
                                state<=CLEAR_TILE;
                            end else begin
                                if(int'(mtile)+1<output_tiles(layer_q)) begin
                                    mtile<=mtile+4'd1;
                                    xtile<=0;
                                    ytile<=0;state<=CLEAR_TILE;
                                end else begin
                                    state<=LAYER_DONE;
                                end
                            end
                        end
                end

                LAYER_DONE: begin
                    done_o<=1;
                    state<=IDLE;
                end

                FAULT:  begin
                    state<=FAULT;
                end// Explicit abort/reset is required;no false completion.

                default:    begin
                    state<=FAULT;
                end
            endcase
        end
    end
endmodule
