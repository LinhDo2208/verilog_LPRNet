module cnn_r4_layer_scheduler(
    input logic clk,rst_n,start_i,layer_done_i,output_done_i,
    output logic layer_start_o,output_start_o,
    output logic [2:0] layer_o,
    output logic read_bank_o,active_o
);
    typedef enum logic [1:0] {
        IDLE,
        LAUNCH,
        RUN,
        DRAIN_OUTPUT} state_t;

    state_t state;
    assign layer_start_o=(state==LAUNCH);
    assign output_start_o=(state==RUN && layer_o==5 && layer_done_i);
    assign active_o=(state!=IDLE);
    always_ff @(posedge clk) begin
        if(!rst_n) begin state<=IDLE;layer_o<=0;read_bank_o<=0;end
        else case(state)
            IDLE:if(start_i) begin layer_o<=0;read_bank_o<=0;state<=LAUNCH;end
            LAUNCH:state<=RUN;
            RUN:if(layer_done_i) begin
                if(layer_o==5) state<=DRAIN_OUTPUT;
                else begin layer_o<=layer_o+3'd1;read_bank_o<=!read_bank_o;state<=LAUNCH;end
            end
            DRAIN_OUTPUT:if(output_done_i) state<=IDLE;
            default:state<=IDLE;
        endcase
    end
endmodule
