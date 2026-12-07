# -*- coding: utf-8 -*-
"""
Tao anh bien so GIA (ve chu bang OpenCV) chi de THU NGHIEM luong chay FPGA khi chua co du lieu that.
Ten file = nhan, vi du 51F12345_0001.jpg (bien 1 dong) hoac 59X312345_0002.jpg (bien 2 dong, anh vuong).

KHONG dung anh nay de danh gia do chinh xac cua model - hay dung tap test that cua ban.

  python make_synthetic_plates.py --out ../test_images/synthetic --n 200
"""
import argparse
import os
import random
import sys

import cv2
import numpy as np

LETTERS = 'ABCDEFGHKLMNPSTUVXYZ'


def plate_text(two_lines):
    p = '%02d%s' % (random.randint(11, 99), random.choice(LETTERS))
    if two_lines:
        p += str(random.randint(1, 9))
    return p + ''.join(str(random.randint(0, 9)) for _ in range(5 if random.random() < 0.8 else 4))


def render(text, two_lines):
    font = cv2.FONT_HERSHEY_SIMPLEX
    bg = random.randint(190, 250)
    fg = random.randint(0, 60)
    if not two_lines:
        img = np.full((110, 470, 3), bg, np.uint8)
        cv2.putText(img, text, (18, 85), font, 2.6, (fg,) * 3, 7, cv2.LINE_AA)
    else:
        img = np.full((200, 280, 3), bg, np.uint8)
        top, bot = text[:4], text[4:]
        cv2.putText(img, top, (40, 85), font, 2.4, (fg,) * 3, 7, cv2.LINE_AA)
        cv2.putText(img, bot, (25, 180), font, 2.4, (fg,) * 3, 7, cv2.LINE_AA)
    cv2.rectangle(img, (3, 3), (img.shape[1] - 4, img.shape[0] - 4), (fg,) * 3, 3)
    noise = np.random.normal(0, random.uniform(2, 12), img.shape)
    img = np.clip(img.astype(np.float32) + noise, 0, 255).astype(np.uint8)
    if random.random() < 0.5:
        img = cv2.GaussianBlur(img, (5, 5), random.uniform(0.5, 1.5))
    return img


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument('--out', default='../test_images/synthetic')
    ap.add_argument('--n', type=int, default=200)
    ap.add_argument('--seed', type=int, default=1)
    a = ap.parse_args()
    random.seed(a.seed)
    np.random.seed(a.seed)
    os.makedirs(a.out, exist_ok=True)
    for i in range(a.n):
        two = random.random() < 0.3
        t = plate_text(two)
        cv2.imwrite(os.path.join(a.out, '%s_%04d.jpg' % (t, i)), render(t, two))
    print('Da tao %d anh trong %s' % (a.n, a.out))


if __name__ == '__main__':
    sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), '../..'))
    import run_logger
    run_logger.start()   # ghi log vao <repo>/logs
    main()
