# Giải thích từng dòng `lprnet_conv_engine.v`

Tài liệu này giải thích **toàn bộ engine tích chập** (`fpga/rtl/lprnet_conv_engine.v`) theo thứ tự trong file, dành cho người mới đọc Verilog.

---

## 0. Tổng quan trước khi đọc code

### 0.1. Engine làm gì

Engine nhận "phiếu việc" của **một lớp Conv** từ ROM lệnh (kích thước, kernel, padding, địa chỉ trọng số…), rồi:

1. đọc feature map vào từ buffer nguồn (A hoặc B);
2. đọc trọng số từ ROM trọng số;
3. nhân – cộng (128 phép nhân mỗi chu kỳ);
4. requantize kết quả về UINT8 (cộng bias, nhân M, dịch S, ReLU);
5. ghi kết quả vào buffer đích.

### 0.2. Một số khái niệm dùng xuyên suốt

| Khái niệm | Ý nghĩa |
|---|---|
| **word feature map** | 64 bit = 8 kênh × 8 bit, của cùng một điểm ảnh |
| **word trọng số** | 1.024 bit = 16 kênh ra × 8 kênh vào × INT8 |
| **nhóm og** | 16 kênh ra được tính cùng lúc |
| **nhóm cw** | 8 kênh vào được đọc cùng lúc (1 word) |
| **tap** | một tổ hợp (og, ky, kx, cw): 1 chu kỳ, 128 phép nhân |
| **số tap mỗi nhóm og** | `kh × kw × cinw` |

### 0.3. Dây chuyền (pipeline)

Mỗi chu kỳ, một tap mới đi vào đầu dây chuyền. Các tap trước đó tiến lên một trạm.

```
S0 → S1 → S2 → S3 → S4 → S4b → S5 → S6 → Q1 → Q2 → Q3 → W (2 chu kỳ)
đếm  tọa  địa  gửi  chờ  chốt   nhân cộng +b   ×M   tròn  ghi
     độ   chỉ  địa  bộ   dữ     128  dồn             dịch
               chỉ  nhớ  liệu                        clamp
```

| Trạm | Việc làm |
|---|---|
| **S0** | 6 bộ đếm vòng lặp, chọn tap tiếp theo |
| **S1** | tọa độ điểm vào (iy, ix), chỉ số tap, chỉ số pixel ra |
| **S2** | kiểm tra biên, chỉ số pixel vào, địa chỉ trọng số, địa chỉ ghi |
| **S3** | gửi địa chỉ vào RAM feature map và ROM trọng số |
| **S4** | chờ bộ nhớ trả dữ liệu (đọc trễ 1 chu kỳ) |
| **S4b** | chốt dữ liệu vào thanh ghi, điểm ngoài ảnh thay bằng 0 |
| **S5** | 128 phép nhân, 16 tổng 8 tích |
| **S6** | cộng dồn INT32 qua các tap, xuất kết quả ở tap cuối |
| **Q1** | cộng bias |
| **Q2** | nhân M |
| **Q3** | làm tròn, dịch phải S bit, bão hòa 0…255 (ReLU) |
| **W** | ghi 2 word: kênh 0–7 rồi kênh 8–15 |

### 0.4. Ví dụ dùng xuyên suốt tài liệu

**Lệnh 4** trong ROM lệnh: Conv **3×1**, 32 kênh vào → 32 kênh ra, ảnh 20 × 90, **padding hàng `ph = 1`**.

| Trường | Giá trị |
|---|---|
| `hin × win` | 20 × 90 |
| `hout × wout` | 20 × 90 |
| `cinw` | 4 (32 kênh vào / 8) |
| `coutg` | 2 (32 kênh ra / 16) |
| `kh × kw` | 3 × 1 |
| `ph`, `pw` | 1, 0 |
| `wbase`, `pbase` | 52, 6 |

Số tap mỗi nhóm og = 3 × 1 × 4 = **12**.

---

## 1. Phần đầu file

```verilog
`timescale 1ns / 1ps
```
- Chỉ dùng khi **mô phỏng**: đơn vị thời gian là 1 ns, độ phân giải 1 ps.
- Không ảnh hưởng đến phần cứng sau tổng hợp.

---

## 2. Khai báo module và các cổng

```verilog
module lprnet_conv_engine (
    input  wire clk,     // clock hệ thống (100 MHz)
    input  wire rst,     // reset, tích cực mức cao
    input  wire start,   // xung 1 chu kỳ: bắt đầu tính một lớp (từ bộ điều khiển, trạng thái ISSUE)
```

### 2.1. Cấu hình lớp (từ ROM lệnh, giữ nguyên suốt lớp)

| Cổng | Bit | Ý nghĩa |
|---|---|---|
| `in_signed` | 1 | 1 = đầu vào INT8 (chỉ lớp đầu, ảnh gốc); 0 = UINT8 sau ReLU |
| `hin`, `win` | 7 | kích thước feature map vào |
| `cinw` | 6 | số word mỗi pixel vào = kênh vào / 8 |
| `hout`, `wout` | 7 | kích thước feature map ra |
| `coutg` | 5 | số nhóm 16 kênh ra |
| `kh`, `kw` | 4 | kích thước kernel (tối đa 13) |
| `ph`, `pw` | 2 | padding |
| `wbase` | 12 | địa chỉ word trọng số đầu tiên của lớp |
| `pbase` | 7 | địa chỉ word tham số đầu tiên của lớp |

### 2.2. Trạng thái

| Cổng | Ý nghĩa |
|---|---|
| `busy` | 1 = engine đang chạy |
| `done` | xung 1 chu kỳ: đã xong lớp. Bộ điều khiển nhận được qua `eng_done` |

### 2.3. Cổng bộ nhớ

| Cổng | Hướng | Ý nghĩa |
|---|---|---|
| `fm_raddr` (15 bit) | ra | địa chỉ đọc buffer nguồn |
| `fm_rdata` (64 bit) | vào | 1 word feature map, **trễ 1 chu kỳ** |
| `w_addr` (12 bit) | ra | địa chỉ ROM trọng số |
| `w_data` (1.024 bit) | vào | 1 word trọng số, trễ 1 chu kỳ |
| `p_addr` (7 bit) | ra | địa chỉ ROM tham số (là `wire`, tính tổ hợp) |
| `p_data` (1.024 bit) | vào | 16 × {S, M, bias}, trễ 1 chu kỳ |
| `fm_we`, `fm_waddr`, `fm_wdata` | ra | cổng ghi kết quả vào buffer đích |

Các cổng ra là `reg` vì được gán trong khối `always @(posedge clk)`. Riêng `p_addr` là `wire` vì gán bằng `assign`.

---

## 3. PHẦN 2: trạm S0, khai báo bộ đếm

```verilog
reg        run;      // 1 = bộ đếm vòng lặp đang chạy
reg [6:0]  oh, ow;   // hàng / cột pixel ra (tối đa 127 ≥ 94)
reg [4:0]  og;       // nhóm 16 kênh ra (tối đa 31 ≥ 16)
reg [3:0]  ky, kx;   // hàng / cột trong kernel (tối đa 15 ≥ 13)
reg [5:0]  cw;       // nhóm 8 kênh vào (tối đa 63 ≥ 32)
reg [7:0]  khkw;     // kh × kw, tính sẵn 1 lần (tối đa 13 × 13 = 169 < 256)
reg [5:0]  coutw;    // số word ra mỗi pixel = 2 × coutg
```
Độ rộng mỗi bộ đếm được chọn **vừa đủ chứa giá trị lớn nhất** của nó.

### 3.1. Các cờ "đã đến giá trị cuối"

```verilog
wire last_cw = (cw == cinw - 6'd1);
wire last_kx = (kx == kw - 4'd1);
wire last_ky = (ky == kh - 4'd1);
wire last_og = (og == coutg - 5'd1);
wire last_ow = (ow == wout - 7'd1);
wire last_oh = (oh == hout - 7'd1);
```
- Mỗi `last_*` là **mạch so sánh tổ hợp**: bằng 1 khi bộ đếm tương ứng đang ở **giá trị cuối cùng** của vòng lặp.
- Ví dụ lệnh 4: `cinw = 4`, nên `last_cw = 1` khi `cw = 3`.
- S0 dùng chúng để biết khi nào **quay bộ đếm về 0 và nhích bộ đếm ngoài lên 1**.

### 3.2. Tap đầu và tap cuối của một nhóm og

```verilog
wire tap_first = (cw == 6'd0) && (kx == 4'd0) && (ky == 4'd0);
wire tap_last  = last_cw && last_kx && last_ky;
```
- Vòng lặp trong cùng của một nhóm og là `ky → kx → cw`.
- **`tap_first`**: ba bộ đếm đều bằng 0, tức là **tap đầu tiên** của nhóm. S6 sẽ xóa bộ cộng dồn.
- **`tap_last`**: ba bộ đếm đều ở giá trị cuối, tức là **tap cuối cùng**. S6 sẽ xuất kết quả.
- Lệnh 4: tap đầu là (ky, kx, cw) = (0, 0, 0), tap cuối là (2, 0, 3). Giữa chúng có 12 tap.

---

## 4. PHẦN 3: thanh ghi pipeline

### 4.1. Ba loại cờ đi kèm dữ liệu

```verilog
reg v1, v2, v3, v4, v4b, v5;   // valid
reg f1, f2, f3, f4, f4b, f5;   // first
reg l1, l2, l3, l4, l4b, l5;   // last
```
- Số đi sau (1, 2, …, 5) là **tên trạm**.
- **v** (valid): trạm này đang chứa một tap **thật**. Khi bộ đếm đã dừng, `v = 0`, tức "khay rỗng".
- **f** (first) và **l** (last): bản sao của `tap_first`, `tap_last` **đi theo đúng tap của nó**.
- Giống nhãn dán trên khay hàng: nhãn đi cùng khay qua mọi trạm.

### 4.2. Dữ liệu từng trạm

```verilog
reg [63:0]       a_r;      // S4b: word feature map đã chốt (8 kênh vào)
reg [1023:0]     w_r;      // S4b: word trọng số đã chốt (128 INT8)
reg [14:0]       s4b_oa;   // S4b: địa chỉ ghi
reg [4:0]        s4b_og;   // S4b: nhóm og
reg signed [9:0] s1_iy, s1_ix;   // S1: tọa độ điểm vào (CÓ DẤU vì có thể âm do padding)
reg [11:0]       s1_wtap;        // S1: chỉ số tap trong lớp
reg [13:0]       s1_opix;        // S1: chỉ số pixel ra (tối đa 24 × 94 = 2.256)
reg [5:0]        s1_cw, s2_cw;   // nhóm kênh vào ở S1, S2
reg [4:0]        s1_og … s5_og;  // nhóm og ở S1…S5
reg              s2_inb, s3_inb, s4_inb;   // "in bounds": điểm vào nằm trong ảnh?
reg [13:0]       s2_pix;         // S2: chỉ số pixel vào
reg [11:0]       s2_wa;          // S2: địa chỉ trọng số
reg [14:0]       s2_oa … s5_oa;  // địa chỉ ghi ở S2…S5
reg [16*20-1:0]  s5_psum;        // S5: 16 tổng 8 tích, mỗi tổng 20 bit
reg [16*32-1:0]  acc;            // S6: 16 bộ cộng dồn INT32
```
- Tiền tố `s1_`, `s2_`… cho biết **giá trị đang ở trạm nào**.
- Cùng một thông tin (ví dụ og) có nhiều bản `s1_og` … `s5_og`. Lý do: ở cùng một thời điểm, **mỗi trạm đang xử lý một tap khác nhau**, nên mỗi trạm phải giữ bản sao của tap nó đang làm.
- `[16*20-1:0]` = `[319:0]`: 16 phần tử × 20 bit xếp **phẳng** thành một vector. Phần tử thứ o nằm ở `[o*20 +: 20]`.

### 4.3. Các trạm requantization

```verilog
reg              res_v;      // S6: có kết quả của 1 nhóm og
reg [16*32-1:0]  res;        // S6: 16 tổng INT32 cuối cùng
reg [14:0]       res_oa;     // S6: địa chỉ ghi của kết quả
reg              q1_v, q2_v, q3_v, wr_hi;   // valid của Q1..Q3; wr_hi = còn word thứ 2 phải ghi
reg [16*32-1:0]  q1_sum;     // Q1: tổng + bias
reg [16*16-1:0]  q1_m;       // Q1: hệ số M (16 bit/kênh)
reg [16*6-1:0]   q1_s, q2_s; // Q1, Q2: số bit dịch S (6 bit/kênh)
reg [16*48-1:0]  q2_prod;    // Q2: (tổng + bias) × M, 48 bit
reg [127:0]      q3_out;     // Q3: 16 kênh UINT8
reg [14:0]       q1_oa, q2_oa, q3_oa;   // địa chỉ ghi ở Q1..Q3
```

### 4.4. Địa chỉ ROM tham số

```verilog
assign p_addr = pbase + {2'b00, s5_og};
```
- Mỗi word tham số chứa (bias, M, S) của **16 kênh ra**, tức một nhóm og. Vì vậy địa chỉ = `pbase` (đầu lớp) + og.
- `{2'b00, s5_og}`: ghép 2 bit 0 để `s5_og` (5 bit) đủ 7 bit như `pbase`.
- **Vì sao dùng `s5_og` (sớm 1 trạm):** ROM đọc trễ 1 chu kỳ. Gửi địa chỉ từ trạm S5 thì khi kết quả đến trạm Q1 (sau S6), `p_data` đã sẵn sàng. Đây là kỹ thuật **bù độ trễ đọc**.
- Lệnh 4, og = 1: `p_addr` = 6 + 1 = 7.

---

## 5. PHẦN 4: mảng 128 bộ nhân (tổ hợp, dùng ở trạm S5)

```verilog
reg [16*20-1:0]   psum_c;   // 16 tổng tạm (kết quả tổ hợp)
reg signed [19:0] t_sum;    // tổng tạm của 1 kênh ra
reg signed [8:0]  t_a;      // giá trị vào, 9 bit có dấu
reg signed [7:0]  t_w;      // trọng số INT8
integer o, i;               // biến chạy vòng lặp (không thành phần cứng)

always @* begin
    psum_c = {16*20{1'b0}};
    for (o = 0; o < 16; o = o + 1) begin
        t_sum = 20'sd0;
        for (i = 0; i < 8; i = i + 1) begin
            t_a = {in_signed & a_r[i*8+7], a_r[i*8 +: 8]};
            t_w = w_r[(o*8+i)*8 +: 8];
            t_sum = t_sum + t_w * t_a;
        end
        psum_c[o*20 +: 20] = t_sum;
    end
end
```

| Dòng | Giải thích |
|---|---|
| `always @*` | mạch **tổ hợp**: đầu vào (`a_r`, `w_r`) đổi thì đầu ra đổi ngay, không có clock |
| `psum_c = {16*20{1'b0}}` | `{N{x}}` là **lặp lại** x N lần: 320 bit 0. Gán mặc định để không suy ra latch |
| `for (o …)`, `for (i …)` | **không chạy theo thời gian**. Vivado trải phẳng thành 16 × 8 = **128 bộ nhân song song** |
| `t_sum = 20'sd0` | `20'sd0` = số 0, 20 bit, **có dấu** (`s`). Mỗi kênh ra bắt đầu tổng từ 0 |
| `t_a = {in_signed & a_r[i*8+7], a_r[i*8 +: 8]}` | lấy kênh vào i (8 bit), ghép thêm 1 bit phía trước thành **9 bit có dấu**: lớp đầu thêm bit dấu (INT8), lớp sau thêm 0 (UINT8 0…255 vẫn dương) |
| `t_w = w_r[(o*8+i)*8 +: 8]` | trọng số (kênh ra o, kênh vào i) nằm ở **lane `o*8+i`**, đúng cách Python đóng gói file `.mem` |
| `t_sum = t_sum + t_w * t_a` | tích 8 × 9 bit = 17 bit; cộng 8 tích thành 20 bit. Dùng `=` (blocking) vì là mạch tổ hợp |
| `psum_c[o*20 +: 20] = t_sum` | cất tổng của kênh ra o vào ô thứ o |

Kết quả: `psum[o] = Σ_{i=0..7} w[o][i] × a[i]`. Ở cạnh clock, trạm S5 chốt `psum_c` vào `s5_psum`.

---

## 6. PHẦN 5: Q3, làm tròn, dịch và bão hòa (tổ hợp)

```verilog
reg [127:0]       q3_c;      // 16 kênh × 8 bit
reg signed [47:0] t_p, t_r;  // tích P và kết quả sau dịch
reg [5:0]         t_s;       // số bit dịch S

always @* begin
    for (o = 0; o < 16; o = o + 1) begin
        t_p = q2_prod[o*48 +: 48];
        t_s = q2_s[o*6 +: 6];
        t_r = (t_p + ((48'sd1 <<< t_s) >>> 1)) >>> t_s;
        if (t_r < 0)        q3_c[o*8 +: 8] = 8'd0;
        else if (t_r > 255) q3_c[o*8 +: 8] = 8'd255;
        else                q3_c[o*8 +: 8] = t_r[7:0];
    end
end
```

| Dòng | Giải thích |
|---|---|
| `t_p = q2_prod[o*48 +: 48]` | tích P = (tổng + bias) × M của kênh o |
| `t_s = q2_s[o*6 +: 6]` | số bit dịch S của kênh o |
| `(48'sd1 <<< t_s) >>> 1` | = 2^(S−1), **nửa đơn vị** để làm tròn. Viết vậy (không phải `1 << (S−1)`) để S = 0 vẫn đúng |
| `t_p + 2^(S−1)` | cộng nửa đơn vị: phép dịch sau đó sẽ **làm tròn đến số gần nhất** thay vì cắt cụt |
| `>>> t_s` | dịch phải **số học** S bit = chia 2^S, **giữ dấu** cho số âm |
| `if (t_r < 0) … 0` | số âm thành 0, **chính là ReLU** |
| `else if (t_r > 255) … 255` | quá lớn thì **bão hòa** 255, không để tràn |
| `else … t_r[7:0]` | trong khoảng thì lấy 8 bit thấp |

Ví dụ: P = 6.000, S = 5 cho (6.000 + 16) >>> 5 = 188.

Tổng hợp cả Q1, Q2, Q3: `y = clamp(round((acc + bias) × M / 2^S), 0, 255)`, tức **nhân với hệ số thực ≈ M / 2^S** chỉ bằng số nguyên.

---

## 7. Tín hiệu "dây chuyền còn hàng"

```verilog
wire pipe_busy = v1 | v2 | v3 | v4 | v4b | v5 | res_v | q1_v | q2_v | q3_v | wr_hi;
```
- OR của **mọi cờ hợp lệ**. Bằng 1 nếu **bất kỳ trạm nào** còn đang chứa dữ liệu.
- Dùng để không báo `done` khi các kết quả cuối còn trên dây chuyền.

---

## 8. PHẦN 6: mạch tuần tự chính

```verilog
always @(posedge clk) begin
```
Mọi thanh ghi pipeline được cập nhật **tại cạnh lên clock**, bằng `<=` (non-blocking): vế phải tính bằng **giá trị cũ**, vế trái nhận giá trị mới **sau cạnh clock**. Nhờ vậy tất cả các trạm "nhích" lên một bước **cùng lúc**.

### 8.1. Reset

```verilog
if (rst) begin
    run <= 1'b0; busy <= 1'b0; done <= 1'b0;
    v1 <= 0; v2 <= 0; v3 <= 0; v4 <= 0; v4b <= 0; v5 <= 0;
    res_v <= 0; q1_v <= 0; q2_v <= 0; q3_v <= 0; wr_hi <= 0; fm_we <= 0;
end
```
- Chỉ xóa **các cờ điều khiển** (run, busy, done, các cờ valid, `fm_we`).
- Không cần xóa dữ liệu (`acc`, `s1_iy`…): khi mọi cờ valid = 0, dữ liệu đó bị bỏ qua. Cách này tiết kiệm logic reset.

### 8.2. Giá trị mặc định mỗi chu kỳ

```verilog
end else begin
    done  <= 1'b0;   // done chỉ là xung 1 chu kỳ
    fm_we <= 1'b0;   // mặc định không ghi
```
Nếu không có dòng nào phía sau gán lại, hai tín hiệu này về 0. Đây là cách tạo **xung 1 chu kỳ** (dòng `<=` viết sau sẽ thắng).

### 8.3. Trạm S0: khởi động và bộ đếm

**a. Khởi động**
```verilog
if (start && !busy) begin
    busy <= 1'b1; run <= 1'b1;
    oh <= 0; ow <= 0; og <= 0; ky <= 0; kx <= 0; cw <= 0;
    khkw  <= kh * kw;
    coutw <= {coutg, 1'b0};
```
- Chỉ nhận `start` khi **đang rảnh** (`!busy`).
- Bật `busy`, `run`; đưa 6 bộ đếm về 0.
- `khkw <= kh * kw`: tính **một lần** cho cả lớp, để S1 khỏi phải nhân lại mỗi chu kỳ. Lệnh 4: 3 × 1 = 3.
- `coutw <= {coutg, 1'b0}`: ghép thêm bit 0 bên phải, tức **× 2**. Một nhóm 16 kênh = 2 word. Lệnh 4: 2 × 2 = 4.

**b. Đếm (6 vòng lặp lồng nhau)**
```verilog
end else if (run) begin
    if (!last_cw) cw <= cw + 6'd1;
    else begin
        cw <= 0;
        if (!last_kx) kx <= kx + 4'd1;
        else begin
            kx <= 0;
            if (!last_ky) ky <= ky + 4'd1;
            else begin
                ky <= 0;
                if (!last_og) og <= og + 5'd1;
                else begin
                    og <= 0;
                    if (!last_ow) ow <= ow + 7'd1;
                    else begin
                        ow <= 0;
                        if (!last_oh) oh <= oh + 7'd1;
                        else run <= 1'b0;
                    end
                end
            end
        end
    end
```
- Hoạt động như **đồng hồ công-tơ-mét**: bánh nhỏ nhất `cw` tăng mỗi chu kỳ. Khi nó hết vòng thì về 0 và bánh kế tiếp `kx` tăng 1, cứ thế lên `ky → og → ow → oh`.
- Tương đương phần mềm:
  ```c
  for (oh) for (ow) for (og) for (ky) for (kx) for (cw)   // mỗi lần lặp trong cùng = 1 chu kỳ
  ```
- Khi cả 6 bộ đếm đều ở giá trị cuối: `run <= 0`, bộ đếm dừng.
- **Thứ tự này có chủ ý:**
  - `cw` trong cùng: các word của một pixel nằm liền nhau, nên địa chỉ đọc tăng liên tục;
  - `ky, kx, cw` trong `og`: tính **trọn vẹn** một nhóm 16 kênh ra rồi mới sang nhóm khác;
  - `oh, ow` ngoài cùng: đi theo **pixel ra** (output-stationary), mỗi kết quả được ghi đúng một lần.

**c. Kết thúc**
```verilog
end else if (busy && !pipe_busy && !start) begin
    busy <= 1'b0; done <= 1'b1;
end
```
Bộ đếm đã dừng (`run = 0`) **và** dây chuyền rỗng (`pipe_busy = 0`) thì hạ `busy`, phát xung `done`. `!start` để tránh xung đột nếu đúng lúc đó có lệnh start mới.

### 8.4. Trạm S1: tọa độ và chỉ số

```verilog
v1 <= run;
f1 <= tap_first; l1 <= tap_last;
s1_iy   <= $signed({3'b000, oh}) + $signed({6'b0, ky}) - $signed({8'b0, ph});
s1_ix   <= $signed({3'b000, ow}) + $signed({6'b0, kx}) - $signed({8'b0, pw});
s1_wtap <= og * khkw + ky * kw + kx;
s1_opix <= oh * wout + ow;
s1_cw   <= cw;
s1_og   <= og;
```

| Dòng | Giải thích |
|---|---|
| `v1 <= run` | bộ đếm đang chạy thì tap này hợp lệ |
| `f1`, `l1` | dán nhãn tap đầu / tap cuối của nhóm og |
| `s1_iy` | **iy = oh + ky − ph**: hàng điểm vào mà ô (ky, kx) của kernel chạm tới khi tính pixel ra (oh, ow). Có thể **âm** do padding |
| `{3'b000, oh}` + `$signed` | ghép bit 0 cho đủ 10 bit (vẫn dương), rồi báo là số có dấu. Nếu không, Verilog tính kiểu không dấu và −1 bị quay vòng thành số dương lớn |
| `s1_ix` | **ix = ow + kx − pw**, tương tự |
| `s1_wtap` | **số thứ tự tap trong lớp** = og·(kh·kw) + ky·kw + kx, giống đánh số ghế: khu, hàng, ghế |
| `s1_opix` | **số thứ tự pixel ra** = oh·wout + ow (công thức h·W + w) |
| `s1_cw`, `s1_og` | chỉ **sao chép**, mang theo cho các trạm sau |

Ví dụ lệnh 4, tap (oh, ow, og, ky, kx, cw) = (0, 5, 1, 0, 0, 2):
- iy = 0 + 0 − 1 = **−1** (ngoài ảnh), ix = 5;
- wtap = 1 × 3 + 0 + 0 = **3**;
- opix = 0 × 90 + 5 = **5**.

### 8.5. Trạm S2: kiểm tra biên và tính địa chỉ

```verilog
v2 <= v1; f2 <= f1; l2 <= l1;
s2_inb <= (s1_iy >= 0) && (s1_iy < $signed({3'b0, hin})) &&
          (s1_ix >= 0) && (s1_ix < $signed({3'b0, win}));
s2_pix <= s1_iy[6:0] * win + s1_ix[6:0];
s2_wa  <= wbase + s1_wtap * cinw + s1_cw;
s2_oa  <= s1_opix * coutw + {s1_og, 1'b0};
s2_cw  <= s1_cw;
s2_og  <= s1_og;
```

| Dòng | Giải thích |
|---|---|
| `v2 <= v1; …` | chuyền cờ sang trạm 2 |
| `s2_inb` | **in bounds**: 0 ≤ iy < hin **và** 0 ≤ ix < win. Bằng 0 thì điểm nằm trong vùng padding |
| `s2_pix` | **chỉ số pixel vào** = iy·win + ix. Dùng 7 bit thấp `[6:0]`; nếu điểm ngoài ảnh thì giá trị vô nghĩa nhưng không dùng tới |
| `s2_wa` | **địa chỉ ROM trọng số** = wbase (đầu lớp) + wtap × cinw (mỗi tap có cinw word) + cw |
| `s2_oa` | **địa chỉ ghi** = opix × coutw (đầu pixel ra) + 2·og (cặp word của nhóm og) |
| `s2_cw`, `s2_og` | mang theo |

Ví dụ tap trên: `inb = 0` (iy = −1); `wa` = 52 + 3 × 4 + 2 = **66**; `oa` = 5 × 4 + 2 = **22**.

Ví dụ tap kế tiếp có ky = 1: iy = 0, `inb = 1`, pix = 0 × 90 + 5 = 5, wtap = 4, wa = 52 + 4 × 4 + 2 = 70.

Phép tính được **chia ra S1 và S2** để mỗi trạm chỉ có vài phép nhân/cộng nối tiếp, kịp chạy trong 10 ns (100 MHz).

### 8.6. Trạm S3: gửi địa chỉ vào bộ nhớ

```verilog
v3 <= v2; f3 <= f2; l3 <= l2;
fm_raddr <= s2_inb ? (s2_pix * cinw + s2_cw) : 15'd0;
w_addr   <= s2_wa;
s3_inb <= s2_inb; s3_oa <= s2_oa; s3_og <= s2_og;
```

| Dòng | Giải thích |
|---|---|
| `fm_raddr <= …` | **địa chỉ word feature map** = pix × cinw + cw (bố cục `[h][w][c/8]`). Ngoài ảnh thì đọc tạm địa chỉ 0, tránh địa chỉ vô nghĩa |
| `w_addr <= s2_wa` | đưa địa chỉ trọng số vào ROM |
| `s3_inb, s3_oa, s3_og` | mang theo |

Ví dụ tap ky = 1: fm_raddr = 5 × 4 + 2 = **22**, tức word chứa kênh vào 16–23 của pixel 5.

### 8.7. Trạm S4: chờ bộ nhớ

```verilog
v4 <= v3; f4 <= f3; l4 <= l3;
s4_inb <= s3_inb; s4_oa <= s3_oa; s4_og <= s3_og;
```
RAM và ROM **đọc trễ 1 chu kỳ** (đọc đồng bộ). Trạm này không tính gì, chỉ **chuyền thông tin** để chúng gặp dữ liệu đúng lúc ở S4b.

### 8.8. Trạm S4b: chốt dữ liệu và padding

```verilog
v4b <= v4; f4b <= f4; l4b <= l4;
a_r <= s4_inb ? fm_rdata : 64'd0;
w_r <= w_data;
s4b_oa <= s4_oa; s4b_og <= s4_og;
```

| Dòng | Giải thích |
|---|---|
| `a_r <= s4_inb ? fm_rdata : 64'd0` | chốt 8 kênh vào. **Điểm ngoài ảnh thì thay bằng 0**: padding không tốn bộ nhớ, không cần mạch riêng |
| `w_r <= w_data` | chốt 128 trọng số |

Chốt vào thanh ghi **trước** khi đưa vào mảng nhân để **cắt đường timing**: đường từ RAM qua 128 bộ nhân sẽ quá dài nếu nối thẳng.

`s4_inb` là cờ **của chính tap đang về đến đây**. Vì vậy cờ phải được chuyền S2 → S3 → S4 cùng nhịp với dữ liệu.

### 8.9. Trạm S5: chốt kết quả nhân

```verilog
v5 <= v4b; f5 <= f4b; l5 <= l4b;
s5_psum <= psum_c;
s5_oa <= s4b_oa; s5_og <= s4b_og;
```
`psum_c` là kết quả tổ hợp của mảng 128 bộ nhân (mục 5), tính từ `a_r`, `w_r`. Trạm S5 chốt nó vào `s5_psum`: 16 tổng, mỗi tổng 20 bit.

### 8.10. Trạm S6: cộng dồn INT32

```verilog
res_v <= 1'b0;
if (v5) begin
    for (o = 0; o < 16; o = o + 1)
        acc[o*32 +: 32] <= (f5 ? 32'sd0 : $signed(acc[o*32 +: 32])) + $signed(s5_psum[o*20 +: 20]);
    if (l5) begin
        res_v  <= 1'b1;
        res_oa <= s5_oa;
        for (o = 0; o < 16; o = o + 1)
            res[o*32 +: 32] <= (f5 ? 32'sd0 : $signed(acc[o*32 +: 32])) + $signed(s5_psum[o*20 +: 20]);
    end
end
```

| Dòng | Giải thích |
|---|---|
| `res_v <= 1'b0` | mặc định chưa có kết quả, nên `res_v` là xung 1 chu kỳ |
| `if (v5)` | chỉ cộng khi trạm 5 có tap thật |
| `acc <= (f5 ? 0 : acc) + psum` | tap đầu (`f5`) thì **bắt đầu lại từ psum**; các tap sau thì **cộng thêm**. Không tốn chu kỳ riêng để xóa `acc` |
| `$signed(…)` | psum 20 bit có dấu được mở rộng dấu lên 32 bit trước khi cộng |
| `if (l5)` | tap cuối: tổng đã đủ |
| `res <= (f5 ? 0 : acc) + psum` | **tính lại cả biểu thức**, vì với `<=`, `acc` trong cạnh này vẫn là giá trị cũ (chưa cộng tap cuối) |
| `res_v <= 1`, `res_oa <= s5_oa` | báo có kết quả, kèm địa chỉ ghi |

Lệnh 4: mỗi nhóm og cộng dồn qua **12 tap**, nên cứ 12 chu kỳ có một `res_v`.

### 8.11. Trạm Q1: cộng bias, lấy M và S

```verilog
q1_v <= res_v;
if (res_v) begin
    q1_oa <= res_oa;
    for (o = 0; o < 16; o = o + 1) begin
        q1_sum[o*32 +: 32] <= $signed(res[o*32 +: 32]) + $signed(p_data[o*64 +: 32]);
        q1_m[o*16 +: 16]   <= p_data[o*64+32 +: 16];
        q1_s[o*6 +: 6]     <= p_data[o*64+48 +: 6];
    end
end
```
Mỗi kênh chiếm 64 bit trong word tham số:
```
bit:  63…54 | 53…48 | 47…32 | 31…0
       0    |   S   |   M   | bias
```

| Dòng | Giải thích |
|---|---|
| `q1_sum <= res + bias` | cộng bias 32 bit (gồm bias Conv và BatchNorm đã gộp) |
| `q1_m <= …` | lấy hệ số M 16 bit |
| `q1_s <= …` | lấy số bit dịch S 6 bit |

`p_data` đã sẵn sàng đúng lúc nhờ `p_addr` được gửi từ trạm S5 (mục 4.4).

### 8.12. Trạm Q2: nhân M

```verilog
q2_v <= q1_v;
if (q1_v) begin
    q2_oa <= q1_oa;
    q2_s  <= q1_s;
    for (o = 0; o < 16; o = o + 1)
        q2_prod[o*48 +: 48] <= $signed(q1_sum[o*32 +: 32]) * $signed({1'b0, q1_m[o*16 +: 16]});
end
```
- Tổng 32 bit có dấu × M.
- `{1'b0, M}`: M là số dương, thêm bit 0 ở đầu để không bị hiểu thành số âm khi nhân có dấu (17 bit).
- Kết quả 32 + 17 ≈ **48 bit**.
- `q2_s <= q1_s`: mang S theo cho Q3.

### 8.13. Trạm Q3: chốt kết quả UINT8

```verilog
q3_v <= q2_v;
if (q2_v) begin
    q3_oa  <= q2_oa;
    q3_out <= q3_c;
end
```
`q3_c` là kết quả tổ hợp làm tròn, dịch, bão hòa (mục 6). Trạm Q3 chốt 16 byte kết quả vào `q3_out`.

### 8.14. Trạm W: ghi 2 word

```verilog
wr_hi <= 1'b0;
if (q3_v) begin
    fm_we    <= 1'b1;
    fm_waddr <= q3_oa;
    fm_wdata <= q3_out[63:0];
    wr_hi    <= 1'b1;
end else if (wr_hi) begin
    fm_we    <= 1'b1;
    fm_waddr <= fm_waddr + 15'd1;
    fm_wdata <= q3_out[127:64];
end
```

| Chu kỳ | Ghi gì | Địa chỉ |
|---|---|---|
| 1 (`q3_v`) | kênh 0–7 của nhóm (`q3_out[63:0]`) | `q3_oa` = opix·coutw + 2·og |
| 2 (`wr_hi`) | kênh 8–15 (`q3_out[127:64]`) | địa chỉ trước + 1 |

- `wr_hi` là cờ "hẹn ghi word thứ 2 ở chu kỳ sau".
- Mỗi nhóm og có ít nhất 4 tap (với mạng này), nên giữa hai kết quả liên tiếp luôn đủ ≥ 2 chu kỳ để ghi xong.
- Lệnh 4, og = 1, pixel 5: ghi vào word **22** (kênh 16–23) và **23** (kênh 24–31).

---

## 9. Dòng thời gian của một tap

| Cạnh clock | Trạm | Việc xảy ra với tap X |
|---|---|---|
| t | S0 | bộ đếm đang trỏ tap X |
| t+1 | S1 | tính iy, ix, wtap, opix |
| t+2 | S2 | inb, pix, wa, oa |
| t+3 | S3 | gửi `fm_raddr`, `w_addr` |
| t+4 | S4 | RAM/ROM chốt dữ liệu của X |
| t+5 | S4b | `a_r`, `w_r` = dữ liệu X (hoặc 0 nếu padding) |
| t+6 | S5 | `s5_psum` = 16 tổng của X |
| t+7 | S6 | cộng vào `acc`; nếu X là tap cuối: `res_v` |
| t+8 | Q1 | + bias |
| t+9 | Q2 | × M |
| t+10 | Q3 | làm tròn, dịch, bão hòa |
| t+11 | W | ghi word 1 |
| t+12 | W | ghi word 2 |

Trong lúc đó, **mỗi chu kỳ có một tap mới đi vào S0**. Dây chuyền luôn đầy, nên engine đạt **1 tap = 128 MAC mỗi chu kỳ**.

### Tổng số chu kỳ của một lớp

```
chu kỳ = Hout × Wout × Gout × kh × kw × Cw  +  13 (độ trễ dây chuyền)
```

| Lệnh | Phép tính | Chu kỳ |
|---|---|---|
| 0 (Conv 3×3) | 22 × 92 × 4 × 3 × 3 × 1 + 13 | 72.877 |
| 4 (Conv 3×1) | 20 × 90 × 2 × 3 × 1 × 4 + 13 | 43.213 |

---

## 10. Ghi chú về comment trong file

Ở phần đầu file, sơ đồ pipeline ghi `S4 du lieu bo nho -> thanh ghi | S4b nhan + tong 8 tich | S5`, và trước PHẦN 4 có dòng `// S4: 128 phep nhan`. Theo code thực tế:
- **S4** chỉ chờ bộ nhớ;
- **S4b** chốt dữ liệu vào `a_r`, `w_r`;
- mảng nhân tổ hợp dùng `a_r`, `w_r`, kết quả được chốt ở **S5** (`s5_psum`).

Tài liệu này mô tả theo **code thực tế**. Hai comment kia chỉ lệch tên trạm, không ảnh hưởng chức năng.

---

## 11. Tóm tắt

| Trạm | Tín hiệu chính | Việc làm |
|---|---|---|
| S0 | `oh, ow, og, ky, kx, cw`, `run` | 6 vòng lặp, mỗi chu kỳ một tap |
| S1 | `s1_iy, s1_ix, s1_wtap, s1_opix` | tọa độ điểm vào (có dấu), số tap, số pixel ra |
| S2 | `s2_inb, s2_pix, s2_wa, s2_oa` | kiểm tra biên, chỉ số pixel vào, địa chỉ trọng số, địa chỉ ghi |
| S3 | `fm_raddr, w_addr` | gửi địa chỉ vào RAM/ROM |
| S4 | — | chờ bộ nhớ |
| S4b | `a_r, w_r` | chốt dữ liệu, padding = 0 |
| S5 | `s5_psum` | 128 phép nhân, 16 tổng 20 bit |
| S6 | `acc, res, res_v` | cộng dồn INT32; `f` bắt đầu, `l` kết thúc |
| Q1 | `q1_sum, q1_m, q1_s` | + bias, lấy M và S |
| Q2 | `q2_prod` | × M (48 bit) |
| Q3 | `q3_out` | làm tròn, >>> S, bão hòa 0…255 (ReLU) |
| W | `fm_we, fm_waddr, fm_wdata` | ghi 2 word: kênh 0–7, 8–15 |
