# HƯỚNG DẪN SỬA CODE VERILOG LPRNet: TẤT CẢ CÁC TRƯỜNG HỢP

Tài liệu này bám sát code thật trong `fpga/`. Mỗi trường hợp ghi rõ:

* **sửa ở đâu**: file kèm số dòng;
* **sửa thế nào**: đoạn code trước/sau;
* **kéo theo gì**: Python, file `.mem`, testbench, C/PYNQ, Vivado;
* **kiểm tra ra sao**.

Số dòng ứng với phiên bản hiện tại của nhánh. Nếu file đã bị sửa, hãy tìm theo đoạn code được trích.

> Đọc cùng `GIAI_THICH_CODE.md`: file đó giải thích code chạy thế nào, còn file này chỉ nói **muốn đổi X thì sửa những chỗ nào**.

---

## Mục lục

0. [Nguyên tắc vàng và quy trình sau mỗi lần sửa](#0-nguyên-tắc-vàng-và-quy-trình-sau-mỗi-lần-sửa)
1. [Bản đồ file](#1-bản-đồ-file)
2. [Giới hạn độ rộng bit hiện tại](#2-giới-hạn-độ-rộng-bit-hiện-tại)
3. [Ba mức sửa](#3-ba-mức-sửa)
4. [27 trường hợp sửa](#4-27-trường-hợp-sửa)
   * Mức 1, không sửa logic RTL: TH1 – TH9
   * Mức 2, sửa số học / luồng dữ liệu RTL: TH10 – TH22
   * Mức 3, sửa giao tiếp / hệ thống: TH23 – TH27
5. [Gỡ lỗi khi RTL ≠ Python](#5-gỡ-lỗi-khi-rtl--python)
6. [Ma trận: trường hợp ↔ file phải sửa](#6-ma-trận-trường-hợp--file-phải-sửa)

---

## 0. Nguyên tắc vàng và quy trình sau mỗi lần sửa

**Ba nguyên tắc:**

1. **Python `python/lprnet_fpga.py` là bản gốc.**
   * Bảng `OPS` (dòng 61–86) sinh ra `rtl/lprnet_op_rom.v`.
   * `run_int()` (dòng 337) là mô hình số nguyên **bit-exact** với RTL.
   * `write_mem_files()` (dòng 415) sinh 4 file `.mem`.
   
   Sửa số học trong RTL mà không sửa `run_int()` thì testbench sẽ báo `FAIL`.
2. **Không sửa tay `rtl/lprnet_op_rom.v`.** File này được sinh tự động (xem dòng 1–2 của file). Hãy sửa `OPS`, rồi chạy `gen_op_rom.py`.
3. **Các con số kích thước phải khớp nhau ở mọi nơi.** Ví dụ:
   * `DEPTH` của các ROM trong `lprnet_core.v` phải bằng số dòng của file `.mem`;
   * `MAX_IMG` trong testbench phải bằng `MAX_IMG` trong `make_test_set.py`;
   * bảng ký tự trong C, PYNQ, testbench và Python phải giống nhau.

**Quy trình sau mỗi lần sửa** (chạy trong `fpga/python`, rồi `fpga/vivado`). Bỏ qua bước nào không liên quan.

Kiểm tra bảng OPS có vượt giới hạn bit của RTL không:

```bash
python check_limits.py
```

Sinh lại bảng lệnh `rtl/lprnet_op_rom.v`:

```bash
python gen_op_rom.py
```

Lượng tử hóa và xuất lại 4 file `.mem` cùng `lprnet_q.pkl`. Cần khi đổi trọng số, lượng tử hóa hoặc bố cục bộ nhớ:

```bash
python export_fpga.py --calib_dir <thu_muc_anh_train> --num_calib 300
```

Tạo vector test 1 ảnh (kết quả mong đợi bit-exact):

```bash
python make_test_vector.py --image <anh_bien_so_da_cat>
```

Mô phỏng 1 ảnh. Phải thấy dòng `[TB] PASS: logits/argmax/chuoi khop bit-exact voi mo hinh Python`:

```bash
vivado -mode batch -source sim_only.tcl
```

Tạo tập test nhiều ảnh:

```bash
python make_test_set.py --image_dir <thu_muc_anh_test> --num 20
```

Mô phỏng nhiều ảnh. Phải thấy `RTL khop mo hinh Python: N/N`:

```bash
vivado -mode batch -source sim_only.tcl -tclargs multi
```

Nếu đổi giao tiếp hoặc chạy trên board thì build lại bitstream và sửa phần mềm C/PYNQ:

```bash
vivado -mode batch -source build.tcl
```

`check_limits.py` là script mới thêm vào `fpga/python/`. Nó kiểm tra bảng `OPS` theo các giới hạn ở mục 2 và in ra `WMEM_WORDS` / `PMEM_WORDS`, là các số cần điền vào `DEPTH`. Với bảng hiện tại, script in:

```
WMEM_WORDS=2692 PMEM_WORDS=93 HW_WORDS=186 so lenh=24
OK: OPS nam trong gioi han RTL
```

---

## 1. Bản đồ file

| File | Vai trò | Sửa khi |
|------------------------------|---------------------------------------------|------------------------------|
| `rtl/lprnet_axi_top.v` (151 dòng) | Slave AXI4-Lite: bản đồ thanh ghi, nạp ảnh, đọc kết quả, `irq_done` | đổi thanh ghi, địa chỉ, cách nạp ảnh, ngắt |
| `rtl/lprnet_core.v` (219 dòng) | Bộ nhớ (2 buffer A/B, các ROM, RAM GC, RAM logits), FSM tuần tự lệnh, mux bộ nhớ | đổi kích thước ROM, thêm loại lệnh, đổi cách nạp ảnh |
| `rtl/lprnet_conv_engine.v` (281 dòng) | Conv tổng quát stride 1, 16×8 = 128 MAC/chu kỳ, requant + ReLU | đổi số học conv, stride, độ song song |
| `rtl/lprnet_pool_engine.v` (192 dòng) | MaxPool 3×3 + chọn kênh `sd`; GCPOOL (tổng cửa sổ + tổng bình phương SS) | đổi pool, nhánh global context |
| `rtl/lprnet_head.v` (317 dòng) | Chia `Kfix/SS`, MAC 1×1 với trọng số head, scale, argmax, CTC greedy | đổi số lớp, số bước T, giải mã |
| `rtl/lprnet_mem.v` (77 dòng) | `lprnet_fmap_ram` (URAM), `lprnet_rom` (BRAM, `$readmemh`), `lprnet_sdp_ram` | đổi kiểu bộ nhớ |
| `rtl/lprnet_op_rom.v` (84 dòng) | **Sinh tự động**: bảng 24 lệnh | không sửa tay |
| `python/lprnet_fpga.py` (531 dòng) | `OPS`, lượng tử hóa, `run_int` bit-exact, ghi `.mem`, sinh op ROM | hầu như mọi trường hợp |
| `python/gen_op_rom.py` | Gọi `write_op_rom()` | không cần sửa |
| `python/export_fpga.py` | Đọc `.pth` → calibration → `.mem` + `lprnet_q.pkl`; `CHARS` (dòng 34) | đổi bảng ký tự, tham số calib |
| `python/make_test_vector.py` | `test_image.mem`, `test_expected.mem`, `sw/baremetal/test_image.h` | đổi T, số lớp, kích thước ảnh |
| `python/make_test_set.py` | `test_set_image.mem`, `test_set_info.mem`; `MAX_IMG` (dòng 32) | đổi số ảnh, kích thước ảnh |
| `tb/tb_lprnet.v`, `tb/tb_lprnet_multi.v` | Testbench 1 ảnh / nhiều ảnh qua AXI | đổi thanh ghi, T, số lớp, kích thước ảnh, `MAX_IMG` |
| `sw/baremetal/main.c` | Chương trình C bare-metal (Vitis) | đổi thanh ghi, địa chỉ, ký tự, T, kích thước ảnh |
| `sw/pynq/lprnet_zcu104.py` | Driver PYNQ | như trên |
| `vivado/create_project.tcl`, `build.tcl`, `sim_only.tcl` | Block design, clock, địa chỉ, ngắt, mô phỏng | đổi clock, địa chỉ, thêm IP |

---

## 2. Giới hạn độ rộng bit hiện tại

Muốn vượt giới hạn nào thì sửa đúng chỗ ở cột "Quy định tại" (và cập nhật `check_limits.py`).

| Đại lượng | Giới hạn | Quy định tại | Hiện dùng |
|------------------------------|--------------------|----------------------------------------|--------------|
| Số lệnh trong bảng (kể cả HEAD, END) | ≤ 32 | `op_idx` 5 bit: `lprnet_core.v:55`; `idx` 5 bit: `lprnet_op_rom.v:15` | 24 |
| Mã loại lệnh `op_type` | 3 bit: 0–4 đã dùng, **5, 6, 7 còn trống** | `lprnet_core.v:78`, `lprnet_op_rom.v:16` | 0–4 |
| `hin`, `win`, `hout`, `wout` | ≤ 127 | 7 bit: `lprnet_core.v:58`, cổng engine | 94 |
| Số nhóm 16 kênh ra của conv `coutg` (= `outw`) | ≤ 31 (≤ 496 kênh) | `.coutg(op_outw[4:0])` `lprnet_core.v:148`; `coutw` 6 bit `conv_engine.v:186` | 16 |
| Số từ 8 kênh vào `cinw` | ≤ 63 (≤ 504 kênh) | 6 bit `lprnet_core.v:59` | 32 |
| `kh`, `kw` | ≤ 15; `kh*kw` ≤ 255 | 4 bit; `khkw` 8 bit `conv_engine.v:72` | 13×1 |
| Padding `ph`, `pw` (đối xứng) | ≤ 3 | 2 bit | 1 |
| Stride pool `sh`, `sw` | ≤ 7 | 3 bit | 5 |
| Bước chọn kênh MaxPool `sd` | chỉ 1, 2, 4 | `case (sd)` `pool_engine.v:105` | 1/2/4 |
| Stride conv | **chỉ 1** | conv engine không có cổng `sh/sw` | 1 |
| `hin*win`, `hout*wout` | < 16384 | `s2_pix`, `s1_opix` 14 bit (`conv_engine.v:101,97`) | 2256 |
| Một feature map (mỗi buffer A/B) | ≤ 32768 từ 64 bit | `lprnet_fmap_ram #(.AW(15))` `lprnet_core.v:90,93` | 28800 (20×90×16) |
| ROM trọng số | ≤ 4096 từ 1024 bit | `wbase` 12 bit; `DEPTH(2692)` `lprnet_core.v:100` | 2692 |
| ROM tham số requant | ≤ 128 từ | `pbase` 7 bit; `DEPTH(93)` `lprnet_core.v:106` | 93 |
| ROM trọng số head | ≤ 256 từ | `hw_addr` 8 bit; `DEPTH(186)` `lprnet_core.v:112` | 186 = 3×62 |
| RAM global context | ≤ 8192 từ 128 bit | `lprnet_sdp_ram #(.AW(13))` + `gc_waddr[12:0]` `lprnet_core.v:120–98` | 4×18×62 = 4464 |
| `GC_WORDS` / `goff` | ≤ 127 / ≤ 63 | `GCW` 7 bit `head.v:63`; `goff` 6 bit | 62 / 56 |
| Tổng cửa sổ GCPOOL mỗi kênh | ≤ 65535 → diện tích cửa sổ ≤ 257 | `sum_c` 16 bit/kênh `pool_engine.v:118` | 40 |
| Địa chỉ logits `{w, cls}` | T ≤ 32, số lớp ≤ 64 | `lg_waddr <= {w, cls}` `head.v:323`; RAM AW 11 | 18 / 38 |
| ROM tham số head `hp` | 64 từ: 0–47 = HB, 48–51 = Kfix, 52–55 = SH | `head.v:66,213,218`; `lprnet_fpga.py:451–454` | đầy |
| Chiều dài chuỗi `dec_len` | ≤ 31 | 5 bit `lprnet_core.v:49` | ≤ 18 |
| Chỉ số ký tự | ≤ 63 | 6 bit trong `idx_flat`/`dec_flat` | 0–37 |
| Số pixel ảnh vào | ≤ 4096 | `img_addr` 12 bit `axi_top.v:77`, `core.v:42` | 2256 |
| Không gian địa chỉ AXI | 64 KB | `s_axi_awaddr/araddr [15:0]` `axi_top.v:35,46`; `range 64K` `create_project.tcl:77` | 64 KB |
| Bộ đếm chu kỳ | 32 bit (≈ 42,9 s @100 MHz) | `cycles` `core.v:39` | 1,62 M |
| Bộ cộng dồn conv | int32 | `acc` 16×32 bit; Python `assert` tại `lprnet_fpga.py:309` | — |
| Hệ số requant `M`, `S` | M ≤ 16 bit không dấu, S ≤ 47 | `q1_m` 16 bit, `q1_s` 6 bit `conv_engine.v:290–247`; tích 48 bit | M < 2¹⁵ |

---

## 3. Ba mức sửa

| Mức | Bản chất | File RTL phải đụng | Rủi ro |
|---|---|---|---|
| **1. Không sửa logic RTL** | Đổi trọng số, calibration, bảng lệnh `OPS` trong khả năng phần cứng | Chỉ `rtl/lprnet_op_rom.v` (sinh tự động) và các tham số `DEPTH` trong `lprnet_core.v` | Thấp: chỉ cần chạy lại quy trình mục 0 |
| **2. Sửa số học / luồng dữ liệu** | Đổi phép tính trong engine hoặc head, độ rộng bit, số lớp, số bước T, kích thước ảnh | engine, core, head **và** `run_int()` trong Python | Trung bình: phải giữ bit-exact |
| **3. Sửa giao tiếp / hệ thống** | Bản đồ thanh ghi, địa chỉ, ngắt, DMA, clock | `lprnet_axi_top.v`, `create_project.tcl`, C, PYNQ, testbench | Trung bình: phải sửa đồng bộ phần mềm |

---

## 4. 27 trường hợp sửa

### Mức 1: không sửa logic RTL

#### TH1. Huấn luyện lại mô hình, giữ nguyên kiến trúc

* **Sửa ở đâu:** không sửa code. Chỉ chạy lại exporter với file `.pth` mới:
  ```bash
  python export_fpga.py --weights <duong_dan_moi.pth> --calib_dir <thu_muc_anh_train> --num_calib 300
  ```
* **Kéo theo:**
  * 4 file `mem/lprnet_*.mem` và `mem/lprnet_q.pkl` được ghi đè.
  * Kích thước không đổi, vì `write_mem_files` có `assert len(wl) == WMEM_WORDS and len(pl) == PMEM_WORDS`.
  * Phải tạo lại `test_expected.mem` (`make_test_vector.py`) và `test_set_info.mem` (`make_test_set.py`), vì kết quả mong đợi đổi theo trọng số.
  * Trên board: trọng số nằm trong bitstream (ROM khởi tạo bằng `$readmemh`, `lprnet_mem.v:63`), nên phải **build lại bitstream**.
* **Kiểm tra:** `[TB] PASS`, `RTL khop mo hinh Python: N/N`.

#### TH2. Đổi cách lượng tử hóa / calibration

* **Sửa ở đâu:** tham số dòng lệnh `export_fpga.py`:
  * `--percentile` (mặc định 99.999; 100 = lấy max);
  * `--num_calib`;
  * `--calib_dir`.
* **Logic** nằm ở `quantize_model()` `lprnet_fpga.py:192`:
  * activation scale = percentile / 255;
  * trọng số đối xứng ±127 theo từng kênh ra;
  * `_quant_mult()` dòng 160 đổi hệ số thực thành `M/2^S`.
* **Kéo theo:** giống TH1. RTL không đổi.

#### TH3. Đổi ảnh test hoặc số ảnh mô phỏng

* **1 ảnh:** `make_test_vector.py --image <anh>`. Lệnh này ghi cả `sw/baremetal/test_image.h`.
* **Nhiều ảnh:** `make_test_set.py --image_dir <thu_muc> --num N`. Hai chỗ **phải bằng nhau**:
  * `python/make_test_set.py:32` → `MAX_IMG = 64`
  * `tb/tb_lprnet_multi.v:22` → `parameter MAX_IMG = 64;`

  Ví dụ chạy 128 ảnh thì sửa cả hai thành `128`. Mảng testbench `img [0:MAX_IMG*2256-1]` và `info [0:1+MAX_IMG*38-1]` (dòng 102–103) tự giãn theo.
* **Lưu ý:** xsim mất khoảng 30 giây/ảnh (log 128 ảnh: ~1 giờ 09 phút). `tb_lprnet.v` có timeout 200 ms mô phỏng (dòng ~146), dư cho 16,2 ms/ảnh.

#### TH4. Đổi số kênh của một lớp conv

Ví dụ đổi lớp 3 (`backbone.4.block.0`) từ 32 lên 48 kênh ra.

* **Sửa ở đâu:** `OPS` `lprnet_fpga.py:61–86`.
  * `outw` = số nhóm **16 kênh ra** = `ceil(Cout/16)`.
  * `cinw` của lớp **sau** = số từ **8 kênh** = `outw*2`. Ở bản hiện tại, lớp 3 có `outw=2`, nên lớp 4 có `cinw=4`.
  * Kênh dư (khi Cout không chia hết cho 16) được tự điền 0 trong `write_mem_files` (`co < cout` dòng 433). RTL vẫn tính, nhưng đầu ra bằng 0.

  ```python
  # truoc
  _conv(BUF_A, BUF_B, 20, 90, 8, 2, 1, 1, 0, 0, ('backbone.4.block.0', None)),   # 3: 64 -> 32
  _conv(BUF_B, BUF_A, 20, 90, 4, 2, 3, 1, 1, 0, ('backbone.4.block.2', None)),   # 4: cinw=4
  # sau (48 kenh ra -> outw=3, lop sau cinw=6)
  _conv(BUF_A, BUF_B, 20, 90, 8, 3, 1, 1, 0, 0, ('backbone.4.block.0', None)),
  _conv(BUF_B, BUF_A, 20, 90, 6, 2, 3, 1, 1, 0, ('backbone.4.block.2', None)),
  ```
* **Kéo theo:**
  1. Chạy `python check_limits.py`, lấy `WMEM_WORDS`, `PMEM_WORDS` rồi sửa `DEPTH` trong `rtl/lprnet_core.v`:
     ```verilog
     lprnet_rom #(.AW(12), .DW(1024), .DEPTH(2692), ...) u_wrom   // dong 79 -> DEPTH(WMEM_WORDS)
     lprnet_rom #(.AW(7),  .DW(1024), .DEPTH(93),   ...) u_prom   // dong 84 -> DEPTH(PMEM_WORDS)
     ```
  2. Nếu lớp đó nuôi một nhánh global context (lớp 0, 6, 16, 20), phải sửa thêm TH9.
  3. Huấn luyện lại mô hình PyTorch với kiến trúc mới, rồi chạy `gen_op_rom.py` và `export_fpga.py`.

#### TH5. Thêm hoặc bớt một lớp conv

* **Sửa ở đâu:**
  1. Thêm hoặc bớt dòng `_conv(...)` trong `OPS`.
     * `src`/`dst` phải luân phiên A/B (ping-pong). Đầu vào của lớp mới là `dst` của lớp trước.
     * Lệnh `GCPOOL` chỉ đọc `src` và ghi vào RAM GC; nó **không** đổi A/B. Vì vậy lệnh ngay sau GCPOOL vẫn đọc cùng buffer (xem lệnh 1 → 2, 7 → 8, 17 → 18).
     * Tham số `layer=(ten_conv, ten_bn)` phải trùng tên trong `state_dict`. `fold_bn()` (dòng 102) dùng tên này để gộp BatchNorm.
  2. **Bẫy quan trọng:** `quantize_model()` dùng **chỉ số lớp conv** (không phải chỉ số lệnh) để lấy scale của 4 nhánh head:
     ```python
     gscale = [act_scale[0], act_scale[4], act_scale[12], act_scale[14]]   # lprnet_fpga.py:222
     ```
     Đây là các conv thứ 0, 4, 12, 14, tức lệnh 0, 6, 16, 20. Thêm hoặc bớt conv đứng trước các lớp này thì **phải đổi các chỉ số**, nếu không head sẽ sai scale. RTL vẫn khớp Python, nhưng độ chính xác giảm mạnh.
  3. Tổng số lệnh ≤ 32. Nếu vượt, phải nới `op_idx` thành 6 bit:
     * `lprnet_core.v:55` → `reg [5:0] op_idx;`, và các hằng `5'd0`, `5'd1` ở dòng 226, 243, 260;
     * `write_op_rom()`: `input wire [4:0] idx` → `[5:0]`, và `5'd%-2d` → `6'd%-2d`.
  4. Sửa `DEPTH` như TH4.
* **Kiểm tra:** `check_limits.py`, rồi quy trình mục 0.

#### TH6. Đổi kích thước kernel hoặc padding của conv

* **Sửa ở đâu:** các tham số `kh, kw, ph, pw` của `_conv(...)`. `hout`/`wout` được tính tự động (`hin + 2*ph - kh + 1`).
* **Ràng buộc:**
  * `kh, kw ≤ 15`; `kh*kw ≤ 255`; `ph, pw ≤ 3`.
  * Padding luôn **đối xứng** (`s1_iy = oh + ky - ph` tại `conv_engine.v:221`). Muốn padding lệch một phía thì phải thêm trường mới vào op ROM (xem TH20 về cách thêm trường).
  * Các lớp sau phải được cập nhật `hin/win` theo `hout/wout` mới.
* **Kéo theo:** `DEPTH` (TH4) và huấn luyện lại.

#### TH7. Đổi MaxPool (stride, bước chọn kênh `sd`, kích thước cửa sổ)

* **Sửa ở đâu:** `_maxpool(src, dst, hin, win, cinw, sh, sw, sd)` trong `OPS`.
  * `sh, sw ≤ 7`; `sd ∈ {1, 2, 4}` (`case (sd)` tại `pool_engine.v:105–91`).
  * Cửa sổ 3×3 được cố định trong helper Python `_maxpool` (`kh=3, kw=3`), nhưng engine nhận `kh/kw` tùy ý. Muốn cửa sổ khác thì thêm tham số `k` cho `_maxpool` và `_maxpool_int` (`range(3)` → `range(k)`).
* **Giới hạn ẩn: MaxPool luôn ra 64 kênh** (8 từ):
  ```verilog
  .ocw(is_gc ? op_cinw : 6'd8),          // lprnet_core.v:163
  ```
  Python cũng cố định `outw=8` trong `_maxpool`. LPRNet gốc thỏa điều này (cả 3 MaxPool đều ra 64 kênh). Muốn MaxPool giữ `cinw/sd` từ thì sửa:
  ```verilog
  .ocw(is_gc ? op_cinw : op_outw[5:0]),   // lprnet_core.v:163
  ```
  ```python
  # _maxpool trong lprnet_fpga.py
  return dict(type=MAXPOOL, ..., outw=cinw // sd, ...)
  ```
  `_maxpool_int` đã tổng quát (`x[::sd]`), nên không cần sửa.
* **Muốn `sd = 3` hoặc `8`:** thêm nhánh vào `case (sd)` ở `pool_engine.v:105`. Quy tắc: lane `j` của từ ra lấy kênh `(cwo*8 + j)*sd`, nằm ở từ `cwo*sd + j*sd/8`, lane `(j*sd) % 8`. Với `sd` không phải lũy thừa của 2 thì công thức `s1_wsel <= cwo*sd + sub` (dòng 181) cũng phải sửa.

#### TH8. Đổi bảng ký tự, giữ nguyên số lớp (38)

* **Sửa ở đâu**, 5 nơi phải giống nhau:
  * `python/export_fpga.py:34` `CHARS = [...]`, dùng cho nhãn và test set;
  * `sw/pynq/lprnet_zcu104.py:34` `CHARS = [...]`;
  * `sw/baremetal/main.c:30` `static const char *CHARS[38]`;
  * `tb/tb_lprnet.v` và `tb/tb_lprnet_multi.v:84–80`, hàm `ch()`. Mã 36 = "Đ" được in theo UTF-8 `16'hC490`.
* **Ràng buộc:** lớp **cuối cùng** (37) là blank CTC (`BLANK = NUM_CLASSES - 1`, `lprnet_fpga.py:30`; `localparam BLANK = 6'd37`, `head.v:61`).
* Mô hình phải được huấn luyện với đúng thứ tự ký tự này.

#### TH9. Đổi các nhánh global context (cửa sổ avgpool, kênh nguồn)

LPRNet ghép 4 nhánh (f0, f1, f2, f3) vào head. Ở phần cứng, mỗi nhánh là 1 lệnh GCPOOL ghi vào RAM GC tại offset `goff`.

* **Sửa ở đâu**, cả 4 chỗ phải khớp:
  1. `GC_GROUPS` `lprnet_fpga.py:33–38`, mỗi dòng là `(goff, so_tu, so_kenh_that, dien_tich_cua_so)`:
     ```python
     (0, 8, 64, 25), (8, 16, 128, 25), (24, 32, 256, 40), (56, 6, 38, 1)
     ```
     `goff` của nhánh sau = `goff + so_tu` của nhánh trước. `GC_WORDS` (dòng 32) = tổng số từ = 62.
  2. Các lệnh `_gc(src, hin, win, cw, kh, kw, sh, sw, grp)` trong `OPS`. Đầu ra **bắt buộc 4×18** (`hout=4, wout=18`).
  3. Bảng `goff/gnw` cứng trong head, `rtl/lprnet_head.v:116–124`:
     ```verilog
     2'd0: begin goff = 6'd0;  gnw = 6'd8;  end
     2'd1: begin goff = 6'd8;  gnw = 6'd16; end
     2'd2: begin goff = 6'd24; gnw = 6'd32; end
     default: begin goff = 6'd56; gnw = 6'd6; end
     ```
     và `localparam GCW = 7'd62;` (`head.v:63`) = `GC_WORDS`.
  4. Trong `quantize_model()`:
     * `kidx = [(0, 64), (64, 192), (192, 448), (448, 486)]` (dòng 223): khoảng kênh của từng nhánh trong `container.0.weight`;
     * `gscale` (dòng 222): xem TH5.
* **Kéo theo:**
  * `HW_WORDS = 3 * GC_WORDS` thay đổi, nên phải sửa `DEPTH(186)` của `u_hwrom` (`core.v:112`). Ràng buộc `hw_addr` ≤ 255, tức `GC_WORDS ≤ 85`.
  * RAM GC cần `4*18*GC_WORDS ≤ 8192`.
  * Diện tích cửa sổ ≤ 257 (tổng 16 bit/kênh trong `pool_engine.v:118`). Muốn lớn hơn thì nới `sum_c`/`acc_sum` lên 20 bit và `out_wdata_gc` (cùng RAM GC `DW`) tương ứng.
* **Muốn 5 nhánh trở lên:**
  * `g`, `ss_sel`, `R0..R3`, `SH0..SH3` trong head chỉ có 4 phần tử (2 bit). Phải nới `g` lên 3 bit, thêm `ss4`, thêm `R4`, `SH4`.
  * Trong core thêm `ss4`, nới `case (op_grp)` (`core.v:233`) và trường `grp` lên 3 bit trong `write_op_rom`.
  * Dời vị trí Kfix/SH trong ROM `hp` (TH13).

### Mức 2: sửa số học / luồng dữ liệu RTL

> Ở mức này **mọi thay đổi RTL phải có thay đổi tương ứng trong `run_int()`** (`lprnet_fpga.py:337–389` và các hàm `_conv_int`, `_maxpool_int`, `_sumpool_int`), rồi chạy lại `export_fpga.py` (nếu đổi lượng tử hóa) và `make_test_vector.py` để có kết quả mong đợi mới.

#### TH10. Thêm stride > 1 cho conv

Conv engine hiện chỉ hỗ trợ stride 1. Op ROM **đã có** trường `sh/sw`, nhưng conv không dùng.

* **RTL, `rtl/lprnet_conv_engine.v`:**
  ```verilog
  // them cong (sau dong 37)
  input  wire [2:0]    sh,
  input  wire [2:0]    sw,
  // dong 82: noi rong (oh*sh toi 127*7 = 889 can 11 bit + dau)
  reg signed [11:0] s1_iy, s1_ix;
  wire [10:0] oy0 = oh * sh;          // gan vao day 11 bit -> phep nhan khong bi cat
  wire [10:0] ox0 = ow * sw;
  // S1, dong 189-190: truoc
  s1_iy <= $signed({3'b000, oh}) + $signed({6'b0, ky}) - $signed({8'b0, ph});
  s1_ix <= $signed({3'b000, ow}) + $signed({6'b0, kx}) - $signed({8'b0, pw});
  // sau
  s1_iy <= $signed({1'b0, oy0}) + $signed({8'b0, ky}) - $signed({10'b0, ph});
  s1_ix <= $signed({1'b0, ox0}) + $signed({8'b0, kx}) - $signed({10'b0, pw});
  // S2, dong 198-199: so sanh voi hin/win cung phai 12 bit
  s2_inb <= (s1_iy >= 0) && (s1_iy < $signed({5'b0, hin})) &&
            (s1_ix >= 0) && (s1_ix < $signed({5'b0, win}));
  ```
  Lưu ý: không viết `{3'b000, oh * sh}`. Trong phép ghép `{}`, tích `oh*sh` chỉ có 7 bit và sẽ bị cắt.
* **Core** `lprnet_core.v:145–119`: thêm `.sh(op_sh), .sw(op_sw)` vào `u_conv`.
* **Python:**
  * `_conv()`: `hout=(hin + 2*ph - kh)//sh + 1` và tương tự `wout`; thêm `sh, sw` vào dict;
  * `_conv_int()`: lấy mẫu `cols[:, ky, kx] = xp[:cin, ky:ky+sh*(Ho-1)+1:sh, kx:kx+sw*(Wo-1)+1:sw]`.

#### TH11. Bỏ ReLU ở một lớp, hoặc cho đầu ra conv có dấu

* **Hiện tại:** ReLU nằm trong phép kẹp 0..255 ở Q3, `conv_engine.v:155–139`:
  ```verilog
  t_r = (t_p + ((48'sd1 <<< t_s) >>> 1)) >>> t_s;
  if (t_r < 0)          q3_c[o*8 +: 8] = 8'd0;
  else if (t_r > 255)   q3_c[o*8 +: 8] = 8'd255;
  else                  q3_c[o*8 +: 8] = t_r[7:0];
  ```
  Python tương ứng: `lprnet_fpga.py:310–311` (`y = ...; y = np.clip(y, 0, 255)`).
* **Cách sửa:**
  1. Thêm trường `relu` vào op ROM:
     * trong `write_op_rom()`, thêm `'       relu'` vào danh sách khai báo cổng, thêm `relu` vào lệnh gán `{op_type,...} = 0`, và thêm `relu=1'b%d;` vào chuỗi format;
     * trong `_conv()` thêm `relu=1` (mặc định).
  2. Trong `lprnet_core.v`, thêm `wire op_relu;`, nối `.relu(op_relu)` vào `u_oprom` và `u_conv`.
  3. Trong conv engine, thay đoạn kẹp:
     ```verilog
     if (relu) begin            // nhu cu: 0..255
         if (t_r < 0) q3_c[o*8 +: 8] = 8'd0;
         else if (t_r > 255) q3_c[o*8 +: 8] = 8'd255;
         else q3_c[o*8 +: 8] = t_r[7:0];
     end else begin             // int8 co dau: -128..127
         if (t_r < -128) q3_c[o*8 +: 8] = 8'h80;
         else if (t_r > 127) q3_c[o*8 +: 8] = 8'h7f;
         else q3_c[o*8 +: 8] = t_r[7:0];
     end
     ```
  4. Lớp **sau** lớp không-ReLU phải có `signed=1`, để engine mở rộng dấu (`t_a = {in_signed & a_r[i*8+7], ...}`, dòng 136). MaxPool/GCPOOL hiện so sánh và cộng **không dấu**, nên không đặt chúng ngay sau lớp có dấu.
  5. **Python:**
     * `_conv_int`: `np.clip(y, -128, 127)` khi `relu=0`;
     * `quantize_model`: scale của lớp đó = `max|x| / 127` thay vì `/255`.

#### TH12. Đổi độ chính xác hệ số requant `M`, `S` hoặc bias

* **Bố cục 1 từ tham số** (64 bit/kênh, 16 kênh/từ 1024 bit):
  * Python `lprnet_fpga.py:442`: `(b & 0xffffffff) | (M << 32) | (S << 48)`.
  * RTL `conv_engine.v:289–247`:
    ```verilog
    q1_sum <= res + p_data[o*64 +: 32];      // bias int32
    q1_m   <= p_data[o*64+32 +: 16];         // M (khong dau)
    q1_s   <= p_data[o*64+48 +: 6];          // S
    ```
* **M 16 bit (tăng độ chính xác):** RTL **không cần sửa**. Q2 nhân `int32 × {1'b0, M}` (17 bit có dấu) nên tích < 2⁴⁷, vừa 48 bit. Chỉ sửa `_quant_mult()` (dòng 160): `S = 15 - e`, điều kiện `M >= (1 << 16)`.
* **M > 16 bit hoặc bias > 32 bit:**
  * đổi lát cắt ở dòng 245–247;
  * nới `q1_m` (dòng 99), `q2_prod` lên `32 + bit(M) + 1`, nới `t_p/t_r` (dòng 129);
  * đổi cách đóng gói trong `write_mem_files`. 64 bit/kênh là hết chỗ (32 + 16 + 6 = 54, dư 10 bit), nên M tối đa ~26 bit nếu giữ 64 bit/kênh.

#### TH13. Đổi phép tính head (chia, scale, Kfix, SH)

* **RTL `rtl/lprnet_head.v`:**
  * Chia `R_g = Kfix_g / SS_g` ở H_DIV0..2 (dòng 177–214): chia khôi phục 64 bước (1 bit/chu kỳ), bão hòa về 2³¹−1, `den == 0 → R = 0`.
  * Tích `P` (40 bit) × `R` qua 3 chu kỳ, `>>> SH`, ở H_SCL0..2 (dòng 244–264).
  * Bão hòa int32 trong `lsat` (dòng 147).
* **Python tương ứng:**
  * `run_int`: `R.append(0 if SS[g]==0 else min(Kfix//SS, 2**31-1))` và `logits += (P*R) >> SH`;
  * `quantize_model` (dòng 242–253) chọn `F`, `SH = F - L`, `Kfix = round(C * 2^F)`.
* **Bố cục ROM `hp` (64 × 64 bit):**
  * `hp[0..47] = HB` (bias × 2^L, 48 = 3 nhóm × 16 lớp);
  * `hp[48+g] = Kfix_g`;
  * `hp[52+g] = SH_g`.

  RTL đọc theo `hp_addr <= 6'd48 + g` (dòng 178) và `6'd52 + g` (dòng 183). Python ghi theo `lprnet_fpga.py:451–454`.
* **Muốn dời vị trí** (vd. khi số lớp > 48, TH14): nới `reg [63:0] hp [0:127]`, `hp_addr` (dòng 58) lên 7 bit, đặt Kfix ở `7'd112 + g`, SH ở `7'd116 + g`. Python:
  ```python
  hp  = [_hex_word([int(v)], 64) for v in hq['HB']]            # 16*ncg dong
  hp += ['0'*16] * (112 - len(hp))
  hp += [_hex_word([k], 64) for k in hq['Kfix']]
  hp += [_hex_word([s], 64) for s in hq['SH']]
  hp += ['0'*16] * (128 - len(hp))
  ```

#### TH14. Đổi số lớp ký tự (`NCLS`, hiện 38 = 37 ký tự + blank)

Gọi `ncg = ceil(NCLS/16)` là số nhóm 16 lớp (hiện 3) và `nw3 = ceil(NCLS/8)` là số từ của nhánh f3 (hiện 6).

1. **Python `lprnet_fpga.py`:**
   * `NUM_CLASSES` (dòng 29);
   * lớp conv cuối (lệnh 20) `outw = ncg`;
   * lệnh 21 `_gc(..., cw=nw3, ...)`;
   * `GC_GROUPS[3] = (56, nw3, NCLS, 1)`, và `GC_WORDS = 56 + nw3`;
   * `kidx[3] = (448, 448 + NCLS)`;
   * `hq['wq'] = np.zeros((16*ncg, GC_WORDS*8))`;
   * `hq['HB'] = np.zeros(16*ncg)`;
   * `logits = np.zeros((16*ncg, 18))`, và các vòng `range(48)`, `range(38)` trong `run_int` → `16*ncg`, `NCLS`;
   * `write_mem_files`: `for cg in range(3)` → `range(ncg)`.
2. **RTL `lprnet_head.v`:**
   * `BLANK` = `NCLS-1`, `NCLS` (dòng 51–52);
   * `GCW` (dòng 53);
   * `goff/gnw` của nhánh 3 (dòng 104);
   * điều kiện hết nhóm lớp `if (cg == 2'd2)` (dòng 277) → `ncg-1`; nếu `ncg > 4` thì nới `cg` (dòng 110) và `cls = {cg, 4'b0} + o`;
   * ROM `hp`: nếu `16*ncg > 48` thì dời Kfix/SH theo TH13.
3. **RTL `lprnet_core.v`:** `DEPTH(186)` → `ncg*GC_WORDS` (dòng 89; ≤ 256 vì `hw_addr` 8 bit) và `DEPTH` ROM trọng số/tham số (TH4).
4. **Giới hạn:** ≤ 64 lớp (chỉ số 6 bit trong `idx_flat/dec_flat`, `cls` 6 bit trong địa chỉ logits `{w, cls}`).
5. **Phần mềm và testbench:**
   * bảng ký tự (TH8);
   * PYNQ `lg = np.zeros((38, 18))`, `range(38)` (`lprnet_zcu104.py:98–100`);
   * `tb_lprnet.v`: chỉ số `exp_mem[37 + t*38 + c]` và vòng `c < 38`;
   * `make_test_vector.py`: số logits ghi ra (`38*18` dòng).

   Riêng con số 38 trong `test_set_info.mem` (`1 + MAX_IMG*38`) là `1 + 18 + 1 + 18` (nhãn + kết quả), **không** phụ thuộc số lớp.

#### TH15. Đổi số bước thời gian T (hiện 18)

T = 18 do lớp conv 1×13 cuối tạo ra. Con số này được viết cứng ở nhiều nơi:

| Nơi | Code |
|---|---|
| `lprnet_fpga.py` | `T_STEPS = 18` (dòng 31); `_gc`: `wout=18`; `_sumpool_int`: `np.zeros((C, 4, 18))`, `sw*17`; `run_int`: `range(18)`, `np.zeros((48, 18))`, `idx = [... for w in range(18)]` (dòng 382) |
| `lprnet_head.v` | `5'd18` trong `gc_raddr` (dòng 228); `w == 5'd17` (dòng 280 và 297); `reg [4:0] w` (dòng 109); `idx_flat/dec_flat [18*6-1:0]` (dòng 47–48) |
| `lprnet_core.v` | `idx_flat`, `dec_flat [18*6-1:0]` (dòng 40–41) |
| `lprnet_axi_top.v` | vòng `ii < 18` (dòng 112); `raddr[7:2] < 18` (dòng 137–138); dây `idx_flat/dec_flat` |
| `main.c` | `for (t = 0; t < 18; ...)` (dòng 68) |
| `lprnet_zcu104.py` | `range(18)` (dòng 97–100) |
| `tb_lprnet.v` | `t < 18`, `exp_mem[19+i]`, `exp_mem[37 + t*38 + c]` |
| `tb_lprnet_multi.v` | `got [0:17]`, `i < 18`, `base + 19`, `base + 20 + i`, `1 + k*38` |
| `make_test_vector.py`, `make_test_set.py` | `range(18)` và bố cục file |

* **Giới hạn:**
  * T ≤ 32 (`w` 5 bit, địa chỉ logits `{w, cls}` = 11 bit);
  * vùng đọc `0x100`/`0x200` chỉ có 64 từ (`raddr[7:2]`).
  * Nếu T > 32: nới `lg_waddr` và RAM logits (`AW(11)` → `AW(12)`, `core.v:127`), nới `logit_raddr <= s_axi_araddr[13:2]` (`axi_top.v:157`), và dời vùng logits trong bản đồ AXI.
* **RAM GC:** `4*T*GC_WORDS ≤ 8192`.

#### TH16. Đổi kích thước ảnh vào (hiện 94×24)

1. **Python:**
   * `prepare_image(size=(94, 24))` (dòng 278);
   * `run_int`: `x = np.zeros((8, 24, 94))` (dòng 339);
   * `write_image_mem`: `range(24)`, `range(94)` (dòng 474–480);
   * `make_test_set.py`: 2256 pixel/ảnh;
   * toàn bộ `hin/win` trong `OPS` (mỗi lớp tính lại theo lớp trước).
   
   Kích thước cuối phải ra **4×T** cho head. Nếu T đổi thì làm thêm TH15.
2. **Testbench:**
   * `tb_lprnet.v`: vòng nạp 2256 pixel;
   * `tb_lprnet_multi.v`: `img [0:MAX_IMG*2256-1]` (dòng 82), `k*2256` và `i < 2256`.
3. **C/PYNQ:**
   * `main.c:48` `24 * 94`;
   * `lprnet_zcu104.py:56–57` `(24, 94)`.
4. **RTL, nếu > 4096 pixel:**
   * `img_addr` 12 bit (`axi_top.v:77`, `core.v:42`).
   * Vùng ảnh `0x8000–0xFFFF` đã có sẵn 8192 từ, nên chỉ cần:
     ```verilog
     // lprnet_axi_top.v
     reg  [12:0] img_addr;                       // dong 62
     img_addr <= s_axi_awaddr[14:2];             // dong 95 (truoc: [13:2])
     // lprnet_core.v
     input  wire [12:0] img_addr,                // dong 35
     fa_waddr = {2'b00, img_addr};               // dong 161 (truoc: {3'b000, img_addr})
     ```
   * Ràng buộc: `hin*win < 16384` (mục 2) và feature map ≤ 32768 từ.

#### TH17. Đổi chuẩn hóa ảnh vào

* **Hiện tại:**
  * khi train: `x = (p − 127,5)/128` (`preprocess_float`, dòng 290);
  * phần cứng nạp `q = p − 128` bằng cách đảo bit MSB, `lprnet_core.v:200`:
    ```verilog
    fa_wdata = {40'd0, img_bgr[23:16] ^ 8'h80, img_bgr[15:8] ^ 8'h80, img_bgr[7:0] ^ 8'h80};
    ```
  * Do đó lớp 0 có `signed=1`, và `x = (q + 0,5)/128`. Phần +0,5 được bù vào bias, `lprnet_fpga.py:214`:
    ```python
    beff = beff + w.reshape(cout, -1).sum(1) * (0.5 / 128.0)
    ```
  * Python `run_int` dòng 340: `x[:3] = img - 128`.
* **Ví dụ đổi sang `x = p/255` (không dấu):**
  * bỏ `^ 8'h80` ở core;
  * `OPS[0]` `signed=0`;
  * `run_int` bỏ `- 128`;
  * `quantize_model`: `s_in = 1/255`, bỏ dòng bù 0,5;
  * `preprocess_float`: `img/255`;
  * huấn luyện lại.
* **Thứ tự kênh:** lane 0 = B, 1 = G, 2 = R (`{00,R,G,B}`), giống OpenCV. Nếu mô hình train bằng RGB thì đảo lát cắt ở dòng 162, hoặc đảo trong `write_image_mem`, C và PYNQ.

#### TH18. Đổi độ chính xác trọng số / activation (INT4, INT16…)

Ràng buộc 8 bit có ở mọi tầng:

* **Feature map:** 1 từ 64 bit = 8 kênh × 8 bit (`lprnet_fmap_ram DW(64)`).
* **Trọng số:** 1 từ 1024 bit = 16 ra × 8 vào × 8 bit (`DW(1024)`, `w_r[(o*8+i)*8 +: 8]`, `conv_engine.v:137`).
* **MAC:** `t_a` 9 bit, `t_w` 8 bit, `t_sum` 20 bit (`conv_engine.v:126–125`).
* **MaxPool / GC:** lane 8 bit; tổng 16 bit.
* **Python:**
  * `write_mem_files`: `_hex_word(lanes, 8)`;
  * lượng tử hóa: `np.clip(..., -127, 127)`, `/255`.

Ví dụ trọng số INT4 (giữ activation 8 bit):

* hoặc giữ 1024 bit/từ để chứa **16 ra × 16 vào × 4 bit** (gấp đôi kênh vào mỗi chu kỳ, nhưng phải đọc 2 từ feature map/chu kỳ);
* hoặc giữ 16×8 và giảm từ xuống 512 bit (`DW(512)`, `t_w = {{4{w[3]}}, w[3:0]}`).

Python: `_hex_word(lanes, 4)`, kẹp ±7. Đây là thay đổi lớn: nên làm từng bước và giữ `run_int` khớp ở mỗi bước.

#### TH19. Đổi độ song song MAC (hiện 16 kênh ra × 8 kênh vào = 128 MAC/chu kỳ)

Các chỗ gắn với con số 16 và 8:

| Chỗ | 16 kênh ra | 8 kênh vào |
|---|---|---|
| `conv_engine.v` | vòng `o < 16` trong `psum_c`, S6, Q1, Q2, Q3; `res/acc 16*32`; ghi **2 từ** (`wr_hi`, dòng 268–278); `coutw <= {coutg, 1'b0}` (= 2 từ/nhóm, dòng 158); `s2_oa ... + {s1_og, 1'b0}` | vòng `i < 8`; `a_r` 64 bit |
| ROM | trọng số `DW(1024)` = 16×8×8; tham số `DW(1024)` = 16×64 | |
| Python | `outw` = số nhóm 16; `write_mem_files` `range(16)`; `_conv_int` `coutg*16` | `cinw` = số từ 8; `range(8)` |
| Bộ nhớ fmap | — | `DW(64)` = 8 kênh |

Ví dụ lên **32 kênh ra** (256 MAC/chu kỳ, gấp đôi DSP):

* vòng `o < 32`;
* `w_data`/`p_data` 2048 bit (`DW(2048)` ở `core.v:100,106`; `w_r` 2048);
* ghi 4 từ mỗi nhóm (thay `wr_hi` bằng bộ đếm 2 bit);
* `coutw <= {coutg, 2'b00}`, `s2_oa <= s1_opix*coutw + {s1_og, 2'b00}`;
* Python: nhóm 32 (`range(32)`, `outw = ceil(Cout/32)`).

Dùng `report_resources.py` / báo cáo Vivado để xem DSP48E2 (XCZU7EV có 1728).

#### TH20. Thêm một loại lệnh mới (vd. AvgPool, cộng residual)

`op_type` 3 bit còn trống mã 5, 6, 7.

1. **Python:**
   * thêm hằng `AVG = 5` (dòng ~40);
   * thêm helper `_avg(...)` và dòng trong `OPS`;
   * thêm nhánh trong `run_int`;
   * thêm tên trong `names` của `write_op_rom` và mô tả `desc`.
2. **`lprnet_core.v`:**
   ```verilog
   localparam T_CONV = 3'd0, T_MAX = 3'd1, T_GC = 3'd2, T_HEAD = 3'd3, T_END = 3'd4, T_AVG = 3'd5;  // dong 63
   // C_ISSUE (dong 199-206)
   case (op_type)
       T_CONV:  conv_start <= 1'b1;
       T_MAX, T_GC: pool_start <= 1'b1;
       T_AVG:   avg_start  <= 1'b1;      // engine moi
       T_HEAD:  head_start <= 1'b1;
       default: ;
   endcase
   // eng_done: OR them avg_done
   // mux bo nho (dong 157-171): them nhanh else if (op_type == T_AVG) giong T_MAX
   // f_raddr: chon dia chi doc cua engine moi
   ```
3. **Engine mới:** theo khuôn `lprnet_pool_engine.v`:
   * pipeline S1..S6;
   * `done` khi `busy && !pipe_busy && !start`;
   * đọc bộ nhớ có trễ 1 chu kỳ.
4. **Không cần engine mới** nếu tận dụng được pool engine. Ví dụ AvgPool = GCPOOL nhưng ghi về buffer A/B (thêm `out_wdata_avg`, chia cho diện tích bằng phép nhân + dịch). Khi đó nối `pool_start` cho cả `T_AVG` và chọn dữ liệu ghi trong mux.

#### TH21. Đổi kiểu bộ nhớ (URAM ↔ BRAM ↔ LUTRAM)

* **Sửa ở đâu:** thuộc tính tổng hợp trong `rtl/lprnet_mem.v`:
  * dòng 23 `(* ram_style = "ultra" *)` cho buffer A/B → `"block"` nếu không dùng URAM;
  * dòng 45 `(* rom_style = "block" *)` cho ROM;
  * dòng 68 `(* ram_style = "block" *)` cho RAM GC/logits → `"distributed"` cho RAM nhỏ.
* **Chức năng không đổi**, nếu vẫn giữ đọc đồng bộ trễ **1 chu kỳ**. Mọi engine đều giả định trễ 1 chu kỳ.
* Nếu bật thanh ghi đầu ra (trễ 2 chu kỳ, cho tần số cao hơn), phải thêm 1 tầng pipeline trước S4b của conv engine và trước S5 của pool engine, đồng thời dời `rwait` (`axi_top.v:158`) cho RAM logits.
* Ước lượng: buffer A/B = 2 × 32768 × 64 bit = 4 Mb. Chuyển sang BRAM tốn khoảng 128 BRAM36 (XCZU7EV có 312).

#### TH22. Đổi giải mã đầu ra (CTC)

* **Hiện tại:** CTC greedy (bỏ lặp, bỏ blank) chạy trong phần cứng.
  * RTL: H_CTC, `rtl/lprnet_head.v:351–300`:
    ```verilog
    if (cur_idx != prev && cur_idx != BLANK) begin
        dec_flat[dec_len*6 +: 6] <= cur_idx;
        dec_len <= dec_len + 5'd1;
    end
    ```
  * Python tương ứng: cuối `run_int` (dòng 381–389).
* **Beam search, hoặc ràng buộc định dạng biển số:** không nên làm bằng phần cứng. Phần mềm đọc ma trận logits ở vùng `0x2000` (địa chỉ `0x2000 + (t*64 + c)*4`), rồi giải mã trên ARM. PYNQ đã có tùy chọn `--logits` (`lprnet_zcu104.py:172`).
* **Argmax hòa nhau:** phần cứng lấy lớp có chỉ số nhỏ nhất (so sánh `lsat > best`, dòng 271), giống `np.argmax`. Nếu đổi quy tắc thì sửa cả hai.

### Mức 3: sửa giao tiếp / hệ thống

**Bản đồ thanh ghi hiện tại** (offset từ `0xA000_0000`):

| Offset | R/W | Nội dung | RTL (`lprnet_axi_top.v`) |
|---|---|---|---|
| `0x0000` | W | bit0 = start | dòng 97 |
| `0x0004` | R | `{done, busy}` | dòng 141 |
| `0x0008` | R | số chu kỳ lần chạy cuối | dòng 142 |
| `0x000C` | R | `dec_len` | dòng 143 |
| `0x0010` | R | ID `0x4C505231` ("LPR1") | dòng 144 |
| `0x0100 + 4i` | R | ký tự thứ i | dòng 137 |
| `0x0200 + 4t` | R | argmax tại bước t | dòng 138 |
| `0x2000 + 4(t*64+c)` | R | logit int32 | dòng 136 |
| `0x8000 + 4p` | W | pixel p = `{00,R,G,B}` | dòng 93–96 |

Trong C (`main.c:19–28`) và PYNQ (`lprnet_zcu104.py:37–39`), các hằng `REG_*` phải giống bảng này.

#### TH23. Đổi địa chỉ nền của bộ tăng tốc

* `vivado/create_project.tcl:77–78`:
  ```tcl
  set_property range  64K          $seg
  set_property offset 0xA0000000   $seg
  ```
* `sw/baremetal/main.c:19` `#define LPRNET_BASE 0xA0000000u`. Sau khi export `.xsa` mới, có thể dùng `XPAR_..._BASEADDR` trong `xparameters.h`.
* `sw/pynq/lprnet_zcu104.py:39` `DEFAULT_BASE = 0xA0000000` (hoặc truyền tham số `--base`).
* Testbench không phụ thuộc địa chỉ nền (dùng offset).
* **Nếu `range` > 64K:** nới `s_axi_awaddr/araddr` từ `[15:0]` (dòng 27, 38) và sửa các phép so sánh địa chỉ (dòng 93, 97, 136–144).

#### TH24. Thêm hoặc đổi thanh ghi AXI

Ví dụ thêm thanh ghi cấu hình ghi/đọc được ở `0x0014` và thanh ghi phiên bản ở `0x0018`.

```verilog
// lprnet_axi_top.v - khai bao
reg [31:0] cfg_reg;

// kenh ghi (sau dong 97-98)
end else if (s_axi_awaddr[15:2] == 14'd0) begin
    start <= s_axi_wdata[0];
end else if (s_axi_awaddr[15:2] == 14'd5) begin      // 0x14
    cfg_reg <= s_axi_wdata;
end

// kenh doc (trong case, dong 139-146)
8'h14:   s_axi_rdata <= cfg_reg;
8'h18:   s_axi_rdata <= 32'h0001_0000;               // phien ban 1.0
```

* Nhớ reset `cfg_reg` trong nhánh `if (rst)` (dòng 81–82).
* **Kéo theo:**
  * thêm `#define REG_CFG 0x0014u` (`main.c`);
  * thêm `REG_CFG = 0x14` (PYNQ);
  * nếu cần, thêm `axi_write(16'h0014, ...)` trong testbench.
* **Đổi offset vùng** `0x100/0x200/0x2000/0x8000`:
  * RTL dòng 93, 129, 136–138;
  * `REG_DEC`, `REG_IDX`, `REG_LOGIT`, `REG_IMG` trong C/PYNQ;
  * các hằng `16'h0100`, `16'h0200`, `16'h2000`, `16'h8000` trong 2 testbench.
* **Lưu ý:** `WSTRB` hiện **bị bỏ qua** (mọi lần ghi coi như ghi đủ 32 bit). Nếu phần mềm ghi byte/half-word thì phải dùng `s_axi_wstrb` khi cập nhật thanh ghi.

#### TH25. Dùng ngắt thay cho vòng chờ (polling)

* **Hiện tại:**
  * `assign irq_done = done;` (`axi_top.v:93`), nối vào `pl_ps_irq0` (`create_project.tcl:72`);
  * `done` giữ mức 1 tới lần `start` sau (`core.v:243`);
  * C và PYNQ đang **polling** `REG_STATUS & 2` (`main.c:53`, `lprnet_zcu104.py:88`).
* **Vấn đề:** ngắt mức không tự xóa, nên ISR sẽ bị gọi liên tục. Nên thêm cờ "chờ xử lý" xóa bằng ghi 1 (W1C):
  ```verilog
  reg irq_pend, done_d;
  assign irq_done = irq_pend;
  always @(posedge clk) begin
      if (rst) begin irq_pend <= 1'b0; done_d <= 1'b0; end
      else begin
          done_d <= done;
          if (done && !done_d) irq_pend <= 1'b1;                       // canh len cua done
          else if (s_axi_awvalid && s_axi_wvalid && !s_axi_awready && !s_axi_bvalid &&
                   s_axi_awaddr[15:2] == 14'd1 && s_axi_wdata[1]) irq_pend <= 1'b0;   // ghi 0x04 bit1 = xoa
      end
  end
  ```
  Đọc `0x04` có thể trả thêm `irq_pend` ở bit 2.
* **C (Vitis):**
  * dùng `XScuGic`; ID ngắt của `pl_ps_irq0` trên ZynqMP là 121;
  * kiểm tra trong `xparameters.h` (`XPAR_FABRIC_..._INTR`);
  * ISR ghi `wr(REG_STATUS, 2u)` để xóa.
* **PYNQ:** `pynq.Interrupt('lprnet_0/irq_done')` cùng `await intr.wait()`, cần file `.hwh` đi kèm bitstream.

#### TH26. Sửa kênh ghi AXI cho đúng chặt chẽ chuẩn

* **Hiện tại** (`axi_top.v:111–92`): `BVALID` được bật **cùng chu kỳ** với `AWREADY/WREADY`. Chuẩn AXI yêu cầu slave chỉ bật `BVALID` **sau khi** cả hai handshake AW và W đã hoàn tất.
* Mô phỏng vẫn đúng, vì testbench chờ `awready && wready` rồi mới chờ `bvalid`. Interconnect thực tế thường cũng chấp nhận.
* Nếu muốn chắc chắn, hoặc khi gắn AXI Protocol Checker, hãy dời `BVALID` 1 chu kỳ:
  ```verilog
  reg wr_busy;
  // reset: wr_busy <= 1'b0;
  s_axi_awready <= 1'b0;
  s_axi_wready  <= 1'b0;
  if (s_axi_awready) s_axi_bvalid <= 1'b1;                       // sau khi handshake xong
  if (s_axi_bvalid && s_axi_bready) begin s_axi_bvalid <= 1'b0; wr_busy <= 1'b0; end
  if (s_axi_awvalid && s_axi_wvalid && !s_axi_awready && !wr_busy) begin
      s_axi_awready <= 1'b1;
      s_axi_wready  <= 1'b1;
      wr_busy       <= 1'b1;
      // giai ma dia chi giu nguyen nhu dong 93-99
  end
  ```
* **Kênh đọc** đã đúng: `RVALID` bật sau `ARREADY` 2 chu kỳ chờ RAM logits (`rwait`, dòng 130).
* Sau khi sửa, chạy lại cả 2 testbench. Task `axi_write` trong testbench đã chờ `bvalid` đúng cách, nên không cần sửa testbench.

#### TH27. Nạp ảnh nhanh hơn (AXI DMA / AXI4-Stream) và đổi tần số clock

**a) Nạp ảnh qua stream.** Hiện tại có 2256 lần ghi AXI4-Lite đơn lẻ. PYNQ đã ghi khối qua `mmio.array` (`lprnet_zcu104.py:81–84`), nhưng mỗi pixel vẫn là 1 giao dịch.

Muốn nhanh hơn thì thêm cổng AXI4-Stream slave vào `lprnet_axi_top.v` và nối với AXI DMA (MM2S) trong block design:

```verilog
input  wire [31:0] s_axis_tdata,
input  wire        s_axis_tvalid,
output wire        s_axis_tready,
input  wire        s_axis_tlast,
// ...
reg [11:0] st_cnt;
assign s_axis_tready = !busy;                  // chi nhan anh khi core ranh
always @(posedge clk) begin
    if (rst) st_cnt <= 12'd0;
    else if (s_axis_tvalid && s_axis_tready) begin
        st_cnt <= s_axis_tlast ? 12'd0 : st_cnt + 12'd1;
    end
end
// gop voi duong ghi AXI-Lite: img_we/img_addr/img_bgr lay tu stream khi co tvalid&&tready
```

* `busy` đã có sẵn trong `lprnet_axi_top.v` (dây nối từ core, dòng 59), dùng trực tiếp được.
* `create_project.tcl`: thêm IP `axi_dma` (tắt S2MM), nối `M_AXI_MM2S` vào cổng HP của PS, nối `M_AXIS_MM2S` vào cổng stream mới.
* C: `XAxiDma_SimpleTransfer(&dma, (UINTPTR)buf, 2256*4, XAXIDMA_DMA_TO_DEVICE)`, và nhớ `Xil_DCacheFlushRange`.
* PYNQ: `dma.sendchannel.transfer(buf)`.

**b) Đổi tần số clock PL** (hiện 100 MHz):

* `create_project.tcl:61` `CONFIG.PSU__CRL_APB__PL0_REF_CTRL__FREQMHZ {100}`;
* `main.c:65` `cyc / 100u` (đổi µs theo MHz mới);
* PYNQ (phần tính thời gian);
* testbench `always #5 clk = ~clk;` (dòng 17) và các phép chia `/ 100000.0` khi in ms.
* Trước khi tăng tần số, xem báo cáo timing sau implementation. Đường dài nhất thường là `psum_c` (128 phép nhân + cộng cây), Q2 (nhân 32×17) và H_SCL (nhân 40×33). Code đã tách các tầng này thành nhiều chu kỳ. Muốn tăng thêm thì chèn thanh ghi giữa S4b và S5 (cộng cây 8 tích) và cập nhật các cờ `v/f/l` tương ứng.

---

## 5. Gỡ lỗi khi RTL ≠ Python

1. **Chạy `tb_lprnet` với 1 ảnh.** Nó in tối đa 10 logit sai (`[TB] SAI logit t=.. c=..`).
   * Nếu chỉ logits sai, còn argmax đúng: lỗi nằm ở head, tức chia, scale hoặc `hp`.
   * Nếu tất cả đều sai: lỗi nằm ở backbone.
2. **Tìm lệnh sai đầu tiên:**
   * `run_int(q, img)['trace']` trả về feature map sau từng lệnh CONV/MAXPOOL, theo đúng thứ tự `OPS`.
   * Trong waveform (`vivado -mode gui -source sim_only.tcl`), theo dõi `u_core.op_idx` và nội dung `u_fmap_a.mem` / `u_fmap_b.mem` khi `op_idx` tăng.
   * Bố cục bộ nhớ là `[h][w][c/8]`: địa chỉ `(h*W + w)*cinw + c//8`, lane `c%8`.
3. **Các lỗi hay gặp:**
   * quên chạy `gen_op_rom.py` sau khi sửa `OPS`;
   * `DEPTH` ROM không khớp số dòng `.mem` (Vivado cảnh báo `$readmemh` thiếu hoặc thừa dòng);
   * `.mem` cũ còn trong project mô phỏng: xóa `vivado/lprnet_sim/`;
   * đổi số học RTL mà quên `run_int`;
   * đổi `OPS` mà quên `gscale`/`kidx` (TH5, TH9);
   * tràn bit ẩn: chạy `check_limits.py`.
4. **Nghi lỗi tràn int32** ở bộ cộng dồn: `_conv_int` có `assert np.abs(acc).max() < (1 << 31)`. Nếu assert bật khi chạy `export_fpga.py` thì giảm scale đầu vào hoặc tách lớp.

---

## 6. Ma trận: trường hợp ↔ file phải sửa

Ký hiệu: ● bắt buộc sửa; ○ chỉ chạy lại script, file tự sinh; – không đụng.

| TH | `OPS`/Python | `op_rom.v` | `.mem` | `core.v` | conv | pool | head | `axi_top.v` | TB | C/PYNQ | tcl |
|-------------------|------|-----|-----|------|-----|-----|-----|------|-----|------|-----|
| 1 Huấn luyện lại | – | – | ○ | – | – | – | – | – | ○ | ○ (test_image.h) | build lại |
| 2 Calibration | ● tham số | – | ○ | – | – | – | – | – | ○ | – | build lại |
| 3 Ảnh test, MAX_IMG | ● | – | ○ test | – | – | – | – | – | ● | – | – |
| 4 Số kênh | ● | ○ | ○ | ● DEPTH | – | – | – | – | ○ | – | build lại |
| 5 Thêm/bớt lớp | ● +gscale | ○ | ○ | ● DEPTH (+op_idx) | – | – | – | – | ○ | – | build lại |
| 6 Kernel/padding | ● | ○ | ○ | ● DEPTH | – | – | – | – | ○ | – | build lại |
| 7 MaxPool | ● | ○ | ○ | ● nếu đổi ocw | – | ● nếu sd mới | – | – | ○ | – | – |
| 8 Bảng ký tự | ● CHARS | – | – | – | – | – | – | – | ● ch() | ● | – |
| 9 Nhánh GC | ● | ○ | ○ | ● DEPTH | – | ● nếu cửa sổ > 257 | ● goff/gnw/GCW | – | ○ | – | – |
| 10 Stride conv | ● | ○ | ○ | ● | ● | – | – | – | ○ | – | – |
| 11 ReLU/có dấu | ● +write_op_rom | ○ | ○ | ● | ● | – | – | – | ○ | – | – |
| 12 M/S/bias | ● | – | ○ | – | ● (nếu > 16 bit) | – | – | – | ○ | – | – |
| 13 Head chia/scale | ● | – | ○ | – | – | – | ● | – | ○ | – | – |
| 14 Số lớp | ● | ○ | ○ | ● DEPTH | – | – | ● | – | ● | ● | – |
| 15 Số bước T | ● | ○ | ○ | ● | – | – | ● | ● | ● | ● | – |
| 16 Kích thước ảnh | ● | ○ | ○ | ● nếu > 4096 px | – | – | – | ● nếu > 4096 px | ● | ● | – |
| 17 Chuẩn hóa vào | ● | ○ | ○ | ● | – | – | – | – | ○ | ● nếu đổi thứ tự kênh | – |
| 18 INT4/INT16 | ● | – | ○ | ● DW | ● | ● | ● | – | ○ | – | – |
| 19 Độ song song | ● | – | ○ | ● DW | ● | – | – | – | ○ | – | – |
| 20 Lệnh mới | ● | ○ | – | ● | (engine mới) | (có thể) | – | – | ○ | – | – |
| 21 Kiểu bộ nhớ | – | – | – | – | – | – | – | – | – | – | – (`lprnet_mem.v`) |
| 22 Giải mã CTC | ● | – | – | – | – | – | ● | – | ○ | ● nếu giải mã ở SW | – |
| 23 Địa chỉ nền | – | – | – | – | – | – | – | ● nếu > 64K | – | ● | ● |
| 24 Thanh ghi | – | – | – | – | – | – | – | ● | ● | ● | – |
| 25 Ngắt | – | – | – | – | – | – | – | ● | – | ● | (đã nối) |
| 26 Chuẩn AXI | – | – | – | – | – | – | – | ● | – | – | – |
| 27 DMA / clock | – | – | – | – | – | – | – | ● | ● clock | ● | ● |
