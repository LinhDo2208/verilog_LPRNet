# check_limits.py - Kiem tra bang OPS (lprnet_fpga.py) co nam trong gioi han do rong bit cua RTL hien tai.
# Chay:  python check_limits.py      (sau moi lan sua OPS, truoc gen_op_rom.py / export_fpga.py)
# Neu doi do rong bit trong RTL (xem HUONG_DAN_SUA_CODE.md muc 2) thi sua cac nguong o day cho khop.
import os
import sys
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import lprnet_fpga as L

err = []
def chk(ok, msg):
    if not ok:
        err.append(msg)

chk(len(L.OPS) <= 32, 'qua 32 lenh (op_idx 5 bit)')
chk(L.WMEM_WORDS <= 4096, 'ROM trong so > 4096 tu (wbase 12 bit)')
chk(L.PMEM_WORDS <= 128, 'ROM tham so > 128 tu (pbase 7 bit)')
for i, op in enumerate(L.OPS):
    t = op['type']
    if t not in (L.CONV, L.MAXPOOL, L.GCPOOL):
        continue
    for k in ('hin', 'win', 'hout', 'wout', 'outw'):
        chk(op[k] <= 127, 'op %d: %s=%d > 127 (7 bit)' % (i, k, op[k]))
    chk(op['cinw'] <= 63, 'op %d: cinw > 63' % i)
    chk(op['kh'] <= 15 and op['kw'] <= 15, 'op %d: kh/kw > 15' % i)
    chk(op['ph'] <= 3 and op['pw'] <= 3, 'op %d: ph/pw > 3' % i)
    chk(op['sh'] <= 7 and op['sw'] <= 7, 'op %d: sh/sw > 7' % i)
    chk(op['hin'] * op['win'] < 2 ** 14, 'op %d: hin*win >= 16384' % i)
    chk(op['hin'] * op['win'] * op['cinw'] <= 32768, 'op %d: fmap vao > 32768 tu' % i)
    chk(op['hout'] * op['wout'] < 2 ** 14, 'op %d: hout*wout >= 16384' % i)
    if t == L.CONV:
        chk(op['outw'] <= 31, 'op %d: coutg > 31' % i)
        chk(op['hout'] * op['wout'] * op['outw'] * 2 <= 32768, 'op %d: fmap ra > 32768 tu' % i)
        chk(op['kh'] * op['kw'] <= 255, 'op %d: kh*kw > 255' % i)
    if t == L.MAXPOOL:
        chk(op['sd'] in (1, 2, 4), 'op %d: sd phai la 1/2/4' % i)
        chk(op['hout'] * op['wout'] * 8 <= 32768, 'op %d: fmap ra > 32768 tu' % i)
    if t == L.GCPOOL:
        chk(op['hout'] == 4 and op['wout'] == 18, 'op %d: GC phai ra 4x18' % i)
        chk(op['goff'] + op['cinw'] <= L.GC_WORDS, 'op %d: nhanh GC vuot GC_WORDS' % i)
chk(4 * L.T_STEPS * L.GC_WORDS <= 8192, 'RAM GC > 8192 tu (AW 13)')
print('WMEM_WORDS=%d PMEM_WORDS=%d HW_WORDS=%d so lenh=%d' % (L.WMEM_WORDS, L.PMEM_WORDS, L.HW_WORDS, len(L.OPS)))
print('\n'.join(err) if err else 'OK: OPS nam trong gioi han RTL')
sys.exit(1 if err else 0)
