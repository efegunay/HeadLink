// USB identity of the original Thrustmaster HOTAS Warthog Joystick (044f:0402).
// GeForce NOW forwards it because its VID:PID is on the client's allowlist.
// Precedent and descriptor source: github.com/dustinbowers/geforce-now-hotas-proxy

#include <stdio.h>
#include <string.h>

#include "pico/unique_id.h"
#include "tusb.h"
#include "usb_descriptors.h"

#define THRUSTMASTER_VID 0x044F
#define WARTHOG_PID 0x0402
#define TFLIGHT_ONE_PID 0xB68D

static bool cdc_enabled = true;
static usb_identity_t identity = IDENTITY_WARTHOG;

void usb_descriptors_set_cdc_enabled(bool enabled) { cdc_enabled = enabled; }
void usb_descriptors_set_identity(usb_identity_t id) { identity = id < IDENTITY_COUNT ? id : IDENTITY_WARTHOG; }

const char *usb_identity_name(usb_identity_t id) {
    return id == IDENTITY_TFLIGHT ? "tflight" : "warthog";
}

// ---------------------------------------------------------------------------
// HID report descriptor: the genuine 101-byte Warthog joystick descriptor with
// X logical/physical maximum rewritten to the 4-byte form (27 FF FF 00 00 /
// 47 FF FF 00 00 = +65535). The genuine 2-byte 26 FF FF reads as -1 and
// generic parsers collapse the axes to on/off. 105 bytes total.
//
// Input report 1 (11 bytes after the ID):
//   bits 0..18  buttons 1..19
//   bit  19     constant
//   bits 20..23 hat (0..7, 8+ = null)
//   bytes 3..4  X (0..65535, LE)
//   bytes 5..6  Y (0..65535, LE)
//   bytes 7..8  vendor 0xFF00:01
//   bytes 9..10 vendor 0xFF00:02
// ---------------------------------------------------------------------------
static const uint8_t hid_report_descriptor[] = {
    0x05, 0x01, 0x09, 0x04, 0xA1, 0x01, 0x85, 0x01, 0x05, 0x09, 0x19, 0x01, 0x29, 0x13, 0x15, 0x00,
    0x25, 0x01, 0x35, 0x00, 0x45, 0x01, 0x65, 0x00, 0x55, 0x00, 0x75, 0x01, 0x95, 0x13, 0x81, 0x02,
    0x95, 0x01, 0x81, 0x03, 0x05, 0x01, 0x09, 0x39, 0x25, 0x07, 0x46, 0x3B, 0x01, 0x65, 0x14, 0x75,
    0x04, 0x81, 0x42, 0x09, 0x30, 0x27, 0xFF, 0xFF, 0x00, 0x00, 0x47, 0xFF, 0xFF, 0x00, 0x00, 0x65,
    0x00, 0x75, 0x10, 0x81, 0x02, 0x09, 0x31, 0x81, 0x02, 0x05, 0xFF, 0x09, 0x01, 0x81, 0x02, 0x09,
    0x02, 0x81, 0x02, 0x85, 0x02, 0x09, 0x03, 0x25, 0xFF, 0x45, 0xFF, 0x75, 0x08, 0x95, 0x0B, 0x81,
    0x02, 0x85, 0x01, 0x09, 0xBB, 0x91, 0x02, 0xC1, 0x00,
};
_Static_assert(sizeof(hid_report_descriptor) == 105, "Warthog descriptor must be 105 bytes");

// ---------------------------------------------------------------------------
// T.Flight Hotas One (044f:b68d) report descriptor, copied from a real unit
// (ioreg on macOS). 116 bytes.
//
// Input report 1 (63 bytes after the ID):
//   bytes 0..1   X  (0..1023, LE)
//   bytes 2..3   Y  (0..1023, LE)
//   bytes 4..9   Z, Rz, Rx, Ry, Slider, Dial (8-bit)
//   byte  10     bits 0..3 hat (8 = null), bits 4..7 buttons 1..4
//   byte  11     buttons 5..12
//   byte  12     bits 0..2 buttons 13..15
//   bytes 13..62 vendor
// Feature report 0xF2: 63 bytes.
// ---------------------------------------------------------------------------
static const uint8_t tflight_report_descriptor[] = {
    0x05, 0x01, 0x09, 0x04, 0xA1, 0x01, 0x85, 0x01, 0x09, 0x30, 0x09, 0x31, 0x15, 0x00, 0x26, 0xFF,
    0x03, 0x75, 0x10, 0x95, 0x02, 0x81, 0x02, 0x09, 0x32, 0x09, 0x35, 0x09, 0x33, 0x09, 0x34, 0x09,
    0x36, 0x09, 0x37, 0x15, 0x00, 0x26, 0xFF, 0x00, 0x75, 0x08, 0x95, 0x06, 0x81, 0x02, 0x09, 0x39,
    0x15, 0x00, 0x25, 0x07, 0x35, 0x00, 0x46, 0x3B, 0x01, 0x65, 0x14, 0x75, 0x04, 0x95, 0x01, 0x81,
    0x42, 0x65, 0x00, 0x05, 0x09, 0x19, 0x01, 0x29, 0x0F, 0x15, 0x00, 0x25, 0x01, 0x75, 0x01, 0x95,
    0x0F, 0x81, 0x02, 0x75, 0x05, 0x95, 0x01, 0x81, 0x01, 0x06, 0x00, 0xFF, 0x09, 0x21, 0x75, 0x08,
    0x95, 0x32, 0x81, 0x02, 0x06, 0xF0, 0xFF, 0x09, 0x40, 0x85, 0xF2, 0x09, 0x47, 0x75, 0x08, 0x95,
    0x3F, 0xB1, 0x02, 0xC0,
};
_Static_assert(sizeof(tflight_report_descriptor) == 116, "T.Flight descriptor must be 116 bytes");

uint8_t const *tud_hid_descriptor_report_cb(uint8_t instance) {
    (void)instance;
    return identity == IDENTITY_TFLIGHT ? tflight_report_descriptor : hid_report_descriptor;
}

// ---------------------------------------------------------------------------
// Device descriptors
// ---------------------------------------------------------------------------
enum { STRID_LANGID = 0, STRID_MANUFACTURER, STRID_PRODUCT, STRID_SERIAL, STRID_CDC };

// HID only: matches the genuine stick (class defined per interface).
static tusb_desc_device_t desc_device_hid_only = {
    .bLength = sizeof(tusb_desc_device_t),
    .bDescriptorType = TUSB_DESC_DEVICE,
    .bcdUSB = 0x0200,
    .bDeviceClass = 0x00,
    .bDeviceSubClass = 0x00,
    .bDeviceProtocol = 0x00,
    .bMaxPacketSize0 = CFG_TUD_ENDPOINT0_SIZE,
    .idVendor = THRUSTMASTER_VID,
    .idProduct = WARTHOG_PID,
    .bcdDevice = 0x0100,
    .iManufacturer = STRID_MANUFACTURER,
    .iProduct = STRID_PRODUCT,
    .iSerialNumber = STRID_SERIAL,
    .bNumConfigurations = 1,
};

// Composite with CDC: needs the IAD device class so hosts bind the CDC pair.
static tusb_desc_device_t desc_device_composite = {
    .bLength = sizeof(tusb_desc_device_t),
    .bDescriptorType = TUSB_DESC_DEVICE,
    .bcdUSB = 0x0200,
    .bDeviceClass = TUSB_CLASS_MISC,
    .bDeviceSubClass = MISC_SUBCLASS_COMMON,
    .bDeviceProtocol = MISC_PROTOCOL_IAD,
    .bMaxPacketSize0 = CFG_TUD_ENDPOINT0_SIZE,
    .idVendor = THRUSTMASTER_VID,
    .idProduct = WARTHOG_PID,
    .bcdDevice = 0x0100,
    .iManufacturer = STRID_MANUFACTURER,
    .iProduct = STRID_PRODUCT,
    .iSerialNumber = STRID_SERIAL,
    .bNumConfigurations = 1,
};

uint8_t const *tud_descriptor_device_cb(void) {
    tusb_desc_device_t *d = cdc_enabled ? &desc_device_composite : &desc_device_hid_only;
    d->idProduct = identity == IDENTITY_TFLIGHT ? TFLIGHT_ONE_PID : WARTHOG_PID;
    return (uint8_t const *)d;
}

// ---------------------------------------------------------------------------
// Configuration descriptors
// ---------------------------------------------------------------------------
#define EPNUM_HID_OUT 0x01
#define EPNUM_HID_IN 0x81
#define EPNUM_CDC_NOTIF 0x82
#define EPNUM_CDC_OUT 0x03
#define EPNUM_CDC_IN 0x83

#define CONFIG_LEN_HID (TUD_CONFIG_DESC_LEN + TUD_HID_INOUT_DESC_LEN)
#define CONFIG_LEN_COMPOSITE (CONFIG_LEN_HID + TUD_CDC_DESC_LEN)

// bMaxPower 250 mA, bus powered (same as the proven gadget).
#define HID_ITF(desc, interval)                                                                                    \
    TUD_HID_INOUT_DESCRIPTOR(ITF_NUM_HID, 0, HID_ITF_PROTOCOL_NONE, sizeof(desc), EPNUM_HID_OUT, EPNUM_HID_IN,   \
                             CFG_TUD_HID_EP_BUFSIZE, interval)
#define CDC_ITF TUD_CDC_DESCRIPTOR(ITF_NUM_CDC, STRID_CDC, EPNUM_CDC_NOTIF, 8, EPNUM_CDC_OUT, EPNUM_CDC_IN, 64)

static const uint8_t cfg_warthog_hid[] = {
    TUD_CONFIG_DESCRIPTOR(1, 1, 0, CONFIG_LEN_HID, 0x00, 250),
    HID_ITF(hid_report_descriptor, 1),
};
static const uint8_t cfg_warthog_cdc[] = {
    TUD_CONFIG_DESCRIPTOR(1, 3, 0, CONFIG_LEN_COMPOSITE, 0x00, 250),
    HID_ITF(hid_report_descriptor, 1),
    CDC_ITF,
};
// The real T.Flight Hotas One polls every 4 ms (ioreg ReportInterval 4000).
static const uint8_t cfg_tflight_hid[] = {
    TUD_CONFIG_DESCRIPTOR(1, 1, 0, CONFIG_LEN_HID, 0x00, 250),
    HID_ITF(tflight_report_descriptor, 4),
};
static const uint8_t cfg_tflight_cdc[] = {
    TUD_CONFIG_DESCRIPTOR(1, 3, 0, CONFIG_LEN_COMPOSITE, 0x00, 250),
    HID_ITF(tflight_report_descriptor, 4),
    CDC_ITF,
};

uint8_t const *tud_descriptor_configuration_cb(uint8_t index) {
    (void)index;
    if (identity == IDENTITY_TFLIGHT) return cdc_enabled ? cfg_tflight_cdc : cfg_tflight_hid;
    return cdc_enabled ? cfg_warthog_cdc : cfg_warthog_hid;
}

// ---------------------------------------------------------------------------
// String descriptors
// ---------------------------------------------------------------------------
static uint16_t desc_str[40];

uint16_t const *tud_descriptor_string_cb(uint8_t index, uint16_t langid) {
    (void)langid;
    char serial[2 * PICO_UNIQUE_BOARD_ID_SIZE_BYTES + 1];
    const char *str;
    size_t len;

    switch (index) {
    case STRID_LANGID:
        desc_str[1] = 0x0409;
        len = 1;
        goto done;
    case STRID_MANUFACTURER: str = "Thrustmaster"; break;
    case STRID_PRODUCT: str = identity == IDENTITY_TFLIGHT ? "T.Flight Hotas One" : "Joystick - HOTAS Warthog"; break;
    case STRID_SERIAL:
        pico_get_unique_board_id_string(serial, sizeof(serial));
        str = serial;
        break;
    case STRID_CDC: str = "HeadLink Joystick Serial"; break;
    default: return NULL;
    }

    len = strlen(str);
    if (len > 39) len = 39;
    for (size_t i = 0; i < len; i++) desc_str[1 + i] = (uint8_t)str[i];

done:
    desc_str[0] = (uint16_t)((TUSB_DESC_STRING << 8) | (2 * len + 2));
    return desc_str;
}
