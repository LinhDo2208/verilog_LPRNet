# -*- coding: utf-8 -*-
"""
report_resources.py - Doc bao cao tai nguyen FPGA do Vivado tao ra (build.tcl) va in bang tom tat.

Tai nguyen FPGA (LUT, FF, BRAM, URAM, DSP) la CO DINH sau khi build bitstream: chung khong thay doi
trong luc chay inference, nen gia tri "da dung tren board" chinh la bao cao sau Implementation.

  python report_resources.py                                   # mac dinh ../vivado/output/utilization.rpt
  python report_resources.py --rpt <utilization.rpt> --power <power.rpt>

Ham summary() duoc dung lai trong sw/uart/lprnet_uart.py va sw/pynq/lprnet_zcu104.py de chen vao log.
"""
import argparse
import os
import re
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
DEFAULT_UTIL = os.path.join(HERE, '../vivado/output/utilization.rpt')
DEFAULT_HIER = os.path.join(HERE, '../vivado/output/utilization_hier.rpt')
DEFAULT_POWER = os.path.join(HERE, '../vivado/output/power.rpt')

# (ten hien thi, cac ten dong co the co trong bao cao cua cac ban Vivado khac nhau)
ROWS = [
    ('LUT', ('CLB LUTs', 'CLB LUTs*')),
    ('  LUT logic', ('LUT as Logic',)),
    ('  LUT memory', ('LUT as Memory',)),
    ('FF (Register)', ('CLB Registers',)),
    ('BRAM36 tile', ('Block RAM Tile',)),
    ('URAM', ('URAM',)),
    ('DSP', ('DSPs',)),
    ('BUFG', ('BUFGCE', 'BUFG*')),
]


def _num(s):
    s = s.strip().replace('<', '')
    try:
        return float(s)
    except ValueError:
        return None


def parse_utilization(path):
    """Tra ve dict ten -> (used, available, percent). Lay lan xuat hien DAU TIEN cua moi dong."""
    res = {}
    with open(path, encoding='utf-8', errors='replace') as f:
        for line in f:
            if not line.startswith('|'):
                continue
            cols = [c.strip() for c in line.strip().strip('|').split('|')]
            if len(cols) < 4:
                continue
            name = cols[0]
            used, avail, pct = _num(cols[1]), _num(cols[-2]), _num(cols[-1])
            if used is None or avail is None or pct is None:
                continue
            for disp, keys in ROWS:
                if name in keys and disp not in res:
                    res[disp] = (used, avail, pct)
    return res


def parse_hier(path, inst='lprnet_0'):
    """Dong cua instance bo tang toc trong bao cao phan cap: tra ve dict cot -> gia tri (chuoi)."""
    header = None
    with open(path, encoding='utf-8', errors='replace') as f:
        for line in f:
            if not line.startswith('|'):
                continue
            cols = [c.strip() for c in line.strip().strip('|').split('|')]
            if cols and cols[0] == 'Instance':
                header = cols
            elif header and cols and cols[0].startswith(inst):
                return dict(zip(header, cols))
    return None


def parse_power(path):
    """Tong cong suat uoc luong cua Vivado (W) - dong 'Total On-Chip Power (W)' va 'Dynamic (W)'."""
    out = {}
    with open(path, encoding='utf-8', errors='replace') as f:
        for line in f:
            m = re.match(r'\|\s*(Total On-Chip Power \(W\)|Dynamic \(W\)|Device Static \(W\)|Junction Temperature \(C\))\s*\|\s*([0-9.]+)', line)
            if m and m.group(1) not in out:
                out[m.group(1)] = float(m.group(2))
    return out


def summary(util_path=DEFAULT_UTIL, hier_path=DEFAULT_HIER, power_path=DEFAULT_POWER):
    """Chuoi nhieu dong mo ta tai nguyen; tra ve thong bao huong dan neu chua co bao cao."""
    lines = ['TAI NGUYEN FPGA (bao cao Vivado sau Implementation - co dinh khi chay)']
    if not os.path.isfile(util_path):
        lines.append('  (chua co %s - chay vivado/build.tcl truoc, hoac chi duong dan bang --util_dir)' % os.path.normpath(util_path))
        return '\n'.join(lines)
    u = parse_utilization(util_path)
    lines.append('  %-16s %10s %10s %8s' % ('Loai', 'Da dung', 'Co san', '%'))
    for disp, _ in ROWS:
        if disp in u:
            used, avail, pct = u[disp]
            lines.append('  %-16s %10g %10g %7.2f%%' % (disp, used, avail, pct))
    if hier_path and os.path.isfile(hier_path):
        h = parse_hier(hier_path)
        if h:
            keep = [k for k in h if k != 'Instance' and k != 'Module']
            lines.append('  Rieng bo tang toc (lprnet_0): ' + ', '.join('%s=%s' % (k, h[k]) for k in keep))
    if power_path and os.path.isfile(power_path):
        p = parse_power(power_path)
        if p:
            lines.append('  Cong suat UOC LUONG (Vivado report_power): ' +
                         ', '.join('%s=%g' % (k, v) for k, v in p.items()))
    return '\n'.join(lines)


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument('--rpt', default=DEFAULT_UTIL)
    ap.add_argument('--hier', default=DEFAULT_HIER)
    ap.add_argument('--power', default=DEFAULT_POWER)
    a = ap.parse_args()
    print(summary(a.rpt, a.hier, a.power))


if __name__ == '__main__':
    sys.path.insert(0, os.path.join(HERE, '../..'))
    import run_logger
    run_logger.start()
    main()
