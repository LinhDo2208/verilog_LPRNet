# -*- coding: utf-8 -*-
"""
lprnet_qwrap.py - Quantize LPRNet INT8 bang PyTorch (eager-mode PTQ) TRUC TIEP TREN CAU TRUC GOC.

KHONG dung model "tuong duong": model duoc quantize chinh la LPRNet cua ban (cung cac lop, cung chi so lop,
cung trong so, BatchNorm van la lop rieng, KHONG gop BN vao conv). Chi them cac "tram" QuantStub / DeQuantStub
(bat buoc cua eager quantization) vao dung nhung cho LPRNet.forward can:
  * dau vao:  QuantStub  (float -> uint8)
  * MaxPool3d: PyTorch khong co ban quantized cho MaxPool3d -> mac dinh chay lop goc o dang float (dequant -> MaxPool3d goc -> quant)
               (hoac --pool_mode native: chon kenh cach s + MaxPool2d, chay thang tren so nguyen)
  * global context: f / mean(f^2) la phep chia theo du lieu, khong co ban int8 -> dequant, tinh y het ban goc, quant lai
  * dau ra:   DeQuantStub
Con lai (Conv2d, BatchNorm2d, ReLU, AvgPool2d, Dropout, container) chay thang o int8 voi lop goc.
"""
import copy

import torch
import torch.nn as nn
import torch.nn.functional as F
from torch.ao.quantization import (DeQuantStub, QuantStub, QConfig, HistogramObserver, MinMaxObserver,
                                   MovingAverageMinMaxObserver, PerChannelMinMaxObserver, fuse_modules,
                                   prepare, convert)


class FloatMaxPool3d(nn.Module):
    """Giu NGUYEN lop MaxPool3d goc, boc giua DeQuant va Quant (khong co tham so -> state_dict khong doi)."""

    def __init__(self, pool):
        super().__init__()
        self.pool = pool
        self.dq = DeQuantStub()
        self.q = QuantStub()

    def forward(self, x):
        return self.q(self.pool(self.dq(x).contiguous(memory_format=torch.contiguous_format)))   # contiguous: dau ra conv int8 la channels_last, MaxPool3d can Contiguous


class NativeMaxPool(nn.Module):
    """MaxPool3d((1,kh,kw), stride=(sd,sh,sw)) tren tensor 4D == lay cach sd kenh roi MaxPool2d. Chay thang tren int8."""

    def __init__(self, pool):
        super().__init__()
        k = pool.kernel_size if isinstance(pool.kernel_size, (tuple, list)) else (pool.kernel_size,) * 3
        s = pool.stride if isinstance(pool.stride, (tuple, list)) else (pool.stride,) * 3
        assert tuple(k)[0] == 1, 'chi ho tro kernel kenh = 1'
        self.sd = int(s[0])
        self.pool2d = nn.MaxPool2d(kernel_size=(k[1], k[2]), stride=(s[1], s[2]))

    def forward(self, x):
        if self.sd != 1:
            x = x[:, ::self.sd].contiguous(memory_format=torch.contiguous_format)
        return self.pool2d(x)


class QuantLPRNet(nn.Module):
    """Boc LPRNet goc de quantize. self.net chinh la doi tuong LPRNet cua ban (chi doi MaxPool3d -> lop boc)."""

    def __init__(self, net, pool_mode='float'):
        super().__init__()
        self.net = net
        for i, layer in enumerate(list(net.backbone.children())):
            if isinstance(layer, nn.MaxPool3d):
                net.backbone[i] = FloatMaxPool3d(layer) if pool_mode == 'float' else NativeMaxPool(layer)
        self.quant_in = QuantStub()
        self.dq = DeQuantStub()           # dequant cac nhanh global-context
        self.quant_ctx = QuantStub()      # quant lai sau khi chuan hoa + ghep kenh
        self.dq_out = DeQuantStub()

    def forward(self, x):
        x = self.quant_in(x)
        keep_features = list()
        for i, layer in enumerate(self.net.backbone.children()):
            x = layer(x)
            if i in [2, 6, 13, 22]:
                keep_features.append(x)
        global_context = list()
        for i, f in enumerate(keep_features):
            if i in [0, 1]:
                f = nn.AvgPool2d(kernel_size=5, stride=5)(f)      # chay int8
            if i in [2]:
                f = nn.AvgPool2d(kernel_size=(4, 10), stride=(4, 2))(f)
            f = self.dq(f)                                         # tu day: float, y het LPRNet.forward goc
            f_pow = torch.pow(f, 2)
            # chuan hoa RIENG TUNG ANH (goc: torch.mean(f_pow) tren ca batch -> ket qua phu thuoc batch)
            f_mean = torch.mean(f_pow, dim=(1, 2, 3), keepdim=True)
            f = torch.div(f, f_mean)
            global_context.append(f)
        x = torch.cat(global_context, 1)
        x = self.quant_ctx(x)
        x = self.net.container(x)                                  # conv 1x1 int8
        x = self.dq_out(x)
        return torch.mean(x, dim=2)


# ---------------------------------------------------------------------------------------------
def make_qconfig(observer='histogram', weight_mode='per_channel'):
    act_cls = {'histogram': HistogramObserver, 'minmax': MinMaxObserver, 'moving_avg': MovingAverageMinMaxObserver}[observer]
    act = act_cls.with_args(dtype=torch.quint8, qscheme=torch.per_tensor_affine, reduce_range=False)
    if weight_mode == 'per_channel':
        wt = PerChannelMinMaxObserver.with_args(dtype=torch.qint8, qscheme=torch.per_channel_symmetric,
                                                quant_min=-127, quant_max=127)
    else:
        wt = MinMaxObserver.with_args(dtype=torch.qint8, qscheme=torch.per_tensor_symmetric,
                                      quant_min=-127, quant_max=127)
    return QConfig(activation=act, weight=wt)


def relu_pairs(qmodel):
    """(tuy chon --fuse_conv_relu) cac cap Conv->ReLU lien nhau trong small_basic_block. KHONG dong toi BatchNorm."""
    from LPRNet import small_basic_block
    pairs = []
    for i, layer in enumerate(qmodel.net.backbone.children()):
        if isinstance(layer, small_basic_block):
            for a, b in (('0', '1'), ('2', '3'), ('4', '5')):
                pairs.append(['net.backbone.%d.block.%s' % (i, a), 'net.backbone.%d.block.%s' % (i, b)])
    return pairs


def build_prepared(float_net, pool_mode='float', observer='histogram', weight_mode='per_channel', fuse_conv_relu=False):
    """float_net = LPRNet goc da load trong so. Tra ve model da chen observer, san sang calibration."""
    qm = QuantLPRNet(copy.deepcopy(float_net), pool_mode).eval()
    if fuse_conv_relu:
        fuse_modules(qm, relu_pairs(qm), inplace=True)
    qm.qconfig = make_qconfig(observer, weight_mode)
    prepare(qm, inplace=True)
    return qm


def to_int8(prepared):
    return convert(prepared, inplace=False).eval()


def load_int8(path, build_float, cfg):
    """Nap lai model int8 da luu: dung lai cau truc (prepare + convert khong calibration) roi nap state_dict."""
    net = build_float()
    qm = build_prepared(net, cfg['pool_mode'], cfg['observer'], cfg['weight_mode'], cfg['fuse_conv_relu'])
    q = to_int8(qm)
    q.load_state_dict(torch.load(path, map_location='cpu'))
    return q.eval()