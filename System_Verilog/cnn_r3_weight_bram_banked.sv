module cnn_r3_weight_bram_banked(
    input logic clk,
    input logic write_i,
    input logic [3:0] write_bank_i,
    input logic [11:0] write_address_i,
    input logic [63:0] write_data_i,
    input logic read_i,
    input logic [11:0] read_address_i,
    output wire [1023:0] read_data_o
);
    // One64-bit synchronous read register per lane bank. No reset of RAM.
    // Caller owns validity and forbids read/write same-location collisions.

    for(genvar bank=0; bank<16; bank++) begin:g_bank // khoi tao 16 bank ram
        (* ram_style = "block" *) logic [63:0] memory[0:2348];
        logic [63:0] read_q;
        always_ff @(posedge clk) begin

            // chi ghi 1 bank trong 1 cycle
            if(write_i && (write_bank_i == bank) && (write_address_i < 2349)) begin
                memory[write_address_i]<=write_data_i;
            end

            // doc thi toan bo cac bank
            if(read_i) begin
                if(read_address_i<2349) read_q<=memory[read_address_i];
                else read_q<=0;
            end

        end

        assign read_data_o[bank*64+:64]=read_q;
    end
endmodule
