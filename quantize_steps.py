# -*- coding: utf-8 -*-
"""
Quantize LPRNet float32 -> int8 theo DUNG TUNG BUOC cua bai GeeksforGeeks "PyTorch Quantization"
(https://www.geeksforgeeks.org/deep-learning/pytorch-quantization/), ap dung len model LPRNet GOC cua ban.

  Buoc 1  Chuan bi du lieu (DataLoader)
  Buoc 2  Model co QuantStub / DeQuantStub          (lprnet_qwrap.QuantLPRNet boc LPRNet goc, khong sua cau truc)
  Buoc 3  Huan luyen                                 (BO QUA: ban da train xong -> chi load trong so)
  Buoc 4  Fuse layer                                 (TUY CHON --fuse_conv_relu; mac dinh KHONG gop gi)
  Buoc 5  Cau hinh qconfig  fbgemm
  Buoc 6  prepare (chen observer)
  Buoc 7  Calibration
  Buoc 8  convert -> int8
  Buoc 9  Danh gia float32 vs int8
  Buoc 10 Luu va so sanh dung luong

Windows:
  python quantize_steps.py --float_weights weights\\Best_LPRNet_model.pth ^
     --calib_dirs <train> --test_img_dirs <test> --calib_batches 20
"""
import argparse, json, os, sys
import torch
import torch.nn as nn
import torch.quantization as tq
from torch.utils.data import DataLoader

from data.load_data_elec import CHARS, LPRDataLoader
from LPRNet import build_lprnet
from lprnet_qwrap import QuantLPRNet, make_qconfig, relu_pairs

try:
    sys.stdout.reconfigure(encoding='utf-8', errors='replace')
except Exception:
    pass
import run_logger
run_logger.start()   # ghi log vao ./logs
BLANK = len(CHARS) - 1

p = argparse.ArgumentParser()
p.add_argument('--float_weights', default='./weights/Best_LPRNet_model.pth')
p.add_argument('--calib_dirs', required=True, help='anh dung calibrate (tap train)')
p.add_argument('--test_img_dirs', required=True, help='tap dung danh gia (val hoac test)')
p.add_argument('--calib_batches', type=int, default=20, help='so batch calibrate (bai bbao chi dung 1 batch demo)')
p.add_argument('--batch', type=int, default=64)
p.add_argument('--img_size', type=int, nargs=2, default=[94, 24])
p.add_argument('--lpr_max_len', type=int, default=10)
p.add_argument('--qconfig', choices=['default', 'custom'], default='default',
               help="default = tq.get_default_qconfig('fbgemm') nhu bai; custom = histogram/per-channel, reduce_range=False")
p.add_argument('--pool_mode', choices=['float', 'native'], default='float')
p.add_argument('--fuse_conv_relu', action='store_true')
p.add_argument('--out_dir', default='./quant_out')
a = p.parse_args()
os.makedirs(a.out_dir, exist_ok=True)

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
pick_engine()


def collate(b):
    return torch.stack([torch.from_numpy(x[0]) for x in b], 0), [x[1] for x in b]


def loader(dirs, shuffle):
    ds = LPRDataLoader([d.strip() for d in dirs.split(',') if d.strip()], tuple(a.img_size), a.lpr_max_len)
    return DataLoader(ds, a.batch, shuffle=shuffle, num_workers=0, collate_fn=collate)


# ---------------- Buoc 1: du lieu ----------------
print('[Buoc 1] Chuan bi du lieu')
calib_loader = loader(a.calib_dirs, shuffle=True)
test_loader = loader(a.test_img_dirs, shuffle=False)

# ---------------- Buoc 2: model co QuantStub/DeQuantStub ----------------
print('[Buoc 2] Model goc + QuantStub/DeQuantStub')
model_fp32 = build_lprnet(lpr_max_len=a.lpr_max_len, phase='test', class_num=len(CHARS), dropout_rate=0)
# ---------------- Buoc 3: (bo qua train) nap trong so da train ----------------
print('[Buoc 3] Bo qua huan luyen, load trong so:', a.float_weights)
model_fp32.load_state_dict(torch.load(a.float_weights, map_location='cpu'))
model_fp32.eval()
import copy
float_ref = copy.deepcopy(model_fp32)              # giu ban float goc de so sanh o Buoc 9
qmodel = QuantLPRNet(model_fp32, a.pool_mode).eval()   # chen QuantStub/DeQuantStub, KHONG doi cau truc LPRNet

# ---------------- Buoc 4: fuse (tuy chon) ----------------
if a.fuse_conv_relu:
    print('[Buoc 4] Fuse Conv+ReLU trong small_basic_block')
    tq.fuse_modules(qmodel, relu_pairs(qmodel), inplace=True)
else:
    print('[Buoc 4] KHONG fuse (BatchNorm dung sau small_basic_block nen khong fuse duoc Conv-BN; giu nguyen theo yeu cau)')

# ---------------- Buoc 5: qconfig ----------------
print("[Buoc 5] qconfig = %s (engine %s)" % (a.qconfig, torch.backends.quantized.engine))
qmodel.qconfig = tq.get_default_qconfig(torch.backends.quantized.engine) if a.qconfig == 'default' else make_qconfig()

# ---------------- Buoc 6: prepare ----------------
print('[Buoc 6] prepare: chen observer')
qmodel.cpu()
tq.prepare(qmodel, inplace=True)

# ---------------- Buoc 7: calibration ----------------
print('[Buoc 7] Calibration (%d batch x %d anh)' % (a.calib_batches, a.batch))
qmodel.eval()
with torch.no_grad():
    for i, (imgs, _) in enumerate(calib_loader):
        qmodel(imgs)
        if i + 1 >= a.calib_batches:
            break

# ---------------- Buoc 8: convert ----------------
print('[Buoc 8] convert -> int8')
quantized_model = tq.convert(qmodel, inplace=False).eval()


# ---------------- Buoc 9: danh gia ----------------
def evaluate(model, loader):
    model.eval()
    ok = n = 0
    with torch.no_grad():
        for imgs, labels in loader:
            for row, lab in zip(model(imgs).argmax(1).tolist(), labels):
                res, prev = [], BLANK
                for c in row:
                    if c != prev and c != BLANK:
                        res.append(c)
                    prev = c
                ok += int(res == lab); n += 1
    return 100.0 * ok / max(n, 1)


print('[Buoc 9] Danh gia tren %s' % a.test_img_dirs)
acc_f, acc_q = evaluate(float_ref, test_loader), evaluate(quantized_model, test_loader)
print('   Float32 model : %.2f %%' % acc_f)
print('   Quantized int8: %.2f %%   (chenh %.2f %%)' % (acc_q, acc_f - acc_q))

# ---------------- Buoc 10: luu + dung luong ----------------
print('[Buoc 10] Luu model va so sanh dung luong')
pf, pq = os.path.join(a.out_dir, 'float_model.pth'), os.path.join(a.out_dir, 'lprnet_int8_state.pth')
torch.save(float_ref.state_dict(), pf)
torch.save(quantized_model.state_dict(), pq)
print('   Model size (float32)  : %.1f KB' % (os.path.getsize(pf) / 1024))
print('   Model size (quantized): %.1f KB' % (os.path.getsize(pq) / 1024))

# cfg de infer_int8.py nap lai dung cau truc (observer/weight chi dung de dung lai cau truc, khong anh huong gia tri)
cfg = dict(pool_mode=a.pool_mode, observer='histogram', weight_mode='per_channel', fuse_conv_relu=bool(a.fuse_conv_relu),
           qconfig=a.qconfig, lpr_max_len=a.lpr_max_len, class_num=len(CHARS), img_size=list(a.img_size),
           val_acc_float=acc_f, val_acc_int8=acc_q)
with open(os.path.join(a.out_dir, 'lprnet_int8_cfg.json'), 'w', encoding='utf-8') as f:
    json.dump(cfg, f, indent=1)