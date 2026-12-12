/* muxlink_pins.h - ESP32-S3 pin assignment for the MuxLink adapter board.
 * Board: ESP32-S3-N16R8 dev board, two USB-C, headers as in
 * Hardware/esp32_pinout.md.  Keep the two in step. */
#ifndef MUXLINK_PINS_H
#define MUXLINK_PINS_H

/* link to the FPGA (USER_IO[3] / USER_IO[2]) and its power sequencing */
#define PIN_LINK_TX      17
#define PIN_LINK_RX      18
#define PIN_PULLUP_EN    8      /* external 100k pull-down keeps it off in reset */
#define PIN_VBUS_SENSE   9

/* hardware UARTs.  UART0 is the console on the board's USB-UART bridge
 * (GPIO 43/44), UART1 the link, UART2 serial A.  The B pins are wired to a
 * header on the PCB but unused. */
#define PIN_UA_TX        4
#define PIN_UA_RX        5
#define PIN_UA_RTS       6
#define PIN_UA_CTS       7
#define PIN_UB_TX        10
#define PIN_UB_RX        11
#define PIN_UB_RTS       12
#define PIN_UB_CTS       13

/* 256-LED string data, through a 3.3 V to 5 V level shifter */
#define PIN_LED_DATA     14

/* on-board RGB LED: GPIO 48 or 38 by board revision; unused */

/* native USB, two CDC ports (TinyUSB): GPIO 19 (D-) and 20 (D+) */

/* GPIO pool the Z-80 configures; pool bit n is PIN_POOL[n] */
#define MXL_POOL_PINS { 1, 2, 15, 16, 21, 39, 40, 41, 42, 47 }
#define MXL_POOL_COUNT 10

#endif
