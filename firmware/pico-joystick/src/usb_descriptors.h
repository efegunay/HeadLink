#pragma once

#include <stdbool.h>

// Must be set before tusb_init(). true: HID + CDC composite. false: HID only.
void usb_descriptors_set_cdc_enabled(bool enabled);

#define ITF_NUM_HID 0
#define ITF_NUM_CDC 1
#define ITF_NUM_CDC_DATA 2

// Which allowlisted Thrustmaster device the Pico pretends to be.
typedef enum {
    IDENTITY_WARTHOG = 0,  // 044f:0402 HOTAS Warthog Joystick (16-bit X/Y)
    IDENTITY_TFLIGHT = 1,  // 044f:b68d T.Flight Hotas One (10-bit X/Y)
    IDENTITY_COUNT
} usb_identity_t;

// Must be set before tusb_init().
void usb_descriptors_set_identity(usb_identity_t identity);
const char *usb_identity_name(usb_identity_t identity);

#define JOY_REPORT_ID 1
#define WARTHOG_REPORT_LEN 11 // payload without the report ID byte
#define TFLIGHT_REPORT_LEN 63
#define TFLIGHT_FEATURE_ID 0xF2
#define TFLIGHT_FEATURE_LEN 63
