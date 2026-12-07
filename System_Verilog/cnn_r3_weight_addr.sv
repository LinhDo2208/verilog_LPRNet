module cnn_r3_weight_addr(
    input logic [2:0] layer_i,
    input logic [3:0] mtile_i,ntile_i,
    input logic [1:0] kh_i,kw_i,
    output logic [11:0] address_o,
    output logic in_range_o
);
    import cnn_r3_geometry_pkg::*;

    integer group_number;
    always_comb begin
        group_number=group_base(layer_i)+((int'(mtile_i)*input_groups(layer_i)+int'(ntile_i))*9+
            int'(kh_i)*3+int'(kw_i));
        in_range_o=(int'(layer_i)<6 && int'(mtile_i)<output_tiles(layer_i) &&
            int'(ntile_i)<input_groups(layer_i) && kh_i<3 && kw_i<3 && group_number<2349);
        address_o=in_range_o?12'(group_number):12'b0;
    end
endmodule
