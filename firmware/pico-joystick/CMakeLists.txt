cmake_minimum_required(VERSION 3.13)

# Raspberry Pi Pico W / WH (RP2040 + CYW43439). The LED and Wi-Fi need pico_w.
set(PICO_BOARD pico_w CACHE STRING "Board type")

include(pico_sdk_import.cmake)

project(headlink_pico_joystick C CXX ASM)
set(CMAKE_C_STANDARD 11)
set(CMAKE_CXX_STANDARD 17)

pico_sdk_init()

add_executable(headlink_pico_joystick
    src/main.c
    src/usb_descriptors.c
    src/config_store.c
    src/wifi_link.c
)

target_include_directories(headlink_pico_joystick PRIVATE ${CMAKE_CURRENT_LIST_DIR}/src)

target_link_libraries(headlink_pico_joystick PRIVATE
    pico_stdlib
    pico_unique_id
    hardware_flash
    hardware_sync
    hardware_watchdog
    tinyusb_device
    pico_cyw43_arch_lwip_poll
)

# No pico_stdio_usb: we own the USB descriptors (Warthog identity + our CDC port).
pico_enable_stdio_usb(headlink_pico_joystick 0)
pico_enable_stdio_uart(headlink_pico_joystick 0)

pico_add_extra_outputs(headlink_pico_joystick)

set_source_files_properties(src/main.c src/usb_descriptors.c src/config_store.c src/wifi_link.c
    PROPERTIES COMPILE_OPTIONS "-Wall;-Wextra;-Wno-unused-parameter")
