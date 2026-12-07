# -*- coding: utf-8 -*-
"""
make_test_set.py - Tao bo du lieu NHIEU ANH cho testbench tinh do chinh xac (tb_lprnet_multi.v).

  python make_test_set.py --image_dir <thu muc anh bien so da cat> --num 10

Nhan cua moi anh lay tu ten file (giong cac script khac: phan truoc '_' hoac '-'), vi du 30A12345_0001.jpg.
Tao ra (mac dinh trong ../mem):
  test_set_image.mem  N x 2256 dong, moi dong 1 pixel {00,R,G,B}
  test_set_info.mem   dong 0 = N; sau do moi anh 38 dong:
                        do dai nhan (ffffffff = nhan khong hop le, khong tinh do chinh xac),
                        18 dong chi so ky tu cua nhan,
                        do dai chuoi mong doi (mo hinh so nguyen = ket qua RTL phai ra),
                        18 dong chi so ky tu mong doi
  test_set_names.txt  ten file theo thu tu (de doi chieu voi log mo phong)

Luu y: moi anh mo phong mat ~1,6 trieu chu ky (vai phut tren may tinh) -> nen dung 5-20 anh.
"""
import argparse
import os
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import lprnet_fpga as L  # noqa: E402
from export_fpga import CHARS, label_of, list_images  # noqa: E402

try:
    sys.stdout.reconfigure(encoding='utf-8', errors='replace')
except Exception:
    pass

MAX_IMG = 64          # phai bang tham so MAX_IMG trong tb_lprnet_multi.v


def main():
    here = os.path.dirname(os.path.abspath(__file__))
    ap = argparse.ArgumentParser()
    ap.add_argument('--image_dir', required=True)
    ap.add_argument('--num', type=int, default=10, help='so anh (toi da %d)' % MAX_IMG)
    ap.add_argument('--q', default=os.path.join(here, '../mem/lprnet_q.pkl'))
    ap.add_argument('--out_dir', default=os.path.join(here, '../mem'))
    a = ap.parse_args()

    files = list_images(a.image_dir)[:min(a.num, MAX_IMG)]
    if not files:
        raise SystemExit('Khong co anh trong ' + a.image_dir)
    q = L.load_q(a.q)
    cidx = {c: i for i, c in enumerate(CHARS[:-1])}

    os.makedirs(a.out_dir, exist_ok=True)
    fi = open(os.path.join(a.out_dir, 'test_set_image.mem'), 'w')
    fn = open(os.path.join(a.out_dir, 'test_set_info.mem'), 'w')
    fnames = open(os.path.join(a.out_dir, 'test_set_names.txt'), 'w', encoding='utf-8')
    fn.write('%08x\n' % len(files))
    ok = n_lab = 0
    for k, f in enumerate(files):
        img = L.prepare_image(f)
        for h in range(24):
            for w in range(94):
                b, g, r = (int(v) for v in img[h, w])
                fi.write('%08x\n' % ((r << 16) | (g << 8) | b))
        lab = label_of(f)
        valid = 0 < len(lab) <= 18 and all(c in cidx for c in lab)
        fn.write('%08x\n' % (len(lab) if valid else 0xffffffff))
        for i in range(18):
            fn.write('%08x\n' % (cidx[lab[i]] if valid and i < len(lab) else 0))
        exp = L.run_int(q, img)['text_idx']
        fn.write('%08x\n' % len(exp))
        for i in range(18):
            fn.write('%08x\n' % (exp[i] if i < len(exp) else 0))
        pred = ''.join(CHARS[c] for c in exp)
        fnames.write('%d\t%s\t%s\t%s\n' % (k, os.path.basename(f), lab, pred))
        mark = ''
        if valid:
            n_lab += 1
            ok += pred == lab
            mark = 'DUNG' if pred == lab else 'SAI'
        print('[%2d] %-30s nhan=%-12s int8(FPGA)=%-12s %s' % (k, os.path.basename(f), lab, pred, mark))
    fi.close(); fn.close(); fnames.close()
    if n_lab:
        print('Do chinh xac mong doi (mo hinh so nguyen = RTL): %d/%d = %.2f%%' % (ok, n_lab, 100.0 * ok / n_lab))
    print('Da ghi test_set_image.mem, test_set_info.mem, test_set_names.txt vao', os.path.normpath(a.out_dir))


if __name__ == '__main__':
    sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), '../..'))
    import run_logger
    run_logger.start()   # ghi log vao <repo>/logs
    main()
