/*
 * main.c - Chuong trinh bare-metal (Vitis, Cortex-A53) chay LPRNet tren PL cua ZCU104.
 *
 * Anh dau vao nam trong test_image.h (sinh boi fpga/python/make_test_vector.py
 * tu 1 anh bien so DA CAT). Ket qua in ra UART (USB-UART cua board, 115200 baud) duoi dang
 * CHUOI KY TU bien so (vd 30A12345), khong phai chi so lop. 'Đ' in bang UTF-8: dat terminal o UTF-8.
 *
 * Tao project trong Vitis:
 *   1) Platform tu file fpga/vivado/output/lprnet_zcu104.xsa (domain standalone, psu_cortexa53_0)
 *   2) Application "Hello World" tren platform do
 *   3) Thay helloworld.c bang file nay, chep test_image.h vao thu muc src
 *   4) Build, Run As -> Launch Hardware (board o che do JTAG boot)
 */
#include <stdio.h>
#include <string.h>
#include "xil_io.h"
#include "xil_printf.h"
#include "xil_cache.h"
#include "test_image.h"

#define LPRNET_BASE   0xA0000000u   /* dia chi gan trong create_project.tcl */
#define REG_CTRL      0x0000u
#define REG_STATUS    0x0004u
#define REG_CYCLES    0x0008u
#define REG_LEN       0x000Cu
#define REG_ID        0x0010u
#define REG_DEC       0x0100u
#define REG_IDX       0x0200u
#define REG_LOGIT     0x2000u
#define REG_IMG       0x8000u

/* bang 38 lop cua model (giong CHARS trong export_fpga.py): chi so lop -> ky tu.
 * 36 = 'Đ' (ma UTF-8 0xC4 0x90), 37 = blank cua CTC (khong bao gio co trong chuoi da giai ma). */
static const char *CHARS[38] = {
    "0", "1", "2", "3", "4", "5", "6", "7", "8", "9", "A", "B", "C", "D", "E", "F", "G", "H", "J", "K",
    "L", "M", "N", "P", "Q", "R", "S", "T", "U", "V", "W", "X", "Y", "Z", "I", "O", "\xC4\x90", "-"
};

static inline void wr(u32 off, u32 v) { Xil_Out32(LPRNET_BASE + off, v); }
static inline u32  rd(u32 off)        { return Xil_In32(LPRNET_BASE + off); }

/* doi day chi so lop thanh chuoi ky tu bien so; tra ve do dai chuoi (byte) */
static int idx_to_text(const u32 *idx, u32 n, char *out, int cap)
{
    int len = 0;
    out[0] = '\0';
    for (u32 i = 0; i < n; i++) {
        const char *ch = idx[i] < 38u ? CHARS[idx[i]] : "?";
        int k = (int)strlen(ch);
        if (len + k >= cap) break;
        memcpy(out + len, ch, (size_t)k);
        len += k;
    }
    out[len] = '\0';
    return len;
}

int main(void)
{
    xil_printf("\r\n=== LPRNet tren FPGA ZCU104 ===\r\n");
    u32 id = rd(REG_ID);
    if (id != 0x4C505231u) {
        xil_printf("Loi: khong doc duoc ID bo tang toc (0x%08x). Kiem tra bitstream / dia chi.\r\n", id);
        return -1;
    }

    /* 1) nap anh 94x24: moi pixel {00,R,G,B} */
    for (int i = 0; i < 24 * 94; i++)
        wr(REG_IMG + 4u * i, test_image[i]);

    /* 2) chay */
    wr(REG_CTRL, 1u);
    while ((rd(REG_STATUS) & 2u) == 0u)
        ;

    /* 3) doc ket qua: chi so lop -> chuoi ky tu bien so */
    u32 cyc = rd(REG_CYCLES);
    u32 n   = rd(REG_LEN);
    if (n > 18u) n = 18u;
    u32 dec[18], am[18];
    for (u32 i = 0; i < n; i++)
        dec[i] = rd(REG_DEC + 4u * i);
    for (u32 t = 0; t < 18u; t++)
        am[t] = rd(REG_IDX + 4u * t);

    char plate[18 * 2 + 1], raw[18 * 2 + 1];
    idx_to_text(dec, n, plate, (int)sizeof(plate));   /* chuoi bien so sau giai ma CTC */
    idx_to_text(am, 18u, raw, (int)sizeof(raw));      /* ky tu tai 18 vi tri, '-' = blank */

    xil_printf("Bien so  : %s\r\n", plate);
    xil_printf("Mong doi : %s (mo hinh so nguyen tren PC) -> %s\r\n", TEST_IMAGE_EXPECTED,
               strcmp(plate, TEST_IMAGE_EXPECTED) == 0 ? "KHOP" : "KHONG KHOP");
    xil_printf("18 vi tri: %s (truoc khi giai ma CTC)\r\n", raw);
    xil_printf("Thoi gian PL: %d chu ky = %d us @100MHz\r\n", (int)cyc, (int)(cyc / 100u));
    return 0;
}
