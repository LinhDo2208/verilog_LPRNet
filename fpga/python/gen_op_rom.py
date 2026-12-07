# -*- coding: utf-8 -*-
"""Sinh ../rtl/lprnet_op_rom.v tu bang OPS trong lprnet_fpga.py."""
import os
import sys
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import lprnet_fpga as L

if __name__ == '__main__':
    sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), '../..'))
    import run_logger
    run_logger.start()   # ghi log vao <repo>/logs
    out = os.path.join(os.path.dirname(os.path.abspath(__file__)), '../rtl/lprnet_op_rom.v')
    L.write_op_rom(out)
    print('Da ghi', os.path.normpath(out), '| WMEM_WORDS =', L.WMEM_WORDS, '| PMEM_WORDS =', L.PMEM_WORDS)
