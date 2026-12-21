# HƯỚNG DẪN MÔ PHỎNG TRÊN GIAO DIỆN VIVADO: TỪNG TESTBENCH VÀ FULL MODEL NHIỀU ẢNH

Tài liệu này hướng dẫn **bấm trên giao diện (GUI)** của Vivado để chạy:
* **từng testbench** của từng module (mem, op_rom, conv, pool, head, axi_top, core);
* **full model 1 ảnh** (`tb_lprnet`): cả hệ thống qua AXI, so bit-exact với Python;
* **full model nhiều ảnh** (`tb_lprnet_multi`): nhận diện N ảnh, tính độ chính xác.

Cách đọc chi tiết từng dòng monitor và từng tín hiệu waveform nằm ở [`tb/HUONG_DAN_TESTBENCH.md`](tb/HUONG_DAN_TESTBENCH.md), mục 4 và 5. Tài liệu này tập trung vào **thao tác**.

## Mục lục

1. [Chuẩn bị dữ liệu](#1-chuẩn-bị-dữ-liệu)
2. [Tạo project mô phỏng (làm 1 lần)](#2-tạo-project-mô-phỏng-làm-1-lần)
3. [Làm quen giao diện mô phỏng](#3-làm-quen-giao-diện-mô-phỏng)
4. [Quy trình chung để chạy một testbench](#4-quy-trình-chung-để-chạy-một-testbench)
5. [Chạy từng testbench](#5-chạy-từng-testbench)
6. [Full model 1 ảnh: `tb_lprnet`](#6-full-model-1-ảnh-tb_lprnet)
7. [Full model nhiều ảnh: `tb_lprnet_multi`](#7-full-model-nhiều-ảnh-tb_lprnet_multi)
8. [Sửa code rồi chạy lại](#8-sửa-code-rồi-chạy-lại)
9. [Lỗi thường gặp trên GUI](#9-lỗi-thường-gặp-trên-gui)

---

## 1. Chuẩn bị dữ liệu

Testbench đọc dữ liệu từ các file `.mem` trong `fpga/mem/`:

| File | Dùng cho | Tạo bằng |
|---|---|---|
| `lprnet_weights.mem`, `lprnet_params.mem`, `lprnet_head_w.mem`, `lprnet_head_p.mem` | Trọng số, tham số requant, head: mọi testbench có ROM | `export_fpga.py` (đã có sẵn trong repo) |
| `test_image.mem`, `test_expected.mem` | 1 ảnh + kết quả mong đợi: `tb_lprnet_core`, `tb_lprnet` | `make_test_vector.py` |
| `test_set_image.mem`, `test_set_info.mem`, `test_set_names.txt` | N ảnh + nhãn + kết quả mong đợi: `tb_lprnet_multi` | `make_test_set.py` |

Các lệnh Python chạy trong thư mục `fpga/python` (Windows: mở *Command Prompt* hoặc *PowerShell*, `cd` tới đó).

**1 ảnh** (cho `tb_lprnet`, `tb_lprnet_core`):

```bash
python make_test_vector.py --image D:/lprnet/anh/30A12345.jpg
```

**Nhiều ảnh** (cho `tb_lprnet_multi`): đặt ảnh biển số **đã cắt** vào một thư mục. Tên file là nhãn, ví dụ `30A12345_0001.jpg`.

```bash
python make_test_set.py --image_dir D:/lprnet/data/test_128 --num 128
```

Script lấy `--num` ảnh đầu tiên (tối đa `MAX_IMG` = **128**). Nó in kết quả của mô hình số nguyên cho từng ảnh và dòng tổng kết. Ví dụ:

```
Do chinh xac mong doi (mo hinh so nguyen = RTL): 98/128 = 76.56%
```

Đây là con số **RTL phải ra đúng y hệt**. Hãy ghi lại để so sau khi mô phỏng.

> **Muốn hơn 128 ảnh:** sửa **cả hai** chỗ cho bằng nhau:
> * `MAX_IMG = 128` trong `fpga/python/make_test_set.py`;
> * `parameter MAX_IMG = 128;` trong `fpga/tb/tb_lprnet_multi.v`.
>
> Testbench chỉ chạy tối đa `MAX_IMG` ảnh, dù file có nhiều hơn.

**Thời gian:** mỗi ảnh mô phỏng khoảng 1,62 triệu chu kỳ (16,3 ms thời gian mô phỏng). Trên máy tính, mỗi ảnh mất khoảng **20–40 giây**. Log thật của 128 ảnh mất 40–70 phút. Lần đầu nên thử `--num 5`.

---

## 2. Tạo project mô phỏng (làm 1 lần)

Chọn **một** trong 3 cách. Cả 3 đều cho một project có `rtl/*.v` (design sources), `tb/*.v` và `mem/*.mem` (simulation sources).

### Cách 1 – để script tạo, rồi mở bằng GUI (nhanh, ít sai)

1. Mở Vivado. Ở **Tcl Console** (ô dưới cùng) gõ, với đường dẫn là chỗ bạn để repo, dùng dấu `/`:
   ```tcl
   cd D:/lprnet/verilog_LPRNet/fpga/vivado
   set argv {tb_lprnet_mem}
   source sim_only.tcl
   ```
   Script tạo project `fpga/vivado/lprnet_sim` và chạy luôn testbench nhỏ `tb_lprnet_mem` (vài giây).
2. Từ đây mọi việc làm bằng chuột trên project này. Lần sau mở lại: **File → Project → Open…** → `fpga/vivado/lprnet_sim/lprnet_sim.xpr`.

> Mỗi lần `source sim_only.tcl` sẽ **xoá và tạo lại** `lprnet_sim`. Nên chỉ chạy script 1 lần, sau đó dùng GUI.

### Cách 2 – tự tạo bằng New Project wizard

1. **File → Project → New…** → *Next*.
2. **Project Name:**
   * *Project name*: `lprnet_sim_gui`;
   * *Project location*: `D:/lprnet/verilog_LPRNet/fpga/vivado`;
   * tick *Create project subdirectory* → Next.
3. **Project Type:** **RTL Project**, tick *Do not specify sources at this time* → Next.
4. **Default Part:** tab *Parts*, gõ vào ô Search `xczu7ev-ffvc1156-2-e`, chọn dòng đó → Next → **Finish**.
5. **Thêm code thiết kế:** *Flow Navigator → PROJECT MANAGER → Add Sources* (hoặc `Alt + A`):
   * chọn **Add or create design sources** → Next;
   * **Add Files** → vào `fpga/rtl`, chọn cả 7 file `.v` (`Ctrl + A`) → OK;
   * **bỏ tick** *Copy sources into project*, để project dùng trực tiếp file trong repo → Finish.
6. **Thêm testbench và file `.mem`:** lại *Add Sources*:
   * chọn **Add or create simulation sources** → Next;
   * *Specify simulation set*: `sim_1`;
   * **Add Files** → vào `fpga/tb`, chọn mọi file `tb_*.v` → OK;
   * **Add Files** lần nữa → vào `fpga/mem`. Ở ô *Files of type* chọn **All Files**, chọn mọi file `.mem` → OK;
   * bỏ tick *Copy sources into project*, giữ tick *Include all design sources for simulation* → Finish.
7. Kiểm tra: tab **Sources → Hierarchy → Simulation Sources → sim_1** thấy các `tb_*`. Mở nhóm *Memory Initialization Files* (hoặc tab *Libraries / Compile Order*) thấy các file `.mem`.

> **Vì sao không tick *Copy sources into project*:** nếu tick, Vivado chép file vào project. Khi bạn tạo lại `.mem` bằng Python (ảnh khác, nhiều ảnh), project vẫn dùng **bản cũ**, nên kết quả không đổi. Để trỏ thẳng vào `fpga/mem` thì chỉ cần chạy lại mô phỏng.

### Cách 3 – dùng project đầy đủ `lprnet_zcu104`

Project tạo bởi `create_project.tcl` (dùng để build bitstream) đã có sẵn `tb/*.v` và các file `test_*.mem` trong *Simulation Sources*. Có thể chạy mô phỏng ngay trong đó. Testbench `tb_lprnet_mem`, `tb_lprnet_axi_top`, `tb_lprnet_head` còn cần các file trọng số `lprnet_*.mem`. Project này có sẵn các file đó ở *Design Sources*, nên mô phỏng vẫn tìm thấy.

---

## 3. Làm quen giao diện mô phỏng

Sau khi bấm *Run Behavioral Simulation*, Vivado chuyển sang khung **SIMULATION** gồm:

| Vùng | Nội dung |
|---|---|
| **Scope** (trái trên) | Cây instance: `tb_xxx` → `dut` → `u_core` → `u_conv`… Chọn một khối để xem tín hiệu của nó |
| **Objects** (giữa trái) | Tín hiệu của khối đang chọn ở Scope, kèm giá trị tại thời điểm hiện tại |
| **Wave window** (`.wcfg`, bên phải) | Waveform |
| **Tcl Console** (dưới) | Dòng chữ testbench in ra (`[CONV] ...`, `KET QUA: PASS`) và ô gõ lệnh Tcl |

**Thanh công cụ mô phỏng** (hàng nút trên cùng khi đang mô phỏng):

| Nút | Phím tắt | Tác dụng |
|---|---|---|
| **Restart** (\|◀) | | Quay về thời điểm 0, giữ danh sách tín hiệu trong waveform |
| **Run All** (▶) | `F3` | Chạy tới khi testbench gọi `$finish` |
| **Run For** (▶ có chữ T) + ô thời gian | `Shift + F2` | Chạy thêm một khoảng, ví dụ `10` `us` |
| **Break** (⏸) | | Tạm dừng khi đang chạy (testbench dài) |
| **Relaunch Simulation** (mũi tên vòng) | | Biên dịch lại code đã sửa rồi chạy lại từ đầu |

Góc trên phải waveform hiển thị **thời gian mô phỏng hiện tại**. Theo dõi số này để biết mô phỏng đang chạy tới đâu.

**Đóng mô phỏng:** bấm **X** ở thanh xanh *SIMULATION – Behavioral Simulation…* phía trên, hoặc *File → Close Simulation*. Khi được hỏi có lưu waveform không: chọn *Save* nếu muốn giữ bố cục tín hiệu (`.wcfg`).

---

## 4. Quy trình chung để chạy một testbench

Mỗi testbench lặp lại 5 bước sau. Mục 5–7 chỉ ghi phần khác nhau.

**Bước 1 – Chọn testbench làm top**
*Sources → Hierarchy → Simulation Sources → sim_1* → chuột phải testbench → **Set as Top**. Testbench top hiện **in đậm**, có biểu tượng hình tam giác nhỏ.

**Bước 2 – Cài đặt mô phỏng**
Mở **Flow Navigator → PROJECT MANAGER → Settings → Project Settings → Simulation**. Cách khác: chuột phải *SIMULATION → Run Simulation* → *Simulation Settings…*.
* Dòng *Simulation top module name*: phải là testbench vừa chọn.
* Tab **Simulation**:
  * `xsim.simulate.runtime*`: điền **`all`** (mặc định `1000ns` quá ngắn);
  * `xsim.simulate.log_all_signals`: **tick** với testbench nhỏ (mục 5.1–5.6), **bỏ tick** với `tb_lprnet_core`, `tb_lprnet`, `tb_lprnet_multi`.
* Bấm **OK**.

Có thể đặt cùng lúc bằng Tcl Console, ví dụ cho testbench nhỏ:

```tcl
set_property top tb_lprnet_conv_engine [get_filesets sim_1]
set_property -name xsim.simulate.runtime -value all -objects [get_filesets sim_1]
set_property -name xsim.simulate.log_all_signals -value true -objects [get_filesets sim_1]
```

**Bước 3 – Chạy**
**Flow Navigator → SIMULATION → Run Simulation → Run Behavioral Simulation**. Vivado biên dịch (*Compile*, *Elaborate*) rồi chạy tới `$finish` vì runtime = `all`. Thanh trạng thái góc phải trên hiện *Running simulation* trong lúc chạy.

**Bước 4 – Xem kết quả**
* **Tcl Console:** kéo xuống cuối, tìm dòng `KET QUA: PASS ...` (hoặc `[TB] PASS`, `[MULTI] Do chinh xac`). Ô *Search* (biểu tượng kính lúp) của Tcl Console lọc nhanh theo nhãn, ví dụ `[CONV]`.
* **Waveform:** gõ lệnh dưới để thêm nhóm tín hiệu đã chọn sẵn cho testbench đó:
  ```tcl
  source D:/lprnet/verilog_LPRNet/fpga/tb/wave/<ten_testbench>.tcl
  ```
  Sau đó bấm **Zoom Fit**. Hoặc tự thêm: chọn khối ở **Scope** → chọn tín hiệu ở **Objects** → chuột phải → **Add to Wave Window**.
* Log đầy đủ ghi ở `<project>/<project>.sim/sim_1/behav/xsim/simulate.log`.

**Bước 5 – Đóng mô phỏng** (dấu X ở thanh *SIMULATION*) trước khi chuyển testbench khác.

> **Testbench lớn và waveform:** vì không bật `log_all_signals`, tín hiệu thêm vào **sau khi chạy xong** sẽ trống. Muốn có waveform thì làm theo mục 6.2: dừng ở 1 ns → thêm tín hiệu → Run All.

---

## 5. Chạy từng testbench

Nên chạy theo thứ tự trong bảng. Khi module con đã PASS mà module lớn FAIL, lỗi nằm ở phần ghép nối.

| # | Testbench (Set as Top) | Module được kiểm tra | `log_all_signals` | Thời gian mô phỏng | Dòng kết luận mong đợi |
|---|---|---|---|---|---|
| 5.1 | `tb_lprnet_mem` | RAM/ROM (`lprnet_mem.v`) | tick | ~3 µs | `[MEM] KET QUA: PASS tat ca 3 test` |
| 5.2 | `tb_lprnet_op_rom` | Bảng 24 lệnh | tick | 0,3 µs | `[OPROM] KET QUA: PASS (24 lenh hop le, 24..31 = END)` |
| 5.3 | `tb_lprnet_conv_engine` | Engine tích chập | tick | ~24 µs | `[CONV] KET QUA: PASS tat ca 3 test` |
| 5.4 | `tb_lprnet_pool_engine` | MaxPool / GCPOOL | tick | ~107 µs | `[POOL] KET QUA: PASS tat ca 5 test` |
| 5.5 | `tb_lprnet_head` | Head (chia, MAC, argmax, CTC) | tick | ~0,54 ms | `[HEAD] KET QUA: PASS tat ca 2 test` |
| 5.6 | `tb_lprnet_axi_top` | Giao tiếp AXI4-Lite | tick | ~0,7 µs | `[AXI] KET QUA: PASS tat ca 4 test ...` |
| 5.7 | `tb_lprnet_core` | Cả lõi, 1 ảnh thật, không qua AXI | **bỏ tick** | ~16,3 ms | `[CORE] KET QUA: PASS - argmax, chuoi, logits khop bit-exact voi Python` |
| 6 | `tb_lprnet` | Full model 1 ảnh qua AXI | **bỏ tick** | ~16,3 ms | `[TB] PASS: logits/argmax/chuoi khop bit-exact voi mo hinh Python` |
| 7 | `tb_lprnet_multi` | Full model N ảnh | **bỏ tick** | ~16,3 ms × N | `[MULTI] Do chinh xac ...`, `[MULTI] RTL khop mo hinh Python: N/N` |

Thời gian mô phỏng là thời gian *trong* mô phỏng. Các testbench 5.1–5.6 chạy trên máy chỉ vài giây.

### 5.1 `tb_lprnet_mem`

* Làm 5 bước ở mục 4, waveform: `source .../fpga/tb/wave/tb_lprnet_mem.tcl`.
* **Cần nhìn:** zoom quanh **1320 ns**. Khi `f_we = 1` và `f_raddr = f_waddr = 3`, `f_rdata` ra **giá trị cũ** trước. Giá trị mới (`0123456789abcdef`) chỉ xuất hiện ở cạnh lên sau. Đó là RAM đọc trễ 1 chu kỳ, kiểu *read-first*.
* Mẹo zoom tới đúng thời điểm: gõ `1320ns` vào ô thời gian, hoặc kéo chuột trên thước thời gian quanh 1,3 µs.

### 5.2 `tb_lprnet_op_rom`

* Tcl Console in nguyên **bảng 24 lệnh** (loại, buffer nguồn → đích, kích thước vào/ra, kernel, stride…). Có thể chép bảng này vào báo cáo.
* Waveform: `idx` tăng mỗi 10 ns, các trường (`op_type`, `hin`, `wout`, `wbase`) đổi ngay theo `idx`. Chuột phải `wbase` → *Waveform Style → Analog* sẽ thấy đường tăng dần.

### 5.3 `tb_lprnet_conv_engine`

* Có 3 test conv ngẫu nhiên: 3×3 pad 1; 1×3 có dấu; 3×1. Mỗi test in số chu kỳ, ví dụ `1525 chu ky (= 1512 chu ky MAC + do tre pipeline)`.
* **Waveform nên xem:**
  * xung `start` → `busy` lên suốt lớp → xung `done`;
  * bộ đếm vòng lặp `cw → kx → ky → og → ow → oh` (chọn *Unsigned*);
  * các cờ pipeline `v1 … v5`, `res_v`, `q1_v`, `q2_v`, `q3_v` lần lượt trễ nhau;
  * `fm_we` luôn lên **2 chu kỳ liền**: 16 kênh ra = 2 từ 64 bit.
* Đo độ trễ pipeline: chọn `v1` → nút **Next Transition** tới lúc `v1` xuống → **Add Marker**. Rồi tới lúc `busy` xuống → Add Marker. Hiệu = 13 chu kỳ = 130 ns.

### 5.4 `tb_lprnet_pool_engine`

* 5 test: MaxPool với `sd` = 1, 2, 4; GCPOOL cửa sổ 5×5 và 4×10. Với GCPOOL, Tcl Console in thêm `SS: RTL=... mong doi=...`.
* **Waveform:**
  * khoảng cách giữa 2 xung `out_we` của MaxPool = 9·`sd` chu kỳ;
  * ở GCPOOL, `ss_valid` lên 2 chu kỳ sau mỗi `out_we`, và `ss_rtl` tăng dần tới đúng `ss_exp`.

### 5.5 `tb_lprnet_head`

* TEST 1 dùng dữ liệu ngẫu nhiên. TEST 2 ép `SS3 = 0` để kiểm tra chia cho 0. Tcl Console in `R = ...`, `SH = ...`, argmax và chuỗi của RTL so với mong đợi. Chuỗi **không** phải biển số thật vì dữ liệu ngẫu nhiên; chỉ cần RTL = mong đợi.
* **Waveform:**
  * đặt `st` ở *Unsigned* để theo FSM: 1→2→3 (chia) → 4 (bias) → 5 (MAC) → 6…9 (nhân R, dịch) → 10 (ghi logits) → 11 (CTC);
  * `lg_wdata` ở *Signed Decimal* là các logit.

### 5.6 `tb_lprnet_axi_top`

* Kiểm tra đọc ID (`4c505231`), STATUS/CTRL, ghi pixel vào `0x8014`, địa chỉ sai, xung start, BRESP/RRESP. Testbench không chạy hết mạng; phần đó là việc của `tb_lprnet`.
* **Waveform:** quanh 390–410 ns thấy một lần ghi AXI. `AWVALID`/`WVALID` lên → `AWREADY`, `WREADY`, `BVALID` lên cùng lúc → hạ xuống. Mỗi lần ghi mất 2 chu kỳ. Đặt 2 marker để đo.

### 5.7 `tb_lprnet_core` (lõi, 1 ảnh)

* **Bỏ tick** `log_all_signals`. Cần `test_image.mem` và `test_expected.mem` (mục 1).
* Thời gian chạy trên máy: khoảng 0,5–2 phút. Trong lúc chạy, Tcl Console in từng lệnh:
  ```
  [CORE-MON] chu ky   72879: lenh  1 GCPOOL   B->A  22x92 (8 tu/pixel) -> 4x18
  [CORE-MON]      ... lenh 1 xong sau 14410 chu ky
  ```
  Đây chính là **bảng số chu kỳ từng lớp** cho báo cáo (tổng 1 620 153 chu kỳ).
* Muốn có waveform: làm như mục 6.2, nhưng chọn `tb_lprnet_core` và file `tb/wave/tb_lprnet_core.tcl`. Zoom Fit thấy `op_idx` là bậc thang 0 → 23; `conv_busy`, `pool_busy`, `head_busy` thay nhau lên.

---

## 6. Full model 1 ảnh: `tb_lprnet`

`tb_lprnet` mô phỏng đúng như ARM làm trên board:
1. đọc ID qua AXI;
2. ghi 2256 pixel vào `0x8000…`;
3. ghi CTRL = 1;
4. chờ STATUS.done;
5. đọc chuỗi, argmax và 684 logits;
6. so **bit-exact** với mô hình Python trong `test_expected.mem`.

### 6.1 Chạy, chỉ xem kết quả

1. (Tuỳ chọn) đổi ảnh: `python make_test_vector.py --image <ảnh>` (mục 1).
2. **Set as Top** `tb_lprnet`.
3. Settings: runtime = `all`, **bỏ tick** `log_all_signals` → OK.
4. **Run Behavioral Simulation**, chờ khoảng 0,5–2 phút.
5. Tcl Console:
   ```
   [TB] ID = 4c505231
   [TB] Nap anh 94x24 (2256 pixel) qua AXI ...
   [TB] Start @ ... ns
   [TB] Xong sau 1620153 chu ky (16.20 ms @100 MHz)
   [TB] BIEN SO = ...  (n ky tu)
   [TB] PASS: logits/argmax/chuoi khop bit-exact voi mo hinh Python
   ```
   `BIEN SO` phải giống dòng `int8` mà `make_test_vector.py` in ra trên PC.

### 6.2 Chạy có waveform (cho báo cáo / tìm lỗi)

1. Settings → tab Simulation → `xsim.simulate.runtime*` = **`1ns`** (không phải `all`) → OK.
2. **Run Behavioral Simulation**. Mô phỏng dừng ngay ở 1 ns.
3. Thêm tín hiệu, bằng lệnh dưới hoặc kéo thả từ Scope/Objects (ví dụ `dut/u_core/op_idx`, `dut/busy`, `dut/done`, `dut/cycles`):
   ```tcl
   source D:/lprnet/verilog_LPRNet/fpga/tb/wave/tb_lprnet.tcl
   ```
4. Bấm **Run All** (`F3`).
5. Xong bấm **Zoom Fit**. Chuột phải `op_idx` → *Waveform Style → Analog* để thấy bậc thang 24 lệnh. Chụp hình bằng `Win + Shift + S`.
6. Nhớ đặt lại runtime = `all` cho các lần chạy sau.

Không thêm các bus 1024 bit (trọng số) vào waveform cho cả 16 ms: file waveform sẽ rất lớn và GUI rất chậm.

---

## 7. Full model nhiều ảnh: `tb_lprnet_multi`

Testbench lặp cho từng ảnh k = 0…N−1:
1. ghi 2256 pixel qua AXI;
2. start;
3. hỏi STATUS mỗi 2000 chu kỳ tới khi done;
4. đọc CYCLES và chuỗi;
5. so với **nhãn** (lấy từ tên file) và với **mô hình Python**.

Cuối cùng testbench in độ chính xác, giống `evaluate_LPRNet_elec.py` nhưng chạy trên RTL.

### 7.1 Các bước trên GUI

1. **Tạo dữ liệu** (mục 1), ví dụ:
   ```bash
   python make_test_set.py --image_dir D:/lprnet/data/test_128 --num 128
   ```
   Ghi lại dòng `Do chinh xac mong doi ...`.
2. **Mở project mô phỏng.** Nếu đang mở sẵn thì *không* cần add lại file: project trỏ thẳng vào `fpga/mem` (mục 2), nên mô phỏng sẽ đọc bản `.mem` mới.
3. **Set as Top** `tb_lprnet_multi` (*Simulation Sources → sim_1*).
4. **Settings → Simulation**: runtime = **`all`**, **bỏ tick** `log_all_signals` → OK.
5. **Run Behavioral Simulation**.
6. **Theo dõi trong lúc chạy:**
   * Tcl Console in dòng `[MULTI] Bat dau mo phong 128 anh`, rồi **mỗi ảnh xong in 1 dòng**, khoảng 20–40 giây một dòng:
     ```
     [MULTI] 0: RTL=11A003  NHAN=11A00363  SAI   (khop Python)  | dung 0/1
     [MULTI] 1: RTL=11A00610  NHAN=11A00610  DUNG  (khop Python)  | dung 1/2
     [MULTI] 2: RTL=10A0079  NHAN=11F00078  SAI   (khop Python)  | dung 1/3
     ```
   * Thời gian mô phỏng ở góc waveform tăng khoảng **16,3 ms mỗi ảnh**. 128 ảnh kết thúc ở khoảng **2,09 s** (log thật: `$finish` ở 2 087 366 735 ns).
   * Trong lúc chạy, giao diện có thể phản hồi chậm; đó là bình thường. Không bấm Run Simulation lần nữa.
   * Muốn dừng giữa chừng: bấm **Break** (⏸). Bấm **Run All** để chạy tiếp từ chỗ dừng.
7. **Kết quả cuối** (log thật với 128 ảnh `test_128`):
   ```
   [MULTI] ===============================================
   [MULTI] So anh             : 128 (co nhan: 128)
   [MULTI] Do chinh xac       : 98/128 = 76.56 %
   [MULTI] RTL khop mo hinh Python: 128/128
   [MULTI] Trung binh 1620153 chu ky/anh = 16.20 ms @100 MHz
   [MULTI] ===============================================
   ```

### 7.2 Đọc kết quả

| Dòng | Ý nghĩa | Đúng khi |
|---|---|---|
| `k: RTL=... NHAN=... DUNG/SAI` | Chuỗi RTL so với nhãn trong tên file | `SAI` là do **model** đoán sai, không phải lỗi phần cứng |
| `(khop Python)` / `(KHAC Python)` | RTL so với mô hình số nguyên trên PC | Mọi ảnh phải `khop Python`. `KHAC Python` mới là lỗi RTL (hoặc `.mem` không cùng bộ trọng số) |
| `Do chinh xac` | Số ảnh đúng cả biển / số ảnh có nhãn | Phải **bằng** số `make_test_set.py` đã in (ví dụ 98/128 = 76,56 %) |
| `RTL khop mo hinh Python: m/N` | Số ảnh bit-exact | `N/N` |
| `Trung binh ... chu ky/anh` | Thời gian tính trên PL | ~1 620 153 chu kỳ = 16,20 ms @100 MHz |

**Đổi số thứ tự ảnh ra tên file:** mở `fpga/mem/test_set_names.txt`. Mỗi dòng gồm: số thứ tự, tên file, nhãn, chuỗi mong đợi (cách nhau bằng Tab; mở được bằng Excel).

**Lưu log để đưa vào báo cáo:** chép file `<project>/<project>.sim/sim_1/behav/xsim/simulate.log` ra chỗ khác, ví dụ `fpga/log/sim_multi_<ngày>.log`. File này bị ghi đè ở lần chạy sau.

### 7.3 (Tuỳ chọn) Waveform cho nhiều ảnh

Làm như mục 6.2 với `tb_lprnet_multi` (runtime `1ns` → Run → thêm tín hiệu → Run All), dùng file:

```tcl
source D:/lprnet/verilog_LPRNet/fpga/tb/wave/tb_lprnet_multi.tcl
```

File này chỉ thêm ít tín hiệu nhỏ: `k` (ảnh đang chạy), `n_ok`, `n_match`, `busy`, `done`, `irq`, `op_idx`, `cycles`. Nhờ vậy waveform của nhiều ảnh vẫn nhẹ. Zoom Fit sẽ thấy `busy` thành N khối liền nhau, mỗi khối ứng với một ảnh, và `k` tăng 0 → N−1. Nên thử với `--num 5`.

Cách dùng script tương đương:

```bash
vivado -mode gui -source sim_only.tcl -tclargs multi wave
```

---

## 8. Sửa code rồi chạy lại

| Đã sửa gì | Làm gì |
|---|---|
| File `.v` trong `rtl/` hoặc `tb/`, mô phỏng **đang mở** | Bấm **Relaunch Simulation** (mũi tên vòng trên thanh mô phỏng) |
| File `.v`, mô phỏng đã đóng | **Run Behavioral Simulation** như bình thường (Vivado tự biên dịch lại) |
| Tạo lại `.mem` bằng Python | Đóng mô phỏng → **Run Behavioral Simulation** lại. Nếu kết quả vẫn như cũ: chuột phải *Run Simulation* → **Reset Behavioral Simulation** rồi chạy lại |
| Đổi `MAX_IMG` | Sửa cả `tb_lprnet_multi.v` và `make_test_set.py`, chạy lại `make_test_set.py`, rồi Relaunch |

---

## 9. Lỗi thường gặp trên GUI

| Hiện tượng | Nguyên nhân / cách sửa |
|---|---|
| Không có dòng `KET QUA`, thời gian dừng ở 1 µs | `xsim.simulate.runtime` đang là `1000ns` (hoặc `1ns` còn sót từ mục 6.2). Đặt `all`, hoặc bấm **Run All** |
| Chạy nhầm testbench | Kiểm tra testbench in đậm trong *sim_1*, và dòng *Simulation top module name* trong Settings |
| `[MULTI] Khong doc duoc test_set_info.mem` | Chưa chạy `make_test_set.py`, hoặc file `.mem` chưa có trong *Simulation Sources* (thêm theo mục 2, Cách 2 bước 6) |
| `$readmemh ... Not enough words in the file` | Bình thường: mảng của testbench dành cho 128 ảnh, file chỉ có N ảnh |
| Chỉ chạy 64 ảnh dù tạo 128 (`[MULTI] Bat dau mo phong 64 anh`) | Testbench mà project **đang dùng** vẫn có `MAX_IMG = 64`. Kiểm tra: chuột phải `tb_lprnet_multi` → *Source File Properties* → *Location*. Nếu đường dẫn nằm trong `....srcs/sim_1/imports/` thì đó là **bản copy cũ**: sửa `MAX_IMG` ngay trong bản đó, hoặc *Remove File from Project* rồi add lại `fpga/tb/tb_lprnet_multi.v` không tick *Copy sources into project*. Sửa xong: đóng mô phỏng → *Reset Behavioral Simulation* → chạy lại |
| Kết quả không đổi sau khi tạo lại `.mem` | Project đã *Copy sources into project*, nên đang dùng bản cũ. Xoá file `.mem` trong project, add lại không tick Copy. Hoặc *Reset Behavioral Simulation* |
| Tín hiệu trong waveform trống (testbench lớn) | Không ghi lịch sử vì tắt `log_all_signals`. Làm theo mục 6.2 (dừng ở 1 ns, thêm tín hiệu, Run All) |
| GUI rất chậm hoặc ổ đĩa đầy khi chạy nhiều ảnh | Đã bật `log_all_signals` hoặc thêm bus lớn vào waveform. Tắt đi, đóng mô phỏng, chạy lại |
| `[TB] TIMEOUT` / `[CORE] TIMEOUT` / `KHAC Python` | Lỗi RTL hoặc `.mem` không khớp nhau. Chạy lại các testbench nhỏ ở mục 5 để khoanh vùng. Kiểm tra `.mem` được tạo từ cùng một lần `export_fpga.py` |
| Lỗi biên dịch ở một testbench không chạy | Mọi `tb/*.v` trong `sim_1` đều được biên dịch. Sửa file đó, hoặc chuột phải → **Disable File** |
| Lỗi do đường dẫn | Repo nằm ở thư mục có dấu cách hoặc tiếng Việt có dấu. Chuyển sang đường dẫn không dấu |
