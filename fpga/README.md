# LPRNet trên FPGA ZCU104 (Verilog)

Thư mục này chứa bộ tăng tốc phần cứng viết bằng **Verilog-2001** cho đúng model LPRNet trong repo
(`LPRNet.py`, trọng số `weights_vn_100epochs_1batch/Best_LPRNet_model.pth`, 38 lớp ký tự gồm cả `Đ`).
Toàn bộ mạng (backbone + global context + container + mean + argmax + giải mã CTC) chạy trên PL.
ARM (PS) chỉ ghi ảnh biển số **đã cắt** vào PL qua AXI4-Lite và đọc chuỗi kết quả.

```
 ảnh biển số đã cắt ──► (PS: ghép 2 dòng, resize 94x24, BGR) ──AXI4-Lite──► lprnet_axi_top (PL, 100 MHz)
                                                                            │  conv / maxpool / global-context
                                                                            ▼
                                     chuỗi biển số, argmax 18 bước, logits 38x18  ◄── đọc qua AXI4-Lite
```

> Giải thích chi tiết từng file Verilog/Python: xem [`GIAI_THICH_CODE.md`](GIAI_THICH_CODE.md).
>
> Muốn sửa code (đổi kiến trúc, số học, giao tiếp…) thì sửa ở đâu: xem [`HUONG_DAN_SUA_CODE.md`](HUONG_DAN_SUA_CODE.md) (27 trường hợp, kèm số dòng).
>
> Chạy mô phỏng **trên giao diện Vivado** (từng testbench, full model 1 ảnh và nhiều ảnh): xem [`HUONG_DAN_MO_PHONG_GUI.md`](HUONG_DAN_MO_PHONG_GUI.md).
>
> Chạy mô phỏng, xuất hình sơ đồ RTL trên Vivado, tạo bitstream/`.xsa` và nạp board bằng Vitis (từng bước bấm trên giao diện): xem [`HUONG_DAN_VIVADO_VITIS.md`](HUONG_DAN_VIVADO_VITIS.md).
>
> Testbench riêng cho từng module, cách chạy trên Vivado và đọc kết quả (monitor, waveform): xem [`tb/HUONG_DAN_TESTBENCH.md`](tb/HUONG_DAN_TESTBENCH.md).

## 1. Cấu trúc thư mục

| Đường dẫn | Nội dung |
|---|---|
| `rtl/lprnet_axi_top.v` | Top AXI4-Lite (đưa vào Block Design của Vivado) |
| `rtl/lprnet_core.v` | Bộ điều khiển tuần tự + bộ nhớ + nối các engine |
| `rtl/lprnet_conv_engine.v` | Engine tích chập tổng quát: 16 kênh ra × 8 kênh vào = 128 MAC/chu kỳ, requant int32→uint8 |
| `rtl/lprnet_pool_engine.v` | MaxPool3d (lấy kênh cách `sd`) và tổng cửa sổ AvgPool cho global context |
| `rtl/lprnet_head.v` | Chuẩn hoá `f/mean(f²)`, conv 1×1 container, mean theo H, argmax, giải mã CTC |
| `rtl/lprnet_op_rom.v` | Bảng 24 lệnh (layer) – **sinh tự động** từ Python |
| `rtl/lprnet_mem.v` | RAM/ROM (URAM cho feature map, BRAM cho trọng số) |
| `tb/tb_lprnet.v` | Testbench: nạp ảnh qua AXI, chạy, so sánh bit-exact với Python |
| `tb/tb_lprnet_multi.v` | Testbench nhiều ảnh: tính độ chính xác theo nhãn (mục 5.3) |
| `python/lprnet_fpga.py` | Mô hình số nguyên **bit-exact** với RTL + lượng tử hoá + xuất `.mem` |
| `python/export_fpga.py` | Lượng tử hoá `.pth` → các file `.mem` trong `mem/` |
| `python/make_test_vector.py` | Ảnh đã cắt → `test_image.mem`, `test_expected.mem`, `sw/baremetal/test_image.h` |
| `python/gen_op_rom.py` | Sinh lại `rtl/lprnet_op_rom.v` |
| `python/make_test_set.py` | Thư mục ảnh → dữ liệu cho testbench nhiều ảnh (`test_set_*.mem`) |
| `python/make_synthetic_plates.py` | Tạo ảnh biển số giả (chỉ để thử luồng khi chưa có dữ liệu) |
| `../run_logger.py` | Ghi log mỗi lần chạy script Python vào `logs/` (mục 9) |
| `mem/` | Trọng số đã lượng tử hoá (`lprnet_*.mem`), ảnh test và kết quả mong đợi |
| `vivado/create_project.tcl` | Tạo project Vivado + Block Design ZCU104 (+ build nếu thêm `-tclargs build`) |
| `vivado/build.tcl` | Synthesis → Implementation → Bitstream → `.bit/.hwh/.xsa` |
| `vivado/sim_only.tcl` | Project nhỏ chỉ để mô phỏng bằng Vivado Simulator |
| `sim/run_iverilog.sh` | Mô phỏng bằng Icarus Verilog (miễn phí) |
| `sw/pynq/lprnet_zcu104.py` | Chạy trên board bằng PYNQ: đọc ảnh jpg/png bất kỳ |
| `sw/baremetal/main.c` | Chạy trên board bằng Vitis bare-metal (ảnh nhúng trong `test_image.h`) |
| `sw/baremetal_uart/main_uart.c` | Bare-metal nhận ảnh qua UART từ máy tính, trả kết quả |
| `sw/uart/lprnet_uart.py` | Script máy tính gửi ảnh qua UART, tính độ chính xác, ghi CSV thời gian/cảm biến từng ảnh |
| `python/report_resources.py` | Đọc báo cáo tài nguyên/công suất của Vivado, in bảng tóm tắt (mục 10) |

## 2. Kiến trúc phần cứng

### 2.1 Các lệnh (layer) mà bộ điều khiển chạy

| # | Lệnh | Kích thước ra | Ghi chú |
|---|---|---|---|
| 0 | CONV 3×3, 3→64 (+BN+ReLU) | 64×22×92 | ảnh vào int8 (`p-128`) |
| 1 | GCPOOL nhánh 0 (AvgPool 5×5/5) | 64×4×18 | → bộ nhớ global context |
| 2 | MAXPOOL (1,3,3)/(1,1,1) | 64×20×90 | |
| 3–6 | small_basic_block 64→128 (+BN+ReLU) | 128×20×90 | 4 conv: 1×1, 3×1, 1×3, 1×1 |
| 7 | GCPOOL nhánh 1 (5×5/5) | 128×4×18 | |
| 8 | MAXPOOL (1,3,3)/(2,1,2) | 64×18×44 | lấy kênh chẵn |
| 9–12 | small_basic_block 64→256 | 256×18×44 | |
| 13–16 | small_basic_block 256→256 | 256×18×44 | |
| 17 | GCPOOL nhánh 2 (AvgPool (4,10)/(4,2)) | 256×4×18 | |
| 18 | MAXPOOL (1,3,3)/(4,1,2) | 64×16×21 | lấy kênh cách 4 |
| 19 | CONV 1×4, 64→256 (+BN+ReLU) | 256×16×18 | |
| 20 | CONV 13×1, 256→38 (+BN+ReLU) | 38×4×18 | |
| 21 | GCPOOL nhánh 3 (không pool) | 38×4×18 | |
| 22 | HEAD | 38×18 logits | chuẩn hoá, conv 1×1, mean H, argmax, CTC |

Dropout bị bỏ (chế độ eval). BatchNorm được gộp vào conv đứng trước (với `small_basic_block` thì gộp vào conv 1×1 cuối khối – hợp lệ vì giữa chúng không có phi tuyến).

### 2.2 Số học (int8)

* Trọng số conv: int8 đối xứng theo từng kênh ra. Activation: uint8 theo từng lớp (sau ReLU luôn ≥ 0).
* Ảnh vào: phần cứng tự tính `q = p − 128`; giá trị thật `(q+0.5)/128` = `(p−127.5)·0.0078125` như lúc train (phần `+0.5` gộp vào bias).
* Requant: `out = clamp(((acc + bias)·M + 2^(S−1)) >>> S, 0, 255)` – `M` 15 bit, `S` theo từng kênh.
* Global context: vì conv 1×1 container là tuyến tính nên
  `logit[c,w] = b[c] + Σ_g K_g/SS_g · Σ_h Σ_k W[c,k]·A_g[k,h,w]`, với `A_g` là tổng cửa sổ (số nguyên) và
  `SS_g = Σ A_g²`. Phần cứng dùng 4 phép chia 64/48 bit (`R_g = Kfix_g / SS_g`) – đúng ý nghĩa
  `f / mean(f²)` theo **từng ảnh**.
* Mô hình Python `python/lprnet_fpga.py::run_int()` làm **y hệt** từng bước trên, testbench kiểm tra RTL khớp
  bit-exact với nó (logits, argmax, chuỗi).

### 2.3 Hiệu năng & tài nguyên (ước lượng)

* ~1,62 triệu chu kỳ / ảnh → **≈ 16 ms @ 100 MHz** (chỉ phần PL; thời gian ghi ảnh qua AXI-Lite tính riêng).
* Bộ nhớ: 2 feature map 32768×64 bit (16 URAM), trọng số 2692×1024 bit + head (~100 BRAM36),
  global context 4464×128 bit, logits 1152×32 bit. XCZU7EV có 312 BRAM36 + 96 URAM → dư nhiều.
* Phép nhân: 128 MAC 8×9 bit cho conv, 128 MAC 8×16 bit cho head, 16 nhân 32×16 cho requant.

## 3. Bước 1 – Lượng tử hoá model và xuất trọng số (trên PC)

Cài đặt: `pip install torch numpy opencv-python imutils`

> **Quan trọng:** các file trong `mem/` hiện tại được calibration bằng **ảnh biển số giả** (do repo không có dữ liệu),
> chỉ để kiểm tra luồng chạy. Bạn hãy chạy lại bước này với **ảnh train thật** để có độ chính xác tốt.

```bash
cd fpga/python
python export_fpga.py --weights ../../weights_vn_100epochs_1batch/Best_LPRNet_model.pth \
       --calib_dir <thư mục ảnh train> --num_calib 300 \
       --eval_dir <thư mục ảnh test> --out_dir ../mem
```

Script in ra: ngưỡng activation từng lớp, tham số head, và nếu có `--eval_dir` thì in
độ chính xác **float (PyTorch)** và **int8 (= kết quả FPGA)** trên tập test (nhãn lấy từ tên file như các script khác của repo).
Có thể thử `--percentile 100` (dùng max) hoặc `99.99` rồi chọn cái cho độ chính xác int8 tốt nhất.

Mỗi lần export lại thì phải **build lại bitstream** (trọng số nằm trong BRAM của bitstream).
Nếu sửa bảng `OPS` trong `lprnet_fpga.py` thì chạy `python gen_op_rom.py` để sinh lại `rtl/lprnet_op_rom.v`.

## 4. Bước 2 – Tạo dữ liệu test từ một ảnh biển số đã cắt

```bash
cd fpga/python
python make_test_vector.py --image <ảnh_biển_số.jpg>
```

Script xử lý giống hệt lúc train (ghép biển 2 dòng thành 1 dải, resize 94×24, giữ thứ tự BGR của OpenCV), in ra kết quả của
model float và model số nguyên, rồi ghi:
* `mem/test_image.mem` – 2256 pixel `{00,R,G,B}` cho testbench,
* `mem/test_expected.mem` – kết quả mong đợi (argmax, chuỗi, logits),
* `sw/baremetal/test_image.h` – ảnh dạng mảng C cho chương trình bare-metal.

## 5. Bước 3 – Mô phỏng

### 5.1 Vivado Simulator (xsim)

```bash
cd fpga/vivado
vivado -mode batch -source sim_only.tcl      # chạy và in kết quả ra console
vivado -mode gui   -source sim_only.tcl      # mở GUI để xem waveform
```
Hoặc trong project đầy đủ (mục 6): **Flow Navigator → Run Simulation → Run Behavioral Simulation** (top mô phỏng là `tb_lprnet`,
các file `.mem` đã được add vào project nên Vivado tự chép vào thư mục mô phỏng).

Kết quả mong đợi trên console (mất khoảng 0,5–2 phút vì mô phỏng ~1,6 triệu chu kỳ):
```
[TB] ID = 4c505231
[TB] Nap anh 94x24 (2256 pixel) qua AXI ...
[TB] Xong sau 16xxxxx chu ky (16.xx ms @100 MHz)
[TB] BIEN SO = ...
[TB] argmax: ...
[TB] PASS: logits/argmax/chuoi khop bit-exact voi mo hinh Python
```
Muốn xem waveform: trong GUI thêm tín hiệu `tb_lprnet/dut/u_core/op_idx`, `.../u_conv/*`… trước khi `run all`
(hoặc giảm thời gian bằng cách chỉ quan sát vài lớp đầu).

### 5.2 Icarus Verilog (tuỳ chọn, miễn phí)

```bash
./fpga/sim/run_iverilog.sh
```

### 5.3 Mô phỏng NHIỀU ẢNH và tính độ chính xác

Testbench `tb/tb_lprnet_multi.v` chạy lần lượt N ảnh qua AXI (giống chạy thật), so chuỗi RTL đọc ra với **nhãn trong tên file**
và in độ chính xác (đúng bao nhiêu ảnh / tổng số ảnh), đồng thời kiểm tra RTL có khớp mô hình Python không.

1. Tạo dữ liệu (tối đa 128 ảnh = `MAX_IMG`; mỗi ảnh mô phỏng mất khoảng 20–40 giây, 128 ảnh khoảng 40–70 phút):
   ```bash
   cd fpga/python
   ```
   ```bash
   python make_test_set.py --image_dir <thư mục ảnh test đã cắt> --num 10
   ```
   Script in luôn độ chính xác *mong đợi* (mô hình số nguyên – RTL phải ra đúng số này) và ghi
   `mem/test_set_image.mem`, `mem/test_set_info.mem`, `mem/test_set_names.txt` (bảng số thứ tự ↔ tên file).
2. Chạy mô phỏng:
   * Vivado: `vivado -mode batch -source sim_only.tcl -tclargs multi` (trong `fpga/vivado`).
     Trong project đầy đủ: chuột phải `tb_lprnet_multi` trong *Simulation Sources* → **Set as Top** → Run Simulation.
   * Icarus: `./fpga/sim/run_iverilog.sh multi`
3. Kết quả:
   ```
   [MULTI] 0: RTL=30A12345  NHAN=30A12345  DUNG  (khop Python)  | dung 1/1
   [MULTI] 1: RTL=51F1234   NHAN=51F12345  SAI   (khop Python)  | dung 1/2
   ...
   [MULTI] Do chinh xac       : 9/10 = 90.00 %
   [MULTI] RTL khop mo hinh Python: 10/10
   ```
   Cảnh báo `$readmemh ... Not enough words in the file` là bình thường (mảng trong testbench dành sẵn cho 128 ảnh,
   file chỉ chứa N ảnh).

## 6. Bước 4 – Tạo project Vivado và build bitstream cho ZCU104

Yêu cầu: Vivado 2022.1 trở lên (script viết theo API Tcl chuẩn, **chưa được chạy thử trên Vivado thật** – phần RTL đã được kiểm tra bằng mô phỏng) có cài board file ZCU104
(Vivado → Tools → Settings → Board Repository / Xilinx Board Store).

```bash
cd fpga/vivado
vivado -mode batch -source create_project.tcl -tclargs build
```
Script sẽ:
1. Tạo project `vivado/lprnet_zcu104` với part `xczu7ev-ffvc1156-2-e` (board ZCU104),
2. Tạo Block Design: **Zynq UltraScale+ MPSoC** (preset ZCU104, `pl_clk0` = 100 MHz, `M_AXI_HPM0_FPD`, `pl_ps_irq0`)
   → AXI SmartConnect → `lprnet_axi_top` (module reference), địa chỉ **0xA000_0000**, 64 KB,
3. Synthesis, Implementation, tạo bitstream, rồi chép ra `vivado/output/`:
   `lprnet.bit`, `lprnet.hwh` (cho PYNQ), `lprnet_zcu104.xsa` (cho Vitis), báo cáo timing/tài nguyên/công suất.

Bỏ `-tclargs build` nếu chỉ muốn tạo project rồi mở GUI (`vivado vivado/lprnet_zcu104/lprnet_zcu104.xpr`)
và tự bấm **Generate Bitstream**, sau đó **File → Export → Export Hardware (include bitstream)**.

Kiểm tra `output/timing_summary.rpt`: WNS phải ≥ 0. Nếu âm, giảm clock PL
(`CONFIG.PSU__CRL_APB__PL0_REF_CTRL__FREQMHZ` trong `create_project.tcl`, ví dụ 75) rồi build lại.

## 7. Bước 5 – Chạy thật trên board ZCU104

### Cách A – PYNQ (khuyên dùng: đưa ảnh jpg/png bất kỳ)

1. Ghi image PYNQ cho ZCU104 (http://www.pynq.io/boards.html) vào thẻ SD, đặt switch SW6 boot từ SD, cắm mạng, bật board.
2. Chép lên board (ví dụ `scp` vào `/home/xilinx/lprnet/`): `vivado/output/lprnet.bit`, `vivado/output/lprnet.hwh`
   (2 file **cùng tên**), `sw/pynq/lprnet_zcu104.py`, `sw/pynq/run_logger.py` và các ảnh biển số đã cắt.
3. Trên board:
   ```bash
   cd /home/xilinx/lprnet
   sudo python3 lprnet_zcu104.py --image 30A12345.jpg
   sudo python3 lprnet_zcu104.py --image_dir ./test          # cả thư mục, tính độ chính xác nếu tên file là nhãn
   sudo python3 lprnet_zcu104.py --image 30A12345.jpg --logits   # in thêm ma trận logits 38x18
   ```
   Kết quả in ra phải giống `python make_test_vector.py --image ...` trên PC (mô hình số nguyên).

### Cách B – Vitis bare-metal (ảnh nhúng sẵn trong chương trình)

1. `python make_test_vector.py --image <ảnh>` để tạo `sw/baremetal/test_image.h`.
2. Vitis: **Create Platform** từ `vivado/output/lprnet_zcu104.xsa` (OS standalone, `psu_cortexa53_0`),
   tạo **Application "Hello World"** trên platform đó, thay `helloworld.c` bằng `sw/baremetal/main.c`,
   chép `test_image.h` vào thư mục `src`.
3. Đặt SW6 về chế độ **JTAG boot**, cắm cáp USB JTAG/UART, mở terminal 115200 baud (cổng UART thứ nhất),
   **Run As → Launch Hardware**. Terminal in ra:
   ```
   === LPRNet tren FPGA ZCU104 ===
   Bien so  : 30A12345
   Mong doi : 30A12345 (mo hinh so nguyen tren PC) -> KHOP
   18 vi tri: 3-0A-1-2-34-5---- (truoc khi giai ma CTC)
   Thoi gian PL: 16xxxxx chu ky = 16xxx us @100MHz
   ```

### Cách C – Gửi ảnh từ máy tính qua UART (không cần PYNQ, không cần mạng)

Cổng USB-UART của ZCU104 nối vào **UART0 của PS (ARM)**, không nối trực tiếp vào PL. Vì vậy chương trình bare-metal
`sw/baremetal_uart/main_uart.c` chạy trên ARM làm cầu nối: nhận ảnh từ UART → ghi vào bộ tăng tốc qua AXI → gửi kết quả về.

1. **Trên board (Vitis):** tạo platform + application "Hello World" như Cách B, nhưng thay `helloworld.c` bằng
   `sw/baremetal_uart/main_uart.c` (không cần `test_image.h`). Đặt board ở JTAG boot, **Run As → Launch Hardware**.
   Nếu mở terminal sẽ thấy dòng `LPRNET READY`. **Đóng terminal** (của Vitis/PuTTY) trước khi chạy script ở bước 2,
   vì một cổng COM chỉ một chương trình dùng được.
   (Muốn board tự chạy khi bật nguồn: tạo boot image `BOOT.BIN` trong Vitis và boot từ thẻ SD.)
2. **Trên máy tính:** `pip install pyserial opencv-python numpy`, rồi:
   ```bash
   python fpga/sw/uart/lprnet_uart.py --port COM5 --image D:\anh\30A12345.jpg
   ```
   ```bash
   python fpga/sw/uart/lprnet_uart.py --port COM5 --image_dir D:\anh\test --compare
   ```
   * `COM5`: thay bằng cổng của board. ZCU104 tạo 4 cổng COM (Device Manager → Ports); UART0 thường là cổng
     **có số nhỏ thứ hai**. Nếu báo timeout, thử cổng khác.
   * Với `--image_dir`: in từng ảnh và cuối cùng là **tổng số ảnh, đúng, sai, độ chính xác (%)**, danh sách ảnh sai
     – giống `evaluate_LPRNet_elec.py`.
   * `--compare`: so thêm với mô hình số nguyên trên PC (`fpga/mem/lprnet_q.pkl` phải cùng bộ trọng số với bitstream).
   * Tốc độ: 115200 baud ≈ 0,6 s/ảnh (truyền 6768 byte); phần tính trên FPGA chỉ ~16 ms.
3. Giao thức (nếu muốn tự viết phần mềm khác): gửi `LPRI` + 6768 byte (pixel `h·94+w`, mỗi pixel B,G,R) + 1 byte checksum
   (tổng các byte mod 256); board trả `RES <len> <biển số> <cycles>` (biển số dạng chuỗi ký tự, ví dụ `RES 6 11A003 1620153`; `Đ` gửi bằng UTF-8), dòng `STAT …` (thời gian, cảm biến), hoặc `ERR …`.

### Nhiều ảnh + độ chính xác trên board

* PYNQ: `sudo python3 lprnet_zcu104.py --image_dir ./test` (Cách A).
* UART: `python lprnet_uart.py --port COMx --image_dir <thư mục>` (Cách C).

Cả hai lấy nhãn từ tên file và in độ chính xác = số ảnh đúng cả biển / tổng số ảnh có nhãn.

## 8. Bản đồ thanh ghi AXI4-Lite (base 0xA000_0000)

| Offset | R/W | Ý nghĩa |
|---|---|---|
| `0x0000` | W | CTRL: bit0 = start (tự xoá) |
| `0x0004` | R | STATUS: bit0 = busy, bit1 = done |
| `0x0008` | R | Số chu kỳ clock của lần chạy gần nhất |
| `0x000C` | R | Số ký tự của biển số đã giải mã |
| `0x0010` | R | ID = `0x4C505231` ("LPR1") |
| `0x0100 + 4·i` | R | Ký tự thứ i (chỉ số trong bảng `CHARS`: 0–9, A…, `34=I`, `35=O`, `36=Đ`) |
| `0x0200 + 4·t` | R | argmax tại bước t (0..17), `37` = blank |
| `0x2000 + 4·(t·64 + c)` | R | logit int32 của lớp c tại bước t (tỉ lệ 2^L, xem `lprnet_q.pkl`) |
| `0x8000 + 4·p` | W | pixel p = h·94 + w, dữ liệu `{8'h00, R, G, B}` (0..255) |

Chỉ ghi ảnh khi STATUS.busy = 0. Ngắt `irq_done` (mức cao khi done) được nối vào `pl_ps_irq0`.

## 9. Log khi chạy script Python

Mọi script Python chạy được trong repo (`export_fpga.py`, `make_test_vector.py`, `make_synthetic_plates.py`,
`gen_op_rom.py`, và các script gốc `quantize_steps.py`, `infer_int8.py`, `evaluate_LPRNet_elec.py`, `get_info.py`,
`data/load_data_elec.py`) đều tự ghi log qua `run_logger.py` ở thư mục gốc repo:

* File log: `logs/<tên_script>_<YYYYmmdd_HHMMSS>.log` (ở thư mục gốc repo, dù chạy script từ thư mục nào).
* Nội dung: lệnh chạy đầy đủ, thư mục, phiên bản Python, **toàn bộ những gì in ra màn hình** (stdout + stderr,
  kể cả traceback khi lỗi), thời gian chạy và kết quả `OK` / `LOI - ...`.
* Trên board PYNQ: chép thêm `sw/pynq/run_logger.py` cùng thư mục với `lprnet_zcu104.py`; log ghi vào `./logs` cạnh script.
* Đổi thư mục log: đặt biến môi trường `LPRNET_LOG_DIR`; tắt log: `LPRNET_NO_LOG=1`.
* Thư mục `logs/` nằm trong `.gitignore` (không tự đẩy lên Git).

## 10. Đo tài nguyên, thời gian suy luận, nhiệt độ/điện áp/công suất trên board

**Có trả về máy tính qua UART được.** Sau mỗi ảnh, `main_uart.c` gửi thêm một dòng `STAT ...`; script
`lprnet_uart.py` in ra màn hình, ghi **file CSV từng ảnh** và **bảng tổng kết** vào `logs/` của repo (kèm log đầy đủ của `run_logger`).

### 10.1 Đo được gì

| Đại lượng | Cách đo | Có trong |
|---|---|---|
| Thời gian suy luận từng ảnh | Bộ đếm thời gian của ARM (`XTime_GetTime`) bao quanh: ghi ảnh vào PL → start → done → đọc kết quả. **Không** tính thời gian truyền UART, đọc file, tiền xử lý hay tính độ chính xác | UART, PYNQ |
| Thời gian tính thuần trên PL | Bộ đếm chu kỳ bên trong PL (thanh ghi `0x08`), 100 MHz → `/100` = µs | UART, PYNQ, mô phỏng |
| Nhiệt độ PS, PL; VCCINT, VCCAUX, VCCBRAM | Cảm biến SYSMON (AMS) có sẵn trong chip Zynq UltraScale+ | UART (bare-metal), PYNQ (nhiệt độ qua Linux hwmon) |
| Công suất từng đường nguồn, năng lượng/ảnh | Cảm biến nguồn của board qua `pynq.get_rails()`, đo lúc nghỉ và lúc chạy liên tục | PYNQ (`--power`) |
| Tài nguyên FPGA (LUT, FF, BRAM, URAM, DSP) | Báo cáo Vivado sau Implementation | Mọi cách (đọc từ file `.rpt`) |

**Về "tài nguyên dùng khi chạy":** tài nguyên FPGA được cố định khi build bitstream – lúc chạy inference số LUT/BRAM/DSP
không đổi. Vì vậy số liệu chính xác nhất là báo cáo của Vivado: `build.tcl` ghi `vivado/output/utilization.rpt`,
`utilization_hier.rpt` (riêng khối `lprnet_0`) và `power.rpt` (công suất **ước lượng**). Những gì thay đổi khi chạy
là thời gian, nhiệt độ, điện áp, công suất – các đại lượng này được đo trực tiếp trên board như bảng trên.

### 10.2 Qua UART (bare-metal)

```bash
python fpga/sw/uart/lprnet_uart.py --port COM5 --image_dir D:\anh\test --compare
```
Mỗi ảnh in dạng:
```
[3/200] 30A12345_0001.jpg -> 30A12345  | PL 16.202 ms, infer 16.5 ms (ghi 0.3 + tinh 16.2 + doc 0.0), T_PL 43.8 C | nhan 30A12345 DUNG
```
Cuối cùng là độ chính xác, thời gian trung bình/min/max từng bước, số ảnh/giây, nhiệt độ/điện áp và bảng tài nguyên FPGA
(script tự đọc `fpga/vivado/output/*.rpt`; nếu để chỗ khác dùng `--util_dir <thư mục>`).
File CSV: `logs/uart_metrics_<ngày_giờ>.csv` (đổi bằng `--csv`), mở được bằng Excel, các cột:
`idx, file, label, pred, correct, pl_cycles, pl_ms, t_write_us, t_compute_us, t_read_us, t_infer_us, temp_ps_C, temp_pl_C, vccint_V, vccaux_V, vccbram_V`.

Firmware phải là bản `main_uart.c` mới (có dòng `STAT`); bản cũ vẫn chạy được nhưng chỉ có số chu kỳ PL.

### 10.3 Qua PYNQ

```bash
sudo python3 lprnet_zcu104.py --image_dir ./test --power
```
Chép thêm lên board: `sw/pynq/report_resources.py` và các file `vivado/output/utilization.rpt`, `utilization_hier.rpt`,
`power.rpt` vào cùng thư mục để in bảng tài nguyên. CSV ghi vào `./logs/pynq_metrics_<ngày_giờ>.csv` trên board
(lấy về máy tính bằng `scp`, WinSCP, hoặc mở qua Jupyter của PYNQ rồi Download).
`--power` đo 3 giây lúc nghỉ và 3 giây chạy liên tục, in công suất từng đường nguồn và năng lượng tăng thêm cho mỗi ảnh.

### 10.4 Nếu muốn tự lấy số liệu bằng tay

* **Tài nguyên:** trong Vivado mở project → *Open Implemented Design* → **Report Utilization** (tab *Hierarchy* để xem riêng
  `lprnet_0`); **Report Power** cho công suất ước lượng. Hoặc chạy `python fpga/python/report_resources.py`.
* **Nhiệt độ/điện áp khi đang chạy:** Vivado *Hardware Manager* → kết nối board qua JTAG → mục **SYSMON** hiển thị nhiệt độ và
  điện áp trực tiếp (có thể vẽ đồ thị) trong lúc chương trình đang chạy.
* **Công suất thật:** ngoài PYNQ, có thể dùng đồng hồ đo dòng ở nguồn 12V của board (đo lúc nghỉ và lúc chạy liên tục).

Lưu ý: đọc SYSMON trong `main_uart.c` dùng trực tiếp thanh ghi AMS (`0xFFA50800` PS, `0xFFA50C00` PL); nếu sequencer của
SYSMON chưa chạy thì nhiệt độ hiện trống/không hợp lý – khi đó dùng Hardware Manager như trên. Phần đo này **chưa được thử
trên board thật**.

## 11. Lưu ý / xử lý sự cố

* **Độ chính xác int8**: khác biệt float↔int8 phụ thuộc dữ liệu calibration – luôn dùng ảnh thật (mục 3).
  Kiểm tra bằng `--eval_dir`; mô hình Python cho kết quả giống hệt FPGA nên số in ra chính là độ chính xác trên board.
* **Không tìm thấy file .mem khi synthesis / mô phỏng**: các file `lprnet_*.mem` phải được add vào project
  (script đã làm). Nếu đổi vị trí, sửa đường dẫn trong `create_project.tcl`.
* **URAM**: feature map dùng `(* ram_style = "ultra" *)`; nếu Vivado báo lỗi suy ra URAM, đổi thành `"block"` trong
  `rtl/lprnet_mem.v` (vẫn đủ BRAM trên XCZU7EV).
* **Biển 2 dòng**: phải ghép 2 dòng thành 1 dải ngang trước khi resize (các script đã làm, giống `merge_two_lines` lúc train).
* **Ảnh vào phải là biển số đã cắt**: thiết kế không có bước phát hiện biển số.
