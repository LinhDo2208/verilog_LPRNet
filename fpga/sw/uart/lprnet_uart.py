# -*- coding: utf-8 -*-
"""
lprnet_uart.py - Gui anh bien so DA CAT tu may tinh qua UART toi board ZCU104 (chay
sw/baremetal_uart/main_uart.c) va nhan ket qua. Ho tro 1 anh hoac ca thu muc + tinh do chinh xac.

Cai dat tren PC:  pip install pyserial opencv-python numpy

  python lprnet_uart.py --port COM5 --image 30A12345.jpg
  python lprnet_uart.py --port COM5 --image_dir D:\\data\\test --limit 200
  python lprnet_uart.py --port COM5 --image_dir D:\\data\\test --compare   # so voi mo hinh so nguyen tren PC
  (Linux: --port /dev/ttyUSB1)

Nhan lay tu ten file (phan truoc '_' hoac '-'), giong evaluate_LPRNet_elec.py.
Toc do: 115200 baud -> ~0,6 s/anh de truyen 6768 byte; thoi gian tinh tren PL chi ~16 ms.
"""
import argparse
import os
import sys
import time

import cv2
import numpy as np

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.join(HERE, '../../..'))       # run_logger.py o goc repo
sys.path.insert(0, os.path.join(HERE, '../../python'))   # lprnet_fpga (cho --compare)

try:
    sys.stdout.reconfigure(encoding='utf-8', errors='replace')
except Exception:
    pass

CHARS = ['0', '1', '2', '3', '4', '5', '6', '7', '8', '9', 'A', 'B', 'C', 'D', 'E', 'F', 'G', 'H', 'J', 'K',
         'L', 'M', 'N', 'P', 'Q', 'R', 'S', 'T', 'U', 'V', 'W', 'X', 'Y', 'Z', 'I', 'O', 'Đ', '-']
IMG_EXT = ('.jpg', '.jpeg', '.png', '.bmp', '.webp')


def merge_two_lines(img):
    h, w = img.shape[:2]
    if w / h > 2:
        return img
    h2 = h // 2
    return np.hstack([img[:h2], img[h2:2 * h2]])


def prepare(path):
    """Giong luc train: doc BGR, ghep bien 2 dong, resize 94x24."""
    img = cv2.imdecode(np.fromfile(path, dtype=np.uint8), cv2.IMREAD_COLOR)
    if img is None:
        raise FileNotFoundError(path)
    img = merge_two_lines(img)
    if img.shape[:2] != (24, 94):
        img = cv2.resize(img, (94, 24))
    return np.ascontiguousarray(img)


def label_of(path):
    return os.path.splitext(os.path.basename(path))[0].split('-')[0].split('_')[0]


class Board:
    def __init__(self, port, baud, timeout):
        import serial
        self.ser = serial.Serial(port, baud, timeout=timeout)
        time.sleep(0.2)
        self.ser.reset_input_buffer()

    def run(self, img_bgr):
        data = img_bgr.astype(np.uint8).tobytes()               # h*94+w, moi pixel B,G,R
        assert len(data) == 24 * 94 * 3
        self.ser.write(b'LPRI' + data + bytes([sum(data) & 0xFF]))
        self.ser.flush()
        t0 = time.time()
        while True:
            line = self.ser.readline().decode('ascii', errors='replace').strip()
            if not line:
                if time.time() - t0 > self.ser.timeout + 5:
                    raise TimeoutError('Board khong tra loi (kiem tra cong COM, baud, chuong trinh main_uart.c)')
                continue
            if line.startswith('RES'):
                v = [int(x) for x in line.split()[1:]]
                n = v[0]
                return ''.join(CHARS[c] if c < len(CHARS) else '?' for c in v[1:1 + n]), v[1 + n]
            if line.startswith('ERR'):
                raise RuntimeError('Board bao loi: ' + line)
            # cac dong khac (vd "LPRNET READY") bo qua


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument('--port', required=True, help='vd COM5 (Windows) hoac /dev/ttyUSB1 (Linux)')
    ap.add_argument('--baud', type=int, default=115200)
    ap.add_argument('--timeout', type=float, default=5.0)
    ap.add_argument('--image', default='')
    ap.add_argument('--image_dir', default='')
    ap.add_argument('--limit', type=int, default=0, help='chi chay N anh dau (0 = tat ca)')
    ap.add_argument('--compare', action='store_true',
                    help='so voi mo hinh so nguyen tren PC (can fpga/mem/lprnet_q.pkl cung bo trong so voi bitstream)')
    ap.add_argument('--show_wrong', type=int, default=30)
    a = ap.parse_args()

    files = [a.image] if a.image else []
    if a.image_dir:
        for root, _, fs in os.walk(a.image_dir):
            files += [os.path.join(root, f) for f in fs if f.lower().endswith(IMG_EXT)]
        files = sorted(files)
    if a.limit > 0:
        files = files[:a.limit]
    if not files:
        sys.exit('Dung --image hoac --image_dir')

    q = None
    if a.compare:
        import lprnet_fpga as L
        q = L.load_q(os.path.join(HERE, '../../mem/lprnet_q.pkl'))

    board = Board(a.port, a.baud, a.timeout)
    print('Cong %s, %d baud, %d anh' % (a.port, a.baud, len(files)))
    n_lab = n_ok = n_same = 0
    wrong = []
    t_start = time.time()
    for k, f in enumerate(files):
        img = prepare(f)
        pred, cyc = board.run(img)
        lab = label_of(f)
        line = '[%d/%d] %s -> %s  (PL %.2f ms)' % (k + 1, len(files), os.path.basename(f), pred or '(rong)', cyc / 1e5)
        if q is not None:
            exp = ''.join(CHARS[c] for c in L.run_int(q, img)['text_idx'])
            n_same += exp == pred
            line += '  | PC int8: %s%s' % (exp, '' if exp == pred else '  <-- KHAC')
        if lab and all(c in CHARS[:-1] for c in lab):
            n_lab += 1
            ok = pred == lab
            n_ok += ok
            line += '  | nhan %s %s' % (lab, 'DUNG' if ok else 'SAI')
            if not ok:
                wrong.append((lab, pred, f))
        print(line)

    dt = time.time() - t_start
    print('=' * 64)
    print('KET QUA TREN BOARD (UART)')
    print('  Tong so anh            : %d (%.1f s, %.2f s/anh)' % (len(files), dt, dt / len(files)))
    if n_lab:
        print('  Anh co nhan hop le     : %d' % n_lab)
        print('  Dung                   : %d' % n_ok)
        print('  Sai                    : %d' % (n_lab - n_ok))
        print('  Do chinh xac           : %.2f%% (%d/%d)' % (100.0 * n_ok / n_lab, n_ok, n_lab))
    if q is not None:
        print('  Board khop mo hinh PC  : %d/%d' % (n_same, len(files)))
    if wrong and a.show_wrong:
        print('-' * 64)
        for lab, pred, f in wrong[:a.show_wrong]:
            print('  that: %-12s doan: %-12s %s' % (lab, pred or '(rong)', f))


if __name__ == '__main__':
    try:
        import run_logger
        run_logger.start()        # ghi log vao <repo>/logs
    except ImportError:
        pass
    main()
