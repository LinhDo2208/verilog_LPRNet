module cnn_r3_feature_addr(
    input logic [7:0] width_i,y_i,x_i,
    input logic [4:0] groups_i,group_i,
    output logic [13:0] address_o,
    output logic in_range_o
);
    integer word_number;
    always_comb begin
        word_number=(int'(y_i)*int'(width_i)+int'(x_i))*int'(groups_i)+int'(group_i);
        in_range_o=(width_i!=0 && groups_i!=0 && y_i<width_i && x_i<width_i &&
            group_i<groups_i && word_number<16384);
        address_o=in_range_o?14'(word_number):14'b0;
    end
endmodule
