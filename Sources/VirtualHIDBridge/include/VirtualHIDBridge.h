#pragma once

// Minimal C API over Karabiner-DriverKit-VirtualHIDDevice's C++ client,
// so Swift can drive the virtual HID pointing device.
// Requires root (the vhidd server socket lives in a root-only directory).

#include <stdbool.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

/// Connects to the Karabiner VirtualHIDDevice daemon and initializes the pointing device.
/// Non-blocking; poll `vhid_pointing_ready()` until it returns true.
void vhid_start(void);

/// True once the virtual pointing device is ready to receive reports.
bool vhid_pointing_ready(void);

/// Last status message (connected, connect_failed, ...) for logging. Never NULL.
const char *vhid_status(void);

/// Relative pointer motion in HID counts. Large values are split into several reports.
void vhid_move(int32_t dx, int32_t dy);

/// Vertical scroll wheel steps (positive = wheel up / away from the user).
void vhid_scroll(int32_t steps);

/// Also initializes the virtual keyboard (now, or once connected). Poll `vhid_keyboard_ready()`.
void vhid_keyboard_enable(void);

/// True once the virtual keyboard is ready to receive reports.
bool vhid_keyboard_ready(void);

/// Keyboard page (0x07) usages reported as held; count 0 releases all keys.
void vhid_set_keys(const uint16_t *usages, int32_t count);

/// Buttons reported as held (bit 0 = left, bit 1 = right, bit 2 = middle). Sent at once
/// and included in every following motion report. Pass 0 to release.
void vhid_set_buttons(uint32_t mask);

/// Disconnects. Does not terminate the device (Karabiner-Elements may share it).
void vhid_stop(void);

#ifdef __cplusplus
}
#endif
