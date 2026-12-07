# -*- coding: utf-8 -*-
"""
lprnet_zcu104.py - Chay LPRNet tren FPGA ZCU104 bang PYNQ (Python tren ARM cua board).

Chep vao board (vi du /home/xilinx/lprnet/):
    lprnet.bit, lprnet.hwh   (tu fpga/vivado/output, 2 file PHAI cung ten)
    lprnet_zcu104.py         (file nay)
    run_logger.py            (ghi log moi lan chay vao ./logs)
    anh bien so da cat (.jpg/.png)

Chay tren board (can quyen root de truy cap PL):
    sudo python3 lprnet_zcu104.py --image 30A12345.jpg
    sudo python3 lprnet_zcu104.py --image_dir ./test --logits
"""
import argparse
import os
import sys
import time

import cv2
import numpy as np
from pynq import MMIO, Overlay

CHARS = ['0', '1', '2', '3', '4', '5', '6', '7', '8', '9', 'A', 'B', 'C', 'D', 'E', 'F', 'G', 'H', 'J', 'K',
         'L', 'M', 'N', 'P', 'Q', 'R', 'S', 'T', 'U', 'V', 'W', 'X', 'Y', 'Z', 'I', 'O', 'Đ', '-']

REG_CTRL, REG_STATUS, REG_CYCLES, REG_LEN, REG_ID = 0x0, 0x4, 0x8, 0xC, 0x10
REG_DEC, REG_IDX, REG_LOGIT, REG_IMG = 0x100, 0x200, 0x2000, 0x8000
DEFAULT_BASE = 0xA0000000


def merge_two_lines(img):
    """Giong data/load_data_elec.py: bien 2 dong -> ghep thanh 1 dai ngang."""
    h, w = img.shape[:2]
    if w / h > 2:
        return img
    h2 = h // 2
    return np.hstack([img[:h2], img[h2:2 * h2]])


def prepare(path):
    img = cv2.imdecode(np.fromfile(path, dtype=np.uint8), cv2.IMREAD_COLOR)   # BGR, giong luc train
    if img is None:
        raise FileNotFoundError(path)
    img = merge_two_lines(img)
    if img.shape[:2] != (24, 94):
        img = cv2.resize(img, (94, 24))
    return img


class LPRNetFPGA:
    def __init__(self, bitfile, base=None):
        self.ol = Overlay(bitfile)
        if base is None:
            base = DEFAULT_BASE
            for name, ip in self.ol.ip_dict.items():
                if 'lprnet' in name:
                    base = ip['phys_addr']
        self.mmio = MMIO(base, 0x10000)
        ident = self.mmio.read(REG_ID)
        if ident != 0x4C505231:
            raise RuntimeError('Khong thay bo tang toc LPRNet tai 0x%X (ID=0x%08X)' % (base, ident))
        print('Bo tang toc LPRNet tai 0x%X' % base)

    def run(self, img_bgr, want_logits=False):
        b = img_bgr[:, :, 0].astype(np.uint32)
        g = img_bgr[:, :, 1].astype(np.uint32)
        r = img_bgr[:, :, 2].astype(np.uint32)
        words = ((r << 16) | (g << 8) | b).reshape(-1)
        t0 = time.perf_counter()
        for i, v in enumerate(words):                 # 2256 lan ghi AXI-Lite
            self.mmio.write(REG_IMG + 4 * i, int(v))
        t1 = time.perf_counter()
        self.mmio.write(REG_CTRL, 1)
        while not (self.mmio.read(REG_STATUS) & 2):
            pass
        t2 = time.perf_counter()
        n = self.mmio.read(REG_LEN)
        text = ''.join(CHARS[self.mmio.read(REG_DEC + 4 * i)] for i in range(n))
        res = dict(text=text, cycles=self.mmio.read(REG_CYCLES),
                   idx=[self.mmio.read(REG_IDX + 4 * t) for t in range(18)],
                   t_load=t1 - t0, t_run=t2 - t1)
        if want_logits:
            lg = np.zeros((38, 18), np.int32)
            for t in range(18):
                for c in range(38):
                    lg[c, t] = np.int32(np.uint32(self.mmio.read(REG_LOGIT + 4 * (t * 64 + c))))
            res['logits'] = lg
        return res


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument('--bit', default=os.path.join(os.path.dirname(os.path.abspath(__file__)), 'lprnet.bit'))
    ap.add_argument('--image', default='')
    ap.add_argument('--image_dir', default='')
    ap.add_argument('--logits', action='store_true', help='doc ca ma tran logits 38x18')
    ap.add_argument('--base', type=lambda s: int(s, 0), default=None)
    a = ap.parse_args()

    files = [a.image] if a.image else []
    if a.image_dir:
        files += sorted(os.path.join(a.image_dir, f) for f in os.listdir(a.image_dir)
                        if f.lower().endswith(('.jpg', '.jpeg', '.png', '.bmp')))
    if not files:
        sys.exit('Dung --image hoac --image_dir')

    acc = LPRNetFPGA(a.bit, a.base)
    ok = n_lab = 0
    for f in files:
        r = acc.run(prepare(f), a.logits)
        lab = os.path.splitext(os.path.basename(f))[0].split('-')[0].split('_')[0]
        line = '%s -> %s   (PL: %d chu ky = %.2f ms @100MHz, nap anh %.1f ms, tong %.1f ms)' % (
            os.path.basename(f), r['text'] or '(rong)', r['cycles'], r['cycles'] / 1e5,
            1e3 * r['t_load'], 1e3 * (r['t_load'] + r['t_run']))
        if lab and all(c in CHARS[:-1] for c in lab):
            n_lab += 1
            ok += r['text'] == lab
            line += '   %s' % ('DUNG' if r['text'] == lab else 'SAI (nhan %s)' % lab)
        print(line)
        if a.logits:
            print('   argmax:', r['idx'])
            print(r['logits'])
    if n_lab:
        print('Do chinh xac: %.2f%% (%d/%d)' % (100.0 * ok / n_lab, ok, n_lab))


if __name__ == '__main__':
    sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
    import run_logger              # run_logger.py chep cung thu muc voi script nay
    run_logger.start()             # log ghi vao ./logs canh script
    main()
