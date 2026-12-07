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
    sudo python3 lprnet_zcu104.py --image_dir ./test --power      # them do cong suat (cam bien nguon cua board)

Do dac moi anh (khong tinh thoi gian doc file/tien xu ly anh va tinh do chinh xac):
  t_write (ghi anh vao PL), t_compute (start -> done), t_read (doc ket qua), t_infer = tong, so chu ky PL,
  nhiet do chip (hwmon/AMS cua Linux). Ghi CSV tung anh vao ./logs/pynq_metrics_<thoi gian>.csv.
--power: do cong suat cac duong nguon (pynq.get_rails) luc nghi va luc chay lien tuc -> nang luong/anh.
Tai nguyen FPGA: chep them utilization.rpt / utilization_hier.rpt / power.rpt (vivado/output) va
report_resources.py vao cung thu muc de in kem.
"""
import argparse
import csv
import glob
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
        try:                                          # ghi ca khoi qua mang numpy anh xa bo nho (nhanh)
            self.mmio.array[REG_IMG // 4:REG_IMG // 4 + words.size] = words
        except Exception:                             # du phong: 2256 lan ghi rieng le
            for i, v in enumerate(words):
                self.mmio.write(REG_IMG + 4 * i, int(v))
        t1 = time.perf_counter()
        self.mmio.write(REG_CTRL, 1)
        while not (self.mmio.read(REG_STATUS) & 2):
            pass
        t2 = time.perf_counter()
        n = self.mmio.read(REG_LEN)
        text = ''.join(CHARS[self.mmio.read(REG_DEC + 4 * i)] for i in range(n))
        cycles = self.mmio.read(REG_CYCLES)
        t3 = time.perf_counter()
        res = dict(text=text, cycles=cycles, t_write=t1 - t0, t_compute=t2 - t1, t_read=t3 - t2, t_infer=t3 - t0)
        if want_logits:
            res['idx'] = [self.mmio.read(REG_IDX + 4 * t) for t in range(18)]
            lg = np.zeros((38, 18), np.int32)
            for t in range(18):
                for c in range(38):
                    lg[c, t] = np.int32(np.uint32(self.mmio.read(REG_LOGIT + 4 * (t * 64 + c))))
            res['logits'] = lg
        return res


def read_temps():
    """Nhiet do tu Linux hwmon (gom cam bien AMS/SYSMON cua Zynq UltraScale+ neu driver co)."""
    out = {}
    for d in glob.glob('/sys/class/hwmon/hwmon*'):
        try:
            name = open(os.path.join(d, 'name')).read().strip()
        except OSError:
            continue
        for f in sorted(glob.glob(os.path.join(d, 'temp*_input'))):
            try:
                lab_f = f.replace('_input', '_label')
                lab = open(lab_f).read().strip() if os.path.exists(lab_f) else os.path.basename(f)[:-6]
                out['%s/%s' % (name, lab)] = int(open(f).read().strip()) / 1000.0
            except (OSError, ValueError):
                pass
    return out


def measure_power(acc, img, seconds=3.0):
    """Cong suat trung binh moi duong nguon: luc nghi va luc chay inference lien tuc."""
    try:
        import pynq
        rails = pynq.get_rails()
    except Exception as e:  # noqa: BLE001
        print('Khong doc duoc cam bien nguon (pynq.get_rails): %s' % e)
        return
    if not rails:
        print('pynq.get_rails() khong tra ve duong nguon nao tren board nay.')
        return
    names = [k for k, v in rails.items() if getattr(v, 'power', None) is not None]

    def sample(dur, work):
        acc_p = {k: [] for k in names}
        n_inf = 0
        t_end = time.time() + dur
        while time.time() < t_end:
            if work:
                acc.run(img)
                n_inf += 1
            else:
                time.sleep(0.02)
            for k in names:
                try:
                    acc_p[k].append(rails[k].power.value)
                except Exception:  # noqa: BLE001
                    pass
        return {k: (sum(v) / len(v) if v else float('nan')) for k, v in acc_p.items()}, n_inf

    print('Do cong suat: %.0f s nghi, %.0f s chay lien tuc ...' % (seconds, seconds))
    idle, _ = sample(seconds, False)
    busy, n_inf = sample(seconds, True)
    print('  %-14s %10s %10s %10s' % ('Duong nguon', 'Nghi (W)', 'Chay (W)', 'Tang (W)'))
    for k in names:
        print('  %-14s %10.3f %10.3f %10.3f' % (k, idle[k], busy[k], busy[k] - idle[k]))
    rate = n_inf / seconds
    print('  So anh khi do: %d (%.1f anh/giay, ca chi phi Python)' % (n_inf, rate))
    for k in ('VCCINT', 'INT', 'PSINT_FP', '12V', 'VIN'):
        if k in busy and rate > 0:
            print('  Nang luong tang them tren %s: %.2f mJ/anh' % (k, 1000.0 * (busy[k] - idle[k]) / rate))


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument('--bit', default=os.path.join(os.path.dirname(os.path.abspath(__file__)), 'lprnet.bit'))
    ap.add_argument('--image', default='')
    ap.add_argument('--image_dir', default='')
    ap.add_argument('--logits', action='store_true', help='doc ca ma tran logits 38x18')
    ap.add_argument('--power', action='store_true', help='do cong suat bang cam bien nguon cua board')
    ap.add_argument('--csv', default='', help='file CSV so lieu tung anh (mac dinh ./logs/pynq_metrics_<time>.csv)')
    ap.add_argument('--base', type=lambda s: int(s, 0), default=None)
    a = ap.parse_args()

    files = [a.image] if a.image else []
    if a.image_dir:
        files += sorted(os.path.join(a.image_dir, f) for f in os.listdir(a.image_dir)
                        if f.lower().endswith(('.jpg', '.jpeg', '.png', '.bmp')))
    if not files:
        sys.exit('Dung --image hoac --image_dir')

    here = os.path.dirname(os.path.abspath(__file__))
    csv_path = a.csv or os.path.join(here, 'logs', 'pynq_metrics_%s.csv' % time.strftime('%Y%m%d_%H%M%S'))
    os.makedirs(os.path.dirname(os.path.abspath(csv_path)), exist_ok=True)
    fcsv = open(csv_path, 'w', newline='', encoding='utf-8-sig')
    temps0 = read_temps()
    cols = ['idx', 'file', 'label', 'pred', 'correct', 'pl_cycles', 'pl_ms', 't_write_us', 't_compute_us',
            't_read_us', 't_infer_us'] + ['T_' + k for k in temps0]
    w = csv.DictWriter(fcsv, fieldnames=cols)
    w.writeheader()

    acc = LPRNetFPGA(a.bit, a.base)
    ok = n_lab = 0
    times = {k: [] for k in ('pl', 'write', 'compute', 'read', 'infer')}
    tmax = {}
    first_img = None
    for k, f in enumerate(files):
        img = prepare(f)                              # doc file + tien xu ly: KHONG tinh vao thoi gian
        if first_img is None:
            first_img = img
        r = acc.run(img, a.logits)
        temps = read_temps()
        lab = os.path.splitext(os.path.basename(f))[0].split('-')[0].split('_')[0]
        line = '%s -> %s | PL %.2f ms, infer %.2f ms (ghi %.2f + tinh %.2f + doc %.2f)' % (
            os.path.basename(f), r['text'] or '(rong)', r['cycles'] / 1e5, 1e3 * r['t_infer'],
            1e3 * r['t_write'], 1e3 * r['t_compute'], 1e3 * r['t_read'])
        correct = ''
        if lab and all(c in CHARS[:-1] for c in lab):
            n_lab += 1
            ok += r['text'] == lab
            correct = int(r['text'] == lab)
            line += '   %s' % ('DUNG' if r['text'] == lab else 'SAI (nhan %s)' % lab)
        print(line)
        if a.logits:
            print('   argmax:', r['idx'])
            print(r['logits'])
        times['pl'].append(r['cycles'] / 1e5)
        for key in ('write', 'compute', 'read', 'infer'):
            times[key].append(1e3 * r['t_' + key])
        for tk, tv in temps.items():
            tmax[tk] = max(tmax.get(tk, -1e9), tv)
        row = dict(idx=k, file=os.path.basename(f), label=lab, pred=r['text'], correct=correct,
                   pl_cycles=r['cycles'], pl_ms='%.3f' % (r['cycles'] / 1e5),
                   t_write_us='%.1f' % (1e6 * r['t_write']), t_compute_us='%.1f' % (1e6 * r['t_compute']),
                   t_read_us='%.1f' % (1e6 * r['t_read']), t_infer_us='%.1f' % (1e6 * r['t_infer']))
        row.update({'T_' + tk: '%.2f' % tv for tk, tv in temps.items() if 'T_' + tk in cols})
        w.writerow(row)
    fcsv.close()

    print('=' * 72)
    print('So anh: %d' % len(files))
    if n_lab:
        print('Do chinh xac: %.2f%% (%d/%d)' % (100.0 * ok / n_lab, ok, n_lab))
    print('THOI GIAN SUY LUAN / ANH (ms; khong tinh doc file, tien xu ly, tinh do chinh xac)')
    for key, name in (('pl', 'PL tinh (bo dem PL)'), ('write', 'Ghi anh vao PL'), ('compute', 'Tinh (start->done)'),
                      ('read', 'Doc ket qua'), ('infer', 'TONG suy luan')):
        v = times[key]
        print('  %-22s TB %.3f | min %.3f | max %.3f' % (name, sum(v) / len(v), min(v), max(v)))
    print('  Thong luong: %.1f anh/giay' % (1000.0 * len(times['infer']) / sum(times['infer'])))
    if tmax:
        print('Nhiet do lon nhat trong luc chay: ' + ', '.join('%s=%.1f C' % kv for kv in tmax.items()))
    if a.power:
        measure_power(acc, first_img)
    try:
        import report_resources
        print(report_resources.summary(os.path.join(here, 'utilization.rpt'), os.path.join(here, 'utilization_hier.rpt'),
                                       os.path.join(here, 'power.rpt')))
    except ImportError:
        print('(chep report_resources.py + utilization.rpt vao cung thu muc de in tai nguyen FPGA)')
    print('File CSV so lieu tung anh: %s' % csv_path)


if __name__ == '__main__':
    sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
    import run_logger              # run_logger.py chep cung thu muc voi script nay
    run_logger.start()             # log ghi vao ./logs canh script
    main()
