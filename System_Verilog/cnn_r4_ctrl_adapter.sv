// Application bridge only. This module has NO AXI request/response FSM and
// drives NO AW/W/B/AR/R handshake. Native write observation remains restricted.
module cnn_r4_ctrl_adapter(
    input logic clk,rst_n,
    input logic write_commit_i,
    input logic [5:0] write_address_i,
    input logic [31:0] write_data_i,
    input logic [3:0] write_strobe_i,
    input logic native_write_fault_i,read_accept_i,
    input logic [31:0] status_i,diagnostic_i,
    input logic [63:0] perf_cycles_i,
    input logic input_present_i,
    output logic start_o,abort_o,clear_o,
    output logic [1:0] mode_o,
    output logic [31:0] expected_bytes_o,
    output logic application_error_o,
    output logic [7:0] application_error_code_o,
    output logic [31:0] status_snapshot_o,diagnostic_snapshot_o,perf_low_snapshot_o,perf_high_snapshot_o
);
    logic [31:0] mask,masked,merged,old_value;
    logic locked,bad_write;
    logic [7:0] bad_code;
    logic [63:0] perf_snapshot;

    assign locked=status_i[1] || status_i[8] || input_present_i || start_o || abort_o;

    always_comb begin
        for(int b=0;b<4;b++) mask[b*8+:8]={8{write_strobe_i[b]}};
        masked=write_data_i & mask;old_value=0;
        case(write_address_i[5:2])
            1:old_value={30'b0,mode_o};2:old_value=expected_bytes_o;
            4:old_value=32'h00800080;default:old_value=0;
        endcase
        merged=(old_value & ~mask)|masked;
        bad_write=0;bad_code=8'h10;
        if(write_address_i[1:0]!=0) begin bad_write=1;bad_code=8'h13;end
        else if(write_strobe_i!=0) case(write_address_i[5:2])
            0:if((masked & ~32'd7)!=0 || (masked[0] && masked[1])) bad_write=1;
            1:if(locked || merged>3) begin bad_write=1;bad_code=8'h12;end
            2:if(locked) begin bad_write=1;bad_code=8'h12;end
            3:if((masked & ~32'd1)!=0) bad_write=1;
            4:if(locked || merged!=32'h00800080) begin bad_write=1;bad_code=8'h12;end
            default:begin end // Native reserved storage is preserved;application ignores it.
        endcase
    end
    
    always_ff @(posedge clk) begin
        if(!rst_n) begin
            start_o<=0;abort_o<=0;clear_o<=0;mode_o<=0;expected_bytes_o<=0;
            application_error_o<=0;application_error_code_o<=0;perf_snapshot<=0;
            status_snapshot_o<=0;diagnostic_snapshot_o<=0;perf_low_snapshot_o<=0;perf_high_snapshot_o<=0;
        end else begin
            start_o<=0;abort_o<=0;clear_o<=0;application_error_o<=0;
            if(read_accept_i) begin
                // Native AR/R FSM holds ARREADY low until R is accepted. These
                // separate app snapshots therefore cannot change under R stall.
                status_snapshot_o<=status_i;diagnostic_snapshot_o<=diagnostic_i;
                perf_low_snapshot_o<=perf_snapshot[31:0];perf_high_snapshot_o<=perf_snapshot[63:32];
            end
            if(native_write_fault_i) begin application_error_o<=1;application_error_code_o<=8'h30;end
            else if(write_commit_i && bad_write) begin application_error_o<=1;application_error_code_o<=bad_code;end
            else if(write_commit_i && write_strobe_i!=0) case(write_address_i[5:2])
                0:begin start_o<=masked[0];abort_o<=masked[1];clear_o<=masked[2];end
                1:mode_o<=merged[1:0];2:expected_bytes_o<=merged;
                3:if(masked[0]) perf_snapshot<=perf_cycles_i;
                default:begin end
            endcase
        end
    end
endmodule
