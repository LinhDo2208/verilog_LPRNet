# -*- coding: utf-8 -*-
"""
lprnet_uart.py - Gui anh bien so DA CAT tu may tinh qua UART toi board ZCU104 (chay
sw/baremetal_uart/main_uart.c) va nhan ket qua. Ho tro 1 anh hoac ca thu muc + tinh do chinh xac.

Cai dat tren PC:  pip install pyserial opencv-python numpy

  python lprnet_uart.py --port COM5 --image 30A12345.jpg
  python lprnet_uart.py --port COM5 --image_dir D:\\data\\test --limit 200
  python lprnet_uart.py --port COM5 --image_dir D:\\data\\test --compare   # so voi mo hinh so nguyen tren PC
  (Linux: --port /dev/ttyUSB1)

Do dac (board gui ve qua UART sau moi anh, xem sw/baremetal_uart/main_uart.c):
  thoi gian suy luan tung anh tren board (ghi anh vao PL, tinh, doc ket qua - KHONG tinh truyen UART
  va tinh do chinh xac), so chu ky PL, nhiet do PS/PL, VCCINT/VCCAUX/VCCBRAM.
  -> in ra man hinh, ghi file CSV tung anh (--csv, mac dinh <repo>/logs/uart_metrics_<thoi gian>.csv)
     va bang tong ket (trung binh / min / max, anh/giay) + tai nguyen FPGA tu bao cao Vivado.

Nhan lay tu ten file (phan truoc '_' hoac '-'), giong evaluate_LPRNet_elec.py.
Toc do: 115200 baud -> ~0,6 s/anh de truyen 6768 byte; thoi gian tinh tren PL chi ~16 ms.
"""
import argparse
import csv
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

    def _readline(self, t0, limit):
        line = self.ser.readline().decode('utf-8', errors='replace').strip()   # 'Đ' gui bang UTF-8
        if not line and time.time() - t0 > limit:
            raise TimeoutError('Board khong tra loi (kiem tra cong COM, baud, chuong trinh main_uart.c)')
        return line

    def run(self, img_bgr):
        """Tra ve (chuoi, so chu ky PL, dict so lieu do dac - rong neu firmware cu khong gui STAT)."""
        data = img_bgr.astype(np.uint8).tobytes()               # h*94+w, moi pixel B,G,R
        assert len(data) == 24 * 94 * 3
        self.ser.write(b'LPRI' + data + bytes([sum(data) & 0xFF]))
        self.ser.flush()
        t0 = time.time()
        limit = self.ser.timeout + 5
        text = cyc = None
        while text is None:
            line = self._readline(t0, limit)
            if line.startswith('RES'):                          # "RES <len> <bien so> <cycles>"
                p = line.split()
                n = int(p[1])
                text = p[2] if n > 0 else ''                    # len = 0 -> khong co truong bien so
                cyc = int(p[-1])
            elif line.startswith('ERR'):
                raise RuntimeError('Board bao loi: ' + line)
            # cac dong khac (vd "LPRNET READY", "INFO ...") bo qua
        stat = {}
        t1 = time.time()
        while time.time() - t1 < 2.0:                           # dong STAT theo ngay sau RES
            line = self.ser.readline().decode('utf-8', errors='replace').strip()
            if line.startswith('STAT'):
                for kv in line.split()[1:]:
                    k, _, v = kv.partition('=')
                    try:
                        stat[k] = int(v)
                    except ValueError:
                        pass
                break
            if line.startswith('RES') or line.startswith('ERR'):
                break
        return text, cyc, stat


CSV_COLS = ['idx', 'file', 'label', 'pred', 'correct', 'pl_cycles', 'pl_ms', 't_write_us', 't_compute_us',
            't_read_us', 't_infer_us', 'temp_ps_C', 'temp_pl_C', 'vccint_V', 'vccaux_V', 'vccbram_V']


def stat_row(stat, cyc):
    def temp(k):
        v = stat.get(k)
        return '' if v is None or v <= -999999 else '%.2f' % (v / 1000.0)

    def volt(k):
        v = stat.get(k)
        return '' if v is None else '%.3f' % (v / 1000.0)
    return dict(pl_cycles=cyc, pl_ms='%.3f' % (cyc / 1e5),
                t_write_us=stat.get('t_write_us', ''), t_compute_us=stat.get('t_compute_us', ''),
                t_read_us=stat.get('t_read_us', ''), t_infer_us=stat.get('t_infer_us', ''),
                temp_ps_C=temp('temp_ps_mC'), temp_pl_C=temp('temp_pl_mC'),
                vccint_V=volt('vccint_mV'), vccaux_V=volt('vccaux_mV'), vccbram_V=volt('vccbram_mV'))


def stats_line(name, vals, unit, scale=1.0, fmt='%.3f'):
    vals = [v * scale for v in vals if v is not None and v != '']
    if not vals:
        return '  %-26s: (khong co so lieu)' % name
    return ('  %-26s: TB ' + fmt + ' | min ' + fmt + ' | max ' + fmt + ' %s') % (
        name, sum(vals) / len(vals), min(vals), max(vals), unit)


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
    ap.add_argument('--q', default=os.path.join(HERE, '../../mem/lprnet_q.pkl'),
                    help='file tham so luong tu hoa cho --compare (mac dinh fpga/mem/lprnet_q.pkl)')
    ap.add_argument('--show_wrong', type=int, default=30)
    ap.add_argument('--csv', default='', help='file CSV so lieu tung anh (mac dinh <repo>/logs/uart_metrics_<time>.csv)')
    ap.add_argument('--util_dir', default=os.path.join(HERE, '../../vivado/output'),
                    help='thu muc chua utilization.rpt / power.rpt do vivado/build.tcl tao')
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
        try:
            import lprnet_fpga as L
        except ImportError as e:
            sys.exit('--compare: khong import duoc fpga/python/lprnet_fpga.py (%s). '
                     'Chay script tu ban repo day du (fpga/sw/uart nam canh fpga/python).' % e)
        if not os.path.isfile(a.q):
            sys.exit('--compare: khong thay %s. Chep lprnet_q.pkl (cung lan export voi bitstream) '
                     'vao do, hoac chi duong dan bang --q <file>.' % os.path.abspath(a.q))
        q = L.load_q(a.q)
        print('So sanh voi mo hinh so nguyen tren PC: %s' % os.path.abspath(a.q))

    csv_path = a.csv or os.path.join(os.environ.get('LPRNET_LOG_DIR') or os.path.join(HERE, '../../../logs'),
                                     'uart_metrics_%s.csv' % time.strftime('%Y%m%d_%H%M%S'))
    os.makedirs(os.path.dirname(os.path.abspath(csv_path)), exist_ok=True)
    fcsv = open(csv_path, 'w', newline='', encoding='utf-8-sig')
    writer = csv.DictWriter(fcsv, fieldnames=CSV_COLS)
    writer.writeheader()

    board = Board(a.port, a.baud, a.timeout)
    print('Cong %s, %d baud, %d anh' % (a.port, a.baud, len(files)))
    n_lab = n_ok = n_same = 0
    wrong, rows = [], []
    t_start = time.time()
    for k, f in enumerate(files):
        img = prepare(f)
        pred, cyc, stat = board.run(img)
        lab = label_of(f)
        r = stat_row(stat, cyc)
        line = '[%d/%d] %s -> %s  | PL %s ms' % (k + 1, len(files), os.path.basename(f), pred or '(rong)', r['pl_ms'])
        if stat:
            line += ', infer %s us (ghi %s + tinh %s + doc %s), T_PL %s C' % (
                r['t_infer_us'], r['t_write_us'], r['t_compute_us'], r['t_read_us'], r['temp_pl_C'] or '?')
        if q is not None:
            exp = ''.join(CHARS[c] for c in L.run_int(q, img)['text_idx'])
            n_same += exp == pred
            line += '  | PC int8: %s%s' % (exp, '' if exp == pred else '  <-- KHAC')
        correct = ''
        if lab and all(c in CHARS[:-1] for c in lab):
            n_lab += 1
            ok = pred == lab
            n_ok += ok
            correct = int(ok)
            line += '  | nhan %s %s' % (lab, 'DUNG' if ok else 'SAI')
            if not ok:
                wrong.append((lab, pred, f))
        print(line)
        r.update(idx=k, file=os.path.basename(f), label=lab, pred=pred, correct=correct)
        writer.writerow(r)
        fcsv.flush()
        rows.append(r)
    fcsv.close()

    dt = time.time() - t_start

    def col(name):
        return [float(r[name]) for r in rows if r[name] != '']

    print('=' * 72)
    print('KET QUA TREN BOARD (UART)')
    print('  Tong so anh            : %d (tong thoi gian ca truyen UART %.1f s, %.2f s/anh)' % (len(files), dt, dt / len(files)))
    if n_lab:
        print('  Anh co nhan hop le     : %d' % n_lab)
        print('  Dung                   : %d' % n_ok)
        print('  Sai                    : %d' % (n_lab - n_ok))
        print('  Do chinh xac           : %.2f%% (%d/%d)' % (100.0 * n_ok / n_lab, n_ok, n_lab))
    if q is not None:
        print('  Board khop mo hinh PC  : %d/%d' % (n_same, len(files)))
    print('-' * 72)
    print('THOI GIAN SUY LUAN TUNG ANH TREN BOARD (khong tinh truyen UART / tinh do chinh xac)')
    print(stats_line('PL tinh (bo dem PL)', col('pl_ms'), 'ms'))
    print(stats_line('Ghi anh vao PL (AXI)', col('t_write_us'), 'ms', 1e-3))
    print(stats_line('Tinh (start -> done)', col('t_compute_us'), 'ms', 1e-3))
    print(stats_line('Doc ket qua (AXI)', col('t_read_us'), 'ms', 1e-3))
    print(stats_line('TONG suy luan / anh', col('t_infer_us'), 'ms', 1e-3))
    ti = col('t_infer_us')
    if ti:
        print('  Thong luong               : %.1f anh/giay (theo thoi gian suy luan trung binh)' % (1e6 * len(ti) / sum(ti)))
    print('CAM BIEN CHIP (SYSMON, doc sau moi anh)')
    print(stats_line('Nhiet do PS', col('temp_ps_C'), 'C', fmt='%.2f'))
    print(stats_line('Nhiet do PL', col('temp_pl_C'), 'C', fmt='%.2f'))
    print(stats_line('VCCINT (PL)', col('vccint_V'), 'V'))
    print(stats_line('VCCAUX (PL)', col('vccaux_V'), 'V'))
    print(stats_line('VCCBRAM (PL)', col('vccbram_V'), 'V'))
    print('-' * 72)
    try:
        import report_resources
        print(report_resources.summary(os.path.join(a.util_dir, 'utilization.rpt'),
                                       os.path.join(a.util_dir, 'utilization_hier.rpt'),
                                       os.path.join(a.util_dir, 'power.rpt')))
    except Exception as e:  # noqa: BLE001
        print('  (khong doc duoc bao cao tai nguyen: %s)' % e)
    print('-' * 72)
    print('File CSV so lieu tung anh: %s' % os.path.normpath(csv_path))
    if wrong and a.show_wrong:
        print('Cac anh sai:')
        for lab, pred, f in wrong[:a.show_wrong]:
            print('  that: %-12s doan: %-12s %s' % (lab, pred or '(rong)', f))


if __name__ == '__main__':
    try:
        import run_logger
        run_logger.start()        # ghi log vao <repo>/logs
    except ImportError:
        pass
    main()
