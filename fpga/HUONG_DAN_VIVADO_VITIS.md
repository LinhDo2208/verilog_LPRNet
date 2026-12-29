# HƯỚNG DẪN: MÔ PHỎNG, VẼ SƠ ĐỒ RTL TRÊN VIVADO VÀ TẠO FILE NẠP BOARD QUA VITIS

Tài liệu này hướng dẫn 3 việc, theo đúng các script có trong repo:

1. [Chạy mô phỏng (Vivado Simulator)](#1-chạy-mô-phỏng-vivado-simulator)
2. [Tạo hình sơ đồ RTL trên giao diện Vivado](#2-tạo-hình-sơ-đồ-rtl-trên-giao-diện-vivado)
3. [Tạo bitstream, file `.xsa` và nạp board ZCU104 qua Vitis](#3-tạo-bitstream-xsa-và-nạp-board-qua-vitis)

Phụ lục: [Lỗi thường gặp](#4-lỗi-thường-gặp) · [Tóm tắt lệnh](#5-tóm-tắt-nhanh)

---

## 0. Chuẩn bị

| Cần có | Ghi chú |
|---|---|
| Vivado + Vitis (cùng một phiên bản, 2022.1 trở lên) | Cài bản *Vitis* sẽ có cả Vivado. Khi cài, tick họ **Zynq UltraScale+ MPSoC** |
| Board file ZCU104 | Vivado → **Tools → Vivado Store… → Boards** → tìm *ZCU104* → Install. Không có board file thì script vẫn chạy được, nhưng PS sẽ không được cấu hình DDR/MIO theo board, nên **nên cài** |
| Driver cáp USB JTAG/UART | Cài cùng Vivado (*Install Cable Drivers*). Trên Windows, sau khi cắm board sẽ thấy 4 cổng COM trong Device Manager |
| Repo đặt ở đường dẫn **không có dấu cách, không có chữ tiếng Việt có dấu** | Ví dụ `D:/lprnet/verilog_LPRNet`. Đường dẫn kiểu `D:/Đồ án/...` làm Vivado/Vitis báo lỗi khó hiểu |

**Mở terminal của Vivado:**
* Windows: Start menu → **Vivado 20xx.x Tcl Shell**, hoặc cmd rồi chạy `C:\Xilinx\Vivado\20xx.x\settings64.bat`.
* Linux: `source /tools/Xilinx/Vivado/20xx.x/settings64.sh`.

**Nếu đang ở trong giao diện Vivado:** mọi lệnh Tcl trong tài liệu gõ được ở **Tcl Console** (ô dưới cùng cửa sổ). Đường dẫn Windows viết bằng dấu `/`, ví dụ `cd D:/lprnet/verilog_LPRNet/fpga/vivado`.

**Các file trọng số `.mem`** (`fpga/mem/lprnet_*.mem`) phải có sẵn, vì cả mô phỏng lẫn bitstream đều đọc chúng. Nếu export lại trọng số (README mục 3) thì phải mô phỏng và build lại.

---

## 1. Chạy mô phỏng (Vivado Simulator)

**Muốn bấm hoàn toàn trên GUI, từng testbench và full model nhiều ảnh, từng bước:** xem [`HUONG_DAN_MO_PHONG_GUI.md`](HUONG_DAN_MO_PHONG_GUI.md).

Hướng dẫn rất chi tiết cho từng testbench (đọc monitor, waveform, lỗi) nằm trong [`tb/HUONG_DAN_TESTBENCH.md`](tb/HUONG_DAN_TESTBENCH.md). Phần này tóm tắt các bước cần làm.

### 1.1 Chọn testbench

| Testbench | Kiểm tra | Thời gian chạy (ước lượng) |
|---|---|---|
| `tb_lprnet_mem`, `tb_lprnet_op_rom` | RAM/ROM, bảng 24 lệnh | vài giây |
| `tb_lprnet_conv_engine`, `tb_lprnet_pool_engine`, `tb_lprnet_head` | Từng engine | vài giây – 1 phút |
| `tb_lprnet_axi_top` | Giao tiếp AXI4-Lite, bản đồ thanh ghi | vài giây |
| `tb_lprnet_core` | Cả lõi, không qua AXI | 0,5–2 phút |
| `tb_lprnet` (mặc định) | Cả hệ thống qua AXI, so bit-exact với Python | 0,5–2 phút |
| `tb_lprnet_multi` | Nhiều ảnh, tính độ chính xác | 20–40 giây × số ảnh |

Nên chạy các testbench nhỏ trước, rồi mới chạy `tb_lprnet`.

### 1.2 Cách A – dùng script `sim_only.tcl` (nhanh nhất)

Script tạo một project nhỏ `fpga/vivado/lprnet_sim` chỉ để mô phỏng. Nó add `rtl/*.v`, `tb/*.v`, `mem/*.mem`, đặt testbench làm top, đặt thời gian chạy = `all` rồi chạy luôn.

Từ terminal, trong thư mục `fpga/vivado`:

```bash
vivado -mode gui -source sim_only.tcl -tclargs tb_lprnet_conv_engine
```

* `-mode gui`: mở giao diện, có waveform. Đổi thành `-mode batch` nếu chỉ muốn xem kết quả chữ trên console.
* Thay `tb_lprnet_conv_engine` bằng tên testbench khác. Không ghi gì là `tb_lprnet`; ghi `multi` là `tb_lprnet_multi`.
* Với 3 testbench lớn (`tb_lprnet`, `tb_lprnet_core`, `tb_lprnet_multi`), thêm chữ `wave` để có sẵn waveform các tín hiệu chính:

```bash
vivado -mode gui -source sim_only.tcl -tclargs tb_lprnet wave
```

Nếu Vivado đã mở sẵn, gõ trong **Tcl Console**:

```tcl
cd D:/lprnet/verilog_LPRNet/fpga/vivado
set argv {tb_lprnet_head}
source sim_only.tcl
```

### 1.3 Cách B – bấm tay trong project đầy đủ

Project đầy đủ (tạo ở mục 3.1) đã có sẵn testbench và các file `test_*.mem` trong *Simulation Sources*.

1. **Sources → Hierarchy → Simulation Sources → sim_1**. Chuột phải testbench muốn chạy → **Set as Top** (mặc định là `tb_lprnet`).
2. **Flow Navigator → SIMULATION → Simulation Settings → tab Simulation**:
   * `xsim.simulate.runtime` = `all`. Script đã đặt sẵn; nếu để `1000ns` thì mô phỏng dừng quá sớm.
   * Testbench nhỏ: có thể tick `xsim.simulate.log_all_signals`. **Không** tick cho 3 testbench lớn (file waveform sẽ lên hàng GB).
3. **Flow Navigator → SIMULATION → Run Simulation → Run Behavioral Simulation**.
4. Đổi testbench: đóng mô phỏng (dấu X trên thanh *SIMULATION*), *Set as Top* testbench khác, chạy lại.

### 1.4 Đọc kết quả

* **Tcl Console** in các dòng `[TB] ...`, cuối cùng là `PASS` hoặc `FAIL`. Với `tb_lprnet` mong đợi:
  ```
  [TB] ID = 4c505231
  [TB] Xong sau 1620153 chu ky (16.20 ms @100 MHz)
  [TB] BIEN SO = ...
  [TB] PASS: logits/argmax/chuoi khop bit-exact voi mo hinh Python
  ```
  (Số chu kỳ có thể lệch chút nếu bạn đã đổi ảnh/trọng số.)
* Log đầy đủ: `fpga/vivado/lprnet_sim/lprnet_sim.sim/sim_1/behav/xsim/simulate.log`.
* **Waveform:** kéo tín hiệu từ cửa sổ *Scope/Objects* vào waveform, hoặc `source fpga/tb/wave/<ten_testbench>.tcl`. Lệnh hay dùng: `restart`, `run all`, `run 10 us`. Muốn chụp hình waveform cho báo cáo: phóng to đoạn cần xem, chuột phải tên tín hiệu → **Radix** (hex/unsigned) cho dễ đọc, rồi chụp màn hình (Windows: `Win + Shift + S`).

---

## 2. Tạo hình sơ đồ RTL trên giao diện Vivado

Sơ đồ cần lấy cho báo cáo là **Elaborated Design** (sơ đồ ở mức RTL: khối module, thanh ghi, mux, cộng, nhân). Không lấy *Synthesized Design*: sơ đồ đó toàn LUT/FF/DSP, rất rối.

### 2.1 Mở sơ đồ của khối `lprnet_axi_top`

Mở project đầy đủ `fpga/vivado/lprnet_zcu104/lprnet_zcu104.xpr` (tạo ở mục 3.1). Project này có các file trọng số `.mem` trong *Design Sources*, nên Vivado đọc được nội dung ROM khi elaborate.

Top của project là `system_wrapper` (block design). Nếu bấm *Open Elaborated Design* ngay, sơ đồ chỉ cho thấy khối Zynq và khối `lprnet_0`. Có 2 cách để xem riêng bộ tăng tốc.

**Cách 1 – lệnh Tcl, không làm đổi top của project (khuyên dùng).** Gõ trong Tcl Console:

```tcl
synth_design -rtl -top lprnet_axi_top -name rtl_lprnet
```

Vivado mở Elaborated Design với top là `lprnet_axi_top`. Sau đó vào **Flow Navigator → RTL ANALYSIS → Schematic** (hoặc nhấn `F4`).

**Cách 2 – bấm tay.**
1. **Sources → Design Sources**, chuột phải `lprnet_axi_top` → **Set as Top**.
2. **Flow Navigator → RTL ANALYSIS → Open Elaborated Design → Schematic**.
3. **Xong việc phải đặt lại top**: chuột phải `system_wrapper` → **Set as Top**. Quên bước này thì bước Generate Bitstream ở mục 3 sẽ build sai top.

Có thể làm tương tự với project mô phỏng `lprnet_sim`, nhưng project này đặt file `.mem` ở *Simulation Sources*. Khi đó Vivado sẽ cảnh báo không tìm thấy file `.mem`. Sơ đồ vẫn vẽ được, nhưng nên dùng project đầy đủ.

### 2.2 Đi vào từng khối con

Sơ đồ ban đầu có khối `u_core` và logic AXI. Trong `u_core` có:

| Khối con | Module |
|---|---|
| `u_conv` | lprnet_conv_engine |
| `u_pool` | lprnet_pool_engine |
| `u_head` | lprnet_head |
| `u_ops` | bảng lệnh |
| `u_fmap_a`, `u_fmap_b` | RAM feature map |
| `u_wrom`, `u_prom`, `u_hwrom` | ROM trọng số / tham số |
| `u_gc`, `u_logits` | RAM global context / logits |

* **Mở rộng một khối tại chỗ:** bấm dấu `+` ở góc khối, hoặc double-click.
* **Vẽ riêng một khối trong cửa sổ mới (sạch hơn, hợp để chụp):** mở tab **Netlist** (cạnh tab Sources), mở cây `u_core`, chọn ví dụ `u_conv`, chuột phải → **Schematic** (`F4`).
* **Vẽ một module riêng làm top:** ví dụ `synth_design -rtl -top lprnet_conv_engine -name rtl_conv`.
* **Thu gọn / sắp lại:** chuột phải nền → *Collapse All* hoặc *Regenerate*. Nút **Fit** (`Ctrl + 0`) cho vừa khung.
* Chuột phải một khối → **Go to Source** để mở dòng Verilog tương ứng.

### 2.3 Xuất hình ra file

**Cách 1 – xuất từ menu.** Khi cửa sổ Schematic đang được chọn: **File → Export → Export Schematic…** → chọn định dạng **PDF** hoặc **SVG**, hướng *Landscape*, phạm vi (*All / Visible*). Tuỳ phiên bản, mục này có thể nằm ở chuột phải nền schematic. Nếu không thấy mục này, dùng `Ctrl + P` → máy in *Microsoft Print to PDF*.

**Cách 2 – lệnh Tcl** (cửa sổ schematic phải đang mở):

```tcl
write_schematic -format pdf -orientation landscape -scope visible -force D:/lprnet/hinh/rtl_lprnet_axi_top.pdf
```

```tcl
write_schematic -format svg -scope visible -force D:/lprnet/hinh/rtl_lprnet_axi_top.svg
```

* **SVG** chèn thẳng vào Word (Insert → Pictures) và vẫn nét khi phóng to; nên dùng định dạng này cho báo cáo.
* Cần PNG: mở SVG/PDF bằng trình duyệt hoặc Inkscape rồi export PNG, hoặc chụp màn hình.
* Nền tối: Tools → Settings → *Colors* (hoặc *Display*) → chọn theme sáng trước khi xuất, cho hình in ra dễ đọc.

### 2.4 Hình block design (Zynq + SmartConnect + lprnet_0)

Mở **Flow Navigator → IP INTEGRATOR → Open Block Design**, rồi:
* chuột phải nền canvas → **Save as PDF File…**, hoặc
* gõ lệnh Tcl:

```tcl
write_bd_layout -format pdf -orientation landscape -force D:/lprnet/hinh/block_design.pdf
```

```tcl
write_bd_layout -format svg -force D:/lprnet/hinh/block_design.svg
```

---

## 3. Tạo bitstream, `.xsa` và nạp board qua Vitis

Luồng tổng quát:

```
create_project.tcl ──► Block Design ──► Generate Bitstream ──► Export Hardware (.xsa, có bitstream)
                                                                    │
                     Vitis: Platform (từ .xsa) ──► Application (main.c) ──► Build ──► Run trên board (JTAG)
                                                                                  └─► (tuỳ chọn) BOOT.BIN cho thẻ SD
```

### 3.1 Tạo project Vivado + Block Design

**Cách A – trong GUI:** mở Vivado → **Tools → Run Tcl Script…** → chọn `fpga/vivado/create_project.tcl`. Hoặc gõ trong Tcl Console:

```tcl
cd D:/lprnet/verilog_LPRNet/fpga/vivado
source create_project.tcl
```

**Cách B – terminal, tạo project và build luôn** (bitstream + `.xsa`, mất khoảng 30–60 phút tuỳ máy):

```bash
vivado -mode batch -source create_project.tcl -tclargs build
```

Script tạo project `fpga/vivado/lprnet_zcu104/lprnet_zcu104.xpr`, part `xczu7ev-ffvc1156-2-e`. Nó cũng tạo block design `system`:
* Zynq UltraScale+ MPSoC (preset ZCU104, `pl_clk0` = 100 MHz, cổng `M_AXI_HPM0_FPD`, ngắt `pl_ps_irq0`);
* AXI SmartConnect;
* `lprnet_0` (module `lprnet_axi_top`) ở địa chỉ **0xA000_0000**, 64 KB;
* `irq_done` nối vào `pl_ps_irq0`;
* HDL wrapper `system_wrapper` làm top.

**Kiểm tra sau khi tạo:**
1. **Open Block Design**: thấy 4 khối (Zynq, SmartConnect, Processor System Reset, `lprnet_0`) được nối đủ.
2. Tab **Address Editor**: `lprnet_0/s_axi` có *Offset* `0xA000_0000`, *Range* `64K`.
3. Bấm **Validate Design** (`F6`): không có lỗi đỏ.

> **Nếu script dừng ở bước block design** (khác phiên bản Vivado), có thể làm tay:
> 1. **Create Block Design** tên `system`.
> 2. **Add IP** → *Zynq UltraScale+ MPSoC* → **Run Block Automation** (tick *Apply Board Preset*).
> 3. Double-click khối Zynq:
>    * *PS-PL Configuration → PS-PL Interfaces → Master Interface*: chỉ bật **AXI HPM0 FPD**;
>    * *Clock Configuration → Output Clocks → PL Fabric Clocks*: **PL0 = 100 MHz**;
>    * *PS-PL Configuration → General → Interrupts → PL to PS → IRQ0[0-7]* = 1.
> 4. Kéo `lprnet_axi_top` từ *Sources* thả vào canvas (*Add Module to Block Design*).
> 5. **Run Connection Automation** (chọn `s_axi`). Nối tay chân `irq_done` → `pl_ps_irq0`.
> 6. **Address Editor**: đặt offset `0xA000_0000`, range `64K`. Validate (`F6`).
> 7. Trong *Sources*, chuột phải `system.bd` → **Create HDL Wrapper** (*Let Vivado manage*) → chuột phải wrapper → **Set as Top**.

### 3.2 Generate Bitstream

1. **Flow Navigator → PROGRAM AND DEBUG → Generate Bitstream**. Vivado tự chạy Synthesis → Implementation → Bitstream; bấm *OK* nếu hỏi số job.
2. Chờ xong (góc phải trên hiện *write_bitstream Complete*). Hộp thoại hỏi tiếp thì chọn **Open Implemented Design** hoặc *Cancel*.
3. **Kiểm tra timing:** trong *Project Summary*, hoặc *Open Implemented Design → Report Timing Summary*. **WNS phải ≥ 0**. Nếu âm, giảm clock PL0 xuống 75 MHz rồi build lại: double-click Zynq → Clock Configuration, hoặc sửa `PSU__CRL_APB__PL0_REF_CTRL__FREQMHZ` trong `create_project.tcl`.
4. **Lấy số liệu tài nguyên/công suất cho báo cáo:** *Open Implemented Design → Report Utilization* (tab *Hierarchy* → dòng `lprnet_0`) và *Report Power*.

### 3.3 Export Hardware → file `.xsa`

1. **File → Export → Export Hardware…** → Next.
2. *Output*: chọn **Include bitstream** → Next.
3. *Files*: tên `lprnet_zcu104`, thư mục `.../fpga/vivado/output` → Next → **Finish**.

Hoặc dùng lệnh Tcl, khi project đang mở và đã có bitstream:

```tcl
write_hw_platform -fixed -include_bit -force -file D:/lprnet/verilog_LPRNet/fpga/vivado/output/lprnet_zcu104.xsa
```

Nếu đã chạy `-tclargs build` (hoặc `source build.tcl`), file này **đã có sẵn** trong `fpga/vivado/output/`, cùng với `lprnet.bit`, `lprnet.hwh` và các báo cáo `.rpt`.

> File `.xsa` chứa cấu hình PS, bản đồ địa chỉ và bitstream. Vitis chỉ cần file này. **Mỗi lần build lại bitstream phải export lại `.xsa` và cập nhật platform trong Vitis** (mục 3.6).

### 3.4 Chuẩn bị chương trình cho ARM

Có 2 chương trình bare-metal, chọn một:

| Chương trình | Dùng khi | File cần chép vào thư mục `src` |
|---|---|---|
| `sw/baremetal/main.c` | Chạy thử nhanh với 1 ảnh nhúng sẵn | `main.c` + `test_image.h` (tạo bằng `python fpga/python/make_test_vector.py --image <ảnh>`) |
| `sw/baremetal_uart/main_uart.c` | Gửi nhiều ảnh từ máy tính qua UART, đo thời gian, tính độ chính xác | chỉ `main_uart.c` |

Cả hai truy cập bộ tăng tốc qua `Xil_Out32/Xil_In32` ở địa chỉ `0xA0000000`, đúng địa chỉ đã gán trong block design.

### 3.5 Tạo platform và application trong Vitis

Vitis có 2 kiểu giao diện. **Vitis Classic** là bản ≤ 2023.1; với bản 2023.2–2024.x thì mở bằng `vitis -classic`. **Vitis Unified IDE** là bản 2023.2 trở lên, mặc định. Làm theo đúng giao diện bạn đang có.

#### a) Vitis Classic (Eclipse)

1. Mở Vitis → chọn **workspace** mới, ví dụ `D:/lprnet/vitis_ws` (không dấu cách, không tiếng Việt).
2. **File → New → Platform Project…**:
   * tên `lprnet_platform` → Next;
   * *Create a new platform from hardware (XSA)* → **Browse** tới `fpga/vivado/output/lprnet_zcu104.xsa`;
   * *Operating system*: **standalone**, *Processor*: **psu_cortexa53_0**, tick **Generate boot components** → Finish.
3. Chuột phải `lprnet_platform` → **Build Project** (biên dịch BSP, FSBL, PMU firmware).
4. **File → New → Application Project…**:
   * chọn platform `lprnet_platform` → Next;
   * tên `lprnet_app`, *Target processor* `psu_cortexa53_0` → Next;
   * *Domain*: `standalone on psu_cortexa53_0` → Next;
   * *Template*: **Hello World** → Finish.
5. Thay mã nguồn:
   * trong `lprnet_app/src`, xoá `helloworld.c`;
   * chuột phải `src` → **Import Sources…** (hoặc kéo thả) → chọn `main.c` + `test_image.h` (hoặc `main_uart.c`).
6. Chuột phải `lprnet_app_system` (hoặc `lprnet_app`) → **Build Project**. Console phải báo build xong, sinh `lprnet_app.elf`.

#### b) Vitis Unified IDE (2023.2 trở lên)

1. Mở Vitis → **Open Workspace** (thư mục mới).
2. **File → New Component → Platform**:
   * tên `lprnet_platform`;
   * *Hardware Design*: chọn `lprnet_zcu104.xsa`;
   * *Operating system* **standalone**, *Processor* **psu_cortexa53_0**;
   * tick *Generate Boot artifacts* → Finish.
3. Ở khung **FLOW** (bên trái, phía dưới), chọn component `lprnet_platform` → **Build**.
4. **File → New Example… → Hello World** (hoặc *New Component → Application*):
   * chọn platform `lprnet_platform`, domain `standalone_psu_cortexa53_0`;
   * tên `lprnet_app` → Finish.
5. Trong `lprnet_app/src`, xoá `helloworld.c`, thêm `main.c` + `test_image.h` (hoặc `main_uart.c`): chuột phải `src` → *Import → Files*, hoặc kéo thả.
6. Chọn `lprnet_app` trong khung **FLOW** → **Build**.

### 3.6 Nạp board và chạy (JTAG)

1. **Đặt chế độ boot JTAG:** công tắc **SW6** trên ZCU104, cả 4 vị trí **ON** (mode `0000`). Khi boot từ thẻ SD thì đặt **ON-OFF-OFF-OFF**. Đối chiếu nhãn in cạnh công tắc trên board hoặc tài liệu UG1267 trước khi bật nguồn.
2. Cắm cáp **micro-USB JTAG/UART** (cổng ghi *USB JTAG/UART* trên board, ZCU104 là J164) và nguồn 12 V, bật công tắc nguồn.
3. **Mở terminal** 115200 baud, 8N1, không flow control, ở cổng **UART0**. ZCU104 tạo 4 cổng COM; UART0 thường là cổng có số nhỏ thứ hai. Dùng PuTTY/Tera Term, hoặc *Vitis Serial Terminal*:
   * Classic: *Window → Show View → Vitis Serial Terminal*;
   * Unified: *View → Serial Monitor*.
4. **Chạy chương trình:**
   * **Classic:** chuột phải `lprnet_app` → **Run As → Launch Hardware (Single Application Debug)**.
   * **Unified:** chọn `lprnet_app` trong khung **FLOW** → **Run** (lần đầu tạo cấu hình *Launch Hardware*). Muốn chạy từng bước thì chọn **Debug**.

   Vitis tự làm các bước: reset → chạy PMU firmware + FSBL (khởi tạo DDR, clock) → nạp bitstream → nạp `.elf` → chạy. Muốn chắc chắn bitstream được nạp: mở *Run Configurations*, kiểm tra **Program FPGA** đã tick (Classic) hoặc *Bitstream file* đã trỏ đúng (Unified).
5. **Kết quả trên terminal** khi dùng `main.c`:
   ```
   === LPRNet tren FPGA ZCU104 ===
   Bien so  : 30A12345
   Mong doi : 30A12345 (mo hinh so nguyen tren PC) -> KHOP
   18 vi tri: 3-0A-1-2-34-5---- (truoc khi giai ma CTC)
   Thoi gian PL: 16xxxxx chu ky = 16xxx us @100MHz
   ```
   Dùng `main_uart.c` thì terminal in `LPRNET READY`. Sau đó **đóng terminal** và chạy trên máy tính:
   ```bash
   python fpga/sw/uart/lprnet_uart.py --port COM5 --image_dir D:/lprnet/anh_test --compare
   ```
   (Đổi `COM5` thành cổng UART0 của bạn; chi tiết ở README mục 7, Cách C.)

**Sau khi build lại bitstream trong Vivado:**
1. Export lại `.xsa`, ghi đè file cũ.
2. Cập nhật platform trong Vitis:
   * Classic: chuột phải `lprnet_platform` → **Update Hardware Specification** → Build lại platform và app;
   * Unified: platform → *Settings* → *Switch XSA* / *Update Hardware Design*.

### 3.7 (Tuỳ chọn) Cho board tự chạy khi bật nguồn – `BOOT.BIN` trên thẻ SD

1. **Classic:** *Xilinx → Create Boot Image → Zynq and Zynq Ultrascale*. **Unified:** *Vitis → Create Boot Image → Zynq MP*.
2. Thêm các partition **theo đúng thứ tự**:

   | # | File | Partition type | Destination |
   |---|---|---|---|
   | 1 | `fsbl.elf` (trong platform, thư mục `zynqmp_fsbl` / `boot`) | **bootloader** | `psu_cortexa53_0` |
   | 2 | `pmufw.elf` | **pmu (loaded by bootrom)** | — |
   | 3 | `lprnet.bit` (bitstream) | datafile | **PL** |
   | 4 | `lprnet_app.elf` | datafile | `psu_cortexa53_0` |

3. **Create Image** → được `BOOT.BIN`. Chép vào phân vùng FAT32 của thẻ SD.
4. Đặt **SW6 về SD boot** (ON-OFF-OFF-OFF), cắm thẻ, bật nguồn. Chương trình tự chạy và in ra UART.

Với Vitis Classic, khi platform có *Generate boot components*, build project `lprnet_app_system` thường cũng sinh sẵn `BOOT.BIN` trong thư mục `Debug/sd_card` (hoặc `_ide/bootimage`).

---

## 4. Lỗi thường gặp

| Hiện tượng | Nguyên nhân / cách sửa |
|---|---|
| Mô phỏng dừng ở 1000 ns, không có `PASS` | `xsim.simulate.runtime` chưa đặt `all`. Hoặc gõ `run all` trong Tcl Console |
| `$readmemh: cannot open file lprnet_*.mem` | File `.mem` chưa có trong project (Simulation Sources với mô phỏng, Design Sources với synthesis/elaborate). Add lại với *File type = Memory Initialization Files* |
| `Not enough words in the file` (tb_lprnet_multi) | Bình thường: mảng dành cho 128 ảnh nhưng file chỉ có N ảnh |
| Elaborated Design chỉ thấy khối Zynq + `lprnet_0` | Top đang là `system_wrapper`. Dùng `synth_design -rtl -top lprnet_axi_top -name rtl_lprnet` (mục 2.1) |
| Generate Bitstream ra thiết kế không có Zynq | Đã *Set as Top* `lprnet_axi_top` để xem schematic mà quên đặt lại `system_wrapper` |
| Lỗi suy ra URAM khi synthesis | Đổi `(* ram_style = "ultra" *)` thành `"block"` trong `rtl/lprnet_mem.v` |
| WNS < 0 | Giảm clock PL0 (75 MHz) rồi build lại |
| Vitis báo lỗi khi tạo platform / build | Đường dẫn workspace hoặc `.xsa` có dấu cách/tiếng Việt; hoặc Vitis khác phiên bản với Vivado đã tạo `.xsa` |
| Launch Hardware báo không thấy target | Chưa bật nguồn, cáp USB cắm sai cổng (phải là cổng USB JTAG/UART), thiếu driver cáp, hoặc SW6 chưa ở JTAG |
| Terminal không in gì | Sai cổng COM (thử 3 cổng còn lại), sai baud (115200), hoặc terminal đang bị chương trình khác giữ cổng |
| Đọc thanh ghi ID không ra `0x4C505231` / treo khi đọc | Bitstream chưa được nạp (kiểm tra *Program FPGA*), hoặc `.xsa` cũ không khớp bitstream mới |

---

## 5. Tóm tắt nhanh

```bash
# Mô phỏng 1 testbench có GUI (trong fpga/vivado)
vivado -mode gui -source sim_only.tcl -tclargs tb_lprnet_conv_engine
```

```bash
# Tạo project + bitstream + .xsa (trong fpga/vivado)
vivado -mode batch -source create_project.tcl -tclargs build
```

```tcl
# Sơ đồ RTL (Tcl Console, project lprnet_zcu104 đang mở)
synth_design -rtl -top lprnet_axi_top -name rtl_lprnet
write_schematic -format svg -scope visible -force D:/lprnet/hinh/rtl_top.svg
```

Sau đó trong Vitis:
1. Platform từ `fpga/vivado/output/lprnet_zcu104.xsa` (standalone, `psu_cortexa53_0`).
2. App *Hello World*, thay bằng `main.c` + `test_image.h`.
3. Build → SW6 = JTAG → Run / Launch Hardware → xem UART 115200.
