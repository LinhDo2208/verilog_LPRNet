# -*- coding: utf-8 -*-
"""
export_fpga.py - Luong tu hoa LPRNet (.pth) va xuat cac file .mem cho phan cung Verilog.

  python export_fpga.py --weights ../../weights_vn_100epochs_1batch/Best_LPRNet_model.pth \
                        --calib_dir <thu muc anh train> --num_calib 300 \
                        --eval_dir <thu muc anh test> --out_dir ../mem

Dau ra (thu muc --out_dir):
  lprnet_weights.mem   trong so conv int8   (moi dong 1024 bit = 16 kenh ra x 8 kenh vao)
  lprnet_params.mem    bias/M/S cho requant (moi dong 16 kenh x 64 bit)
  lprnet_head_w.mem    trong so conv 1x1 'container' (global context) int8
  lprnet_head_p.mem    bias head, hang so phep chia, so bit dich
  lprnet_q.pkl         toan bo tham so luong tu hoa (dung cho make_test_vector.py)

Sau khi export, script so sanh ket qua model float (PyTorch goc) va model so nguyen (= phan cung)
tren tap --eval_dir (neu co nhan trong ten file thi tinh ca do chinh xac).
"""
import argparse
import os
import random
import sys

import numpy as np

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import lprnet_fpga as L  # noqa: E402

try:
    sys.stdout.reconfigure(encoding='utf-8', errors='replace')
except Exception:
    pass

CHARS = ['0', '1', '2', '3', '4', '5', '6', '7', '8', '9', 'A', 'B', 'C', 'D', 'E', 'F', 'G', 'H', 'J', 'K',
         'L', 'M', 'N', 'P', 'Q', 'R', 'S', 'T', 'U', 'V', 'W', 'X', 'Y', 'Z', 'I', 'O', 'Đ', '-']
IMG_EXT = ('.jpg', '.jpeg', '.png', '.bmp', '.webp')


def list_images(d):
    out = []
    for root, _, files in os.walk(d):
        out += [os.path.join(root, f) for f in files if f.lower().endswith(IMG_EXT)]
    return sorted(out)


def label_of(path):
    return os.path.splitext(os.path.basename(path))[0].split('-')[0].split('_')[0]


def main():
    ap = argparse.ArgumentParser()
    here = os.path.dirname(os.path.abspath(__file__))
    ap.add_argument('--weights', default=os.path.join(here, '../../weights_vn_100epochs_1batch/Best_LPRNet_model.pth'))
    ap.add_argument('--calib_dir', required=True, help='anh dung de calibration (nen dung tap train that)')
    ap.add_argument('--num_calib', type=int, default=300)
    ap.add_argument('--eval_dir', default='', help='(tuy chon) tap anh de so sanh float vs int8')
    ap.add_argument('--num_eval', type=int, default=0, help='0 = tat ca')
    ap.add_argument('--percentile', type=float, default=99.999, help='nguong calibration activation (100 = max)')
    ap.add_argument('--out_dir', default=os.path.join(here, '../mem'))
    a = ap.parse_args()

    print('[1] Nap trong so float:', a.weights)
    convs, hw, hb = L.load_float(a.weights)

    files = list_images(a.calib_dir)
    if not files:
        raise SystemExit('Khong co anh trong ' + a.calib_dir)
    random.seed(0)
    random.shuffle(files)
    files = files[:a.num_calib]
    print('[2] Calibration voi %d anh tu %s' % (len(files), a.calib_dir))
    calib = [L.prepare_image(f) for f in files]
    q = L.quantize_model(convs, hw, hb, calib, pct=a.percentile)

    print('[3] Xuat file .mem ->', a.out_dir)
    n = L.write_mem_files(q, a.out_dir)
    L.save_q(q, os.path.join(a.out_dir, 'lprnet_q.pkl'))
    print('    weights: %d tu x 1024 bit, params: %d tu, head: %d tu' % (n['weights'], n['params'], n['head_w']))

    if a.eval_dir:
        ev = list_images(a.eval_dir)
        if a.num_eval:
            ev = ev[:a.num_eval]
        print('[4] So sanh float vs so nguyen (FPGA) tren %d anh' % len(ev))
        same = ok_f = ok_q = nlab = 0
        for f in ev:
            img = L.prepare_image(f)
            pf = ''.join(CHARS[c] for c in L.decode_float(L.float_logits(convs, hw, hb, L.preprocess_float(img))))
            pq = ''.join(CHARS[c] for c in L.run_int(q, img)['text_idx'])
            same += pf == pq
            lab = label_of(f)
            if lab and all(c in CHARS[:-1] for c in lab):
                nlab += 1
                ok_f += pf == lab
                ok_q += pq == lab
        print('    float == int8 (FPGA): %.2f%% (%d/%d)' % (100.0 * same / len(ev), same, len(ev)))
        if nlab:
            print('    do chinh xac float: %.2f%%  | int8 (FPGA): %.2f%%  (%d anh co nhan)'
                  % (100.0 * ok_f / nlab, 100.0 * ok_q / nlab, nlab))


if __name__ == '__main__':
    sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), '../..'))
    import run_logger
    run_logger.start()   # ghi log vao <repo>/logs
    main()
