/*
 * main_uart.c - Chuong trinh bare-metal (Vitis, Cortex-A53) NHAN ANH QUA UART
 * tu may tinh, chay LPRNet tren PL cua ZCU104, DO THOI GIAN + CAM BIEN cua chip
 * va gui ket qua ve may tinh.
 *
 * Duong di: PC --(USB-UART cua board, 115200 baud)--> PS UART0 --> chuong trinh nay
 *           --(AXI4-Lite)--> bo tang toc tren PL --> ket qua --> UART --> PC
 * Phia PC dung script fpga/sw/uart/lprnet_uart.py (1 anh hoac ca thu muc + do chinh xac
 * + file CSV thoi gian / cam bien cho tung anh).
 *
 * Giao thuc (moi anh):
 *   PC  -> board : 'L' 'P' 'R' 'I'  (4 byte dong bo)
 *                  6768 byte anh 94x24, thu tu pixel h*94+w, moi pixel 3 byte B,G,R (0..255)
 *                  1 byte checksum = tong 6768 byte mod 256
 *   board -> PC  : "RES <len> <bien so> <cycles>\r\n"   (bien so dang CHUOI KY TU, vd RES 8 30A12345 1620153;
 *                        'Đ' gui bang UTF-8; chuoi rong (len = 0) thi o bien so de trong)
 *                  "STAT t_write_us=.. t_compute_us=.. t_read_us=.. t_infer_us=.. pl_cycles=..
 *                        temp_ps_mC=.. temp_pl_mC=.. vccint_mV=.. vccaux_mV=.. vccbram_mV=..\r\n"
 *                  hoac "ERR CHECKSUM\r\n" / "ERR TIMEOUT\r\n"
 * Khi khoi dong board in "LPRNET READY\r\n" va "INFO timer_hz=<tan so bo dem thoi gian>".
 *
 * Do thoi gian (bo dem toan cuc cua ARM, XTime_GetTime) - KHONG tinh thoi gian truyen UART
 * va thoi gian tinh do chinh xac (do PC lam):
 *   t_write   : ghi 2256 pixel tu RAM cua ARM vao PL qua AXI
 *   t_compute : tu luc ghi CTRL.start den khi STATUS.done = 1
 *   t_read    : doc chuoi ket qua + so chu ky tu PL
 *   t_infer   = t_write + t_compute + t_read  (thoi gian suy luan 1 anh tren board)
 *   pl_cycles : bo dem chu ky ben trong PL (chinh xac, 100 MHz -> /100 = us)
 * Cam bien (SYSMON cua Zynq UltraScale+, doc thang thanh ghi AMS):
 *   nhiet do PS, nhiet do PL, VCCINT, VCCAUX, VCCBRAM cua PL - doc ngay sau khi chay xong.
 *
 * Tao project trong Vitis giong sw/baremetal (platform tu lprnet_zcu104.xsa, app "Hello World"),
 * thay helloworld.c bang file nay. STDIN/STDOUT cua BSP phai la psu_uart_0 (mac dinh).
 */
#include <string.h>
#include "xil_io.h"
#include "xil_printf.h"
#include "xparameters.h"
#include "xuartps_hw.h"
#include "xtime_l.h"

#define LPRNET_BASE   0xA0000000u   /* dia chi gan trong create_project.tcl */
#define REG_CTRL      0x0000u
#define REG_STATUS    0x0004u
#define REG_CYCLES    0x0008u
#define REG_LEN       0x000Cu
#define REG_ID        0x0010u
#define REG_DEC       0x0100u
#define REG_IMG       0x8000u

#define NPIX          (24 * 94)
#define UART_BASE     STDIN_BASEADDRESS

/* SYSMON (AMS) cua Zynq UltraScale+: PS sysmon = 0xFFA50800, PL sysmon = 0xFFA50C00 */
#define AMS_PS_BASE   0xFFA50800u
#define AMS_PL_BASE   0xFFA50C00u
#define SM_TEMP       0x000u
#define SM_VCCINT     0x004u
#define SM_VCCAUX     0x008u
#define SM_VCCBRAM    0x018u

/* bang 38 lop cua model (giong CHARS trong export_fpga.py): chi so -> ky tu.
 * 36 = 'Đ' (UTF-8: 0xC4 0x90), 37 = blank cua CTC (khong bao gio co trong chuoi da giai ma). */
static const char *CHARS[38] = {
    "0", "1", "2", "3", "4", "5", "6", "7", "8", "9", "A", "B", "C", "D", "E", "F", "G", "H", "J", "K",
    "L", "M", "N", "P", "Q", "R", "S", "T", "U", "V", "W", "X", "Y", "Z", "I", "O", "\xC4\x90", "-"
};

static inline void wr(u32 off, u32 v) { Xil_Out32(LPRNET_BASE + off, v); }
static inline u32  rd(u32 off)        { return Xil_In32(LPRNET_BASE + off); }

static u8 img_buf[NPIX * 3];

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

/* doc 1 byte, cho toi da ~ vai giay; tra ve -1 neu het thoi gian */
static int rx_byte_timeout(void)
{
    for (u32 n = 0; n < 200000000u; n++) {
        if (XUartPs_IsReceiveData(UART_BASE))
            return (int)XUartPs_ReadReg(UART_BASE, XUARTPS_FIFO_OFFSET) & 0xFF;
    }
    return -1;
}

static u32 ticks_to_us(XTime t) { return (u32)((t * 1000000ull) / (u64)COUNTS_PER_SECOND); }

/* Cong thuc chuyen doi cua SYSMON (giong ham XSysMonPsu_RawToTemperature_OnChip / RawToVoltage):
 * nhiet do (C) = code * 509.3140064 / 65536 - 280.2308787 ;  dien ap (V) = code * 3 / 65536 */
static int temp_mC(u32 base)
{
    u32 code = Xil_In32(base + SM_TEMP) & 0xFFFFu;
    if (code == 0) return -999999;                   /* sequencer chua chay -> khong co so lieu */
    return (int)(((u64)code * 509314ull) / 65536ull) - 280231;
}
static int volt_mV(u32 base, u32 off)
{
    u32 code = Xil_In32(base + off) & 0xFFFFu;
    return (int)(((u64)code * 3000ull) / 65536ull);
}

int main(void)
{
    if (rd(REG_ID) != 0x4C505231u) {
        xil_printf("ERR NO_ACCELERATOR id=0x%08x\r\n", rd(REG_ID));
        return -1;
    }
    xil_printf("LPRNET READY\r\n");
    xil_printf("INFO timer_hz=%d\r\n", (int)COUNTS_PER_SECOND);

    const u8 sync[4] = {'L', 'P', 'R', 'I'};
    for (;;) {
        /* 1) cho chuoi dong bo 'LPRI' (byte la bi bo qua) */
        int k = 0;
        while (k < 4) {
            u8 c = XUartPs_RecvByte(UART_BASE);       /* cho vo han */
            if (c == sync[k]) k++;
            else k = (c == sync[0]) ? 1 : 0;
        }

        /* 2) nhan 6768 byte anh vao RAM cua ARM (KHONG tinh vao thoi gian suy luan) */
        u32 sum = 0;
        int err = 0;
        for (int i = 0; i < NPIX * 3; i++) {
            int b = rx_byte_timeout();
            if (b < 0) { err = 1; break; }
            img_buf[i] = (u8)b;
            sum += (u32)b;
        }
        int cs = err ? -1 : rx_byte_timeout();
        if (err || cs < 0) { xil_printf("ERR TIMEOUT\r\n"); continue; }
        if ((u32)cs != (sum & 0xFFu)) { xil_printf("ERR CHECKSUM\r\n"); continue; }

        /* 3) SUY LUAN - do thoi gian tung buoc */
        XTime t0, t1, t2, t3;
        XTime_GetTime(&t0);
        for (int p = 0; p < NPIX; p++) {
            const u8 *px = &img_buf[3 * p];
            wr(REG_IMG + 4u * p, ((u32)px[2] << 16) | ((u32)px[1] << 8) | (u32)px[0]);
        }
        XTime_GetTime(&t1);
        wr(REG_CTRL, 1u);
        while ((rd(REG_STATUS) & 2u) == 0u)
            ;
        XTime_GetTime(&t2);
        u32 n = rd(REG_LEN);
        if (n > 18u) n = 18u;
        u32 dec[18];
        for (u32 i = 0; i < n && i < 18; i++)
            dec[i] = rd(REG_DEC + 4u * i);
        u32 cyc = rd(REG_CYCLES);
        XTime_GetTime(&t3);

        /* 4) cam bien chip (doc ngay sau khi chay) */
        int tps   = temp_mC(AMS_PS_BASE);
        int tpl   = temp_mC(AMS_PL_BASE);
        int vint  = volt_mV(AMS_PL_BASE, SM_VCCINT);
        int vaux  = volt_mV(AMS_PL_BASE, SM_VCCAUX);
        int vbram = volt_mV(AMS_PL_BASE, SM_VCCBRAM);

        /* 5) gui ket qua (chuoi ky tu bien so) + so lieu do dac ve PC */
        char plate[18 * 2 + 1];
        idx_to_text(dec, n, plate, (int)sizeof(plate));
        xil_printf("RES %d %s %d\r\n", (int)n, plate, (int)cyc);
        xil_printf("STAT t_write_us=%d t_compute_us=%d t_read_us=%d t_infer_us=%d pl_cycles=%d "
                   "temp_ps_mC=%d temp_pl_mC=%d vccint_mV=%d vccaux_mV=%d vccbram_mV=%d\r\n",
                   (int)ticks_to_us(t1 - t0), (int)ticks_to_us(t2 - t1), (int)ticks_to_us(t3 - t2),
                   (int)ticks_to_us(t3 - t0), (int)cyc, tps, tpl, vint, vaux, vbram);
    }
    return 0;
}
