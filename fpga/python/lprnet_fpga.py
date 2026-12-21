# -*- coding: utf-8 -*-
"""
lprnet_fpga.py - Mo hinh so nguyen (bit-exact) cua bo tang toc LPRNet tren FPGA.

File nay la "dac ta" cho phan cung Verilog trong thu muc fpga/rtl:
  * OPS                : bang lenh (layer) ma bo dieu khien lprnet_core.v chay tuan tu
                         (phai giong HET voi lprnet_op_rom.v).
  * quantize_model()   : gop BatchNorm vao Conv, luong tu hoa trong so int8 (theo kenh ra),
                         activation uint8 (theo lop), tinh he so requant (M, S) va tham so phan head.
  * run_int()          : chay suy luan SO NGUYEN dung y nhu phan cung -> logits, argmax, chuoi giai ma.
  * write_mem_files()  : xuat cac file .mem cho $readmemh trong Verilog.

Quy uoc so hoc (giong RTL):
  - Anh vao: pixel BGR uint8 p, phan cung dung q = p - 128 (int8).  Gia tri that x = (q + 0.5) / 128
    (dung bang (p - 127.5) * 0.0078125 luc train). Phan +0.5 duoc gop vao bias cua conv dau tien.
  - Conv:   acc(int32) = sum(w_int8 * a) + bias_int32
            out = clamp((acc * M + 2^(S-1)) >>> S, 0, 255)    (ReLU nam trong clamp)
  - MaxPool3d(1,3,3) stride (sd,sh,sw): lay kenh cach sd, max 3x3.
  - Global context: A = tong cua so avgpool (so nguyen), SS = sum(A^2) cho tung nhanh,
            R = min(Kfix // SS, 2^31-1), P[c,w] = sum_h sum_k Wh[c,k] * A[k,h,w]
            logit[c,w] = sat32( HB[c] + sum_g ((P_g * R_g) >>> SH_g) )
  - Argmax theo lop (0..37) tai moi cot w (18 cot), giai ma CTC greedy (blank = 37).
"""
import math
import os

import numpy as np

NUM_CLASSES = 38
BLANK = NUM_CLASSES - 1
T_STEPS = 18
GC_WORDS = 62                     # so tu (8 kenh) moi vi tri (h,w) trong bo nho global-context
GC_GROUPS = [  # (goff, so tu, so kenh that, dien tich cua so avgpool)
    (0, 8, 64, 25),
    (8, 16, 128, 25),
    (24, 32, 256, 40),
    (56, 6, 38, 1),
]

CONV, MAXPOOL, GCPOOL, HEAD, END = 0, 1, 2, 3, 4
BUF_A, BUF_B = 0, 1


def _conv(src, dst, hin, win, cinw, coutg, kh, kw, ph, pw, layer, signed=0):
    return dict(type=CONV, src=src, dst=dst, hin=hin, win=win, cinw=cinw, hout=hin + 2 * ph - kh + 1,
                wout=win + 2 * pw - kw + 1, outw=coutg, kh=kh, kw=kw, ph=ph, pw=pw, sh=1, sw=1, sd=1,
                signed=signed, layer=layer)


def _maxpool(src, dst, hin, win, cinw, sh, sw, sd):
    return dict(type=MAXPOOL, src=src, dst=dst, hin=hin, win=win, cinw=cinw, hout=(hin - 3) // sh + 1,
                wout=(win - 3) // sw + 1, outw=8, kh=3, kw=3, ph=0, pw=0, sh=sh, sw=sw, sd=sd, signed=0)


def _gc(src, hin, win, cw, kh, kw, sh, sw, grp):
    return dict(type=GCPOOL, src=src, dst=0, hin=hin, win=win, cinw=cw, hout=4, wout=18, outw=GC_WORDS,
                kh=kh, kw=kw, ph=0, pw=0, sh=sh, sw=sw, sd=1, signed=0, grp=grp, goff=GC_GROUPS[grp][0])


# 'layer' = ten conv trong state_dict cua LPRNet goc, 'bn' = BatchNorm duoc gop vao (neu co)
OPS = [
    _conv(BUF_A, BUF_B, 24, 94, 1, 4, 3, 3, 0, 0, ('backbone.0', 'backbone.1'), signed=1),   # 0 conv 3->64
    _gc(BUF_B, 22, 92, 8, 5, 5, 5, 5, 0),                                                    # 1 f0 avgpool 5x5
    _maxpool(BUF_B, BUF_A, 22, 92, 8, 1, 1, 1),                                              # 2 maxpool -> 64x20x90
    _conv(BUF_A, BUF_B, 20, 90, 8, 2, 1, 1, 0, 0, ('backbone.4.block.0', None)),             # 3 sbb1
    _conv(BUF_B, BUF_A, 20, 90, 4, 2, 3, 1, 1, 0, ('backbone.4.block.2', None)),             # 4
    _conv(BUF_A, BUF_B, 20, 90, 4, 2, 1, 3, 0, 1, ('backbone.4.block.4', None)),             # 5
    _conv(BUF_B, BUF_A, 20, 90, 4, 8, 1, 1, 0, 0, ('backbone.4.block.6', 'backbone.5')),     # 6 -> f1 128x20x90
    _gc(BUF_A, 20, 90, 16, 5, 5, 5, 5, 1),                                                   # 7 f1 avgpool 5x5
    _maxpool(BUF_A, BUF_B, 20, 90, 16, 1, 2, 2),                                             # 8 -> 64x18x44
    _conv(BUF_B, BUF_A, 18, 44, 8, 4, 1, 1, 0, 0, ('backbone.8.block.0', None)),             # 9 sbb2
    _conv(BUF_A, BUF_B, 18, 44, 8, 4, 3, 1, 1, 0, ('backbone.8.block.2', None)),             # 10
    _conv(BUF_B, BUF_A, 18, 44, 8, 4, 1, 3, 0, 1, ('backbone.8.block.4', None)),             # 11
    _conv(BUF_A, BUF_B, 18, 44, 8, 16, 1, 1, 0, 0, ('backbone.8.block.6', 'backbone.9')),    # 12 -> 256x18x44
    _conv(BUF_B, BUF_A, 18, 44, 32, 4, 1, 1, 0, 0, ('backbone.11.block.0', None)),           # 13 sbb3
    _conv(BUF_A, BUF_B, 18, 44, 8, 4, 3, 1, 1, 0, ('backbone.11.block.2', None)),            # 14
    _conv(BUF_B, BUF_A, 18, 44, 8, 4, 1, 3, 0, 1, ('backbone.11.block.4', None)),            # 15
    _conv(BUF_A, BUF_B, 18, 44, 8, 16, 1, 1, 0, 0, ('backbone.11.block.6', 'backbone.12')),  # 16 -> f2 256x18x44
    _gc(BUF_B, 18, 44, 32, 4, 10, 4, 2, 2),                                                  # 17 f2 avgpool (4,10)/(4,2)
    _maxpool(BUF_B, BUF_A, 18, 44, 32, 1, 2, 4),                                             # 18 -> 64x16x21
    _conv(BUF_A, BUF_B, 16, 21, 8, 16, 1, 4, 0, 0, ('backbone.16', 'backbone.17')),          # 19 -> 256x16x18
    _conv(BUF_B, BUF_A, 16, 18, 32, 3, 13, 1, 0, 0, ('backbone.20', 'backbone.21')),         # 20 -> f3 38(48)x4x18
    _gc(BUF_A, 4, 18, 6, 1, 1, 1, 1, 3),                                                     # 21 f3 (khong pool)
    dict(type=HEAD),                                                                          # 22 head
    dict(type=END),
]

# Gan dia chi trong so / tham so cho cac lop conv (phai giong lprnet_op_rom.v)
_wb, _pb = 0, 0
for _op in OPS:
    if _op['type'] == CONV:
        _op['wbase'], _op['pbase'] = _wb, _pb
        _wb += _op['outw'] * _op['kh'] * _op['kw'] * _op['cinw']
        _pb += _op['outw']
WMEM_WORDS, PMEM_WORDS = _wb, _pb
HW_WORDS = 3 * GC_WORDS


# =============================================================================================
# Luong tu hoa
# =============================================================================================
def fold_bn(sd, conv, bn):
    w = sd[conv + '.weight'].double().numpy()
    b = sd[conv + '.bias'].double().numpy()
    if bn is not None:
        g = sd[bn + '.weight'].double().numpy()
        beta = sd[bn + '.bias'].double().numpy()
        mu = sd[bn + '.running_mean'].double().numpy()
        var = sd[bn + '.running_var'].double().numpy()
        k = g / np.sqrt(var + 1e-5)
        w = w * k[:, None, None, None]
        b = (b - mu) * k + beta
    return w, b


def float_backbone(convs, img):
    """Mo hinh float (BN da gop) - tra ve dau ra cac conv (sau ReLU) va 4 feature giu lai. img: 3xHxW float."""
    import torch
    import torch.nn.functional as F
    x = torch.from_numpy(img[None]).double()
    outs = []

    def cv(x, i):
        w, b, pad = convs[i]
        y = F.relu(F.conv2d(x, torch.from_numpy(w), torch.from_numpy(b), padding=pad))
        outs.append(y[0].numpy())
        return y

    x = cv(x, 0); f0 = x
    x = F.max_pool3d(x, (1, 3, 3), (1, 1, 1))
    for i in (1, 2, 3, 4):
        x = cv(x, i)
    f1 = x
    x = F.max_pool3d(x, (1, 3, 3), (2, 1, 2))
    for i in range(5, 13):
        x = cv(x, i)
    f2 = x
    x = F.max_pool3d(x, (1, 3, 3), (4, 1, 2))
    x = cv(x, 13); x = cv(x, 14); f3 = x
    return outs, (f0, f1, f2, f3)


def float_logits(convs, head_w, head_b, img):
    import torch
    import torch.nn.functional as F
    _, (f0, f1, f2, f3) = float_backbone(convs, img)
    gc = []
    for i, f in enumerate((f0, f1, f2, f3)):
        if i in (0, 1):
            f = F.avg_pool2d(f, 5, 5)
        if i == 2:
            f = F.avg_pool2d(f, (4, 10), (4, 2))
        f = f / torch.mean(f * f)
        gc.append(f)
    x = torch.cat(gc, 1)[0].numpy()                         # 486x4x18
    y = np.einsum('ck,khw->chw', head_w, x) + head_b[:, None, None]
    return y.mean(1)                                        # 38x18


def _quant_mult(m):
    """m ~= M / 2^S, 2^14 <= M < 2^15, 1 <= S <= 47"""
    if m <= 0:
        return 0, 1
    e = math.floor(math.log2(m))
    S = 14 - e
    M = int(round(m * (1 << S))) if S >= 0 else int(round(m / (1 << -S)))
    if M >= (1 << 15):
        M //= 2; S -= 1
    if S > 47:
        M = int(round(m * (1 << 47))); S = 47
    if S < 1:
        raise ValueError('he so requant qua lon: %g' % m)
    return M, S


def load_float(pth):
    import torch
    sd = torch.load(pth, map_location='cpu')
    if 'state_dict' in sd:
        sd = sd['state_dict']
    sd = {k.replace('module.', ''): v for k, v in sd.items()}
    convs = []
    for op in OPS:
        if op['type'] == CONV:
            w, b = fold_bn(sd, *op['layer'])
            convs.append((w, b, (op['ph'], op['pw'])))
    head_w = sd['container.0.weight'].double().numpy()[:, :, 0, 0]
    head_b = sd['container.0.bias'].double().numpy()
    return convs, head_w, head_b


def quantize_model(convs, head_w, head_b, calib_imgs, pct=99.99, log=print):
    """calib_imgs: list anh uint8 BGR 24x94x3 (da merge 2 dong + resize)."""
    nconv = len(convs)
    stats = [[] for _ in range(nconv)]
    for im in calib_imgs:
        outs, _ = float_backbone(convs, preprocess_float(im))
        for i, o in enumerate(outs):
            v = o.ravel()
            stats[i].append(np.percentile(v, pct) if pct < 100 else v.max())
    act_max = [max(float(np.mean(s)), 1e-6) for s in stats]
    act_scale = [m / 255.0 for m in act_max]

    q = dict(conv=[], act_scale=act_scale)
    s_in = 1.0 / 128.0
    for i, (w, b, pad) in enumerate(convs):
        cout = w.shape[0]
        wmax = np.abs(w).reshape(cout, -1).max(1)
        # kenh "chet" (trong so ~0, vd 1e-79 sau khi gop BN) -> dat san de bias khong bi tran int32
        sw = np.maximum(wmax, 1e-4 * wmax.max()) / 127.0
        wq = np.clip(np.round(w / sw[:, None, None, None]), -127, 127).astype(np.int64)
        beff = b.copy()
        if i == 0:   # anh vao: x = (q + 0.5)/128 -> them 0.5/128 * sum(w) vao bias
            beff = beff + w.reshape(cout, -1).sum(1) * (0.5 / 128.0)
        bq = np.round(beff / (s_in * sw)).astype(np.int64)
        ms = [_quant_mult(s_in * sw[o] / act_scale[i]) for o in range(cout)]
        q['conv'].append(dict(w=wq, b=bq, M=np.array([m for m, _ in ms], np.int64),
                              S=np.array([s for _, s in ms], np.int64)))
        s_in = act_scale[i]

    # ---- head ----
    gscale = [act_scale[0], act_scale[4], act_scale[12], act_scale[14]]
    kidx = [(0, 64), (64, 192), (192, 448), (448, 486)]
    hq = dict(wq=np.zeros((48, 496), np.int64), C=[], F=[], SH=[], Kfix=[])
    sw_g = []
    for g, (k0, k1) in enumerate(kidx):
        wg = head_w[:, k0:k1]
        s = np.abs(wg).max() / 127.0
        sw_g.append(s)
        goff = GC_GROUPS[g][0] * 8
        hq['wq'][:38, goff:goff + (k1 - k0)] = np.clip(np.round(wg / s), -127, 127)
        _, _, nch, area = GC_GROUPS[g]
        hq['C'].append(s * area * nch * 72 / (4.0 * gscale[g]))
    q['head'] = hq
    # thong ke SS de chon do chinh xac phep chia
    ss_list = [[] for _ in range(4)]
    for im in calib_imgs:
        r = run_int(q, im, need_head=False)
        for g in range(4):
            ss_list[g].append(max(r['SS'][g], 1))
    logit_max = max(np.abs(float_logits(convs, head_w, head_b, preprocess_float(im))).max() for im in calib_imgs[:50])
    L = int(min(20, math.floor(math.log2((1 << 29) / max(logit_max, 1e-3)))))
    hq['L'] = L
    for g in range(4):
        ss_med = float(np.median(ss_list[g]))
        F = int(round(24 + math.log2(ss_med / hq['C'][g])))
        F = min(F, int(math.floor(62 - math.log2(hq['C'][g]))))
        if F - L < 0:
            F = L
        hq['F'].append(F)
        hq['SH'].append(F - L)
        hq['Kfix'].append(int(round(hq['C'][g] * 2.0 ** F)))
        assert 0 < hq['Kfix'][g] < (1 << 63)
    hq['HB'] = np.zeros(48, np.int64)
    hq['HB'][:38] = np.round(head_b * 2.0 ** L).astype(np.int64)
    log('  activation max theo lop: ' + ', '.join('%.2f' % m for m in act_max))
    log('  head: L=%d, F=%s, SH=%s' % (L, hq['F'], hq['SH']))
    return q


# =============================================================================================
# Tien xu ly anh (giong data/load_data_elec.py)
# =============================================================================================
def merge_two_lines(img):
    h, w = img.shape[:2]
    if w / h > 2:
        return img
    h2 = h // 2
    return np.hstack([img[:h2], img[h2:2 * h2]])


def read_image(path):
    import cv2
    data = np.fromfile(path, dtype=np.uint8)
    return cv2.imdecode(data, cv2.IMREAD_COLOR)


def prepare_image(path_or_img, size=(94, 24)):
    """-> anh uint8 BGR 24x94x3, dung y quy trinh luc train (merge 2 dong + cv2.resize)."""
    import cv2
    img = read_image(path_or_img) if isinstance(path_or_img, str) else path_or_img
    if img is None:
        raise FileNotFoundError(str(path_or_img))
    img = merge_two_lines(img)
    if img.shape[0] != size[1] or img.shape[1] != size[0]:
        img = cv2.resize(img, size)
    return np.ascontiguousarray(img)


def preprocess_float(img_u8):
    return np.transpose((img_u8.astype(np.float64) - 127.5) * 0.0078125, (2, 0, 1))


# =============================================================================================
# Suy luan so nguyen (giong phan cung)
# =============================================================================================
def _conv_int(x, wq, bq, M, S, kh, kw, ph, pw, coutg):
    """x: (Cin_pad, H, W) int64; wq: (Cout, Cin, kh, kw). Tra ve (coutg*16, Ho, Wo) uint8 (kenh dem = 0)."""
    cin_pad, H, W = x.shape
    cout, cin = wq.shape[:2]
    xp = np.pad(x, ((0, 0), (ph, ph), (pw, pw)))
    Ho, Wo = H + 2 * ph - kh + 1, W + 2 * pw - kw + 1
    cols = np.empty((cin, kh, kw, Ho, Wo), np.float64)
    for ky in range(kh):
        for kx in range(kw):
            cols[:, ky, kx] = xp[:cin, ky:ky + Ho, kx:kx + Wo]
    acc = (wq.reshape(cout, -1).astype(np.float64) @ cols.reshape(cin * kh * kw, -1))
    acc = np.rint(acc).astype(np.int64) + bq[:, None]
    assert np.abs(acc).max() < (1 << 31), 'tran int32 trong bo cong don'
    y = (acc * M[:, None] + (np.int64(1) << (S[:, None] - 1))) >> S[:, None]
    y = np.clip(y, 0, 255)
    out = np.zeros((coutg * 16, Ho * Wo), np.int64)
    out[:cout] = y
    return out.reshape(coutg * 16, Ho, Wo)


def _maxpool_int(x, sh, sw, sd):
    x = x[::sd]
    C, H, W = x.shape
    Ho, Wo = (H - 3) // sh + 1, (W - 3) // sw + 1
    y = np.zeros((C, Ho, Wo), np.int64)
    for ky in range(3):
        for kx in range(3):
            y = np.maximum(y, x[:, ky:ky + sh * (Ho - 1) + 1:sh, kx:kx + sw * (Wo - 1) + 1:sw])
    return y


def _sumpool_int(x, kh, kw, sh, sw):
    C = x.shape[0]
    y = np.zeros((C, 4, 18), np.int64)
    for ky in range(kh):
        for kx in range(kw):
            y += x[:, ky:ky + sh * 3 + 1:sh, kx:kx + sw * 17 + 1:sw]
    return y


def run_int(q, img_u8, need_head=True):
    """img_u8: 24x94x3 BGR uint8. Tra ve dict(logits 38x18 int, idx[18], text_idx, SS, R, buffers...)."""
    x = np.zeros((8, 24, 94), np.int64)
    x[:3] = np.transpose(img_u8.astype(np.int64), (2, 0, 1)) - 128
    bufs = {BUF_A: x, BUF_B: None}
    gc = np.zeros((GC_WORDS * 8, 4, 18), np.int64)
    SS = [0, 0, 0, 0]
    ci = 0
    trace = []
    for op in OPS:
        t = op['type']
        if t == CONV:
            c = q['conv'][ci]; ci += 1
            src = bufs[op['src']][:op['cinw'] * 8]
            bufs[op['dst']] = _conv_int(src, c['w'], c['b'], c['M'], c['S'], op['kh'], op['kw'],
                                        op['ph'], op['pw'], op['outw'])
            trace.append(bufs[op['dst']])
        elif t == MAXPOOL:
            bufs[op['dst']] = _maxpool_int(bufs[op['src']][:op['cinw'] * 8], op['sh'], op['sw'], op['sd'])
            trace.append(bufs[op['dst']])
        elif t == GCPOOL:
            f = bufs[op['src']][:op['cinw'] * 8]
            A = _sumpool_int(f, op['kh'], op['kw'], op['sh'], op['sw'])
            gc[op['goff'] * 8:op['goff'] * 8 + A.shape[0]] = A
            SS[op['grp']] = int((A * A).sum())
    res = dict(SS=SS, gc=gc, trace=trace)
    if not need_head:
        return res
    hq = q['head']
    R = []
    for g in range(4):
        R.append(0 if SS[g] == 0 else min(hq['Kfix'][g] // SS[g], (1 << 31) - 1))
    logits = np.zeros((48, 18), dtype=object)
    for c in range(48):
        logits[c, :] = int(hq['HB'][c])
    for g, (goff, nw, _, _) in enumerate(GC_GROUPS):
        k0, k1 = goff * 8, (goff + nw) * 8
        P = np.einsum('ck,khw->cw', hq['wq'][:, k0:k1], gc[k0:k1])      # int64 chinh xac (<2^31)
        for c in range(48):
            for w in range(18):
                logits[c, w] += (int(P[c, w]) * R[g]) >> hq['SH'][g]
    l32 = np.zeros((38, 18), np.int64)
    for c in range(38):
        for w in range(18):
            l32[c, w] = max(-(1 << 31), min((1 << 31) - 1, logits[c, w]))
    idx = [int(np.argmax(l32[:, w])) for w in range(18)]
    text, prev = [], BLANK
    for c in idx:
        if c != prev and c != BLANK:
            text.append(c)
        prev = c
    res.update(R=R, logits=l32, idx=idx, text_idx=text)
    return res


def decode_float(logits):
    idx = logits.argmax(0).tolist()
    text, prev = [], BLANK
    for c in idx:
        if c != prev and c != BLANK:
            text.append(c)
        prev = c
    return text


# =============================================================================================
# Xuat file .mem
# =============================================================================================
def _hex_word(vals, bits):
    """vals: list so nguyen (lane 0 = bit thap nhat). Tra ve chuoi hex MSB truoc."""
    v = 0
    mask = (1 << bits) - 1
    for i, x in enumerate(vals):
        v |= (int(x) & mask) << (i * bits)
    ndig = (len(vals) * bits + 3) // 4
    return '%0*x' % (ndig, v)


def write_mem_files(q, out_dir):
    os.makedirs(out_dir, exist_ok=True)
    wl, pl = [], []
    ci = 0
    for op in OPS:
        if op['type'] != CONV:
            continue
        c = q['conv'][ci]; ci += 1
        w = c['w']
        cout, cin = w.shape[:2]
        for og in range(op['outw']):
            for ky in range(op['kh']):
                for kx in range(op['kw']):
                    for cw in range(op['cinw']):
                        lanes = []
                        for o in range(16):
                            for i in range(8):
                                co, ch = og * 16 + o, cw * 8 + i
                                lanes.append(w[co, ch, ky, kx] if co < cout and ch < cin else 0)
                        wl.append(_hex_word(lanes, 8))
            lanes = []
            for o in range(16):
                co = og * 16 + o
                if co < cout:
                    b, M, S = int(c['b'][co]), int(c['M'][co]), int(c['S'][co])
                else:
                    b, M, S = 0, 0, 1
                lanes.append((b & 0xffffffff) | (M << 32) | (S << 48))
            pl.append(_hex_word(lanes, 64))
    assert len(wl) == WMEM_WORDS and len(pl) == PMEM_WORDS
    hl = []
    hq = q['head']
    for cg in range(3):
        for gw in range(GC_WORDS):
            lanes = [hq['wq'][cg * 16 + o, gw * 8 + i] for o in range(16) for i in range(8)]
            hl.append(_hex_word(lanes, 8))
    hp = [_hex_word([int(v)], 64) for v in hq['HB']]
    hp += [_hex_word([k], 64) for k in hq['Kfix']]
    hp += [_hex_word([s], 64) for s in hq['SH']]
    hp += ['0' * 16] * (64 - len(hp))
    for name, lines in (('lprnet_weights.mem', wl), ('lprnet_params.mem', pl),
                        ('lprnet_head_w.mem', hl), ('lprnet_head_p.mem', hp)):
        with open(os.path.join(out_dir, name), 'w') as f:
            f.write('\n'.join(lines) + '\n')
    return dict(weights=len(wl), params=len(pl), head_w=len(hl))


def save_q(q, path):
    import pickle
    with open(path, 'wb') as f:
        pickle.dump(q, f)


def load_q(path):
    """Doc lprnet_q.pkl. Chay duoc ca khi file tao bang numpy 2.x (luu ten module 'numpy._core')
    nhung may doc dung numpy 1.x (chi co 'numpy.core'), va nguoc lai."""
    import pickle

    class _NpCompatUnpickler(pickle.Unpickler):
        def find_class(self, module, name):
            try:
                return super().find_class(module, name)
            except ImportError:
                if module.startswith('numpy._core'):
                    return super().find_class('numpy.core' + module[len('numpy._core'):], name)
                if module.startswith('numpy.core'):
                    return super().find_class('numpy._core' + module[len('numpy.core'):], name)
                raise

    with open(path, 'rb') as f:
        return _NpCompatUnpickler(f).load()


def write_image_mem(img_u8, path):
    """1 dong / pixel (h*94+w): 32 bit = {8'h00, R, G, B} (gia tri goc 0..255, phan cung tu tru 128)."""
    with open(path, 'w') as f:
        for h in range(24):
            for w in range(94):
                b, g, r = (int(v) for v in img_u8[h, w])
                f.write('%08x\n' % ((r << 16) | (g << 8) | b))


def write_op_rom(path):
    """Sinh fpga/rtl/lprnet_op_rom.v tu bang OPS (de Python va Verilog luon khop nhau).
    Moi dong code Verilog sinh ra deu kem 1 dong ghi chu giai thich."""
    bar = '// ' + '=' * 76
    ibar = '    // ' + '=' * 72
    L = []
    L.append('// File nay duoc SINH TU DONG boi fpga/python/gen_op_rom.py tu bang OPS trong lprnet_fpga.py.')
    L.append('// Khong sua tay - sua OPS trong Python roi chay lai gen_op_rom.py.')
    L.append('//')
    L.append('// Bang lenh cua bo tang toc: moi dong la 1 lop (conv / maxpool / global-context pool / head).')
    L.append('// op_type: 0=CONV 1=MAXPOOL 2=GCPOOL 3=HEAD 4=END ; src/dst: 0=buffer A, 1=buffer B')
    L += [bar, '// PHAN 0: THIET LAP CHUNG', bar]
    L.append('`timescale 1ns / 1ps  // don vi thoi gian 1 ns, do phan giai 1 ps (chi dung khi mo phong)')
    L += [bar, '// PHAN 1: KHAI BAO MODULE VA CAC CONG',
          '//     Dau vao: chi so lenh idx. Dau ra: toan bo truong cua lenh do (mach to hop, khong co clock)', bar]
    L.append('module lprnet_op_rom (                // ROM lenh dang mach to hop: idx -> cac truong cua lenh')
    L.append('    input  wire [4:0]  idx,           // chi so lenh hien hanh (0..23) do bo dieu khien dua vao')
    ports = (
        ('[2:0]  op_type', 'loai lenh: 0=CONV 1=MAXPOOL 2=GCPOOL 3=HEAD 4=END'),
        ('       src', 'buffer nguon: 0 = A, 1 = B'),
        ('       dst', 'buffer dich: 0 = A, 1 = B'),
        ('       in_signed', '1 = dau vao co dau (anh goc INT8), 0 = UINT8 sau ReLU'),
        ('[6:0]  hin', 'chieu cao feature map vao'),
        ('[6:0]  win', 'chieu rong feature map vao'),
        ('[5:0]  cinw', 'so tu 64 bit (nhom 8 kenh) moi pixel vao'),
        ('[6:0]  hout', 'chieu cao dau ra'),
        ('[6:0]  wout', 'chieu rong dau ra'),
        ('[6:0]  outw', 'CONV: so nhom 16 kenh ra; pool: so tu ra moi pixel'),
        ('[3:0]  kh', 'chieu cao kernel / cua so'),
        ('[3:0]  kw', 'chieu rong kernel / cua so'),
        ('[1:0]  ph', 'padding theo chieu cao'),
        ('[1:0]  pw', 'padding theo chieu rong'),
        ('[2:0]  sh', 'buoc nhay (stride) theo chieu cao (pooling)'),
        ('[2:0]  sw', 'buoc nhay theo chieu rong (pooling)'),
        ('[2:0]  sd', 'buoc nhay theo kenh cua MaxPool3d (1, 2 hoac 4)'),
        ('[11:0] wbase', 'dia chi tu trong so dau tien cua lop trong ROM trong so'),
        ('[6:0]  pbase', 'dia chi tu tham so requantization dau tien cua lop'),
        ('[5:0]  goff', 'GCPOOL: vi tri tu bat dau cua nhanh trong RAM global context'),
        ('[1:0]  grp', 'GCPOOL: so thu tu nhanh global context (0..3)'),
    )
    for k, (decl, c) in enumerate(ports):
        code = '    output reg  %s%s' % (decl, ',' if k < len(ports) - 1 else '')
        L.append('%-38s// %s' % (code, c))
    L.append(');                                    // ket thuc danh sach cong')
    L += [ibar, '    // PHAN 2: GIAI MA LENH', '    //     Mac dinh moi truong = 0 va op_type = END; case chon dung dong lenh theo idx', ibar]
    L.append('    always @* begin                   // khoi to hop: dau ra doi ngay khi idx doi')
    L.append('        // gan mac dinh 0 cho moi truong de khong suy ra latch')
    L.append("        {op_type,src,dst,in_signed,hin,win,cinw,hout,wout,outw,kh,kw,ph,pw,sh,sw,sd,wbase,pbase,goff,grp} = 0;")
    L.append("        op_type = 3'd4;               // mac dinh la lenh END (dung lai)")
    L.append('        case (idx)                    // chon lenh theo chi so idx')
    names = {CONV: 'CONV', MAXPOOL: 'MAXPOOL', GCPOOL: 'GCPOOL', HEAD: 'HEAD', END: 'END'}
    ab = 'AB'
    for i, op in enumerate(OPS):
        t = op['type']
        if t in (HEAD, END):
            c = 'chay khoi Head: chuan hoa global context, Conv 1x1, ArgMax, CTC' if t == HEAD else \
                'ket thuc mang: bo dieu khien bat co done'
            L.append("        5'd%-2d: op_type = 3'd%d;   // lenh %d - %s: %s" % (i, t, i, names[t], c))
            continue
        f = ("op_type=3'd%d; src=1'b%d; dst=1'b%d; in_signed=1'b%d; hin=7'd%d; win=7'd%d; cinw=6'd%d; "
             "hout=7'd%d; wout=7'd%d; outw=7'd%d; kh=4'd%d; kw=4'd%d; ph=2'd%d; pw=2'd%d; sh=3'd%d; sw=3'd%d; "
             "sd=3'd%d; wbase=12'd%d; pbase=7'd%d; goff=6'd%d; grp=2'd%d;") % (
            t, op['src'], op['dst'], op['signed'], op['hin'], op['win'], op['cinw'], op['hout'], op['wout'],
            op['outw'], op['kh'], op['kw'], op['ph'], op['pw'], op['sh'], op['sw'], op['sd'],
            op.get('wbase', 0), op.get('pbase', 0), op.get('goff', 0), op.get('grp', 0))
        if t == CONV:
            desc = 'CONV %dx%d  %dx%dx%d -> %dx%dx%d' % (op['kh'], op['kw'], op['cinw'] * 8, op['hin'], op['win'],
                                                       op['outw'] * 16, op['hout'], op['wout'])
            how = 'doc buffer %s, ghi buffer %s, trong so tu tu %d, tham so tu tu %d' % (
                ab[op['src']], ab[op['dst']], op.get('wbase', 0), op.get('pbase', 0))
        elif t == MAXPOOL:
            desc = 'MAXPOOL3x3 s(%d,%d) ch/%d -> 64x%dx%d' % (op['sh'], op['sw'], op['sd'], op['hout'], op['wout'])
            how = 'doc buffer %s, ghi buffer %s' % (ab[op['src']], ab[op['dst']])
        else:
            desc = 'GCPOOL nhanh %d, cua so %dx%d' % (op['grp'], op['kh'], op['kw'])
            how = 'doc buffer %s, ghi tong cua so vao RAM global context tu tu %d' % (ab[op['src']], op.get('goff', 0))
        L.append('        // lenh %d - %s: %s' % (i, desc, how))
        L.append("        5'd%-2d: begin %s end" % (i, f))
    L.append("        default: op_type = 3'd4;      // idx ngoai bang lenh -> coi nhu END")
    L.append('        endcase                       // ket thuc case chon lenh')
    L.append('    end                               // ket thuc khoi to hop')
    L.append('endmodule                             // ket thuc module lprnet_op_rom')
    with open(path, 'w') as fh:
        fh.write('\n'.join(L) + '\n')
