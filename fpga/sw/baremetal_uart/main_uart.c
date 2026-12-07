/*
 * main_uart.c - Chuong trinh bare-metal (Vitis, Cortex-A53) NHAN ANH QUA UART
 * tu may tinh, chay LPRNet tren PL cua ZCU104 va gui ket qua ve.
 *
 * Duong di: PC --(USB-UART cua board, 115200 baud)--> PS UART0 --> chuong trinh nay
 *           --(AXI4-Lite)--> bo tang toc tren PL --> ket qua --> UART --> PC
 * Phia PC dung script fpga/sw/uart/lprnet_uart.py (1 anh hoac ca thu muc + do chinh xac).
 *
 * Giao thuc (moi anh):
 *   PC  -> board : 'L' 'P' 'R' 'I'  (4 byte dong bo)
 *                  6768 byte anh 94x24, thu tu pixel h*94+w, moi pixel 3 byte B,G,R (0..255)
 *                  1 byte checksum = tong 6768 byte mod 256
 *   board -> PC  : "RES <len> <c0> <c1> ... <cycles>\r\n"   (c = chi so ky tu trong bang CHARS)
 *                  hoac "ERR CHECKSUM\r\n" / "ERR TIMEOUT\r\n"
 * Khi khoi dong board in "LPRNET READY\r\n".
 *
 * Tao project trong Vitis giong sw/baremetal (platform tu lprnet_zcu104.xsa, app "Hello World"),
 * thay helloworld.c bang file nay. STDIN/STDOUT cua BSP phai la psu_uart_0 (mac dinh).
 */
#include "xil_io.h"
#include "xil_printf.h"
#include "xparameters.h"
#include "xuartps_hw.h"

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

static inline void wr(u32 off, u32 v) { Xil_Out32(LPRNET_BASE + off, v); }
static inline u32  rd(u32 off)        { return Xil_In32(LPRNET_BASE + off); }

/* doc 1 byte, cho toi da ~ vai giay; tra ve -1 neu het thoi gian */
static int rx_byte_timeout(void)
{
    for (u32 n = 0; n < 200000000u; n++) {
        if (XUartPs_IsReceiveData(UART_BASE))
            return (int)XUartPs_ReadReg(UART_BASE, XUARTPS_FIFO_OFFSET) & 0xFF;
    }
    return -1;
}

int main(void)
{
    if (rd(REG_ID) != 0x4C505231u) {
        xil_printf("ERR NO_ACCELERATOR id=0x%08x\r\n", rd(REG_ID));
        return -1;
    }
    xil_printf("LPRNET READY\r\n");

    const u8 sync[4] = {'L', 'P', 'R', 'I'};
    for (;;) {
        /* 1) cho chuoi dong bo 'LPRI' (byte la bi bo qua) */
        int k = 0;
        while (k < 4) {
            u8 c = XUartPs_RecvByte(UART_BASE);       /* cho vo han */
            if (c == sync[k]) k++;
            else k = (c == sync[0]) ? 1 : 0;
        }

        /* 2) nhan 6768 byte anh, ghi thang vao PL tung pixel */
        u32 sum = 0;
        int err = 0;
        for (int p = 0; p < NPIX && !err; p++) {
            int b = rx_byte_timeout();
            int g = (b < 0) ? -1 : rx_byte_timeout();
            int r = (g < 0) ? -1 : rx_byte_timeout();
            if (r < 0) { err = 1; break; }
            sum += (u32)b + (u32)g + (u32)r;
            wr(REG_IMG + 4u * p, ((u32)r << 16) | ((u32)g << 8) | (u32)b);
        }
        int cs = err ? -1 : rx_byte_timeout();
        if (err || cs < 0) { xil_printf("ERR TIMEOUT\r\n"); continue; }
        if ((u32)cs != (sum & 0xFFu)) { xil_printf("ERR CHECKSUM\r\n"); continue; }

        /* 3) chay bo tang toc */
        wr(REG_CTRL, 1u);
        while ((rd(REG_STATUS) & 2u) == 0u)
            ;

        /* 4) gui ket qua */
        u32 n = rd(REG_LEN);
        xil_printf("RES %d", (int)n);
        for (u32 i = 0; i < n; i++)
            xil_printf(" %d", (int)rd(REG_DEC + 4u * i));
        xil_printf(" %d\r\n", (int)rd(REG_CYCLES));
    }
    return 0;
}
