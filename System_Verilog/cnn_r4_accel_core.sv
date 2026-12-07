module cnn_r4_accel_core(
    input logic clk,rst_n,start_i,abort_i,clear_i,
    input logic load_active_i,input_present_i,
    input logic word_valid_i,
    output logic word_ready_o,
    input logic [63:0] word_data_i,
    input logic [15:0] word_address_i,
    input logic [1:0] word_mode_i,
    input logic packet_begin_i,packet_done_i,
    input logic [1:0] packet_mode_i,
    input logic ingress_error_i,
    input logic [7:0] ingress_error_code_i,
    input logic application_error_i,
    input logic [7:0] application_error_code_i,
    input logic [23:0] accepted_beats_i,
    output logic output_start_o,
    input logic output_active_i,output_done_i,
    input logic [5:0] score_index_i,
    output logic [63:0] score_o,
    output logic busy_o,
    output logic [31:0] status_o,diagnostic_o,
    output logic [63:0] perf_cycles_o,
    output logic [2:0] layer_o
);
    localparam int unsigned FINAL_TILE_VALID_LANES =
        cnn_r4_contract_pkg::LOGICAL_CLASS_COUNT - 32;
    if (!cnn_r4_contract_pkg::CLASS_PROFILE_VALID) begin : g_invalid_class_profile
        $fatal(1, "Unsupported CNN class profile");
    end

    logic local_rst_n,accepted_start,done_sticky,error_sticky;
    logic [7:0] first_error,event_code;
    logic event_error,word_bad,load_handshake,load_faulted;
    logic [2:0] data_valid;
    logic wread,pread,fread,frbank,fwrite,fwbank,layer_start,layer_done,scheduler_active,read_bank;
    logic [11:0] waddress;
    logic [8:0] pchannel;
    logic [13:0] fraddress,fwaddress;
    logic [1023:0] weights;
    logic [127:0] parameters;
    logic [63:0] frdata,fwdata,load_weight_data;
    logic gap_valid,tile_active,address_fault;
    logic [5:0] gap_class;
    logic signed [31:0] gap_value;

    assign local_rst_n=rst_n && !abort_i;
    assign accepted_start=start_i && !busy_o && !load_active_i && !input_present_i &&
        data_valid==3'b111 && !error_sticky && !output_active_i && !scheduler_active && !packet_begin_i && !word_valid_i &&
        !ingress_error_i && !application_error_i;
    assign word_ready_o=rst_n && !abort_i && !busy_o;
    assign load_handshake=word_valid_i && word_ready_o;

    always_comb begin
        case(word_mode_i)
            1:word_bad=(word_address_i>=37584);
            2:word_bad=(word_address_i>=832);
            3:word_bad=(word_address_i>=16384);
            default:word_bad=1;
        endcase
        // Deterministic zero padding in physical weight memory in addition to
        // RGB halo masking and final padded-class score suppression.
        load_weight_data=word_data_i;
        if((word_address_i>>4)<9) load_weight_data={40'b0,word_data_i[23:0]};
        // Keep all physical writes. Only the final Conv5 tile has padded banks.
        if (word_address_i[15:4] >= 12'd2205 && word_address_i[15:4] <= 12'd2348 &&
            {28'b0, word_address_i[3:0]} >= FINAL_TILE_VALID_LANES)
            load_weight_data = 64'd0;
        event_error=0;event_code=0;
        if(ingress_error_i) begin event_error=1;event_code=ingress_error_code_i;end
        else if(application_error_i) begin event_error=1;event_code=application_error_code_i;end
        else if(load_handshake && word_bad) begin event_error=1;event_code=8'h08;end
        else if(address_fault) begin event_error=1;event_code=8'h18;end
        else if(start_i && !accepted_start) begin event_error=1;event_code=8'h11;end
        status_o=0;
        status_o[0]=!(busy_o || load_active_i);status_o[1]=busy_o;
        status_o[2]=done_sticky;status_o[3]=error_sticky;status_o[6:4]=data_valid;
        status_o[7]=output_active_i || output_start_o;status_o[8]=load_active_i;
        diagnostic_o={accepted_beats_i,first_error};
    end

    cnn_r3_weight_bram_banked weight_memory(
        .clk(clk),
        .write_i(load_handshake && !word_bad && word_mode_i==1),
        .write_bank_i(word_address_i[3:0]),
        .write_address_i(12'(word_address_i>>4)),
        .write_data_i(load_weight_data),
        .read_i(wread),
        .read_address_i(waddress),
        .read_data_o(weights)
    );

    cnn_r4_param_memory parameter_memory(
        .clk(clk),
        .write_i(load_handshake && !word_bad && word_mode_i==2),
        .write_word_i(word_address_i[9:0]),
        .write_data_i(word_data_i),
        .read_i(pread),
        .read_channel_i(pchannel),
        .record_o(parameters)
    );

    cnn_r3_fmap_pingpong feature_memory(
        .clk(clk),
        .write_i(fwrite || (load_handshake && !word_bad && word_mode_i==3)),
        .write_bank_i((load_handshake && word_mode_i==3)?1'b0:fwbank),
        .write_address_i((load_handshake && word_mode_i==3)?word_address_i[13:0]:fwaddress),
        .write_data_i((load_handshake && word_mode_i==3)?word_data_i:fwdata),
        .read_i(fread),
        .read_bank_i(frbank),
        .read_address_i(fraddress),
        .read_data_o(frdata)
    );

    cnn_r4_layer_scheduler layers(
        .clk(clk),
        .rst_n(local_rst_n),
        .start_i(accepted_start),
        .layer_done_i(layer_done),
        .output_done_i(output_done_i),
        .layer_start_o(layer_start),
        .output_start_o(output_start_o),
        .layer_o(layer_o),
        .read_bank_o(read_bank),
        .active_o(scheduler_active)
    );

    cnn_r4_tile_controller tiles(
        .clk(clk),
        .rst_n(local_rst_n),
        .start_i(layer_start),
        .layer_i(layer_o),
        .read_bank_i(read_bank),
        .active_o(tile_active),
        .done_o(layer_done),
        .address_fault_o(address_fault),
        .weight_read_o(wread),
        .weight_address_o(waddress),
        .weight_data_i(weights),
        .parameter_read_o(pread),
        .parameter_channel_o(pchannel),
        .parameter_record_i(parameters),
        .feature_read_o(fread),
        .feature_read_bank_o(frbank),
        .feature_read_address_o(fraddress),
        .feature_read_data_i(frdata),
        .feature_write_o(fwrite),
        .feature_write_bank_o(fwbank),
        .feature_write_address_o(fwaddress),
        .feature_write_data_o(fwdata),
        .gap_valid_o(gap_valid),
        .gap_class_o(gap_class),
        .gap_value_o(gap_value)
    );

    cnn_r3_gap_accumulator gap(
        .clk(clk),
        .rst_n(local_rst_n),
        .clear_i(accepted_start),
        .valid_i(gap_valid),
        .class_i(gap_class),
        .biased_i(gap_value),
        .read_class_i(score_index_i),
        .score_o(score_o)
    );

    always_ff @(posedge clk) begin
        if(!rst_n) begin
            busy_o<=0;data_valid<=0;done_sticky<=0;error_sticky<=0;first_error<=0;
            perf_cycles_o<=0;load_faulted<=0;
        end else begin
            if(clear_i) begin done_sticky<=0;error_sticky<=0;first_error<=0;end
            if(abort_i) begin
                busy_o<=0;data_valid<=0;done_sticky<=0;perf_cycles_o<=0;load_faulted<=0;
                error_sticky<=1;if(!error_sticky || clear_i) first_error<=8'h20;
            end else begin
                if(accepted_start) begin busy_o<=1;data_valid[2]<=0;done_sticky<=0;perf_cycles_o<=0;end
                else if(busy_o) perf_cycles_o<=perf_cycles_o+64'd1;
                if(output_done_i && busy_o) begin busy_o<=0;done_sticky<=1;end
                if(packet_begin_i) begin
                    load_faulted<=0;
                    if(packet_mode_i!=0) data_valid[packet_mode_i-2'd1]<=0;
                end
                if(load_handshake && word_bad) load_faulted<=1;
                if(packet_done_i && !load_faulted && !(load_handshake && word_bad) && packet_mode_i!=0)
                    data_valid[packet_mode_i-2'd1]<=1;
                if(ingress_error_i && packet_mode_i!=0) data_valid[packet_mode_i-2'd1]<=0;
                if(event_error) begin
                    error_sticky<=1;if(!error_sticky || clear_i) first_error<=event_code;
                end
            end
        end
    end
endmodule
