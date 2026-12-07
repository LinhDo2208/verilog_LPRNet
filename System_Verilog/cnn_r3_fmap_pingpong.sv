module cnn_r3_fmap_pingpong(
    input logic clk,
    input logic write_i,write_bank_i,
    input logic [13:0] write_address_i,
    input logic [63:0] write_data_i,
    input logic read_i,read_bank_i,
    input logic [13:0] read_address_i,
    output wire [63:0] read_data_o
);
    wire [63:0] bank_data[0:1];
    logic bank_q;
    
    for(genvar bank=0;bank<2;bank++) begin:g_bank
        (* ram_style="ultra" *) logic [63:0] memory[0:16383];
        logic [63:0] read_q;
        always_ff @(posedge clk) begin
            if(write_i && write_bank_i==bank) memory[write_address_i]<=write_data_i;
            if(read_i && read_bank_i==bank) read_q<=memory[read_address_i];
        end
        assign bank_data[bank]=read_q;
    end
    always_ff @(posedge clk) if(read_i) bank_q<=read_bank_i;
    assign read_data_o=bank_data[bank_q];
    // Owner selects banks externally; this memory never swaps implicitly.
    // One synchronous read and one write per physical bank. Inference unverified.
endmodule
