#pragma once

#include <stdbool.h>
#include <stdint.h>

// Persistent settings in the last 4 KB flash sector. A .uf2 flash does not
// touch this sector, so settings survive firmware updates.

typedef enum {
    LINK_MODE_USB_SERIAL = 0, // HID joystick + CDC serial (default)
    LINK_MODE_WIFI_UDP = 1,   // HID joystick only, data over Wi-Fi UDP
    LINK_MODE_DEMO = 2,       // HID joystick only, built-in circle pattern (test without CDC)
    LINK_MODE_USB_HID = 3,    // HID joystick only; host writes commands as HID output/feature reports
} link_mode_t;

typedef struct {
    uint32_t magic;
    uint32_t version;
    uint32_t mode;      // link_mode_t
    uint32_t udp_port;
    char ssid[33];
    char password[65];
    uint8_t identity; // usb_identity_t; 0 in configs written before it existed
    uint8_t reserved;
    uint32_t checksum;
} joystick_config_t;

#define DEFAULT_UDP_PORT 4950u

void config_load(joystick_config_t *cfg);
// Writes flash with interrupts disabled. Only call from the main loop.
void config_save(const joystick_config_t *cfg);
