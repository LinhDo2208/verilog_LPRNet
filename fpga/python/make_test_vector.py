# -*- coding: utf-8 -*-
"""
make_test_vector.py - Tao du lieu mo phong / chay board tu 1 anh bien so DA CAT.

  python make_test_vector.py --image ../test_images/30A12345.jpg

Tao ra (mac dinh trong ../mem):
  test_image.mem     2256 dong, moi dong 1 pixel {00,R,G,B} (hex) -> testbench nap qua AXI
  test_expected.mem  ket qua mong doi tu mo hinh so nguyen (bit-exact voi RTL):
                       18 dong argmax, 1 dong do dai chuoi, 18 dong ky tu, 38*18 dong logits
  ../sw/baremetal/test_image.h   mang C cho chuong trinh bare-metal tren ZCU104
In ra: ket qua model float (PyTorch) va ket qua so nguyen (= ket qua FPGA se tra ve).
"""
import argparse
import os
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import lprnet_fpga as L  # noqa: E402
from export_fpga import CHARS  # noqa: E402

try:
    sys.stdout.reconfigure(encoding='utf-8', errors='replace')
except Exception:
    pass


def main():
    here = os.path.dirname(os.path.abspath(__file__))
    ap = argparse.ArgumentParser()
    ap.add_argument('--image', required=True, help='anh bien so da cat (1 hoac 2 dong)')
    ap.add_argument('--q', default=os.path.join(here, '../mem/lprnet_q.pkl'))
    ap.add_argument('--weights', default=os.path.join(here, '../../weights_vn_100epochs_1batch/Best_LPRNet_model.pth'))
    ap.add_argument('--out_dir', default=os.path.join(here, '../mem'))
    ap.add_argument('--c_header', default=os.path.join(here, '../sw/baremetal/test_image.h'))
    a = ap.parse_args()

    q = L.load_q(a.q)
    img = L.prepare_image(a.image)
    r = L.run_int(q, img)
    txt_q = ''.join(CHARS[c] for c in r['text_idx'])
    try:
        convs, hw, hb = L.load_float(a.weights)
        txt_f = ''.join(CHARS[c] for c in L.decode_float(L.float_logits(convs, hw, hb, L.preprocess_float(img))))
    except Exception as e:  # noqa: BLE001
        txt_f = '(khong chay duoc float: %s)' % e
    print('Anh             :', a.image)
    print('Float (PyTorch) :', txt_f)
    print('So nguyen (FPGA):', txt_q, '  argmax =', r['idx'])

    os.makedirs(a.out_dir, exist_ok=True)
    L.write_image_mem(img, os.path.join(a.out_dir, 'test_image.mem'))
    with open(os.path.join(a.out_dir, 'test_expected.mem'), 'w') as f:
        for v in r['idx']:
            f.write('%08x\n' % v)
        f.write('%08x\n' % len(r['text_idx']))
        for i in range(18):
            f.write('%08x\n' % (r['text_idx'][i] if i < len(r['text_idx']) else 0))
        for t in range(18):
            for c in range(38):
                f.write('%08x\n' % (int(r['logits'][c, t]) & 0xffffffff))
    print('Da ghi', os.path.join(a.out_dir, 'test_image.mem'), 'va test_expected.mem')

    if a.c_header:
        os.makedirs(os.path.dirname(a.c_header), exist_ok=True)
        with open(a.c_header, 'w', encoding='utf-8') as f:
            f.write('// Sinh tu dong boi make_test_vector.py tu anh: %s\n' % os.path.basename(a.image))
            f.write('// Ket qua mong doi (mo hinh so nguyen): %s\n' % txt_q)
            f.write('#ifndef TEST_IMAGE_H\n#define TEST_IMAGE_H\n#include <stdint.h>\n')
            # chuoi C dang UTF-8 (giong bang CHARS trong main.c); 'Đ' tach thanh literal rieng
            # "\xC4\x90" de ky tu ngay sau khong bi doc nham vao ma hex
            f.write('#define TEST_IMAGE_EXPECTED "%s"\n' % txt_q.replace('Đ', '" "\\xC4\\x90" "'))
            f.write('static const uint32_t test_image[24 * 94] = {\n')
            px = []
            for h in range(24):
                for w in range(94):
                    b, g, rr = (int(v) for v in img[h, w])
                    px.append('0x%06x' % ((rr << 16) | (g << 8) | b))
            for i in range(0, len(px), 10):
                f.write('    ' + ', '.join(px[i:i + 10]) + ',\n')
            f.write('};\n#endif\n')
        print('Da ghi', a.c_header)


if __name__ == '__main__':
    sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), '../..'))
    import run_logger
    run_logger.start()   # ghi log vao <repo>/logs
    main()
