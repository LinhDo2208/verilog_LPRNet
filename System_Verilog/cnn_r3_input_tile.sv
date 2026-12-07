module cnn_r3_input_tile(
    input logic clk,rst_n,
    input logic request_i,
    output logic request_ready_o,complete_o,
    input logic [7:0] width_i,tile_y_i,tile_x_i,
    input logic [4:0] channel_groups_i,channel_group_i,
    input logic rgb_i,
    output logic memory_read_o,
    output logic [13:0] memory_address_o,
    input logic [63:0] memory_data_i,
    input logic [3:0] position_i,
    input logic [1:0] kh_i,kw_i,
    output logic [63:0] activation_o
);
    typedef enum logic [1:0] {
        EMPTY,
        READ_REQUEST,
        READ_CAPTURE} state_t;

    state_t state;
    logic [63:0] halo[0:39];
    logic [5:0] fill;
    logic [7:0] width_q,y_q,x_q;
    logic [4:0] groups_q,group_q;
    logic rgb_q,padding_q;
    integer source_y,source_x,source_word,lookup;
    logic padding;

    always_comb begin
        source_y=int'(y_q)+int'(fill)/10-1;
        source_x=int'(x_q)+int'(fill)%10-1;
        source_word=(source_y*int'(width_q)+source_x)*int'(groups_q)+int'(group_q);
        padding=(width_q==0 || groups_q==0 || group_q>=groups_q || source_word<0 ||
            source_word>=16384 || source_y<0 || source_x<0 || source_y>=int'(width_q) || source_x>=int'(width_q));
        memory_read_o=(state==READ_REQUEST && !padding);
        memory_address_o=0;
        
        if(!padding) memory_address_o=14'(source_word);
        lookup=(int'(position_i)/8+int'(kh_i))*10+int'(position_i)%8+int'(kw_i);
        activation_o=0;

        if(lookup>=0 && lookup<40) activation_o=halo[lookup];
        request_ready_o=(state==EMPTY);
    end
    always_ff @(posedge clk) begin
        if(!rst_n) begin
            state<=EMPTY;complete_o<=0;fill<=0;width_q<=0;y_q<=0;x_q<=0;
            groups_q<=0;group_q<=0;rgb_q<=0;padding_q<=1;
        end else begin
            complete_o<=0;
            case(state)
                EMPTY:if(request_i) begin
                    width_q<=width_i;y_q<=tile_y_i;x_q<=tile_x_i;
                    groups_q<=channel_groups_i;group_q<=channel_group_i;rgb_q<=rgb_i;
                    fill<=0;state<=READ_REQUEST;
                end
                READ_REQUEST:begin padding_q<=padding;state<=READ_CAPTURE;end
                READ_CAPTURE:begin
                    halo[fill]<=padding_q?64'b0:(rgb_q?{40'b0,memory_data_i[23:0]}:memory_data_i);
                    if(fill==39) begin complete_o<=1;state<=EMPTY;end
                    else begin fill<=fill+1'b1;state<=READ_REQUEST;end
                end
                default:state<=EMPTY;
            endcase
        end
    end
    // No reads may be consumed before complete_o. Fill and MAC issue do not overlap.
    // Memory data comes from a one-cycle synchronous port; no response-ready exists.
endmodule
