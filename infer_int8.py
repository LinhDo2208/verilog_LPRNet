# -*- coding: utf-8 -*-
"""
Chay inference voi model INT8 do quantize_lprnet.py tao ra (cau truc goc LPRNet + quantize bang PyTorch).
Chay tren CPU.

  1 anh :     python infer_int8.py --model quant_out\\lprnet_int8_state.pth --image anh.jpg
  ca thu muc: python infer_int8.py --model quant_out\\lprnet_int8_state.pth --image_dir data\\...\\test --limit 100
  so voi float: them  --float_weights weights\\Best_LPRNet_model.pth
Ten file dang 60MĐ101658_0001.jpg thi phan truoc '-'/'_' duoc coi la nhan that de tinh do chinh xac.
Luu y: nhanh global-context cua LPRNet chuan hoa theo CA BATCH. Chay tung anh (--batch 1, mac dinh) thi chuan hoa theo chinh anh do;
dung --batch 64 neu muon giong luc danh gia khi train.
"""
import argparse
import json
import os
import sys
import time

import cv2
import numpy as np
import torch
from imutils import paths

from data.load_data_elec import CHARS, merge_two_lines, read_image, parse_label
from LPRNet import build_lprnet
from lprnet_qwrap import load_int8

try:
    sys.stdout.reconfigure(encoding='utf-8', errors='replace')
except Exception:
    pass

BLANK = len(CHARS) - 1

def pick_engine():
    """Chon engine luong tu hoa co that tren may nay; bao loi ro rang neu khong co."""
    eng = [e for e in torch.backends.quantized.supported_engines if e not in ('none', 'NoQEngine')]
    print('PyTorch %s | supported_engines = %s' % (torch.__version__, list(torch.backends.quantized.supported_engines)))
    for e in ('fbgemm', 'x86', 'qnnpack', 'onednn'):
        if e in eng:
            torch.backends.quantized.engine = e
            return e
    raise SystemExit('Ban PyTorch nay KHONG co engine int8 cho CPU (supported_engines = %s).\n'
                     'Cai ban co fbgemm, vi du:  pip install torch==2.5.1 --index-url https://download.pytorch.org/whl/cpu' %
                     list(torch.backends.quantized.supported_engines))


def get_args():
    p = argparse.ArgumentParser()
    p.add_argument('--model', default='./quant_out/lprnet_int8_state.pth')
    p.add_argument('--cfg', default='', help='mac dinh: lprnet_int8_cfg.json canh file model')
    p.add_argument('--image', default='', help='1 hoac nhieu anh, cach nhau dau phay')
    p.add_argument('--image_dir', default='')
    p.add_argument('--limit', type=int, default=0, help='chi chay N anh dau (0 = het)')
    p.add_argument('--batch', type=int, default=1)
    p.add_argument('--float_weights', default='', help='(tuy chon) so sanh voi model float32 goc')
    return p.parse_args()


def load_pixels(path, size):
    img = read_image(path)
    if img is None:
        raise FileNotFoundError('Khong doc duoc anh: ' + path)
    img = merge_two_lines(img)                      # giong het luc train
    if img.shape[0] != size[1] or img.shape[1] != size[0]:
        img = cv2.resize(img, tuple(size))
    return np.ascontiguousarray(np.transpose((img.astype("float32") - 127.5) * 0.0078125, (2, 0, 1)))


def decode(logits):
    out = []
    for row in logits.argmax(1).tolist():
        res, prev = [], BLANK
        for c in row:
            if c != prev and c != BLANK:
                res.append(CHARS[c])
            prev = c
        out.append(''.join(res))
    return out


def main():
    a = get_args()
    pick_engine()
    cfg_path = a.cfg or os.path.join(os.path.dirname(os.path.abspath(a.model)), 'lprnet_int8_cfg.json')
    with open(cfg_path, encoding='utf-8') as f:
        cfg = json.load(f)
    model = load_int8(a.model, lambda: build_lprnet(cfg['lpr_max_len'], 'test', cfg['class_num'], 0), cfg)
    print('Model int8: %s | pool=%s observer=%s weight=%s' % (a.model, cfg['pool_mode'], cfg['observer'], cfg['weight_mode']))
    fm = None
    if a.float_weights:
        fm = build_lprnet(cfg['lpr_max_len'], 'test', cfg['class_num'], 0)
        fm.load_state_dict(torch.load(a.float_weights, map_location='cpu'))
        fm.eval()

    files = [f.strip() for f in a.image.split(',') if f.strip()]
    if a.image_dir:
        files += sorted(paths.list_images(a.image_dir))
    if a.limit > 0:
        files = files[:a.limit]
    if not files:
        raise SystemExit('Hay dung --image hoac --image_dir')

    n_lab = ok = ok_f = 0
    t_sum = 0.0
    with torch.no_grad():
        for s in range(0, len(files), a.batch):
            chunk = files[s:s + a.batch]
            x = torch.from_numpy(np.stack([load_pixels(f, cfg['img_size']) for f in chunk])).contiguous()
            t0 = time.perf_counter()
            pq = decode(model(x))
            t_sum += time.perf_counter() - t0
            pf = decode(fm(x)) if fm is not None else [None] * len(chunk)
            for f, p, pfl in zip(chunk, pq, pf):
                line = '%s -> %s' % (os.path.basename(f), p or '(rong)')
                if pfl is not None:
                    line += '   | float32: %s%s' % (pfl, '' if pfl == p else '   <-- khac')
                lab = parse_label(f)
                if lab and all(c in CHARS for c in lab):
                    n_lab += 1
                    ok += int(p == lab)
                    ok_f += int(pfl == lab) if pfl is not None else 0
                    line += '   | nhan: %s %s' % (lab, 'DUNG' if p == lab else 'SAI')
                print(line)
    print('\nSo anh: %d | thoi gian infer TB: %.2f ms/anh (CPU, batch %d)' % (len(files), 1000 * t_sum / len(files), a.batch))
    if n_lab:
        print('Do chinh xac int8: %.2f%% (%d/%d)' % (100 * ok / n_lab, ok, n_lab) +
              ('  | float32: %.2f%%' % (100 * ok_f / n_lab) if fm is not None else ''))


if __name__ == '__main__':
    import run_logger
    run_logger.start()   # ghi log vao ./logs
    main()