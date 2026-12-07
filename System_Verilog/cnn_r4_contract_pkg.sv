package cnn_r4_contract_pkg;
    localparam int unsigned LOGICAL_CLASS_COUNT = 45;
    localparam int unsigned PHYSICAL_CLASS_COUNT = 48;
    localparam bit CLASS_PROFILE_VALID =
        PHYSICAL_CLASS_COUNT == 48 &&
        LOGICAL_CLASS_COUNT == 45;

    function automatic logic [31:0] packet_bytes(input logic [1:0] mode);

        case(mode)
            1:packet_bytes=32'd300672;
            2:packet_bytes=32'd6656;
            3:packet_bytes=32'd131072;
            default:packet_bytes=0;
        endcase
    endfunction

    function automatic integer parameter_base(input integer layer);
        case(layer)
            0:parameter_base=0;
            1:parameter_base=16;
            2:parameter_base=48;
            3:parameter_base=112;
            4:parameter_base=240;
            5:parameter_base=368;
            default:parameter_base=0;
        endcase
    endfunction
endpackage
