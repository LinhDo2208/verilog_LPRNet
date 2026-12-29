# Giải thích chi tiết code chạy LPRNet trên FPGA ZCU104

Tài liệu này giải thích **từng file** mà mình đã thêm vào nhánh `claude/affectionate-maxwell-x4a6bf` để chạy model
LPRNet (nhận diện biển số) trên board ZCU104. Phần **Verilog** và **Python** được giải thích kỹ nhất: mục đích,
thuật toán, định dạng dữ liệu, từng khối/từng tầng pipeline, độ rộng bit và lý do thiết kế.
Hướng dẫn *cách chạy* từng bước nằm trong [`README.md`](README.md); file này tập trung vào *code làm gì và vì sao*.

---

## Mục lục

1. [Bức tranh tổng thể](#1-bức-tranh-tổng-thể)
2. [Từ model PyTorch đến phép tính số nguyên](#2-từ-model-pytorch-đến-phép-tính-số-nguyên)
3. [Bố cục dữ liệu trong bộ nhớ](#3-bố-cục-dữ-liệu-trong-bộ-nhớ)
4. [Các file Verilog (`fpga/rtl`, `fpga/tb`)](#4-các-file-verilog)
   - 4.1 `lprnet_axi_top.v` · 4.2 `lprnet_core.v` · 4.3 `lprnet_op_rom.v` · 4.4 `lprnet_conv_engine.v`
   - 4.5 `lprnet_pool_engine.v` · 4.6 `lprnet_head.v` · 4.7 `lprnet_mem.v` · 4.8 `tb_lprnet.v` · 4.9 `tb_lprnet_multi.v`
5. [Các file Python (`fpga/python`, `run_logger.py`, `fpga/sw/pynq`)](#5-các-file-python)
6. [Script Vivado (`fpga/vivado`)](#6-script-vivado)
7. [Phần mềm trên board (`fpga/sw`)](#7-phần-mềm-trên-board)
8. [Các file dữ liệu (`fpga/mem`, `fpga/test_images`)](#8-các-file-dữ-liệu)
9. [Thay đổi trong các file gốc của repo](#9-thay-đổi-trong-các-file-gốc-của-repo)
10. [Cách đã kiểm tra & muốn sửa thì sửa ở đâu](#10-cách-đã-kiểm-tra--muốn-sửa-thì-sửa-ở-đâu)

---

## 1. Bức tranh tổng thể

```
PC (Python)                                  Board ZCU104
──────────────────────────                   ──────────────────────────────────────────────────────────
Best_LPRNet_model.pth                        PS (ARM Cortex-A53)              PL (FPGA, 100 MHz)
   │ export_fpga.py                            PYNQ / Vitis                    lprnet_axi_top
   ▼  (gộp BN, lượng tử hoá int8)               │  đọc ảnh, ghép 2 dòng,          │ AXI4-Lite slave
mem/*.mem  ─────────(nằm trong bitstream)────►  │  resize 94x24                   ▼
                                                │──── ghi 2256 pixel ─────────► lprnet_core
ảnh biển số đã cắt                              │──── CTRL.start ─────────────►   ├─ op_rom (24 lệnh)
   │ make_test_vector.py                        │                                 ├─ conv_engine
   ▼                                            │◄─── STATUS.done ────────────    ├─ pool_engine
test_image.mem / test_expected.mem              │◄─── chuỗi, argmax, logits ──    ├─ head
   │                                                                              └─ RAM/ROM
   ▼ tb_lprnet.v (mô phỏng, so sánh bit-exact)
```

Ý tưởng chính:

* **Toàn bộ mạng chạy trên PL.** PS chỉ làm tiền xử lý ảnh (giống hệt lúc train) và đọc kết quả.
* **Trọng số nằm sẵn trong bitstream** (Block RAM được khởi tạo bằng `$readmemh`), nên lúc chạy không phải nạp trọng số.
* **Một engine dùng chung cho nhiều lớp.** Thay vì làm riêng phần cứng cho từng lớp, có 1 engine conv tổng quát,
  1 engine pool và 1 khối head. Một **bảng lệnh** (`lprnet_op_rom.v`) mô tả 24 bước; bộ điều khiển chạy lần lượt từng bước.
* **Có một mô hình Python "bit-exact"** (`lprnet_fpga.py::run_int`) làm đúng từng phép tính số nguyên như phần cứng.
  Nhờ vậy: (1) testbench so sánh RTL với Python đến từng bit; (2) độ chính xác Python báo ra chính là độ chính xác trên board.

---

## 2. Từ model PyTorch đến phép tính số nguyên

### 2.1 Các lớp của LPRNet (theo `LPRNet.py`)

Ảnh vào `3×24×94` (BGR, chuẩn hoá `(p−127.5)·0.0078125`):

| Chỉ số trong `backbone` | Lớp | Kích thước ra |
|---|---|---|
| 0,1,2 | Conv 3×3 (3→64) + BN + ReLU → **f0** | 64×22×92 |
| 3 | MaxPool3d (1,3,3), stride (1,1,1) | 64×20×90 |
| 4,5,6 | small_basic_block(64→128) + BN + ReLU → **f1** | 128×20×90 |
| 7 | MaxPool3d (1,3,3), stride (2,1,2) | 64×18×44 |
| 8,9,10 | small_basic_block(64→256) + BN + ReLU | 256×18×44 |
| 11,12,13 | small_basic_block(256→256) + BN + ReLU → **f2** | 256×18×44 |
| 14 | MaxPool3d (1,3,3), stride (4,1,2) | 64×16×21 |
| 15,19 | Dropout (bỏ khi suy luận) | |
| 16,17,18 | Conv (1×4) 64→256 + BN + ReLU | 256×16×18 |
| 20,21,22 | Conv (13×1) 256→38 + BN + ReLU → **f3** | 38×4×18 |

`small_basic_block(cin, cout)` = Conv1×1(cin→cout/4) + ReLU + Conv3×1 (pad 1,0) + ReLU + Conv1×3 (pad 0,1) + ReLU + Conv1×1(→cout).

**Global context:** f0, f1 qua AvgPool 5×5/5; f2 qua AvgPool (4,10)/(4,2); f3 giữ nguyên → đều thành `C×4×18`.
Mỗi nhánh chia cho `mean(f²)` (theo từng ảnh), nối lại (64+128+256+38 = 486 kênh), Conv 1×1 (486→38) ("container"),
rồi lấy trung bình theo chiều cao → **logits 38×18**: 18 bước thời gian, mỗi bước 38 lớp (0–9, chữ cái, `Đ`, blank `-`).

**MaxPool3d trên tensor 4D:** PyTorch coi tensor `(N, C, H, W)` là *không có batch* với `D = C`. Kernel `(1,3,3)` stride
`(s_d, 1, s_w)` nghĩa là **lấy các kênh 0, s_d, 2s_d, …** rồi max 3×3. Vì vậy maxpool thứ 2 giữ kênh chẵn (128→64),
maxpool thứ 3 giữ kênh chia hết cho 4 (256→64). Phần cứng làm đúng như vậy (xem 4.5).

### 2.2 Gộp BatchNorm vào Conv (`fold_bn`)

BN: `y = γ·(x − μ)/√(σ² + ε) + β`. Đặt `k = γ/√(σ²+ε)`, khi đó Conv + BN = Conv với
`W' = W·k` (theo từng kênh ra), `b' = (b − μ)·k + β`.
Với `small_basic_block`, BN đứng sau conv 1×1 cuối khối và **giữa chúng không có ReLU**, nên gộp được vào conv đó.
Sau khi gộp, **mọi conv của backbone đều có ReLU theo sau**, nên mọi activation trung gian đều ≥ 0 → lưu bằng `uint8`.

### 2.3 Lượng tử hoá

| Đại lượng | Kiểu | Thang đo (scale) |
|---|---|---|
| Trọng số conv | int8 ∈ [−127, 127], đối xứng | `sw[o] = max|W[o]| / 127` theo **từng kênh ra** |
| Activation (sau ReLU) | uint8 ∈ [0, 255] | `s_l = ngưỡng_l / 255` theo **từng lớp**, ngưỡng lấy từ calibration (percentile 99.999%) |
| Ảnh vào | int8 `q = p − 128` | giá trị thật `(q + 0.5)/128`, phần `+0.5` gộp vào bias lớp đầu |
| Bias | int32 | `bq = round(b' / (s_in·sw[o]))` |

Phép conv số nguyên cho kênh ra `o`:

```
acc  = Σ w_q · a_q  +  bq[o]                      (int32)
out  = clamp( (acc · M[o] + 2^(S[o]−1)) >>> S[o],  0, 255 )
```

`M/2^S ≈ s_in·sw[o]/s_out` (hàm `_quant_mult`: `M` 15 bit trong [2^14, 2^15), `S` ≤ 47).
`clamp` về 0 cũng chính là ReLU. `+2^(S−1)` để làm tròn thay vì cắt.

**Kênh "chết":** sau khi gộp BN một số kênh có trọng số ~1e-79. Nếu dùng `max|W|/127` thì `sw` cực nhỏ làm bias tràn int32.
Code đặt sàn `sw ≥ 1e-4·max_layer/127` cho các kênh này (kênh đó thực chất chỉ ra hằng số `ReLU(bias)`).

### 2.4 Global context bằng số nguyên (phần khó nhất)

Gọi `A_g[k,h,w]` là **tổng** (không phải trung bình) của cửa sổ pooling trên activation `uint8` của nhánh `g`,
`area_g` là diện tích cửa sổ (25, 25, 40, 1), `N_g` = số phần tử (C·4·18), `s_g` = scale activation của nhánh.

* Giá trị trung bình thật: `avg = s_g·A/area`.
* `mean(avg²) = s_g²·SS_g / (area²·N_g)` với **`SS_g = Σ A²`** (số nguyên).
* Sau chuẩn hoá: `x = avg / mean(avg²) = A·area·N_g / (s_g·SS_g)`.

Conv 1×1 "container" là tuyến tính, sau đó lấy trung bình theo h (4 hàng), nên:

```
logit[c,w] = b[c] + Σ_g  C_g / SS_g · P_g[c,w]
P_g[c,w]   = Σ_h Σ_k Wq_g[c,k] · A_g[k,h,w]           (số nguyên)
C_g        = sw_g · area_g · N_g / (4 · s_g)           (hằng số, tính sẵn trên PC)
```

(`sw_g`: trọng số container lượng tử hoá int8 với một scale riêng cho mỗi nhánh – hợp lệ vì scale này gộp được vào `C_g`.)

Phần cứng không chia số thực được, nên:

```
R_g     = min( Kfix_g // SS_g , 2^31 − 1 )     Kfix_g = round(C_g · 2^F_g)   (1 phép chia / nhánh / ảnh)
logit   = sat32( HB[c] + Σ_g (P_g · R_g) >>> SH_g )    SH_g = F_g − L,  HB[c] = round(b[c]·2^L)
```

`F_g` được chọn sao cho với ảnh "trung bình" `R_g ≈ 2^24` (đủ chính xác, còn dư nhiều bit nếu ảnh tối/sáng bất thường).
`L` là số bit thập phân của logits (ở bộ `.mem` hiện tại `L = 20`). Chỉ cần **argmax** nên scale chung không quan trọng,
nhưng tỉ lệ giữa 4 nhánh và bias phải đúng – công thức trên giữ đúng tỉ lệ đó.

### 2.5 Argmax và giải mã CTC

Tại mỗi bước `w` (18 bước) chọn lớp có logit lớn nhất trong 38 lớp (bằng nhau thì lấy chỉ số nhỏ hơn, giống `torch.argmax`).
Giải mã greedy: bỏ ký tự lặp liên tiếp, bỏ blank (chỉ số 37). Ví dụ `3 3 37 0 0 37 37 6` → `3 0 6`.

---

## 3. Bố cục dữ liệu trong bộ nhớ

**Feature map** (buffer A, B; mỗi từ 64 bit = 8 kênh × 8 bit):

```
địa chỉ = (h · W + w) · CW + cw          CW = số kênh / 8,  kênh c nằm ở bit [(c%8)·8 +: 8] của từ cw = c/8
```

Tức là bố cục `[h][w][c]` (channels-last). Một lần đọc lấy được 8 kênh của 1 pixel → khớp với engine conv xử lý 8 kênh vào/chu kỳ.
Ảnh vào dùng 1 từ/pixel, kênh 0,1,2 = B,G,R (đã trừ 128), kênh 3–7 = 0.

**Trọng số conv** (`lprnet_weights.mem`, 1024 bit/từ = 16 kênh ra × 8 kênh vào × int8):

```
địa chỉ = wbase + ((og·KH + ky)·KW + kx)·CinW + cw
bit [(o·8 + i)·8 +: 8] = W[og·16 + o, cw·8 + i, ky, kx]
```

**Tham số requant** (`lprnet_params.mem`, 1024 bit/từ = 16 kênh × 64 bit, địa chỉ `pbase + og`):

```
bit [o·64 +: 32]  = bias (int32)
bit [o·64+32 +: 16] = M
bit [o·64+48 +: 6]  = S
```

**Bộ nhớ global context** (128 bit/từ = 8 kênh × 16 bit, giá trị `A`):

```
địa chỉ = (h·18 + w)·62 + goff + cw      goff = 0 (f0, 8 từ), 8 (f1, 16 từ), 24 (f2, 32 từ), 56 (f3, 6 từ)
```

**Trọng số head** (`lprnet_head_w.mem`, 186 từ × 1024 bit): `địa chỉ = cg·62 + gw`, bit `[(o·8+i)·8 +: 8] = Wq[cg·16+o, gw·8+i]`
(kênh `k` theo thứ tự nối: f0 0–63, f1 64–191, f2 192–447, f3 448–485; phần đệm = 0).

**Tham số head** (`lprnet_head_p.mem`, 64 từ × 64 bit): `0..47` = `HB[c]`, `48..51` = `Kfix_g`, `52..55` = `SH_g`.

Số kênh ra luôn được đệm lên bội số 16 (38 → 48), kênh đệm có trọng số/bias = 0 nên ra 0 và không ảnh hưởng kết quả.

---

## 4. Các file Verilog

Tất cả viết bằng **Verilog-2001** (không dùng SystemVerilog) để Vivado và Icarus đều đọc được. Mỗi module có reset
đồng bộ mức cao `rst`. Quy ước chung trong các engine:

* `start` (xung 1 chu kỳ) → `busy = 1` → … → `done` (xung 1 chu kỳ), `busy = 0`.
* Mọi bộ nhớ có **độ trễ đọc 1 chu kỳ** (đặt địa chỉ ở chu kỳ t, dữ liệu có ở chu kỳ t+1).
* Mảng nhiều phần tử được "làm phẳng" thành 1 vector dài (ví dụ 16 bộ cộng dồn 32 bit = `reg [16*32-1:0] acc`,
  phần tử `o` là `acc[o*32 +: 32]`) – cách viết này chạy ổn trên mọi công cụ.

### 4.1 `rtl/lprnet_axi_top.v` – giao tiếp với ARM

Top-level đưa vào Block Design. Có cổng **AXI4-Lite slave** chuẩn (`s_axi_*`, 16 bit địa chỉ, 32 bit dữ liệu) và ngắt `irq_done`.

* **Thuộc tính `X_INTERFACE_*`:** báo cho Vivado biết `s_axi_aclk` là clock của bus `s_axi`, `s_axi_aresetn` là reset,
  `irq_done` là tín hiệu ngắt mức cao → Vivado tự nhận diện interface khi dùng làm *module reference*.
* **Reset:** `rst <= ~s_axi_aresetn` (đăng ký qua 1 flip-flop, đổi sang mức cao cho core).
* **Kênh ghi:** chờ cả `awvalid` và `wvalid`, trả `awready/wready` 1 chu kỳ và bật `bvalid` (luôn OKAY).
  - Địa chỉ có bit 15 = 1 (`0x8000–0xFFFF`) → ghi pixel: `img_addr = awaddr[13:2]` (chỉ số pixel), `img_bgr = wdata[23:0]`.
  - Địa chỉ `0x0000` → `start = wdata[0]` (xung 1 chu kỳ).
* **Kênh đọc:** nhận `araddr`, chờ 2 chu kỳ (để RAM logits trả dữ liệu), rồi trả `rdata`:
  - `0x2000–0x3FFF`: logits từ RAM (`logit_raddr = araddr[12:2]` = `t·64 + c`).
  - `0x0100 + 4i`: ký tự thứ i của chuỗi đã giải mã (`dec_flat`), `0x0200 + 4t`: argmax bước t (`idx_flat`).
    Khối `always @*` với vòng `for` làm bộ chọn 18→1.
  - `0x04` STATUS `{done, busy}`, `0x08` số chu kỳ, `0x0C` độ dài chuỗi, `0x10` ID `0x4C505231` ("LPR1").

### 4.2 `rtl/lprnet_core.v` – bộ điều khiển và nối dây

**Tham số:** tên 4 file `.mem` (để testbench/Vivado có thể đổi).

**Bộ nhớ được tạo trong core:**

| Instance | Module | Kích thước | Vai trò |
|---|---|---|---|
| `u_fmap_a`, `u_fmap_b` | `lprnet_fmap_ram` | 32768 × 64 bit | 2 buffer feature map ping-pong |
| `u_wrom` | `lprnet_rom` | 2692 × 1024 bit | trọng số conv |
| `u_prom` | `lprnet_rom` | 93 × 1024 bit | bias/M/S |
| `u_hwrom` | `lprnet_rom` | 186 × 1024 bit | trọng số container |
| `u_gc` | `lprnet_sdp_ram` | 8192 × 128 bit (dùng 4464) | tổng cửa sổ global context |
| `u_logits` | `lprnet_sdp_ram` | 2048 × 32 bit (dùng 1152) | logits để ARM đọc |

32768 từ là đủ cho feature map lớn nhất (128×20×90 = 1800 pixel × 16 từ = 28800 từ).

**Mux bộ nhớ (khối `always @*`):**
* Cả hai buffer dùng chung địa chỉ đọc `f_raddr` (từ engine conv nếu lệnh hiện tại là CONV, ngược lại từ engine pool);
  dữ liệu đọc được chọn theo `op_src` (0 = A, 1 = B).
* Khi **không bận** (`!busy`): cổng ghi buffer A dành cho nạp ảnh. Pixel được đổi `p → p − 128` bằng cách
  **đảo bit 7** (`p ^ 8'h80`) – vì với số 8 bit, `p − 128` bù 2 đúng bằng `p` với MSB đảo.
* Khi bận: kết quả của engine conv/maxpool ghi vào buffer `op_dst`. Engine pool ở chế độ GC ghi vào `u_gc`.

**Máy trạng thái điều khiển (`cst`):**

```
C_IDLE ──start──► C_ISSUE ──(phát xung start cho engine theo op_type)──► C_WAIT ──eng_done──► op_idx++ ─► C_ISSUE
                    │ op_type == END
                    └────────► busy=0, done=1 ─► C_IDLE
```

Trong lúc chạy: `cycles` đếm số chu kỳ; `ss0..ss3` (48 bit) cộng dồn `Σ A²` mà engine pool gửi ra (`ss_valid/ss_add`)
cho nhánh `op_grp` – đây là 4 mẫu số `SS_g` của mục 2.4, được đưa sang khối head. Khi `start` mới, `ss*` được xoá.

### 4.3 `rtl/lprnet_op_rom.v` – bảng lệnh (sinh tự động)

File này **được sinh bởi `python/gen_op_rom.py`** từ danh sách `OPS` trong `lprnet_fpga.py`, nên Python và Verilog luôn
dùng cùng một bảng. Đây là mạch tổ hợp: vào `idx` (0..23), ra các trường của lệnh:

| Trường | Ý nghĩa |
|---|---|
| `op_type` | 0 CONV, 1 MAXPOOL, 2 GCPOOL, 3 HEAD, 4 END |
| `src`, `dst` | buffer đọc / ghi (0 = A, 1 = B) |
| `in_signed` | 1 nếu đầu vào là số có dấu (chỉ lớp đầu – ảnh) |
| `hin, win, cinw` | kích thước đầu vào, `cinw` = số từ 8 kênh mỗi pixel |
| `hout, wout` | kích thước đầu ra |
| `outw` | CONV: số nhóm 16 kênh ra; MAXPOOL: 8 (64 kênh); GCPOOL: 62 (bước địa chỉ giữa 2 pixel trong bộ nhớ GC) |
| `kh, kw, ph, pw` | kích thước kernel, padding |
| `sh, sw, sd` | stride theo h, w và "stride kênh" của MaxPool3d |
| `wbase, pbase` | địa chỉ bắt đầu của lớp trong ROM trọng số / tham số |
| `goff, grp` | GCPOOL: offset từ trong bộ nhớ GC và số nhánh (0..3) |

Chu kỳ phát lệnh của từng bước (số lần đọc bộ nhớ; tổng ≈ 1,59 triệu, đo thực tế 1,62 triệu kể cả head và pipeline):

| # | Lệnh | Chu kỳ | # | Lệnh | Chu kỳ |
|---|---|---|---|---|---|
| 0 | CONV 3×3 3→64 | 72 864 | 12 | CONV 1×1 64→256 | 101 376 |
| 1 | GCPOOL f0 | 14 400 | 13 | CONV 1×1 256→64 | 101 376 |
| 2 | MAXPOOL | 129 600 | 14 | CONV 3×1 | 76 032 |
| 3 | CONV 1×1 64→32 | 28 800 | 15 | CONV 1×3 | 76 032 |
| 4 | CONV 3×1 | 43 200 | 16 | CONV 1×1 64→256 | 101 376 |
| 5 | CONV 1×3 | 43 200 | 17 | GCPOOL f2 | 92 160 |
| 6 | CONV 1×1 32→128 | 57 600 | 18 | MAXPOOL /4 | 96 768 |
| 7 | GCPOOL f1 | 28 800 | 19 | CONV 1×4 64→256 | 147 456 |
| 8 | MAXPOOL /2 | 114 048 | 20 | CONV 13×1 256→38 | 89 856 |
| 9 | CONV 1×1 64→64 | 25 344 | 21 | GCPOOL f3 | 432 |
| 10 | CONV 3×1 | 76 032 | 22 | HEAD | ~27 000 |
| 11 | CONV 1×3 | 76 032 | 23 | END | |

### 4.4 `rtl/lprnet_conv_engine.v` – engine tích chập

Tính **mọi lớp conv** của mạng (stride 1, có padding, kernel bất kỳ tới 13×13). Mỗi chu kỳ:
đọc **1 từ feature map** (8 kênh vào của 1 pixel) và **1 từ trọng số** (16 kênh ra × 8 kênh vào) → **128 phép nhân-cộng**.

**Vòng lặp (bộ đếm ở tầng S0):**

```
for oh in 0..hout-1
  for ow in 0..wout-1
    for og in 0..coutg-1            ← nhóm 16 kênh ra
      for ky in 0..kh-1
        for kx in 0..kw-1
          for cw in 0..cinw-1       ← nhóm 8 kênh vào (vòng trong cùng)
```

Mỗi bộ đếm có tín hiệu `last_*`; khi vòng trong hết thì vòng ngoài tăng (khối `if (!last_cw) ... else ...` lồng nhau).
`tap_first` / `tap_last` đánh dấu phần tử đầu/cuối của một nhóm `og` (một điểm ra × 16 kênh).

**Pipeline** – mỗi tầng là một tập thanh ghi; cờ `v*` = dữ liệu hợp lệ, `f*` = first, `l*` = last đi kèm suốt pipeline:

| Tầng | Làm gì | Ghi chú |
|---|---|---|
| S1 | `iy = oh + ky − ph`, `ix = ow + kx − pw` (có dấu, 10 bit); `wtap = og·kh·kw + ky·kw + kx`; `opix = oh·wout + ow` | `khkw = kh·kw` tính sẵn lúc `start` |
| S2 | `inb` = pixel có nằm trong ảnh không (padding); `pix = iy·win + ix`; `wa = wbase + wtap·cinw + cw`; `oa = opix·(2·coutg) + 2·og` | tách phép nhân ra nhiều tầng để đạt timing |
| S3 | `fm_raddr = pix·cinw + cw` (0 nếu ngoài biên), `w_addr = wa` | địa chỉ đưa vào bộ nhớ |
| S4 | dữ liệu bộ nhớ xuất hiện (`fm_rdata`, `w_data`) | trễ 1 chu kỳ của RAM |
| S4b | đăng ký: `a_r = inb ? fm_rdata : 0`, `w_r = w_data` | **padding = 0** thực hiện ở đây; thanh ghi này cắt đường timing RAM→nhân |
| S5 | `s5_psum[o] = Σ_{i=0..7} w_r[o][i] · a_r[i]` (16 tổng, 20 bit) | khối `always @*` 2 vòng `for` = 128 bộ nhân + 16 cây cộng |
| S6 | `acc[o] = (first ? 0 : acc[o]) + psum[o]`; nếu `last`: chép kết quả sang `res`, bật `res_v` | cộng dồn 32 bit |
| Q1 | `q1_sum = res + bias`, lấy `M`, `S` từ `p_data` | `p_addr = pbase + s5_og` được đặt 1 chu kỳ trước nên `p_data` đã sẵn |
| Q2 | `q2_prod = q1_sum · M` (48 bit có dấu) | 16 bộ nhân 32×16 |
| Q3 | `(prod + 2^(S−1)) >>> S`, kẹp về 0..255 | dịch số học có dấu → làm tròn đúng với số âm |
| W | ghi từ thấp (kênh 0–7) ở chu kỳ 1, từ cao (kênh 8–15) ở chu kỳ 2 | `fm_waddr`, `fm_waddr+1` |

**Phép nhân có dấu / không dấu:** activation được mở rộng thành 9 bit có dấu:
`t_a = {in_signed & a[7], a}` – lớp đầu (ảnh int8) mở rộng bit dấu, các lớp sau (uint8) mở rộng 0. Trọng số là int8 có dấu.
Tích 9×8 bit = 17 bit, tổng 8 tích = 20 bit.

**Vì sao không bị xung đột ghi:** mỗi nhóm `og` cần ít nhất `kh·kw·cinw ≥ 4` chu kỳ phát lệnh, còn ghi kết quả chỉ cần 2 chu kỳ,
nên kết quả nhóm sau không bao giờ đến khi nhóm trước chưa ghi xong. Pipeline chạy liên tục không có "bong bóng"
giữa các nhóm: hiệu suất ≈ 128 MAC mỗi chu kỳ.

**Kết thúc:** khi bộ đếm hết (`run = 0`) và mọi cờ hợp lệ trong pipeline (`pipe_busy`) đều về 0 → phát `done`.

**Độ rộng bit đã kiểm tra:** `|acc| < 2^31` (Python `assert`), `acc·M < 2^46`, địa chỉ feature map < 2^15, địa chỉ trọng số < 2^12.

### 4.5 `rtl/lprnet_pool_engine.v` – MaxPool và pooling cho global context

Một engine, hai chế độ (chọn bằng `gc_mode`, core đặt = 1 khi lệnh là GCPOOL):

**Vòng lặp:** `oh → ow → cwo (từ ra) → ky → kx → sub (0..sd−1)`.
Địa chỉ đọc: `((oh·sh + ky)·win + (ow·sw + kx))·cinw + cwo·sd + sub`.
Địa chỉ ghi: `(oh·wout + ow)·ostride + goff + cwo` (MAXPOOL: `ostride = 8`, `goff = 0`; GCPOOL: `ostride = 62`).

**Chế độ MaxPool (`gc_mode = 0`):** đầu ra là 64 kênh = 8 từ. Kênh ra `j` của từ `cwo` lấy từ kênh vào `(cwo·8 + j)·sd`:
* `sd = 1`: lane `j` của từ `cwo`.
* `sd = 2`: kênh `16cwo + 2j` → nằm ở từ `2cwo + j/4`, lane `(2j) mod 8`. Vì vậy với `sub = 0` lấy các lane j = 0..3, `sub = 1` lấy j = 4..7.
* `sd = 4`: kênh `32cwo + 4j` → từ `4cwo + j/2`, lane `(4j) mod 8`.

Khối `always @*` đầu tiên làm đúng phép chọn này (`cv` = lane có thuộc từ đang đọc không, `cand` = giá trị),
rồi `max_c = max(cand, acc)`. Vì mọi giá trị ≥ 0 nên khởi tạo max bằng 0 là chính xác.

**Chế độ GC (`gc_mode = 1`):** cộng dồn 8 lane thành tổng 16 bit (`sum_c`), tối đa 40·255 = 10 200 < 2^16.
Khi hết cửa sổ: ghi 128 bit vào bộ nhớ GC, tầng sau tính `sq_c = Σ_{8 lane} A²` và xuất `ss_valid/ss_add` cho core cộng dồn vào `SS_g`.

**Pipeline:** S1 (`iy, ix, wsel, opix`) → S2 (`pix`, địa chỉ ghi) → S3 (địa chỉ đọc) → S4 (dữ liệu RAM) → S5 (đăng ký `d_r`) →
S6 (max/sum, ghi khi `last`) → S7 (tổng bình phương). Mỗi chu kỳ 1 lần đọc.

### 4.6 `rtl/lprnet_head.v` – global context, container, argmax, CTC

Khối này thực hiện mục 2.4–2.5. Là một máy trạng thái (`st`) điều khiển một pipeline MAC nhỏ.

**ROM tham số nhỏ `hp[0:63]`** (64 bit, đọc không đồng bộ → Vivado dùng LUTRAM), nạp từ `lprnet_head_p.mem`.

**Các trạng thái:**

| Trạng thái | Việc làm |
|---|---|
| `H_DIV0/1/2` | Với g = 0..3: đọc `Kfix_g`, `SH_g`; chia **64 bit / 48 bit kiểu "restoring"** trong 64 chu kỳ: mỗi chu kỳ dịch phần dư sang trái 1 bit, đưa bit kế của số bị chia vào, nếu `≥ mẫu` thì trừ và ghi bit thương = 1. Kết quả `R_g` kẹp ≤ 2^31−1 (mẫu = 0 → R = 0). |
| `H_INIT` | Nạp 16 bộ cộng dồn `lacc[o]` (64 bit) = `HB[cg·16 + o]` (bias đã nhân 2^L), 16 chu kỳ. |
| `H_MAC` | Phát địa chỉ đọc bộ nhớ GC `(h·18 + w)·62 + goff + gw` và ROM trọng số head `cg·62 + goff + gw` cho h = 0..3, gw = 0..số từ của nhánh−1. Pipeline: RAM → đăng ký (`gc_r`, `hw_r`) → 16×8 tích `int8 × uint16` (`psum_c`, 28 bit) → cộng dồn `P[o]` (40 bit). Chờ pipeline rỗng. |
| `H_MACW` | 1 chu kỳ cho `P` ổn định. |
| `H_SCL0/1/2` | Với o = 0..15: `prod = P[o]·R_g` (73 bit) → thêm 1 tầng thanh ghi (để Vivado đẩy vào DSP) → `lacc[o] += prod >>> SH_g`. Xong nhánh g thì sang nhánh kế (`H_MAC`), xong 4 nhánh thì `H_FIN`. |
| `H_FIN` | Với o = 0..15, lớp `c = cg·16 + o < 38`: bão hoà về int32, ghi RAM logits ở `w·64 + c`, cập nhật argmax (`best`, `bidx`, so sánh `>` nên bằng nhau giữ lớp nhỏ). Sau `cg = 2` ghi `idx_flat[w]`. Lặp `cg` = 0..2 (48 lớp, 16 lớp một lượt) rồi `w` = 0..17. |
| `H_CTC` | Duyệt 18 argmax: nếu khác ký tự trước và khác 37 thì thêm vào `dec_flat`, tăng `dec_len`. Xong → `done`. |

Hàm `bidx_final` đảm bảo phần tử cuối cùng của nhóm cũng được tính vào argmax (vì `best/bidx` cập nhật trễ 1 nhịp).

Head chạy khoảng 27 nghìn chu kỳ (< 2% tổng thời gian), nên được thiết kế tuần tự cho đơn giản và dễ đạt timing.

### 4.7 `rtl/lprnet_mem.v` – RAM/ROM

* `lprnet_fmap_ram`: RAM 1 cổng ghi + 1 cổng đọc, đọc đồng bộ. `(* ram_style = "ultra" *)` → Vivado dùng **UltraRAM**
  (32768×64 = 2 Mbit ≈ 8 URAM mỗi buffer). URAM không khởi tạo được từ bitstream, nhưng feature map không cần khởi tạo.
* `lprnet_rom`: ROM đọc đồng bộ, `initial $readmemh(INIT_FILE, mem)`, `(* rom_style = "block" *)` → **Block RAM**
  có nội dung nằm trong bitstream. `DEPTH` = đúng số dòng trong file `.mem`.
* `lprnet_sdp_ram`: RAM nhỏ 2 cổng trên Block RAM (bộ nhớ GC, logits).

### 4.8 `tb/tb_lprnet.v` – testbench

1. Tạo clock 100 MHz, giữ `aresetn = 0` 10 chu kỳ.
2. Task `axi_write`/`axi_read` mô phỏng đúng bắt tay AXI4-Lite (đặt `valid`, chờ `ready`, chờ `bvalid`/`rvalid`).
3. `$readmemh("test_image.mem")` → ghi 2256 pixel vào `0x8000 + 4p`; đọc ID để kiểm tra kết nối.
4. Ghi `CTRL = 1`, cứ 2000 chu kỳ đọc STATUS một lần đến khi bit `done` = 1; in số chu kỳ.
5. Đọc chuỗi (hàm `ch` đổi chỉ số → ký tự, `Đ` in bằng UTF-8 `C4 90`), 18 argmax và 38×18 logits.
6. So từng giá trị với `test_expected.mem`; in tối đa 10 chỗ sai, cuối cùng in **PASS** hoặc **FAIL: n loi**.
7. `#200_000_000` (200 ms mô phỏng) là giới hạn an toàn để không chạy mãi nếu thiết kế bị treo.

### 4.9 `tb/tb_lprnet_multi.v` – testbench nhiều ảnh + độ chính xác

* Tham số `MAX_IMG = 64` (phải bằng `MAX_IMG` trong `make_test_set.py`). Hai mảng: `img[MAX_IMG·2256]` (pixel) và
  `info[1 + MAX_IMG·38]` (dòng 0 = N; mỗi ảnh 38 dòng: độ dài nhãn, 18 ký tự nhãn, độ dài chuỗi mong đợi, 18 ký tự mong đợi).
  Độ dài nhãn = `ffffffff` nghĩa là tên file không phải nhãn hợp lệ → ảnh đó không tính vào độ chính xác.
* Với mỗi ảnh k: ghi 2256 pixel qua AXI → `CTRL = 1` → chờ `done` → đọc số chu kỳ, độ dài chuỗi, các ký tự vào `got[]`.
* So sánh hai lần:
  - `same_lab`: chuỗi RTL == nhãn (cùng độ dài và từng ký tự) → cộng `n_ok`. **Độ chính xác = n_ok / n_lab.**
  - `same_exp`: chuỗi RTL == kết quả mô hình số nguyên Python → cộng `n_match` (phải bằng N; nếu không là RTL có lỗi).
* Hàm `ch` đổi chỉ số → ký tự ASCII (`Đ` in là `DD`) để in chuỗi dễ đọc. Cuối cùng in tổng kết và số chu kỳ trung bình.
* Cùng task `axi_write/axi_read` như `tb_lprnet.v`, nên đường đi dữ liệu giống hệt khi ARM điều khiển trên board.

---

## 5. Các file Python

### 5.1 `python/lprnet_fpga.py` – thư viện lõi (đặc tả của phần cứng)

Đây là file quan trọng nhất phía Python. Các phần:

**a) Hằng số và bảng lệnh**

* `NUM_CLASSES = 38`, `BLANK = 37`, `GC_WORDS = 62`, `GC_GROUPS` = (offset từ, số từ, số kênh thật, diện tích cửa sổ) của 4 nhánh.
* Hàm `_conv`, `_maxpool`, `_gc` tạo một dict mô tả lệnh (tự tính `hout`, `wout`).
  `_conv` nhận thêm `layer = (tên conv, tên BN)` để biết lấy trọng số nào trong `state_dict`.
* `OPS` – danh sách 24 lệnh (giống bảng 4.3). Ngay sau đó vòng `for` gán `wbase`, `pbase` cho từng conv:
  số từ trọng số của một conv = `coutg·kh·kw·cinw`, số từ tham số = `coutg`. Tổng: `WMEM_WORDS = 2692`, `PMEM_WORDS = 93`.

**b) Model float tham chiếu**

* `fold_bn(sd, conv, bn)`: đọc trọng số từ `state_dict`, gộp BN (mục 2.2), trả `(W', b')` dạng numpy float64.
* `load_float(pth)`: nạp file `.pth` (bỏ tiền tố `module.` nếu train bằng DataParallel), gộp BN cho 15 conv, lấy trọng số container.
* `float_backbone(convs, img)`: chạy backbone bằng `torch.nn.functional` với BN đã gộp, trả về đầu ra của 15 conv
  (dùng cho calibration) và 4 feature f0..f3.
* `float_logits(...)`: làm tiếp global context + container + mean như `LPRNet.forward`.
  Đã kiểm tra: kết quả trùng `LPRNet.py` gốc (sai khác ~1e-13).

**c) Lượng tử hoá – `quantize_model(convs, head_w, head_b, calib_imgs, pct)`**

1. Chạy model float trên các ảnh calibration, mỗi lớp lấy percentile `pct` của activation, lấy trung bình qua các ảnh
   → `act_max[l]`, `act_scale[l] = act_max/255`.
2. Với từng conv: tính `sw` theo kênh (có sàn cho kênh chết), `wq = round(W/sw)` kẹp ±127, bias (lớp đầu cộng thêm
   `0.5/128·ΣW`), `M, S = _quant_mult(s_in·sw/s_out)`. `s_in` của lớp sau = `act_scale` của lớp trước (maxpool không đổi scale).
3. Head: lượng tử hoá trọng số container theo từng nhánh, đặt vào ma trận `wq[48, 496]` theo thứ tự kênh của bộ nhớ GC, tính `C_g`.
4. Chạy `run_int(..., need_head=False)` trên ảnh calibration để lấy phân bố `SS_g`, chọn `F_g` (để `R_g ≈ 2^24` với trung vị),
   chọn `L` từ biên độ logits float, tính `Kfix_g`, `SH_g`, `HB`.

Kết quả là dict `q` (được lưu thành `mem/lprnet_q.pkl`).

**d) Tiền xử lý ảnh** – giống `data/load_data_elec.py`:
`read_image` (đọc được đường dẫn có dấu tiếng Việt trên Windows), `merge_two_lines` (biển vuông → cắt đôi, ghép ngang),
`prepare_image` (→ uint8 BGR 24×94), `preprocess_float` (→ float CHW chuẩn hoá cho model float).

**e) Suy luận số nguyên – `run_int(q, img_u8)`** (mô phỏng phần cứng bằng numpy):

* Ảnh → mảng `(8, 24, 94)` int64, 3 kênh đầu = `p − 128`.
* `_conv_int`: im2col + nhân ma trận bằng float64 (chính xác tuyệt đối vì mọi giá trị < 2^53), cộng bias,
  `assert |acc| < 2^31`, requant y hệt Q1–Q3 của RTL (dịch phải `>>` của numpy là dịch số học), đệm kênh ra lên bội 16.
* `_maxpool_int`: `x[::sd]` rồi max 3×3 với stride.
* `_sumpool_int`: tổng cửa sổ cho 4×18 đầu ra.
* Head: `R_g` bằng phép chia nguyên Python, `P_g` bằng `einsum` int64, `(P·R) >> SH` bằng số nguyên Python (không tràn),
  bão hoà int32, argmax, giải mã CTC.
* Trả về `logits` (38×18), `idx`, `text_idx`, `SS`, `R`, `trace` (đầu ra từng lớp – tiện để gỡ lỗi so với RTL).

**f) Xuất file** – `write_mem_files(q, out_dir)` ghi 4 file `.mem` theo đúng bố cục mục 3 (hàm `_hex_word` ghép các lane
thành một số hex, lane 0 ở bit thấp, mỗi dòng 1 từ). `write_image_mem` ghi ảnh test. `save_q/load_q` dùng `pickle`.
`write_op_rom(path)` sinh file Verilog `lprnet_op_rom.v` (kèm chú thích mô tả từng lệnh).

### 5.2 `python/export_fpga.py` – script lượng tử hoá

Tham số: `--weights` (.pth), `--calib_dir` (bắt buộc), `--num_calib` (mặc định 300), `--eval_dir`, `--num_eval`,
`--percentile` (mặc định 99.999), `--out_dir` (mặc định `../mem`).

Các bước: [1] `load_float` → [2] lấy ngẫu nhiên (seed cố định) `num_calib` ảnh, `prepare_image`, `quantize_model` →
[3] `write_mem_files` + `lprnet_q.pkl` → [4] (nếu có `--eval_dir`) với mỗi ảnh chạy cả float và số nguyên, in tỉ lệ
**float == int8** và độ chính xác của từng bên (nhãn lấy từ tên file: phần trước `_` hoặc `-`).
`CHARS` (bảng ký tự giống `data/load_data_elec.py`) được định nghĩa ở đây và dùng lại ở `make_test_vector.py`.

### 5.3 `python/make_test_vector.py` – tạo dữ liệu test từ 1 ảnh

Nạp `lprnet_q.pkl`, xử lý ảnh, chạy `run_int` (và model float để so sánh), in kết quả, rồi ghi:
* `test_image.mem`: 2256 dòng `{00,R,G,B}`;
* `test_expected.mem`: 18 argmax, độ dài chuỗi, 18 ký tự (đệm 0), 18×38 logits (mỗi dòng 32 bit hex, số âm ở dạng bù 2);
* `sw/baremetal/test_image.h`: mảng `test_image[2256]` và chuỗi mong đợi `TEST_IMAGE_EXPECTED` (`Đ` viết thành `DD`).
  Truyền `--c_header ""` để không ghi file này.

### 5.4 `python/gen_op_rom.py`

Gọi `lprnet_fpga.write_op_rom` để sinh lại `rtl/lprnet_op_rom.v`. Chỉ cần chạy khi sửa `OPS`.

### 5.5 `python/make_synthetic_plates.py`

Vẽ biển số giả bằng `cv2.putText` (1 dòng 470×110 hoặc 2 dòng 280×200), thêm viền, nhiễu Gauss, làm mờ ngẫu nhiên,
lưu với tên = nhãn. Chỉ dùng để thử luồng chạy khi chưa có dữ liệu thật – **không** dùng để đánh giá độ chính xác.

### 5.6 `run_logger.py` (thư mục gốc repo; bản sao ở `fpga/sw/pynq/`)

Ghi log mỗi lần chạy script:

* `start()` tạo `logs/<tên_script>_<YYYYmmdd_HHMMSS>.log` (thêm `_2`, `_3` nếu trùng giây), ghi phần đầu
  (thời gian, lệnh chạy, thư mục, phiên bản Python).
* Thay `sys.stdout`/`sys.stderr` bằng lớp `_Tee`: mỗi lần `write` ghi ra màn hình **và** file (flush ngay để không mất log
  khi chương trình bị dừng đột ngột). `_Tee.reconfigure` chuyển tiếp lệnh `reconfigure(encoding='utf-8')` mà các script gốc dùng.
* `sys.excepthook` được bọc để ghi nhận tên lỗi khi có exception chưa bắt (traceback vẫn in ra màn hình và vào log).
* `atexit` gọi `_finish()`: ghi thời gian chạy và **Ket qua**: `OK`, `LOI - <lỗi>`, hoặc "có thông báo trên stderr"
  (trường hợp `raise SystemExit('...')` hay cảnh báo – Python không cho biết mã thoát trong `atexit`).
* Biến môi trường: `LPRNET_LOG_DIR` (đổi thư mục), `LPRNET_NO_LOG=1` (tắt). Nếu không tạo được file thì script vẫn chạy bình thường.

### 5.7 `sw/pynq/lprnet_zcu104.py` – chạy trên board bằng PYNQ

* `Overlay(bitfile)` nạp `lprnet.bit` lên PL (cần `lprnet.hwh` cùng tên để PYNQ biết cấu hình PS và địa chỉ).
* Tìm địa chỉ bộ tăng tốc trong `ip_dict` (tên chứa `lprnet`), không thấy thì dùng `0xA000_0000`; kiểm tra thanh ghi ID.
* `prepare()`: giống lúc train (đọc BGR, ghép 2 dòng, resize 94×24).
* `run()`: ghép pixel thành `R<<16 | G<<8 | B`, ghi 2256 lần qua `MMIO.write`, ghi start, chờ bit done, đọc chuỗi,
  argmax, số chu kỳ; tuỳ chọn đọc logits (đổi `uint32 → int32`). Đo riêng thời gian nạp ảnh và thời gian chạy.
* `main()`: nhận `--image` / `--image_dir`, in kết quả, tính độ chính xác nếu tên file là nhãn. Có ghi log qua `run_logger`.

### 5.8 `python/make_test_set.py` – dữ liệu cho testbench nhiều ảnh

Lấy tối đa `--num` ảnh (≤ 64) trong `--image_dir` (sắp theo tên), với mỗi ảnh: `prepare_image`, ghi 2256 pixel vào
`test_set_image.mem`; tách nhãn từ tên file (`label_of`), đổi sang chỉ số `CHARS` (nhãn có ký tự lạ hoặc dài > 18 → không hợp lệ);
chạy `run_int` để có chuỗi mong đợi. Ghi `test_set_info.mem` theo đúng định dạng ở 4.9 và `test_set_names.txt`
(số thứ tự, tên file, nhãn, kết quả int8). In ra độ chính xác mong đợi – RTL phải cho đúng con số này.

### 5.9 `sw/uart/lprnet_uart.py` – gửi ảnh qua UART từ máy tính

* `prepare()`: giống lúc train (BGR, ghép 2 dòng, resize 94×24).
* Lớp `Board`: mở cổng bằng `pyserial`; `run(img)` gửi `b'LPRI'` + `img.tobytes()` (numpy lưu theo `h, w, kênh` nên đúng thứ tự
  pixel `h·94+w`, mỗi pixel B,G,R) + 1 byte checksum. Sau đó đọc từng dòng: bỏ qua dòng lạ (`LPRNET READY`),
  `RES <len> <biển số> <cycles>` → lấy chuỗi biển số (đọc dòng bằng UTF-8 để nhận đúng `Đ`) và số chu kỳ; `ERR ...` → báo lỗi; quá thời gian → `TimeoutError`.
* `main()`: gom danh sách ảnh (`--image`, `--image_dir` quét cả thư mục con, `--limit`), chạy từng ảnh, so với nhãn,
  tuỳ chọn `--compare` chạy `lprnet_fpga.run_int` trên PC để kiểm tra board có ra đúng như mô hình không.
  Cuối cùng in tổng số ảnh, số đúng/sai, **độ chính xác**, số ảnh khớp PC và danh sách ảnh sai. Có ghi log qua `run_logger`.
* Đã kiểm tra bằng một "board giả" (chương trình Python giả lập giao thức qua cổng serial ảo): đúng giao thức, tính đúng độ chính xác.

### 5.10 Đo đạc trong `lprnet_uart.py` và `lprnet_zcu104.py`, file `report_resources.py`

* `lprnet_uart.py`: sau dòng `RES`, `Board.run` chờ tối đa 2 s dòng `STAT key=value ...` và tách thành dict số nguyên.
  `stat_row` đổi đơn vị (m°C → °C, mV → V, chu kỳ → ms) thành một dòng CSV; nhiệt độ `-999999` (cảm biến chưa có dữ liệu) để trống.
  Mỗi ảnh ghi ngay một dòng vào CSV (`flush` để không mất dữ liệu nếu bị ngắt giữa chừng). Cuối cùng `stats_line` in
  trung bình/min/max từng cột, thông lượng = số ảnh / tổng thời gian suy luận, rồi gọi `report_resources.summary`.
* `lprnet_zcu104.py` (PYNQ): `run()` ghi ảnh bằng một lệnh gán vào `mmio.array` (vùng nhớ ánh xạ – nhanh hơn 2256 lần gọi
  `write`), đo `t_write/t_compute/t_read/t_infer` bằng `time.perf_counter`; `read_temps()` đọc mọi `temp*_input` trong
  `/sys/class/hwmon`; `measure_power()` lấy mẫu `rails[k].power.value` khi nghỉ và khi gọi `run()` liên tục, in hiệu số và
  năng lượng/ảnh = công suất tăng thêm / số ảnh mỗi giây.
* `python/report_resources.py` (bản sao ở `sw/pynq/`): đọc bảng trong `utilization.rpt` (dòng `CLB LUTs`, `CLB Registers`,
  `Block RAM Tile`, `URAM`, `DSPs`… – cột Used, Available, Util% lấy theo vị trí nên chạy được với nhiều bản Vivado),
  dòng `lprnet_0` trong `utilization_hier.rpt` và các dòng `Total On-Chip Power`, `Dynamic`, `Device Static` của `power.rpt`.

---

## 6. Script Vivado

### `vivado/create_project.tcl`
1. Tạo project part `xczu7ev-ffvc1156-2-e`; nếu có board file ZCU104 thì đặt `board_part`.
2. Thêm RTL + 4 file `.mem` (đặt kiểu *Memory Initialization Files* để synthesis tìm thấy khi gặp `$readmemh("lprnet_weights.mem")`).
3. Fileset mô phỏng: `tb_lprnet.v` + `test_image.mem` + `test_expected.mem`, top `tb_lprnet`, `runtime = all`.
4. Block design `system`: `zynq_ultra_ps_e` (áp preset board, bật `M_AXI_HPM0_FPD`, `pl_clk0 = 100 MHz`, `pl_ps_irq0`),
   `lprnet_axi_top` dạng *module reference*, `apply_bd_automation` tạo SmartConnect + Processor System Reset và nối clock/reset,
   nối `irq_done → pl_ps_irq0`, gán địa chỉ `0xA000_0000` (64 KB).
5. `validate_bd_design`, sinh wrapper `system_wrapper` làm top. Có `-tclargs build` thì gọi tiếp `build.tcl`.

### `vivado/build.tcl`
Synthesis → implementation → bitstream (4 luồng), báo lỗi nếu run không đạt 100%; xuất báo cáo timing/tài nguyên và in WNS;
chép `lprnet.bit`, `lprnet.hwh` (tìm cả trong `.gen` và `.srcs` để hợp với nhiều bản Vivado) và `write_hw_platform` ra `lprnet_zcu104.xsa`
vào `vivado/output/`.

### `vivado/sim_only.tcl`
Project nhỏ chỉ có RTL + testbench + mọi file `.mem`, gọi `launch_simulation` (xsim chạy tới `$finish`).

### `sim/run_iverilog.sh`
Biên dịch bằng `iverilog -g2005`, `cd` vào thư mục `mem` (để `$readmemh` tìm thấy file) rồi chạy `vvp`.
Biến `OUT`, `MEM` để đổi thư mục build/thư mục dữ liệu.

---

## 7. Phần mềm trên board

* `sw/pynq/lprnet_zcu104.py` – xem 5.7.
* `sw/baremetal/main.c` – chương trình C chạy trực tiếp trên Cortex-A53 (không có hệ điều hành):
  `Xil_Out32/Xil_In32` đọc/ghi thanh ghi ở `0xA000_0000`; kiểm tra ID → ghi ảnh từ `test_image.h` → start → chờ done →
  in chuỗi, chuỗi mong đợi, số chu kỳ và argmax qua UART bằng `xil_printf`.
* `sw/baremetal/test_image.h` – sinh bởi `make_test_vector.py` (ảnh test hiện tại).
* `sw/baremetal_uart/main_uart.c` – cầu nối UART ↔ bộ tăng tốc (USB-UART của ZCU104 nối vào UART0 của PS, không nối vào PL,
  nên phải có chương trình trên ARM nhận dữ liệu):
  - Khởi động: kiểm tra ID, in `LPRNET READY`.
  - Vòng lặp vô hạn: đọc từng byte bằng `XUartPs_RecvByte` (chờ vô hạn) cho tới khi gặp đủ chuỗi đồng bộ `LPRI`
    (có xử lý trường hợp byte rác chen giữa); sau đó đọc 3 byte/pixel bằng `rx_byte_timeout` (đọc thanh ghi FIFO khi
    `XUartPs_IsReceiveData`, bỏ cuộc sau vài giây nếu PC ngừng gửi) và **ghi ngay pixel vào PL** (`0x8000 + 4p`), đồng thời cộng checksum.
  - Kiểm tra checksum → `CTRL = 1` → chờ `done` → đổi chỉ số lớp thành ký tự bằng bảng `CHARS` (hàm `idx_to_text`) → `xil_printf("RES len <biển số> cycles")`, ví dụ `RES 6 11A003 1620153`.
  - Ảnh được nhận hết vào mảng `img_buf` trong RAM của ARM trước (để thời gian truyền UART không bị tính vào thời gian suy luận),
    kiểm tra checksum, rồi mới đo: `t0` → ghi 2256 pixel vào PL → `t1` → start, chờ done → `t2` → đọc chuỗi + số chu kỳ → `t3`
    (`XTime_GetTime`, đổi ra µs bằng `COUNTS_PER_SECOND`).
  - Đọc SYSMON trực tiếp bằng `Xil_In32` (không dùng driver `xsysmonpsu` để tránh khác biệt API giữa các bản Vitis):
    nhiệt độ = `code·509,314/65536 − 280,231` (°C), điện áp = `code·3/65536` (V), tính bằng số nguyên 64 bit ra m°C/mV.
  - Gửi `RES ...` rồi `STAT t_write_us=.. t_compute_us=.. t_read_us=.. t_infer_us=.. pl_cycles=.. temp_ps_mC=.. temp_pl_mC=..
    vccint_mV=.. vccaux_mV=.. vccbram_mV=..`.

---

## 8. Các file dữ liệu

| File | Nội dung |
|---|---|
| `mem/lprnet_weights.mem` | 2692 dòng × 256 chữ số hex (1024 bit) – trọng số conv int8 |
| `mem/lprnet_params.mem` | 93 dòng × 256 hex – bias/M/S |
| `mem/lprnet_head_w.mem` | 186 dòng × 256 hex – trọng số container |
| `mem/lprnet_head_p.mem` | 64 dòng × 16 hex – HB, Kfix, SH |
| `mem/lprnet_q.pkl` | toàn bộ tham số lượng tử hoá (để Python chạy lại `run_int`) |
| `mem/test_image.mem`, `mem/test_expected.mem` | dữ liệu cho testbench (ảnh `11U69436_0058.jpg`) |
| `mem/test_set_image.mem`, `mem/test_set_info.mem`, `mem/test_set_names.txt` | dữ liệu cho testbench nhiều ảnh (3 ảnh giả mẫu) |
| `test_images/synthetic/*.jpg` | 10 ảnh biển số giả để thử |

⚠️ Bộ `.mem` hiện tại được calibration bằng **ảnh giả** – hãy chạy lại `export_fpga.py` với ảnh train thật.

---

## 9. Thay đổi trong các file gốc của repo

Chỉ thêm việc ghi log (mục 5.6), **không đổi logic**:

* `quantize_steps.py`, `get_info.py`: gọi `run_logger.start()` ở đầu file (vì code chạy ở mức module).
* `infer_int8.py`, `evaluate_LPRNet_elec.py`: gọi trong `if __name__ == '__main__':` trước `main()`.
* `data/load_data_elec.py`: gọi trong khối `__main__` (khi import như thư viện thì không ghi log).
* Thêm `.gitignore` gốc (bỏ qua `logs/` và `__pycache__/`).

---

## 10. Cách đã kiểm tra & muốn sửa thì sửa ở đâu

**Đã kiểm tra:**
* Model float viết lại (`float_logits`) trùng `LPRNet.py` gốc.
* Mô phỏng RTL (Icarus Verilog) với 2 ảnh (1 dòng và 2 dòng): logits, argmax, chuỗi **khớp bit-exact** với `run_int`;
  1 620 153 chu kỳ ≈ 16,2 ms @100 MHz.
* Lint bằng Verilator: chỉ còn cảnh báo độ rộng bit có chủ đích và tín hiệu không dùng.
* **Chưa** chạy trên Vivado thật / board thật (môi trường tạo code không có Vivado).

**Muốn thay đổi:** (bản đầy đủ 27 trường hợp, có số dòng và code mẫu: [`HUONG_DAN_SUA_CODE.md`](HUONG_DAN_SUA_CODE.md))

| Muốn | Sửa ở đâu |
|---|---|
| Trọng số mới (train lại) | chạy lại `export_fpga.py` → build lại bitstream |
| Clock PL khác | `CONFIG.PSU__CRL_APB__PL0_REF_CTRL__FREQMHZ` trong `create_project.tcl` |
| Địa chỉ AXI khác | `create_project.tcl` (offset) + `DEFAULT_BASE` (PYNQ) + `LPRNET_BASE` (C) |
| Kiến trúc mạng khác | `OPS` trong `lprnet_fpga.py` → `gen_op_rom.py`; nếu đổi số từ trọng số thì sửa `DEPTH` trong `lprnet_core.v` |
| Không dùng URAM | `ram_style = "block"` trong `lprnet_mem.v` |
| Gỡ lỗi khi RTL ≠ Python | so `trace` của `run_int` với nội dung buffer A/B sau từng lệnh (`op_idx`) trong waveform |
