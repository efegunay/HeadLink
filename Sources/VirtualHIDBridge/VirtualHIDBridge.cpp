#include "VirtualHIDBridge.h"

#include <algorithm>
#include <atomic>
#include <memory>
#include <mutex>
#include <string>
#include <pqrs/karabiner/driverkit/virtual_hid_device_driver.hpp>
#include <pqrs/karabiner/driverkit/virtual_hid_device_service.hpp>

// Written against Karabiner-DriverKit-VirtualHIDDevice v8.5.0 (client protocol 7).

namespace {

using client_t = pqrs::karabiner::driverkit::virtual_hid_device_service::client;
using pointing_input = pqrs::karabiner::driverkit::virtual_hid_device_driver::hid_report::pointing_input;
using keyboard_input = pqrs::karabiner::driverkit::virtual_hid_device_driver::hid_report::keyboard_input;
using keyboard_parameters_t = pqrs::karabiner::driverkit::virtual_hid_device_service::virtual_hid_keyboard_parameters;

// Same Apple vendor/product IDs as Karabiner-Elements' own virtual keyboard: macOS knows
// the keyboard type, so the Keyboard Setup Assistant does not appear (the driver's default
// 0x16c0/0x27db triggers it).
keyboard_parameters_t keyboard_parameters() {
  return keyboard_parameters_t(pqrs::hid::vendor_id::value_t(0x05ac),
                               pqrs::hid::product_id::value_t(0x024f),
                               pqrs::hid::country_code::value_t(0));
}

std::mutex mutex;
std::unique_ptr<client_t> client;
std::atomic<bool> pointing_ready(false);
std::atomic<bool> keyboard_wanted(false);
std::atomic<bool> keyboard_ready(false);
uint32_t held_buttons = 0; // guarded by mutex

pointing_input make_report(int8_t x, int8_t y, int8_t wheel = 0) {
  pointing_input report;
  for (uint8_t b = 0; b < 32; ++b) {
    if (held_buttons & (1u << b)) {
      report.buttons.insert(b + 1); // Karabiner buttons are 1-based
    }
  }
  report.x = static_cast<uint8_t>(x);
  report.y = static_cast<uint8_t>(y);
  report.vertical_wheel = static_cast<uint8_t>(wheel);
  return report;
}
std::string status = "not started";
std::mutex status_mutex;

void set_status(const std::string &s) {
  std::lock_guard<std::mutex> lock(status_mutex);
  status = s;
}

} // namespace

extern "C" void vhid_start(void) {
  std::lock_guard<std::mutex> lock(mutex);
  if (client) {
    return;
  }

  pqrs::dispatcher::extra::initialize_shared_dispatcher();
  client = std::make_unique<client_t>();

  // Signals fire on the shared dispatcher thread.
  client->connected.connect([] {
    set_status("connected");
    std::lock_guard<std::mutex> lock(mutex);
    if (client) {
      client->async_virtual_hid_pointing_initialize();
      if (keyboard_wanted) {
        client->async_virtual_hid_keyboard_initialize(keyboard_parameters());
      }
    }
  });
  client->connect_failed.connect([](auto &&error_code) {
    set_status("connect_failed: " + error_code.message() + " (run with sudo? Karabiner-Elements installed?)");
  });
  client->closed.connect([] {
    pointing_ready = false;
    keyboard_ready = false;
    set_status("closed");
  });
  client->error_occurred.connect([](auto &&error_code) {
    set_status("error: " + error_code.message());
  });
  client->warning_reported.connect([](auto &&message) {
    set_status("warning: " + message);
  });
  client->driver_version_mismatched.connect([](auto &&mismatched) {
    if (mismatched) {
      set_status("driver version mismatched: update Vendor/karabiner headers to the installed version");
    }
  });
  client->virtual_hid_pointing_ready.connect([](auto &&ready) {
    if (ready && !pointing_ready) {
      set_status("pointing ready");
    }
    pointing_ready = ready;
  });

  client->virtual_hid_keyboard_ready.connect([](auto &&ready) {
    keyboard_ready = ready;
  });

  client->async_start();
}

extern "C" void vhid_keyboard_enable(void) {
  std::lock_guard<std::mutex> lock(mutex);
  keyboard_wanted = true;
  if (client) {
    // Harmless if not connected yet: the connected handler initializes it then.
    client->async_virtual_hid_keyboard_initialize(keyboard_parameters());
  }
}

extern "C" bool vhid_keyboard_ready(void) {
  return keyboard_ready;
}

extern "C" void vhid_set_keys(const uint16_t *usages, int32_t count) {
  std::lock_guard<std::mutex> lock(mutex);
  if (!client || !keyboard_ready) {
    return;
  }
  keyboard_input report;
  for (int32_t i = 0; i < count; ++i) {
    report.keys.insert(usages[i]);
  }
  client->async_post_report(report);
}

extern "C" bool vhid_pointing_ready(void) {
  return pointing_ready;
}

extern "C" const char *vhid_status(void) {
  // Copy into a thread-local buffer so the pointer stays valid for the caller.
  thread_local std::string copy;
  std::lock_guard<std::mutex> lock(status_mutex);
  copy = status;
  return copy.c_str();
}

extern "C" void vhid_move(int32_t dx, int32_t dy) {
  std::lock_guard<std::mutex> lock(mutex);
  if (!client || !pointing_ready) {
    return;
  }
  // HID report fields are int8: split into chunks of at most 127.
  while (dx != 0 || dy != 0) {
    int32_t sx = std::clamp(dx, -127, 127);
    int32_t sy = std::clamp(dy, -127, 127);
    client->async_post_report(make_report(static_cast<int8_t>(sx), static_cast<int8_t>(sy)));
    dx -= sx;
    dy -= sy;
  }
}

extern "C" void vhid_scroll(int32_t steps) {
  std::lock_guard<std::mutex> lock(mutex);
  if (!client || !pointing_ready) {
    return;
  }
  while (steps != 0) {
    int32_t s = std::clamp(steps, -127, 127);
    client->async_post_report(make_report(0, 0, static_cast<int8_t>(s)));
    steps -= s;
  }
}

extern "C" void vhid_set_buttons(uint32_t mask) {
  std::lock_guard<std::mutex> lock(mutex);
  held_buttons = mask;
  if (client && pointing_ready) {
    client->async_post_report(make_report(0, 0));
  }
}

extern "C" void vhid_stop(void) {
  {
    std::lock_guard<std::mutex> lock(mutex);
    if (!client) {
      return;
    }
    client = nullptr;
  }
  pointing_ready = false;
  keyboard_ready = false;
  // Must run before process exit, otherwise static destructors abort.
  pqrs::dispatcher::extra::terminate_shared_dispatcher();
}
