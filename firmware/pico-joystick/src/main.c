// HeadLink Pico joystick
//
// A Raspberry Pi Pico W that enumerates as a Thrustmaster HOTAS Warthog
// Joystick (044f:0402) so GeForce NOW forwards it into the cloud session.
// The host (HeadLink, or tools/axis_sweep.py) sends axis values as text lines
// over USB serial (default) or Wi-Fi UDP (fallback, pure HID on USB).
//
// Protocol: one command per line, '\n' terminated (UDP: one or more lines per
// datagram). Axis values are signed, -32767..32767, 0 = center.
//   A <x> <y>        set X and Y
//   B <mask>         buttons 1..19 as a bit mask (decimal or 0x hex)
//   C                center axes, release buttons
//   T <ms>           input timeout (0 = never). Default 500 ms.
//   G <0|1>          diagnostic: built-in circle (like demo) in any mode
//   N                no-op (traffic tests)
//   M <ms>           output smoothing: -1 = auto (default; ~one host interval), 0 = off
//   S <hz>           also repeat the current report at this rate (0 = only on change, default)
//   I                print info
//   W<TAB>ssid<TAB>password[<TAB>port]   save Wi-Fi, switch to Wi-Fi mode, reboot
//   U                switch to USB serial mode, reboot
//   H                HID-only USB mode: no serial port. The host sends commands inside HID
//                    reports instead (Warthog: output report 1, 11 bytes; T.Flight: feature
//                    report 0xF2, 63 bytes). Payload is either a text command (zero padded)
//                    or a binary axis frame: 'a', int16 x LE, int16 y LE.
//   D                demo mode: HID only, built-in circle (6 s period, half range) for 20 s,
//                    then 5 s centered, repeating. Hold BOOTSEL 3 s to leave.
//   P <0|1>          USB identity: 0 = Warthog 044f:0402, 1 = T.Flight Hotas One 044f:b68d (saved, reboots)
//   R                reboot into the BOOTSEL (UF2) bootloader
// Only I, T, S, P, W, U, R and errors produce a reply.
//
// P, H, D, U and R save settings or reboot. Over HID reports and UDP they must be
// sent as "!P 0", "!U", ...: a stray report byte or a stray datagram cannot reboot
// the stick mid-flight. Over USB serial the '!' is optional.
//
// Without input for the timeout period the axes glide back to center (~300 ms).
// Holding BOOTSEL for 3 s while running resets to USB serial mode.

#include <math.h>
#include <stdarg.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#include "config_store.h"
#include "hardware/structs/ioqspi.h"
#include "hardware/structs/sio.h"
#include "hardware/sync.h"
#include "hardware/watchdog.h"
#include "pico/bootrom.h"
#include "pico/cyw43_arch.h"
#include "pico/stdlib.h"
#include "tusb.h"
#include "usb_descriptors.h"
#include "wifi_link.h"

#define FIRMWARE_VERSION "1.6.0"
#define DEFAULT_TIMEOUT_MS 500
#define AXIS_CENTER 32768
#define HAT_NULL 8
#define BOOTSEL_RESET_MS 3000

static joystick_config_t config;
static bool cdc_mode;
static bool generator_on; // G 1: built-in circle in any mode (diagnostics)

static struct {
    uint16_t x, y;
    uint32_t buttons;
} state = {AXIS_CENTER, AXIS_CENTER, 0};

static bool report_dirty = true;
static bool centered = true;
static bool gliding_home = false; // easing back to center after an input timeout

// Output smoothing: host targets (A / 'a') arrive at 30-120 Hz with jitter;
// the Pico moves the output linearly to each new target over about one host
// interval, updating every SMOOTH_STEP_MS (250 Hz, like a real stick).
#define SMOOTH_STEP_MS 4
static int32_t smooth_ms = -1; // -1 = auto (measured host interval), 0 = off, >0 fixed window
static struct {
    bool active;
    int32_t from_x, from_y, to_x, to_y;
    absolute_time_t t0;
    uint32_t dur_us;
} seg;
static absolute_time_t last_target_at;
static uint32_t interval_ema_us = 10000;
static uint32_t timeout_ms = DEFAULT_TIMEOUT_MS;
static absolute_time_t last_input;
static uint32_t packets = 0;
// 0 = send HID reports only on change; otherwise also repeat the current
// report at this rate (real sticks report continuously).
static uint32_t stream_hz = 0;
static absolute_time_t next_stream;

// Deferred actions so replies can be flushed before a reboot.
static enum { ACTION_NONE, ACTION_SAVE_REBOOT, ACTION_BOOTSEL } pending_action = ACTION_NONE;
static absolute_time_t action_at;

// ---------------------------------------------------------------------------
// Output helpers
// ---------------------------------------------------------------------------
static void reply(const char *text) {
    if (cdc_mode) {
        if (!tud_cdc_connected()) return;
        tud_cdc_write_str(text);
        tud_cdc_write_flush();
    } else {
        wifi_link_reply(text);
    }
}

static void replyf(const char *fmt, ...) __attribute__((format(printf, 1, 2)));
static void replyf(const char *fmt, ...) {
    char buf[200];
    va_list ap;
    va_start(ap, fmt);
    vsnprintf(buf, sizeof(buf), fmt, ap);
    va_end(ap);
    reply(buf);
}

static uint16_t to_axis(long v) {
    if (v < -32767) v = -32767;
    if (v > 32767) v = 32767;
    return (uint16_t)(v + AXIS_CENTER);
}

static void set_state(uint16_t x, uint16_t y, uint32_t buttons) {
    if (x != state.x || y != state.y || buttons != state.buttons) {
        state.x = x;
        state.y = y;
        state.buttons = buttons;
        report_dirty = true;
    }
}

static void center_all(void) {
    seg.active = false;
    set_state(AXIS_CENTER, AXIS_CENTER, 0);
    centered = true;
    gliding_home = false;
}

static void set_target(uint16_t x, uint16_t y) {
    absolute_time_t now = get_absolute_time();
    int64_t dt = absolute_time_diff_us(last_target_at, now);
    last_target_at = now;
    if (dt > 1000 && dt < 200000) interval_ema_us = (uint32_t)((interval_ema_us * 7 + (uint32_t)dt) / 8);

    if (smooth_ms == 0) {
        seg.active = false;
        set_state(x, y, state.buttons);
        return;
    }
    uint32_t dur = smooth_ms > 0 ? (uint32_t)smooth_ms * 1000 : interval_ema_us;
    if (dur < 4000) dur = 4000;
    if (dur > 60000) dur = 60000;
    seg.from_x = state.x;
    seg.from_y = state.y;
    seg.to_x = x;
    seg.to_y = y;
    seg.t0 = now;
    seg.dur_us = dur;
    seg.active = true;
}

static void smooth_step(void) {
    if (!seg.active) return;
    int64_t el = absolute_time_diff_us(seg.t0, get_absolute_time());
    if (el >= (int64_t)seg.dur_us) {
        set_state((uint16_t)seg.to_x, (uint16_t)seg.to_y, state.buttons);
        seg.active = false;
        return;
    }
    int32_t f = (int32_t)((el << 16) / seg.dur_us); // 0..65535
    int32_t x = seg.from_x + (int32_t)(((int64_t)(seg.to_x - seg.from_x) * f) >> 16);
    int32_t y = seg.from_y + (int32_t)(((int64_t)(seg.to_y - seg.from_y) * f) >> 16);
    set_state((uint16_t)x, (uint16_t)y, state.buttons);
}

// Called every GLIDE_STEP_MS while gliding: exponential ease to center
// (about 90% of the way in ~300 ms) so a dropped host does not snap the view.
#define GLIDE_STEP_MS 10
static uint16_t glide_axis(uint16_t v) {
    int32_t d = (int32_t)v - AXIS_CENTER;
    d = d * 7 / 8;
    if (d > -64 && d < 64) d = 0;
    return (uint16_t)(AXIS_CENTER + d);
}

static void glide_step(void) {
    seg.active = false;
    uint16_t x = glide_axis(state.x), y = glide_axis(state.y);
    if (x == AXIS_CENTER && y == AXIS_CENTER) {
        center_all();
    } else {
        set_state(x, y, 0);
    }
}

static usb_identity_t identity;

static uint16_t report_len(void) { return identity == IDENTITY_TFLIGHT ? TFLIGHT_REPORT_LEN : WARTHOG_REPORT_LEN; }

static void build_report(uint8_t *r) {
    if (identity == IDENTITY_TFLIGHT) {
        memset(r, 0, TFLIGHT_REPORT_LEN);
        uint16_t x = (uint16_t)(((uint32_t)state.x * 1023u + 32767u) / 65535u);
        uint16_t y = (uint16_t)(((uint32_t)state.y * 1023u + 32767u) / 65535u);
        r[0] = x & 0xFF;
        r[1] = x >> 8;
        r[2] = y & 0xFF;
        r[3] = y >> 8;
        r[4] = 0x00; // Z (throttle): idle
        for (int i = 5; i < 10; i++) r[i] = 0x80; // Rz, Rx, Ry, Slider, Dial: centered
        uint32_t b = state.buttons & 0x7FFF;
        r[10] = (uint8_t)(HAT_NULL | ((b & 0x0F) << 4));
        r[11] = (uint8_t)(b >> 4);
        r[12] = (uint8_t)((b >> 12) & 0x07);
        return;
    }
    uint32_t packed = (state.buttons & 0x7FFFF) | ((uint32_t)HAT_NULL << 20);
    r[0] = packed & 0xFF;
    r[1] = (packed >> 8) & 0xFF;
    r[2] = (packed >> 16) & 0xFF;
    r[3] = state.x & 0xFF;
    r[4] = state.x >> 8;
    r[5] = state.y & 0xFF;
    r[6] = state.y >> 8;
    r[7] = AXIS_CENTER & 0xFF; // vendor fields: centered like the proxy
    r[8] = AXIS_CENTER >> 8;
    r[9] = AXIS_CENTER & 0xFF;
    r[10] = AXIS_CENTER >> 8;
}

static void send_report_if_needed(void) {
    if (stream_hz && time_reached(next_stream)) {
        next_stream = make_timeout_time_us(1000000 / stream_hz);
        report_dirty = true;
    }
    if (!report_dirty || !tud_mounted()) return;
    if (tud_suspended()) {
        tud_remote_wakeup();
        return;
    }
    if (!tud_hid_ready()) return;

    uint8_t r[TFLIGHT_REPORT_LEN];
    build_report(r);
    if (tud_hid_report(JOY_REPORT_ID, r, report_len())) report_dirty = false;
}

static void print_info(void) {
    if (cdc_mode) {
        replyf("HLJOY v%s mode=usb id=%s smooth=%ld(%luus) timeout=%lu stream=%lu x=%d y=%d buttons=0x%05lx packets=%lu wifi_ssid=%s\n",
               FIRMWARE_VERSION, usb_identity_name(identity), (long)smooth_ms, (unsigned long)interval_ema_us,
               (unsigned long)timeout_ms, (unsigned long)stream_hz,
               (int)state.x - AXIS_CENTER,
               (int)state.y - AXIS_CENTER, (unsigned long)state.buttons, (unsigned long)packets,
               config.ssid[0] ? config.ssid : "-");
    } else {
        replyf("HLJOY v%s mode=wifi id=%s ip=%s port=%lu timeout=%lu x=%d y=%d buttons=0x%05lx packets=%lu\n",
               FIRMWARE_VERSION, usb_identity_name(identity), wifi_link_ip(), (unsigned long)config.udp_port, (unsigned long)timeout_ms,
               (int)state.x - AXIS_CENTER, (int)state.y - AXIS_CENTER, (unsigned long)state.buttons,
               (unsigned long)packets);
    }
}

// ---------------------------------------------------------------------------
// Command parser
// ---------------------------------------------------------------------------
// Where the line being handled came from.
typedef enum { SRC_SERIAL, SRC_HID, SRC_UDP } cmd_source_t;
static cmd_source_t cmd_source = SRC_SERIAL;

// Commands that save settings or reboot: only with a leading '!' outside USB serial.
static bool is_persistent(char cmd) {
    return cmd == 'P' || cmd == 'H' || cmd == 'D' || cmd == 'U' || cmd == 'R' || cmd == 'W';
}

static void handle_line(char *line) {
    size_t n = strlen(line);
    while (n && (line[n - 1] == '\r' || line[n - 1] == ' ')) line[--n] = 0;
    if (!n) return;

    bool confirmed = line[0] == '!';
    if (confirmed) {
        line++;
        if (!--n) return;
    }
    if (is_persistent(line[0]) && !confirmed && cmd_source != SRC_SERIAL) {
        replyf("ERR %c needs '!' here (send !%c)\n", line[0], line[0]);
        return;
    }

    char cmd = line[0];
    char *args = line + 1;
    char *end;

    switch (cmd) {
    case 'A': {
        long x = strtol(args, &end, 10);
        if (end == args) goto bad;
        char *p = end;
        long y = strtol(p, &end, 10);
        if (end == p) goto bad;
        set_target(to_axis(x), to_axis(y));
        break;
    }
    case 'B': {
        long b = strtol(args, &end, 0);
        if (end == args) goto bad;
        set_state(state.x, state.y, (uint32_t)b & 0x7FFFF);
        break;
    }
    case 'C':
        center_all();
        break;
    case 'T': {
        long t = strtol(args, &end, 10);
        if (end == args || t < 0 || t > 60000) goto bad;
        timeout_ms = (uint32_t)t;
        replyf("OK timeout=%lu\n", (unsigned long)timeout_ms);
        return;
    }
    case 'G': {
        // G <0|1>: built-in circle (same as demo) in the current mode. Diagnostic.
        long v = strtol(args, &end, 10);
        if (end == args) goto bad;
        generator_on = v != 0;
        if (!generator_on) center_all();
        replyf("OK gen=%d\n", generator_on);
        return;
    }
    case 'N':
        return; // no-op, for traffic tests
    case 'M': {
        // M <ms>: output smoothing window. -1 = auto (default), 0 = off.
        long v = strtol(args, &end, 10);
        if (end == args || v < -1 || v > 60) goto bad;
        smooth_ms = (int32_t)v;
        replyf("OK smooth=%ld\n", (long)smooth_ms);
        return;
    }
    case 'S': {
        long hz = strtol(args, &end, 10);
        if (end == args || hz < 0 || hz > 1000) goto bad;
        stream_hz = (uint32_t)hz;
        next_stream = get_absolute_time();
        replyf("OK stream=%lu\n", (unsigned long)stream_hz);
        return;
    }
    case 'P': {
        // P <0|1>: 0 = Warthog 044f:0402, 1 = T.Flight Hotas One 044f:b68d. Saved, reboots.
        long id = strtol(args, &end, 10);
        if (end == args || id < 0 || id >= IDENTITY_COUNT) goto bad;
        config.identity = (uint8_t)id;
        replyf("OK identity=%s, rebooting\n", usb_identity_name((usb_identity_t)id));
        pending_action = ACTION_SAVE_REBOOT;
        action_at = make_timeout_time_ms(300);
        return;
    }
    case 'I':
        print_info();
        return;
    case 'W': {
        if (!cdc_mode) {
            reply("ERR W only over USB serial\n");
            return;
        }
        // W\tssid\tpassword[\tport]
        if (*args != '\t') goto bad;
        char *ssid = args + 1;
        char *pass = strchr(ssid, '\t');
        if (!pass) goto bad;
        *pass++ = 0;
        char *port_s = strchr(pass, '\t');
        if (port_s) *port_s++ = 0;
        if (!ssid[0] || strlen(ssid) > 32 || strlen(pass) > 64) goto bad;
        strcpy(config.ssid, ssid);
        strcpy(config.password, pass);
        if (port_s) {
            long port = strtol(port_s, &end, 10);
            if (end == port_s || port < 1 || port > 65535) goto bad;
            config.udp_port = (uint32_t)port;
        }
        config.mode = LINK_MODE_WIFI_UDP;
        replyf("OK wifi ssid=%s port=%lu, rebooting into Wi-Fi mode (USB serial goes away)\n", config.ssid,
               (unsigned long)config.udp_port);
        pending_action = ACTION_SAVE_REBOOT;
        action_at = make_timeout_time_ms(300);
        return;
    }
    case 'H':
        config.mode = LINK_MODE_USB_HID;
        reply("OK rebooting into HID-only mode (no serial; use axis_sweep.py --hid)\n");
        pending_action = ACTION_SAVE_REBOOT;
        action_at = make_timeout_time_ms(300);
        return;
    case 'D':
        // Demo: HID only (no serial port), Pico draws the circle itself. Exit: hold BOOTSEL 3 s.
        config.mode = LINK_MODE_DEMO;
        reply("OK rebooting into demo mode (no serial). Hold BOOTSEL 3 s to return to USB mode\n");
        pending_action = ACTION_SAVE_REBOOT;
        action_at = make_timeout_time_ms(300);
        return;
    case 'U':
        config.mode = LINK_MODE_USB_SERIAL;
        reply("OK rebooting into USB serial mode\n");
        pending_action = ACTION_SAVE_REBOOT;
        action_at = make_timeout_time_ms(300);
        return;
    case 'R':
        reply("OK rebooting into BOOTSEL\n");
        pending_action = ACTION_BOOTSEL;
        action_at = make_timeout_time_ms(300);
        return;
    default:
        goto bad;
    }

    // A / B / C count as live input.
    gliding_home = false;
    packets++;
    last_input = get_absolute_time();
    if (cmd != 'C') centered = false;
    return;

bad:
    replyf("ERR %.40s\n", line);
}

// One line buffer per source, so a partial serial line never mixes with a HID or UDP command.
typedef struct {
    char line[160];
    size_t used;
    bool overflow;
} line_buf_t;

static line_buf_t serial_buf, hid_buf, udp_buf;

static void feed_bytes(line_buf_t *b, cmd_source_t source, const char *data, size_t len) {
    for (size_t i = 0; i < len; i++) {
        char c = data[i];
        if (c == '\n') {
            b->line[b->used] = 0;
            if (!b->overflow) {
                cmd_source = source;
                handle_line(b->line);
                cmd_source = SRC_SERIAL;
            }
            b->used = 0;
            b->overflow = false;
        } else if (b->used < sizeof(b->line) - 1) {
            b->line[b->used++] = c;
        } else {
            b->overflow = true;
        }
    }
}

static void udp_handler(const char *data, size_t len) {
    feed_bytes(&udp_buf, SRC_UDP, data, len);
    // A datagram without a trailing newline is still one complete command.
    if (len && data[len - 1] != '\n') feed_bytes(&udp_buf, SRC_UDP, "\n", 1);
}

// ---------------------------------------------------------------------------
// BOOTSEL button (read via the QSPI CS line, see pico-examples/picoboard/button)
// ---------------------------------------------------------------------------
static bool __no_inline_not_in_flash_func(bootsel_pressed)(void) {
    const uint CS_PIN_INDEX = 1;
    uint32_t flags = save_and_disable_interrupts();
    hw_write_masked(&ioqspi_hw->io[CS_PIN_INDEX].ctrl, GPIO_OVERRIDE_LOW << IO_QSPI_GPIO_QSPI_SS_CTRL_OEOVER_LSB,
                    IO_QSPI_GPIO_QSPI_SS_CTRL_OEOVER_BITS);
    for (volatile int i = 0; i < 1000; ++i)
        ;
    bool pressed = !(sio_hw->gpio_hi_in & (1u << CS_PIN_INDEX));
    hw_write_masked(&ioqspi_hw->io[CS_PIN_INDEX].ctrl, GPIO_OVERRIDE_NORMAL << IO_QSPI_GPIO_QSPI_SS_CTRL_OEOVER_LSB,
                    IO_QSPI_GPIO_QSPI_SS_CTRL_OEOVER_BITS);
    restore_interrupts(flags);
    return pressed;
}

// ---------------------------------------------------------------------------
// LED: fast blink = Wi-Fi connecting, slow blink = ready / idle, solid = data
// ---------------------------------------------------------------------------
static void update_led(void) {
    static int last = -1;
    uint32_t now = to_ms_since_boot(get_absolute_time());
    int want;
    if (config.mode == LINK_MODE_WIFI_UDP && !wifi_link_is_up()) {
        want = (now / 100) % 2;
    } else if (!centered) {
        want = 1;
    } else {
        want = (now / 500) % 2;
    }
    if (want != last) {
        cyw43_arch_gpio_put(CYW43_WL_GPIO_LED_PIN, want);
        last = want;
    }
}

// ---------------------------------------------------------------------------

int main(void) {
    config_load(&config);
    cdc_mode = config.mode == LINK_MODE_USB_SERIAL;

    // The CYW43 chip drives the LED, so it is needed in both modes. Init it
    // before USB: it blocks while loading its firmware and USB enumeration
    // needs tud_task() to run promptly.
    bool radio_ok = cyw43_arch_init() == 0;

    identity = config.identity < IDENTITY_COUNT ? (usb_identity_t)config.identity : IDENTITY_WARTHOG;
    usb_descriptors_set_identity(identity);
    usb_descriptors_set_cdc_enabled(cdc_mode);
    tusb_init();

    if (radio_ok && config.mode == LINK_MODE_WIFI_UDP) {
        wifi_link_start(config.ssid, config.password, (uint16_t)config.udp_port, udp_handler);
    }

    last_input = get_absolute_time();
    absolute_time_t next_button_check = get_absolute_time();
    uint32_t bootsel_held_ms = 0;
    absolute_time_t next_glide = get_absolute_time();
    absolute_time_t next_demo = get_absolute_time();
    absolute_time_t next_smooth = get_absolute_time();

    while (true) {
        tud_task();
        if (radio_ok) {
            cyw43_arch_poll();
            if (config.mode == LINK_MODE_WIFI_UDP) wifi_link_task();
        }

        if ((config.mode == LINK_MODE_DEMO || generator_on) && time_reached(next_demo)) {
            next_demo = make_timeout_time_ms(4);
            uint32_t t = to_ms_since_boot(get_absolute_time()) % 25000;
            if (t < 20000) {
                float a = 2.0f * 3.14159265f * (float)t / 6000.0f;
                set_state(to_axis((long)(16000.0f * cosf(a))), to_axis((long)(16000.0f * sinf(a))), 0);
                centered = false;
            } else {
                set_state(AXIS_CENTER, AXIS_CENTER, 0);
                centered = true;
            }
            last_input = get_absolute_time();
        }

        if (cdc_mode && tud_cdc_available()) {
            char buf[64];
            uint32_t n = tud_cdc_read(buf, sizeof(buf));
            feed_bytes(&serial_buf, SRC_SERIAL, buf, n);
        }

        if (!centered && !gliding_home && timeout_ms &&
            absolute_time_diff_us(last_input, get_absolute_time()) > (int64_t)timeout_ms * 1000) {
            gliding_home = true;
            next_glide = get_absolute_time();
        }
        if (seg.active && time_reached(next_smooth)) {
            next_smooth = make_timeout_time_ms(SMOOTH_STEP_MS);
            smooth_step();
        }
        if (gliding_home && time_reached(next_glide)) {
            next_glide = make_timeout_time_ms(GLIDE_STEP_MS);
            glide_step();
        }

        send_report_if_needed();
        if (radio_ok) update_led();

        if (time_reached(next_button_check)) {
            next_button_check = make_timeout_time_ms(50);
            bootsel_held_ms = bootsel_pressed() ? bootsel_held_ms + 50 : 0;
            if (bootsel_held_ms >= BOOTSEL_RESET_MS && config.mode != LINK_MODE_USB_SERIAL) {
                config.mode = LINK_MODE_USB_SERIAL;
                pending_action = ACTION_SAVE_REBOOT;
                action_at = get_absolute_time();
            }
        }

        if (pending_action != ACTION_NONE && time_reached(action_at)) {
            if (pending_action == ACTION_BOOTSEL) {
                reset_usb_boot(0, 0);
            } else {
                config_save(&config);
                watchdog_reboot(0, 0, 10);
                while (true) tight_loop_contents();
            }
        }
    }
}

// ---------------------------------------------------------------------------
// TinyUSB HID callbacks (no feature/output handling needed)
// ---------------------------------------------------------------------------
uint16_t tud_hid_get_report_cb(uint8_t instance, uint8_t report_id, hid_report_type_t report_type, uint8_t *buffer,
                               uint16_t reqlen) {
    (void)instance;
    // Some hosts poll the current state with GET_REPORT instead of (or besides)
    // reading the interrupt endpoint; answer like the real stick would.
    if (report_type == HID_REPORT_TYPE_INPUT && report_id == JOY_REPORT_ID && reqlen >= report_len()) {
        build_report(buffer);
        return report_len();
    }
    if (identity == IDENTITY_WARTHOG && report_type == HID_REPORT_TYPE_INPUT && report_id == 2 && reqlen >= 11) {
        memset(buffer, 0, 11);
        return 11;
    }
    if (identity == IDENTITY_TFLIGHT && report_type == HID_REPORT_TYPE_FEATURE && report_id == TFLIGHT_FEATURE_ID &&
        reqlen >= TFLIGHT_FEATURE_LEN) {
        memset(buffer, 0, TFLIGHT_FEATURE_LEN);
        return TFLIGHT_FEATURE_LEN;
    }
    return 0;
}

void tud_hid_set_report_cb(uint8_t instance, uint8_t report_id, hid_report_type_t report_type, uint8_t const *buffer,
                           uint16_t bufsize) {
    (void)instance;
    (void)report_type;
    // Interrupt OUT transfers arrive with report_id 0 and the ID as the first byte.
    if (report_id == 0 && bufsize > 0) {
        report_id = buffer[0];
        buffer++;
        bufsize--;
    }
    bool ours = (identity == IDENTITY_WARTHOG && report_id == JOY_REPORT_ID) ||
                (identity == IDENTITY_TFLIGHT && report_id == TFLIGHT_FEATURE_ID);
    if (!ours || bufsize == 0) return;

    if (buffer[0] == 'a' && bufsize >= 5) {
        int16_t x = (int16_t)(buffer[1] | (buffer[2] << 8));
        int16_t y = (int16_t)(buffer[3] | (buffer[4] << 8));
        set_target(to_axis(x), to_axis(y));
        gliding_home = false;
        packets++;
        last_input = get_absolute_time();
        centered = false;
        return;
    }
    // Text command, zero padded.
    size_t n = 0;
    while (n < bufsize && buffer[n]) n++;
    feed_bytes(&hid_buf, SRC_HID, (const char *)buffer, n);
    feed_bytes(&hid_buf, SRC_HID, "\n", 1);
}

void tud_mount_cb(void) { report_dirty = true; }
