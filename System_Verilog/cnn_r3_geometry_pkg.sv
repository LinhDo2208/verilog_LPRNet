// Fixed R3 geometry only. No quantization/exporter/interface decision is hidden here.
package cnn_r3_geometry_pkg;
    function automatic integer conv_width(input integer layer);
        case(layer)
            0:conv_width=128;
            1:conv_width=64;
            2:conv_width=32;
            3:conv_width=16;
            4:conv_width=8;
            5:conv_width=4;
            default:conv_width=0;
        endcase
    endfunction

    function automatic integer input_groups(input integer layer);
        case(layer)
            0:input_groups=1;
            1:input_groups=2;
            2:input_groups=4;
            3:input_groups=8;
            4,5:input_groups=16;
            default:input_groups=0;
        endcase
    endfunction

    function automatic integer output_tiles(input integer layer);
        case(layer) 
            0:output_tiles=1;
            1:output_tiles=2;
            2:output_tiles=4;
            3,4:output_tiles=8;
            5:output_tiles=3;
            default:output_tiles=0;
            endcase
    endfunction

    function automatic integer group_base(input integer layer);
        case(layer)
            0:group_base=0;
            1:group_base=9;
            2:group_base=45;
            3:group_base=189;
            4:group_base=765;
            5:group_base=1917;
            default:group_base=0;
        endcase
    endfunction
endpackage
