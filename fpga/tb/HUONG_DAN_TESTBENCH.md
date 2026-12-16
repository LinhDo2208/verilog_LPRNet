# HƯỚNG DẪN TESTBENCH: CHẠY TRÊN VIVADO VÀ ĐỌC KẾT QUẢ

Thư mục `fpga/tb/` có **một testbench riêng cho từng module Verilog**, cộng thêm 2 testbench mức hệ thống. Tài liệu này hướng dẫn:

1. testbench nào kiểm tra module nào, kiểm tra những gì;
2. cách chạy trong **Vivado** (bằng script hoặc bấm tay trên giao diện);
3. cách đọc kết quả bằng **monitor** (dòng chữ in ra Tcl Console) và bằng **waveform**.

Mọi testbench đều **tự kiểm tra** (self-checking): chúng tự so kết quả của RTL với mô hình tham chiếu, rồi in một dòng cuối `KET QUA: PASS` hoặc `KET QUA: FAIL (n loi)`. Không cần nhìn waveform mới biết đúng hay sai. Waveform dùng để **hiểu** module chạy thế nào, và để **tìm lỗi** khi có FAIL.

---

## Mục lục

1. [Danh sách testbench](#1-danh-sách-testbench)
2. [Chuẩn bị](#2-chuẩn-bị)
3. [Chạy trên Vivado](#3-chạy-trên-vivado)
4. [Đọc kết quả bằng monitor (Tcl Console)](#4-đọc-kết-quả-bằng-monitor-tcl-console)
5. [Đọc kết quả bằng waveform](#5-đọc-kết-quả-bằng-waveform)
6. [Lỗi thường gặp](#6-lỗi-thường-gặp)
7. [Chạy không cần Vivado (Icarus Verilog)](#7-chạy-không-cần-vivado-icarus-verilog)
8. [Kết quả đã kiểm chứng](#8-kết-quả-đã-kiểm-chứng)

---

## 1. Danh sách testbench

| Testbench | Module được kiểm tra | Kiểm tra gì | Cần file `.mem` | Thời gian mô phỏng |
|---|---|---|---|---|
| `tb_lprnet_mem.v` | `lprnet_fmap_ram`, `lprnet_sdp_ram`, `lprnet_rom` (`lprnet_mem.v`) | Ghi/đọc, đọc trễ đúng 1 chu kỳ, đọc-trong-lúc-ghi trả giá trị cũ, ROM nạp đúng file | `lprnet_params.mem` | ~3 µs |
| `tb_lprnet_op_rom.v` | `lprnet_op_rom` | In bảng 24 lệnh. Kiểm tra loại lệnh, chuỗi kích thước, ping-pong A/B, `wbase`/`pbase` cộng dồn = `DEPTH` ROM, nhánh GC | không | 0,3 µs |
| `tb_lprnet_conv_engine.v` | `lprnet_conv_engine` | 3 lớp conv ngẫu nhiên (3×3 pad 1; 1×3 có dấu; 3×1), so **từng từ** với mô hình tham chiếu: tích chập + bias + requant + ReLU | không | ~24 µs |
| `tb_lprnet_pool_engine.v` | `lprnet_pool_engine` | MaxPool với `sd` = 1, 2, 4; GCPOOL cửa sổ 5×5 và 4×10; tổng bình phương SS | không | ~107 µs |
| `tb_lprnet_head.v` | `lprnet_head` | Chia `Kfix/SS`, MAC, scale, 38×18 logits, argmax, giải mã CTC; trường hợp SS = 0 | `lprnet_head_w.mem`, `lprnet_head_p.mem` | ~0,54 ms |
| `tb_lprnet_core.v` | `lprnet_core` (không qua AXI) | Nạp ảnh thật, chạy đủ 24 lệnh, so argmax, chuỗi, 684 logits bit-exact với Python; monitor in từng lệnh | 4 file `lprnet_*.mem` + `test_image.mem` + `test_expected.mem` | ~16,3 ms |
| `tb_lprnet_axi_top.v` | `lprnet_axi_top` (giao tiếp AXI4-Lite) | Đọc ID/STATUS/CTRL, ghi pixel vào buffer, địa chỉ sai, xung start, BRESP/RRESP, độ trễ đọc | 4 file `lprnet_*.mem` | ~0,7 µs |
| `tb_lprnet.v` (đã có) | Toàn hệ thống qua AXI | Nạp ảnh qua AXI, chạy, so bit-exact với Python | như `tb_lprnet_core` | ~16,3 ms |
| `tb_lprnet_multi.v` (đã có) | Toàn hệ thống, nhiều ảnh | Độ chính xác trên N ảnh, so khớp với Python | `test_set_*.mem` | ~16,3 ms/ảnh |

**Thứ tự nên chạy:** từ module nhỏ đến lớn: `mem` → `op_rom` → `conv_engine` → `pool_engine` → `head` → `axi_top` → `core` → `tb_lprnet` → `tb_lprnet_multi`. Khi module con đã PASS mà module lớn FAIL, lỗi nằm ở phần ghép nối.

**Thư mục `tb/wave/`:** mỗi testbench có một file `<ten_testbench>.tcl` liệt kê sẵn các tín hiệu quan trọng, chia nhóm, đặt sẵn hệ cơ số. `sim_only.tcl` tự nạp file này vào cửa sổ waveform.

---

## 2. Chuẩn bị

1. **Các file `.mem`** nằm trong `fpga/mem/`. Repo đã có sẵn 4 file trọng số `lprnet_*.mem` và `test_image.mem`, `test_expected.mem`. Nếu đã huấn luyện lại hoặc muốn đổi ảnh thử, tạo lại bằng:

   ```bash
   python export_fpga.py --calib_dir <thu_muc_anh_train>
   ```

   ```bash
   python make_test_vector.py --image <anh_bien_so_da_cat>
   ```

   (chạy trong `fpga/python`). `tb_lprnet_conv_engine`, `tb_lprnet_pool_engine`, `tb_lprnet_op_rom` **không cần** file nào.
2. **Vivado** (bản đang dùng: 2026.1; bản 2020 trở lên đều được, chỉ dùng mô phỏng xsim, không cần board).

---

## 3. Chạy trên Vivado

### 3.1 Cách A: dùng script (nhanh, khuyên dùng)

Mở terminal (Windows: **Vivado 2026.1 Tcl Shell** hoặc cmd đã chạy `settings64.bat`), đi tới `fpga/vivado`.

Mở giao diện, chạy một testbench và hiện sẵn waveform:

```bash
vivado -mode gui -source sim_only.tcl -tclargs tb_lprnet_conv_engine
```

Chỉ chạy, in kết quả ra màn hình, không mở giao diện:

```bash
vivado -mode batch -source sim_only.tcl -tclargs tb_lprnet_conv_engine
```

Thay `tb_lprnet_conv_engine` bằng tên testbench bất kỳ ở mục 1. Không ghi tham số thì mặc định là `tb_lprnet`; tham số `multi` là `tb_lprnet_multi`.

Với 3 testbench lớn (`tb_lprnet_core`, `tb_lprnet`, `tb_lprnet_multi`), Vivado **không** ghi lại mọi tín hiệu, vì 1,6 triệu chu kỳ với bus 1024 bit sẽ tạo file waveform hàng GB. Muốn có waveform cho chúng thì thêm chữ `wave`:

```bash
vivado -mode gui -source sim_only.tcl -tclargs tb_lprnet_core wave
```

Khi đó script dừng ở 1 ns, thêm các tín hiệu trong `tb/wave/tb_lprnet_core.tcl` vào waveform, rồi mới `run all`. Nhờ vậy các tín hiệu này có đủ lịch sử.

**Nếu Vivado đã mở sẵn**, có thể chạy trong Tcl Console (ô gõ lệnh ở dưới cùng):

```tcl
cd D:/duong_dan/verilog_LPRNet/fpga/vivado
set argv {tb_lprnet_head}
source sim_only.tcl
```

(`argv` là tham số mà `sim_only.tcl` đọc. Trên Windows dùng dấu `/` trong đường dẫn.)

**Script làm những việc sau:**
* tạo project `fpga/vivado/lprnet_sim` (part `xczu7ev-ffvc1156-2-e`);
* add `rtl/*.v`, `tb/*.v`, `mem/*.mem`;
* đặt testbench được chọn làm top của `sim_1`;
* đặt `xsim.simulate.runtime = all` (chạy tới `$finish`);
* với testbench nhỏ, đặt thêm `xsim.simulate.log_all_signals = true`;
* `launch_simulation`, rồi nạp `tb/wave/<ten>.tcl`.

### 3.2 Cách B: bấm tay trên giao diện Vivado

Nên biết cách này để trình bày với giáo viên, hoặc khi không dùng script.

1. **Tạo project:** `File → Project → New…` → *RTL Project* (tick *Do not specify sources at this time*) → part **xczu7ev-ffvc1156-2-e** (hoặc chọn board ZCU104) → Finish.
2. **Thêm code thiết kế:** *Flow Navigator → PROJECT MANAGER → Add Sources → Add or create design sources → Add Files* → chọn mọi file trong `fpga/rtl/`.
3. **Thêm testbench và file `.mem`:** *Add Sources → **Add or create simulation sources*** → *Add Files* → chọn mọi file `fpga/tb/*.v` **và** mọi file `fpga/mem/*.mem`. Các file `.mem` sẽ được copy vào thư mục chạy xsim, nhờ vậy `$readmemh("lprnet_params.mem", …)` tìm thấy file.
4. **Chọn testbench cần chạy:** cửa sổ *Sources* → tab *Hierarchy* → mở **Simulation Sources → sim_1**. Chuột phải lên testbench (vd. `tb_lprnet_conv_engine`) → **Set as Top**. Testbench top được in đậm.
5. **Cài đặt mô phỏng:** *Flow Navigator → SIMULATION → Simulation Settings* → tab **Simulation**:
   * `xsim.simulate.runtime` = **all** (mặc định 1000 ns là quá ngắn);
   * tick **`xsim.simulate.log_all_signals`**, để sau khi chạy xong vẫn kéo được bất kỳ tín hiệu nào vào waveform. **Không** tick ô này cho `tb_lprnet_core` / `tb_lprnet` / `tb_lprnet_multi`.
6. **Chạy:** *Flow Navigator → SIMULATION → **Run Simulation → Run Behavioral Simulation***.
7. **Thêm tín hiệu có sẵn:** trong Tcl Console gõ:
   ```tcl
   source D:/duong_dan/verilog_LPRNet/fpga/tb/wave/tb_lprnet_conv_engine.tcl
   ```
8. **Đổi sang testbench khác:** đóng mô phỏng (dấu X trên thanh *SIMULATION*), *Set as Top* testbench khác, rồi *Run Behavioral Simulation* lại.

### 3.3 Lệnh Tcl hay dùng khi mô phỏng đang mở

| Lệnh | Ý nghĩa |
|---|---|
| `restart` | Quay về thời điểm 0 (giữ nguyên danh sách waveform) |
| `run all` | Chạy tới khi testbench gọi `$finish` |
| `run 10 us` | Chạy thêm 10 µs |
| `current_time` | Thời điểm mô phỏng hiện tại |
| `get_value -radix unsigned /tb_lprnet_head/dut/w` | Đọc giá trị một tín hiệu ở thời điểm hiện tại |
| `add_wave -radix hex /tb_lprnet_core/dut/op_idx` | Thêm tín hiệu vào waveform |
| `log_wave -recursive /tb_lprnet_core/dut/u_head/*` | Ghi lại lịch sử cả một khối (gõ **trước** `run`) |
| `close_sim` | Đóng mô phỏng |

---

## 4. Đọc kết quả bằng monitor (Tcl Console)

Kết quả chữ hiện ở **Tcl Console** (tab dưới cùng của Vivado). Toàn bộ cũng được ghi vào file:

```
fpga/vivado/lprnet_sim/lprnet_sim.sim/sim_1/behav/xsim/simulate.log
```

Mỗi testbench in với một **nhãn** riêng, để dễ lọc (ô *Search* của Tcl Console):

| Nhãn | Ý nghĩa |
|---|---|
| `[MEM]`, `[OPROM]`, `[CONV]`, `[POOL]`, `[HEAD]`, `[CORE]`, `[AXI]` | Thông báo chính của testbench: tên test, cấu hình, số chu kỳ, dòng `PASS`/`FAIL`, chi tiết lỗi (`SAI …`) |
| `[…-MON]` | Dòng **monitor**: in tự động khi tín hiệu được theo dõi thay đổi |
| `KET QUA: PASS …` / `KET QUA: FAIL (n loi)` | **Kết luận cuối cùng**, chỉ cần nhìn dòng này |

**Hai kiểu monitor được dùng:**
* **`$monitor(...)`**: lệnh chuẩn Verilog. In một dòng **mỗi khi bất kỳ tín hiệu nào trong danh sách đổi giá trị**. Dùng cho các tín hiệu ít thay đổi: `busy/done` (conv, pool) và các tín hiệu handshake AXI. Dùng `$monitoroff` để tắt khi không cần.
* **Khối `always` kèm `$display` có điều kiện**: chỉ in ở các mốc quan trọng. Ví dụ: khi FSM của core phát lệnh mới, hoặc khi head chuyển giai đoạn. Cách này tránh in hàng triệu dòng.

**Hiểu thời gian trong monitor:** `t=… ns`. Clock 100 MHz nên 1 chu kỳ = 10 ns, cạnh lên ở …5 ns. Testbench đặt tín hiệu vào ở cạnh xuống (…0 ns), để tránh tranh chấp (race) với cạnh lên.

### 4.1 `tb_lprnet_mem`

```
[MEM] ---- TEST 1: lprnet_fmap_ram (64 x 64 bit)
[MEM-MON] t=1316 ns  we=0 waddr=63 wdata=84d8b8091a912535 | raddr=63 rdata=84d8b8091a912535
[MEM-MON] t=1320 ns  we=1 waddr=3 wdata=0123456789abcdef | raddr=3 rdata=84d8b8091a912535
[MEM-MON] t=1325 ns  we=1 waddr=3 wdata=0123456789abcdef | raddr=3 rdata=dbd504b7dd817ebb
[MEM-MON] t=1330 ns  we=0 waddr=3 wdata=0123456789abcdef | raddr=3 rdata=dbd504b7dd817ebb
[MEM-MON] t=1335 ns  we=0 waddr=3 wdata=0123456789abcdef | raddr=3 rdata=0123456789abcdef
[MEM] PASS: TEST 1 (doc tre 1 chu ky, read-first)
...
[MEM]   tu 0, kenh 0: bias=-1091 M=17636 S=24 (giai ma tu bo cuc {S,M,bias})
[MEM] KET QUA: PASS tat ca 3 test
```

**Cách đọc:**
* Ở 1320 ns, testbench vừa **ghi** vừa **đọc** địa chỉ 3.
* Cạnh lên 1325 ns: `rdata` ra giá trị **cũ** (`dbd5…`, giá trị ghi từ trước), không phải `0123…`. Đây là tính chất *read-first* của RAM.
* Cạnh lên 1335 ns: `rdata` mới thấy `0123…`.
* Dòng cuối giải mã từ đầu tiên của ROM tham số theo bố cục `{S[5:0], M[15:0], bias[31:0]}`.

### 4.2 `tb_lprnet_op_rom`

In nguyên bảng lệnh mà phần cứng sẽ chạy:

```
[OPROM] idx loai     src dst sgn  hin x win  cinw -> hout x wout outw  k     pad  s     sd wbase pbase goff grp
[OPROM]  0  CONV     A   B   1    24 x  94    1  ->  22 x  92    4  3x3  0,0  1,1   1     0    0    0   0
[OPROM]  1  GCPOOL   B   A   0    22 x  92    8  ->   4 x  18   62  5x5  0,0  5,5   1     0    0    0   0
[OPROM]  2  MAXPOOL  B   A   0    22 x  92    8  ->  20 x  90    8  3x3  0,0  1,1   1     0    0    0   0
...
[OPROM] 20  CONV     B   A   0    16 x  18   32  ->   4 x  18    3  13x1  0,0  1,1   1  1444   90    0   0
[OPROM] 21  GCPOOL   A   A   0     4 x  18    6  ->   4 x  18   62  1x1  0,0  1,1   1     0    0   56   3
[OPROM] 22  HEAD
[OPROM] 23  END
[OPROM] tong tu trong so = 2692 (DEPTH u_wrom = 2692), tong tu tham so = 93 (DEPTH u_prom = 93), so nhanh GC = 4
[OPROM] KET QUA: PASS (24 lenh hop le, 24..31 = END)
```

**Cách đọc:**
* `src → dst` cho thấy dữ liệu đi qua lại giữa 2 buffer A/B (ping-pong).
* `hin x win → hout x wout` cho thấy feature map nhỏ dần từ 24×94 xuống 4×18.
* `cinw` là số từ 8 kênh vào; `outw` là số nhóm 16 kênh ra (với CONV).
* Nếu lệnh nào sai, testbench in `LOI lenh n: …` ngay dưới dòng của lệnh đó.

### 4.3 `tb_lprnet_conv_engine`

```
[CONV] ---- TEST 1: conv 3x3 pad 1, 16 -> 32 kenh
[CONV] hin=6 win=7 cinw=2 (=16 kenh vao) coutg=2 (=32 kenh ra) k=3x3 pad=(1,1) signed=0 -> hout=6 wout=7
[CONV-MON] t=95 ns  busy=1 done=0
[CONV-MON] t=15335 ns  busy=0 done=1
[CONV] 1525 chu ky (= 1512 chu ky MAC + do tre pipeline), 168 tu ra, 673 gia tri = 0 (ReLU/kep duoi), 153 gia tri = 255 (bao hoa)
[CONV] PASS: TEST 1: conv 3x3 pad 1, 16 -> 32 kenh
...
[CONV] KET QUA: PASS tat ca 3 test
```

**Cách đọc:**
* **Số chu kỳ** = `hout·wout·coutg·kh·kw·cinw` (mỗi chu kỳ 128 MAC) + **13** chu kỳ pipeline (S1…S6, Q1…Q3, ghi 2 từ). Ví dụ 6·7·2·3·3·2 = 1512, cộng 13 = 1525.
* `gia tri = 0` và `= 255` cho biết dữ liệu thử có đi qua cả nhánh kẹp dưới (ReLU) lẫn nhánh bão hòa. Nhờ vậy cả hai nhánh của khối Q3 đều được kiểm tra.
* Khi sai, testbench in `SAI tu <dia_chi>: RTL=… mong doi=…`. Địa chỉ từ = `(oh·wout + ow)·coutg·2 + og·2 + (kênh ra ≥ 8 ? 1 : 0)`.

### 4.4 `tb_lprnet_pool_engine`

```
[POOL] ---- TEST 2: MaxPool 3x3, stride (1,2), sd=2
[POOL] gc_mode=0 hin=6 win=11 cinw=16 ocw=8 k=3x3 stride=(1,2) sd=2 -> hout=4 wout=5 ostride=8 goff=0
[POOL] 2888 chu ky, 160 tu ra
[POOL] PASS: TEST 2: MaxPool 3x3, stride (1,2), sd=2
[POOL] ---- TEST 4: GCPOOL cua so 5x5 stride 5, goff=3
[POOL]   SS: RTL=989215969  mong doi=989215969
[POOL] 308 chu ky, 12 tu ra
...
[POOL] KET QUA: PASS tat ca 5 test
```

**Cách đọc:**
* Số chu kỳ ≈ `hout·wout·ocw·kh·kw·sd` + 8 chu kỳ pipeline.
* Với GCPOOL, dòng `SS` so tổng bình phương mà phần cứng cộng dồn (qua `ss_valid/ss_add`) với giá trị tính từ mô hình. Head dùng SS này để chuẩn hóa nhánh global context.

### 4.5 `tb_lprnet_head`

```
[HEAD] ---- TEST 1: du lieu ngau nhien, SS tinh tu du lieu
[HEAD] R = 4488300 1327833 1097157 6136   SH = 23 21 22 16
[HEAD] SS = 13951327039 27811964850 55468936376 10438765446
[HEAD-MON] t=105 ns  st=1  w=x  cg=x  busy=1        <- bat dau chia R_g = Kfix_g / SS_g
[HEAD-MON] t=2785 ns  st=4  w=0  cg=0  busy=1       <- chia xong (4 x 67 chu ky), bat dau MAC
[HEAD-MON] t=270625 ns  st=11  w=0  cg=0  busy=1    <- het 18 buoc w, giai ma CTC
[HEAD] argmax RTL     : 30 30 30 ...
[HEAD] argmax mong doi: 30 30 30 ...
[HEAD] chuoi RTL (1 ky tu)     : 30
[HEAD] chuoi mong doi (1 ky tu): 30
[HEAD] 27071 chu ky
[HEAD] PASS: TEST 1: du lieu ngau nhien, SS tinh tu du lieu
[HEAD] ---- TEST 2: ep SS3 = 0 (chia cho 0 -> R3 = 0)
[HEAD] R = 4488300 1327833 1097157 0   SH = 23 21 22 16
...
[HEAD] KET QUA: PASS tat ca 2 test
```

**Cách đọc:**
* `R` là kết quả 4 phép chia, `SH` là 4 số bit dịch (đọc từ `lprnet_head_p.mem`).
* `w=x` ở dòng đầu là bình thường: thanh ghi `w` chưa được gán trước khi chia xong.
* Dữ liệu global context là ngẫu nhiên, nên chuỗi giải mã **không** phải biển số thật. Ý nghĩa của test là RTL khớp với mô hình ở mọi logit. Test với ảnh thật nằm ở `tb_lprnet_core`.
* TEST 2 ép `SS3 = 0`. Phần cứng phải cho `R3 = 0`, không bị treo hay ra giá trị rác.

### 4.6 `tb_lprnet_axi_top`

```
[AXI] ---- TEST 1: doc thanh ghi
[AXI]   ok  ID (0x10) = 4c505231
[AXI]   do tre doc = 4 chu ky tu ARVALID den RVALID, RRESP = 0
...
[AXI] ---- TEST 2: ghi pixel 5 = {00,R,G,B} = 0x00112233 vao 0x8014
[AXI-MON] t=390 ns  AW v/r=1/0  W v/r=1/0  B v/r=0/1 | ...
[AXI-MON] t=395 ns  AW v/r=1/1  W v/r=1/1  B v/r=1/1 | ...
[AXI-MON] t=405 ns  AW v/r=1/0  W v/r=1/0  B v/r=0/1 | ...
[AXI-MON] t=410 ns  AW v/r=0/0  W v/r=0/0  B v/r=0/0 | ...
[AXI]   ok  so xung img_we = 00000001
[AXI]   ok  buffer A [5] (32 bit thap) = 0091a2b3
...
[AXI]   CYCLES dang dem = 12 (core dang chay lenh 0)
[AXI] KET QUA: PASS tat ca 4 test (khong chay het mang: xem tb_lprnet)
```

**Cách đọc monitor (kênh ghi):**
* 390 ns: master bật `AWVALID`, `WVALID`.
* Cạnh lên 395 ns: slave bật **cùng lúc** `AWREADY`, `WREADY` và `BVALID`.
* Cạnh lên 405 ns: cả 3 handshake AW, W, B hoàn tất, slave hạ READY.
* 410 ns: master hạ VALID.

Một lần ghi tốn 2 chu kỳ. (Về việc `BVALID` bật cùng lúc với READY, xem `HUONG_DAN_SUA_CODE.md`, trường hợp TH26.)

**Giá trị trong buffer:** `0091a2b3` = pixel `00112233` đã bị đảo bit MSB từng kênh (`11→91`, `22→a2`, `33→b3`), tức `q = p − 128` như thiết kế.

### 4.7 `tb_lprnet_core`

```
[CORE] Nap 2256 pixel qua cong img_we/img_addr/img_bgr
[CORE-MON] chu ky       0: lenh  0 CONV     A->B  24x94 (1 tu/pixel) -> 22x92
[CORE-MON]      ... lenh 0 xong sau 72879 chu ky
[CORE-MON] chu ky   72879: lenh  1 GCPOOL   B->A  22x92 (8 tu/pixel) -> 4x18
[CORE-MON]      ... lenh 1 xong sau 14410 chu ky
[CORE-MON] chu ky   87289: lenh  2 MAXPOOL  B->A  22x92 (8 tu/pixel) -> 20x90
[CORE-MON]      ... lenh 2 xong sau 129610 chu ky
...
[CORE-MON] chu ky 1355295: lenh 19 CONV     A->B  16x21 (8 tu/pixel) -> 16x18
[CORE-MON]      ... lenh 19 xong sau 147471 chu ky
[CORE-MON] chu ky 1502766: lenh 20 CONV     B->A  16x18 (32 tu/pixel) -> 4x18
[CORE-MON]      ... lenh 20 xong sau 89871 chu ky
[CORE-MON] chu ky 1592637: lenh 21 GCPOOL   A->A  4x18 (6 tu/pixel) -> 4x18
[CORE-MON]      ... lenh 21 xong sau 442 chu ky
[CORE-MON] chu ky 1593079: lenh 22 HEAD
[CORE-MON]      SS0..3 = 2609982281 2247193697 4494538414 1682557
[CORE-MON]      ... lenh 22 xong sau 27073 chu ky
[CORE-MON] chu ky 1620152: lenh 23 END
[CORE] Xong: 1620153 chu ky = 16.20 ms @100 MHz, busy=0 done=1
[CORE] argmax  : 3 20 13 0 37 6 37 37 37 9 37 9 4 3 3 6 6 9
[CORE] mong doi: 3 20 13 0 37 6 37 37 37 9 37 9 4 3 3 6 6 9
[CORE] chuoi (11 ky tu): 3 20 13 0 6 9 9 4 3 6 9
[CORE] logits: 684/684 khop
[CORE] KET QUA: PASS - argmax, chuoi, logits khop bit-exact voi Python
```

Số chu kỳ của từng lệnh (đo từ monitor ở trên):

| Lệnh | Loại | Chu kỳ | Lệnh | Loại | Chu kỳ |
|---|---|---|---|---|---|
| 0 | CONV 3×3 | 72 879 | 12 | CONV 1×1 | 101 391 |
| 1 | GCPOOL | 14 410 | 13 | CONV 1×1 | 101 391 |
| 2 | MAXPOOL | 129 610 | 14 | CONV 3×1 | 76 047 |
| 3 | CONV 1×1 | 28 815 | 15 | CONV 1×3 | 76 047 |
| 4 | CONV 3×1 | 43 215 | 16 | CONV 1×1 | 101 391 |
| 5 | CONV 1×3 | 43 215 | 17 | GCPOOL | 92 170 |
| 6 | CONV 1×1 | 57 615 | 18 | MAXPOOL | 96 778 |
| 7 | GCPOOL | 28 810 | 19 | CONV 1×4 | 147 471 |
| 8 | MAXPOOL | 114 058 | 20 | CONV 13×1 | 89 871 |
| 9 | CONV 1×1 | 25 359 | 21 | GCPOOL | 442 |
| 10 | CONV 3×1 | 76 047 | 22 | HEAD | 27 073 |
| 11 | CONV 1×3 | 76 047 | | **Tổng** | **1 620 153** |

**Cách đọc:**
* Mỗi lệnh có 2 dòng: lúc bắt đầu (chu kỳ thứ mấy, loại lệnh, buffer nguồn → đích, kích thước) và số chu kỳ lệnh đó tiêu tốn.
* Bảng trên cho thấy lớp nào tốn thời gian nhất. Đây là số liệu có thể đưa vào báo cáo:
  * 3 lệnh tốn nhất là conv 1×4 (lệnh 19, 147 471 chu kỳ) và MaxPool lệnh 2, 8 (129 610 và 114 058);
  * MaxPool tốn nhiều vì mỗi chu kỳ chỉ đọc 1 từ 8 kênh, còn conv dùng 128 MAC/chu kỳ.
* Tổng 1 620 153 chu kỳ khớp đúng với log Vivado của 128 ảnh.
* `SS0..3` là tổng bình phương của 4 nhánh global context, được cộng dồn trong các lệnh GCPOOL 1, 7, 17, 21 rồi đưa vào HEAD.

---

## 5. Đọc kết quả bằng waveform

### 5.1 Thao tác cơ bản trong cửa sổ waveform của Vivado

* **Thêm tín hiệu:** cửa sổ *Scope* chọn khối (vd. `dut`) → cửa sổ *Objects* hiện các tín hiệu → chọn rồi chuột phải **Add to Wave Window** (hoặc kéo thả). Testbench nhỏ đã bật `log_all_signals` nên thêm sau khi chạy vẫn có đủ lịch sử. Testbench lớn phải chạy với `wave`, hoặc `restart` rồi `run all` sau khi thêm.
* **Xem toàn bộ:** nút **Zoom Fit**. Phóng to: `Ctrl` + lăn chuột, hoặc kéo chuột trên thanh thời gian.
* **Đổi hệ cơ số:** chuột phải tín hiệu → **Radix** → *Hexadecimal* / *Unsigned Decimal* / *Signed Decimal*. Logit là số có dấu, nên dùng *Signed Decimal*.
* **Nhảy theo cạnh:** chọn tín hiệu rồi bấm **Next Transition / Previous Transition**, rất tiện để nhảy tới xung `done` hay `fm_we` tiếp theo.
* **Đo thời gian:** **Add Marker** tại 2 điểm. Hiệu số thời gian hiện trên thước, chia 10 ns ra số chu kỳ.
* **Bus thành analog:** chuột phải → *Waveform Style → Analog* cho `oh`, `ow` để thấy vòng lặp dạng bậc thang.
* **Lưu bố cục waveform:** *File → Simulation Waveform → Save Configuration As…* (`.wcfg`). Lần sau mở lại bằng *Open Configuration*.

### 5.2 Cần nhìn gì trên waveform của từng testbench

**`tb_lprnet_mem`**
* Nhóm *fmap RAM*: `f_rdata` luôn đổi **1 cạnh lên sau** `f_raddr`. Đây là RAM đọc đồng bộ, mọi engine đều dựa vào độ trễ này.
* Quanh 1320 ns: `f_we = 1` và `f_raddr = f_waddr = 3`. `f_rdata` ra giá trị cũ trước, giá trị mới ở cạnh lên sau đó.

**`tb_lprnet_op_rom`**
* `idx` tăng mỗi 10 ns. Các trường `op_type`, `hin`, `wout`, `wbase`… đổi ngay (ROM tổ hợp, không có clock).
* Đặt `wbase` ở dạng *Analog* sẽ thấy một đường tăng dần qua các lệnh CONV.

**`tb_lprnet_conv_engine`**
* `start` là xung 1 chu kỳ. `busy` lên 1 ngay sau đó và giữ suốt lớp; `done` là xung 1 chu kỳ khi xong.
* **Bộ đếm vòng lặp** (`cw` nhanh nhất → `kx` → `ky` → `og` → `ow` → `oh`): zoom vào thấy `cw` chạy 0…cinw−1, rồi `kx` tăng, và cứ thế.
* Nhóm *Pipeline*: `v1` lên 1 chu kỳ sau `start` và giữ suốt quá trình đếm. `v5` trễ hơn `v1` vài chu kỳ (S2, S3, S4, S4b, S5). `res_v` → `q1_v` → `q2_v` → `q3_v` lần lượt trễ 1 chu kỳ: đó là các tầng cộng bias, nhân M, làm tròn/kẹp.
* Nhóm *Ghi kết quả*: `fm_we` luôn lên **2 chu kỳ liền** (16 kênh ra = 2 từ 64 bit; chu kỳ thứ 2 có `wr_hi`). `fm_waddr` tăng 1 giữa hai chu kỳ đó.
* `busy` xuống 13 chu kỳ sau khi bộ đếm dừng (`v1` xuống): đó là độ trễ pipeline.

**`tb_lprnet_pool_engine`**
* MaxPool: mỗi cửa sổ 3×3 (×`sd`) chiếm 9·sd chu kỳ đọc, sau đó `out_we` lên 1 chu kỳ. Khoảng cách giữa 2 xung `out_we` = 9·sd chu kỳ.
* Với `sd = 2`, `sub` đổi 0↔1 nhanh nhất: mỗi pixel đọc 2 từ, lấy kênh chẵn.
* GCPOOL (TEST 4, 5): `out_wdata_gc` (128 bit = 8 kênh × 16 bit) là tổng cửa sổ. `ss_valid` lên **2 chu kỳ sau** mỗi `out_we`, mang `ss_add` = tổng bình phương 8 kênh. `ss_rtl` tăng dần và cuối cùng bằng `ss_exp`.

**`tb_lprnet_head`**
* `st` (trạng thái FSM, hiển thị Unsigned):
  * 1 → 2 → 3: chia; `bitc` đếm 0…64 cho mỗi nhánh `g = 0…3`;
  * 4: nạp bias;
  * 5: MAC; `gc_raddr`, `hw_addr` tăng liên tục;
  * 6 → 7 → 8 → 9: nhân R và dịch, cho 16 lớp;
  * quay lại 5 cho nhánh sau;
  * 10: ghi 16 logits; `lg_we` lên 16 chu kỳ liền;
  * vòng lặp `cg = 0, 1, 2` rồi `w = 0…17`;
  * cuối cùng 11 (CTC) trong 18 chu kỳ.
* Sau giai đoạn chia, `R0…R3` giữ giá trị trùng với dòng `[HEAD] R = …` trên console.
* `lg_wdata` (Signed Decimal) là các logit. `best`/`bidx` cho thấy argmax được cập nhật dần.

**`tb_lprnet_axi_top`**
* Đặt marker ở cạnh `AWVALID` lên và ở cạnh `BVALID` xuống để thấy một lần ghi mất 2 chu kỳ.
* Kênh đọc: `ARREADY` lên 1 chu kỳ sau `ARVALID`. `RVALID` lên 3 chu kỳ sau đó (2 chu kỳ chờ RAM logits + 1 chu kỳ thanh ghi).
* Nhóm *Bên trong*: sau lần ghi vào 0x8014, `img_we` là xung 1 chu kỳ, `img_addr = 5`. Sau lần ghi CTRL, `start` là xung 1 chu kỳ, `busy` lên 1 và `op_idx` bắt đầu ở 0.

**`tb_lprnet_core`** (chạy với `-tclargs tb_lprnet_core wave`)
* Zoom Fit cả 16 ms: `op_idx` (Unsigned) là bậc thang 0 → 23.
* `conv_busy`, `pool_busy`, `head_busy` thay nhau lên 1. Không bao giờ có 2 engine chạy cùng lúc, vì FSM chỉ phát lệnh mới khi engine trước báo done.
* `cst`: 1 (ISSUE) chỉ 1 chu kỳ; 2 (WAIT) suốt thời gian lệnh chạy.
* `fa_we` / `fb_we` cho thấy lệnh đang ghi vào buffer nào (ping-pong). Với GCPOOL, cả hai đều = 0, vì kết quả ghi vào RAM GC.
* `ss0…ss3` tăng trong các lệnh GCPOOL 1, 7, 17, 21 rồi giữ nguyên tới HEAD.
* Đoạn cuối: `logit_raddr` quét 18×38 địa chỉ, `logit_rdata` (Signed Decimal) là các logit.

---

## 6. Lỗi thường gặp

| Hiện tượng | Nguyên nhân / cách sửa |
|---|---|
| `Khong doc duoc ... .mem` hoặc giá trị toàn `X` | File `.mem` chưa được add vào *simulation sources* (bước 3 của cách B), hoặc chưa tạo (`make_test_vector.py`). Với script, kiểm tra `fpga/mem/` có đủ file. |
| Mô phỏng dừng sau 1000 ns, không có dòng `KET QUA` | `xsim.simulate.runtime` vẫn là 1000 ns: đặt **all**, hoặc gõ `run all`. |
| Chạy nhầm testbench | Kiểm tra testbench in đậm trong *Simulation Sources → sim_1* (Set as Top). |
| Thêm tín hiệu vào waveform nhưng trống trơn | Tín hiệu không được ghi lại: bật `log_all_signals` (testbench nhỏ), hoặc thêm tín hiệu rồi `restart` + `run all`. |
| Lỗi biên dịch ở một testbench khác | Tất cả `tb/*.v` cùng được biên dịch. Nếu bạn sửa dở một testbench, sửa cho đúng cú pháp hoặc bỏ nó khỏi *sim_1* (chuột phải → *Disable File*). |
| `tb_lprnet_core` / `tb_lprnet` chạy lâu | Bình thường: ~1,6 triệu chu kỳ, xsim mất khoảng 0,5–2 phút (log 128 ảnh: ~32 s/ảnh). Đừng bật `log_all_signals` cho các testbench này. |
| `[TB] TIMEOUT`, `[CORE] TIMEOUT` | Engine bị treo (không có `done`). Xem waveform `op_idx` dừng ở lệnh nào, rồi chạy testbench riêng của engine đó. |
| Testbench riêng PASS nhưng `tb_lprnet_core` FAIL | Lỗi ở phần ghép nối: mux bộ nhớ, bảng lệnh, hoặc file `.mem` cũ. Chạy lại `gen_op_rom.py`, `export_fpga.py`, `make_test_vector.py`. |

---

## 7. Chạy không cần Vivado (Icarus Verilog)

Script `run_iverilog.sh` chạy được cùng các testbench bằng Icarus Verilog (miễn phí). Dùng để kiểm tra nhanh trước khi mở Vivado, hoặc trên máy không cài Vivado. Chạy trong `fpga/tb`.

Chạy 6 testbench riêng (mem, op_rom, conv, pool, head, axi_top):

```bash
./run_iverilog.sh
```

Chạy một testbench:

```bash
./run_iverilog.sh tb_lprnet_head
```

Chạy tất cả, kể cả core và hệ thống (Icarus chậm hơn xsim với bus 1024 bit, mất vài chục phút):

```bash
./run_iverilog.sh all
```

Ghi thêm waveform `.vcd`, xem bằng GTKWave:

```bash
WAVE=1 ./run_iverilog.sh tb_lprnet_pool_engine
```

Kết quả và log nằm trong `fpga/sim_out/` (đã được `.gitignore`).

---

## 8. Kết quả đã kiểm chứng

Các testbench mới đã được chạy bằng Icarus Verilog 12 trên RTL hiện tại:

| Testbench | Kết quả |
|---|---|
| `tb_lprnet_mem` | PASS 3/3 test |
| `tb_lprnet_op_rom` | PASS (24 lệnh hợp lệ, tổng trọng số 2692 / tham số 93 khớp `DEPTH`) |
| `tb_lprnet_conv_engine` | PASS 3/3 test (1525 / 148 / 661 chu kỳ) |
| `tb_lprnet_pool_engine` | PASS 5/5 test |
| `tb_lprnet_head` | PASS 2/2 test (27 071 chu kỳ / lần) |
| `tb_lprnet_axi_top` | PASS 4/4 test |
| `tb_lprnet_core` | PASS: 684/684 logits, argmax và chuỗi khớp bit-exact; 1 620 153 chu kỳ (Icarus mất ~6 phút) |
| `tb_lprnet` (hệ thống qua AXI) | PASS: biển số `3LD06994369`, logits/argmax/chuỗi khớp bit-exact |

**Kiểm tra testbench có bắt được lỗi không:** cố ý gài lỗi vào bản sao RTL. Testbench tương ứng đều báo FAIL:

| Lỗi gài vào | Testbench | Kết quả |
|---|---|---|
| Bỏ làm tròn khi requant (`t_r = t_p >>> t_s`) | `tb_lprnet_conv_engine` | FAIL (335 lỗi) |
| Quên cộng `goff` vào địa chỉ ghi của pool | `tb_lprnet_pool_engine` | FAIL (48 lỗi) |
| Đổi `BLANK` từ 37 thành 30 | `tb_lprnet_head` | FAIL (7 lỗi) |
| Sai giá trị thanh ghi ID | `tb_lprnet_axi_top` | FAIL (1 lỗi) |

**Lưu ý về `test_expected.mem`:** file kết quả mong đợi cũ trong repo được tạo từ bộ trọng số **trước** lần cập nhật `lprnet_*.mem` gần nhất. Vì vậy lần chạy đầu `tb_lprnet_core` báo lệch logits, dù số chu kỳ vẫn đúng 1 620 153. Mô hình Python `run_int` với bộ trọng số hiện tại cho ra **đúng** giá trị của RTL. Do đó `test_expected.mem` đã được tạo lại từ chính `test_image.mem`, cùng định dạng với `make_test_vector.py`. Chuỗi mong đợi trong `sw/baremetal/test_image.h` cũng được sửa thành `3LD06994369`.

Mỗi khi chạy lại `export_fpga.py`, nhớ chạy lại `make_test_vector.py`, nếu không `tb_lprnet` / `tb_lprnet_core` sẽ FAIL vì so với kết quả cũ.

Trên Vivado (xsim), kết quả phải giống hệt bảng trên. Nếu khác, xem mục 6.
