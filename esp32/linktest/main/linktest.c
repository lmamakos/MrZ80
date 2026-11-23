/*
 * MuxLink phase 1 electrical test (doc/MUXLINK_DESIGN.md section 7, step 1).
 *
 * The FPGA core, with OSD "User Port ESP Link" set to "Loopback Test",
 * echoes every byte it receives.  This program sends bursts of pseudo-random
 * bytes at the link baud rate, compares the echo and prints running totals
 * once a second on the USB console.
 *
 * It also implements the power-sequencing rule of the adapter board
 * (Hardware/muxlink_adapter.md): the pull-up on the FPGA's open-drain
 * transmit line is fed from PIN_PULLUP_EN, and both it and our own transmit
 * pin are floated whenever the MiSTer's 5 V is absent, so an unpowered FPGA
 * is never fed through its I/O pins.
 *
 * Build with ESP-IDF v5.x:  idf.py set-target esp32s3 && idf.py flash monitor
 */
#include <stdio.h>
#include <string.h>
#include <stdbool.h>
#include <inttypes.h>
#include "freertos/FreeRTOS.h"
#include "freertos/task.h"
#include "driver/uart.h"
#include "driver/gpio.h"
#include "esp_timer.h"

#define LINK_UART        UART_NUM_1
#define LINK_BAUD        1000000        /* 2000000 needs CLK_DIV 25 in the FPGA */
#define PIN_LINK_TX      17             /* to FPGA USER_IO[3] through 330 ohm */
#define PIN_LINK_RX      18             /* from FPGA USER_IO[2], pulled up     */
#define PIN_PULLUP_EN    8              /* feeds the pull-up resistor          */
#define PIN_VBUS_SENSE   9              /* MiSTer 5 V through a divider        */

#define BURST            256            /* bytes per burst                     */
#define ECHO_TIMEOUT_MS  20             /* a burst is 2.6 ms on the wire       */

static uint16_t lfsr = 0x5A5A;

static uint8_t prbs_byte(void)
{
    uint8_t b = 0;
    for (int i = 0; i < 8; i++) {                 /* PRBS-15: x^15 + x^14 + 1 */
        unsigned bit = ((lfsr >> 14) ^ (lfsr >> 13)) & 1;
        lfsr = (uint16_t)((lfsr << 1) | bit) & 0x7FFF;
        b = (uint8_t)((b << 1) | bit);
    }
    return b;
}

static bool mister_powered(void)
{
    return gpio_get_level(PIN_VBUS_SENSE) != 0;
}

/* Drive the link: pull-up on, UART transmitter on its pin. */
static void link_attach(void)
{
    gpio_set_direction(PIN_PULLUP_EN, GPIO_MODE_OUTPUT);
    gpio_set_level(PIN_PULLUP_EN, 1);
    uart_set_pin(LINK_UART, PIN_LINK_TX, PIN_LINK_RX,
                 UART_PIN_NO_CHANGE, UART_PIN_NO_CHANGE);
    gpio_set_pull_mode(PIN_LINK_RX, GPIO_FLOATING);   /* external pull-up only */
}

/* Float everything that could feed an unpowered FPGA. */
static void link_detach(void)
{
    gpio_set_direction(PIN_PULLUP_EN, GPIO_MODE_INPUT);
    gpio_set_pull_mode(PIN_PULLUP_EN, GPIO_FLOATING);
    gpio_set_direction(PIN_LINK_TX, GPIO_MODE_INPUT);
    gpio_set_pull_mode(PIN_LINK_TX, GPIO_FLOATING);
}

void app_main(void)
{
    static uint8_t tx[BURST], rx[BURST];
    uint64_t bytes = 0, bit_errors = 0, bad_bytes = 0;
    uint32_t bursts = 0, short_bursts = 0;
    bool attached = false;
    int64_t last_report = esp_timer_get_time();

    gpio_set_direction(PIN_VBUS_SENSE, GPIO_MODE_INPUT);
    gpio_set_pull_mode(PIN_VBUS_SENSE, GPIO_PULLDOWN_ONLY);
    link_detach();

    const uart_config_t cfg = {
        .baud_rate  = LINK_BAUD,
        .data_bits  = UART_DATA_8_BITS,
        .parity     = UART_PARITY_DISABLE,
        .stop_bits  = UART_STOP_BITS_1,
        .flow_ctrl  = UART_HW_FLOWCTRL_DISABLE,
        .source_clk = UART_SCLK_DEFAULT,
    };
    ESP_ERROR_CHECK(uart_driver_install(LINK_UART, 4096, 0, 0, NULL, 0));
    ESP_ERROR_CHECK(uart_param_config(LINK_UART, &cfg));

    printf("\nMuxLink loopback test, %d baud, %d-byte bursts\n", LINK_BAUD, BURST);

    for (;;) {
        if (!mister_powered()) {
            if (attached) {
                link_detach();
                attached = false;
                printf("MiSTer 5 V lost: link pins floated\n");
            }
            vTaskDelay(pdMS_TO_TICKS(100));
            continue;
        }
        if (!attached) {
            link_attach();
            attached = true;
            printf("MiSTer 5 V present: link attached\n");
            vTaskDelay(pdMS_TO_TICKS(50));
        }

        for (int i = 0; i < BURST; i++) tx[i] = prbs_byte();
        uart_flush_input(LINK_UART);
        uart_write_bytes(LINK_UART, tx, BURST);
        int got = uart_read_bytes(LINK_UART, rx, BURST, pdMS_TO_TICKS(ECHO_TIMEOUT_MS));
        if (got < 0) got = 0;

        bursts++;
        if (got != BURST) {
            /* A missing byte shifts everything after it, so a short burst is
             * counted on its own and not compared. */
            short_bursts++;
        } else {
            bytes += BURST;
            for (int i = 0; i < BURST; i++) {
                uint8_t d = tx[i] ^ rx[i];
                if (d) {
                    bad_bytes++;
                    bit_errors += (unsigned)__builtin_popcount(d);
                }
            }
        }

        int64_t now = esp_timer_get_time();
        if (now - last_report >= 1000000) {
            last_report = now;
            printf("bursts %" PRIu32 "  short %" PRIu32 "  bytes %" PRIu64
                   "  bad bytes %" PRIu64 "  bit errors %" PRIu64 "\n",
                   bursts, short_bursts, bytes, bad_bytes, bit_errors);
        }
        vTaskDelay(1);      /* gap between bursts; also feeds the watchdog */
    }
}
