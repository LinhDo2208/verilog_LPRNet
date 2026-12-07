module cnn_r4_axis_ingress(
    input logic clk,rst_n,abort_i,start_i,inference_busy_i,
    input logic [1:0] mode_i,
    input logic [31:0] expected_bytes_i,
    input logic [31:0] tdata_i,
    input logic [3:0] tstrb_i,
    input logic tvalid_i,tlast_i,
    output logic tready_o,
    output logic word_valid_o,
    input logic word_ready_i,
    output logic [63:0] word_data_o,
    output logic [15:0] word_address_o,
    output logic [1:0] word_mode_o,
    output logic packet_begin_o,packet_done_o,error_o,active_o,
    output logic [1:0] packet_mode_o,
    output logic [7:0] error_code_o,
    output logic [23:0] accepted_beats_o
);
    import cnn_r4_contract_pkg::*;
    logic packet_active,half,faulted,word_last;
    logic [31:0] lower_q,length_q;
    logic [1:0] mode_q,effective_mode;
    logic [23:0] beat_index;
    logic [31:0] length;
    logic final_beat,bad_parameter,bad_padding,bad_beat;
    always_comb begin
        effective_mode=packet_active?mode_q:mode_i;
        length=packet_active?length_q:packet_bytes(mode_i);
        beat_index=packet_active?accepted_beats_o:24'd0;
        final_beat=({8'b0,beat_index}+32'd1==(length>>2));
        bad_parameter=(effective_mode==2) &&
            ((beat_index[1:0]==1 && tdata_i[31]) ||
             (beat_index[1:0]==2 && tdata_i[31:6]!=0) ||
             (beat_index[1:0]==3 && tdata_i!=0));
        bad_padding=(effective_mode==3) &&
            ((beat_index[0] && tdata_i!=0) || (!beat_index[0] && tdata_i[31:24]!=0));
        bad_beat=(effective_mode==0 || (!packet_active && expected_bytes_i!=length) ||
            tstrb_i!=4'hf || tlast_i!=final_beat || bad_parameter || bad_padding ||
            {8'b0,beat_index}>=(length>>2) || (final_beat && !half));
        tready_o=rst_n && !abort_i && !start_i && !inference_busy_i && !faulted && !word_valid_o;
        active_o=packet_active || half || word_valid_o;
        packet_mode_o=mode_q;
    end
    always_ff @(posedge clk) begin
        if(!rst_n || abort_i) begin
            packet_active<=0;half<=0;faulted<=0;word_last<=0;lower_q<=0;length_q<=0;mode_q<=0;
            word_valid_o<=0;word_data_o<=0;word_address_o<=0;word_mode_o<=0;
            packet_begin_o<=0;packet_done_o<=0;error_o<=0;error_code_o<=0;accepted_beats_o<=0;
        end else begin
            packet_begin_o<=0;packet_done_o<=0;error_o<=0;
            if(word_valid_o && word_ready_i) begin
                word_valid_o<=0;
                if(word_last) begin packet_active<=0;packet_done_o<=1;end
            end
            if(tvalid_i && tready_o) begin
                accepted_beats_o<=beat_index+24'd1;
                if(!packet_active) begin
                    packet_begin_o<=1;mode_q<=mode_i;length_q<=packet_bytes(mode_i);
                    packet_active<=1;
                end
                if(bad_beat) begin
                    error_o<=1;faulted<=1;packet_active<=0;half<=0;word_valid_o<=0;
                    if(effective_mode==0) error_code_o<=8'h01;
                    else if(!packet_active && expected_bytes_i!=length) error_code_o<=8'h02;
                    else if(tstrb_i!=4'hf) error_code_o<=8'h03;
                    else if(bad_parameter) error_code_o<=8'h06;
                    else if(bad_padding) error_code_o<=8'h07;
                    else if(tlast_i && !final_beat) error_code_o<=8'h04;
                    else error_code_o<=8'h05;
                end else if(!half) begin
                    lower_q<=tdata_i;half<=1;
                end else begin
                    word_data_o<={tdata_i,lower_q};word_address_o<=16'(beat_index>>1);
                    word_mode_o<=effective_mode;word_last<=final_beat;word_valid_o<=1;half<=0;
                end
            end
        end
    end
    // Buffered word/tag stay stable while valid&&!ready. Final packet completion
    // is reported only after its final complete64-bit word is accepted into RAM.
    // No stopped-sender timeout or automatic bad-packet resynchronization.
endmodule
