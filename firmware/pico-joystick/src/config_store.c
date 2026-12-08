#include "config_store.h"

#include <stddef.h>
#include <string.h>

#include "hardware/flash.h"
#include "hardware/sync.h"
#include "pico/stdlib.h"

#define CONFIG_MAGIC 0x484c4a59u // "HLJY"
#define CONFIG_VERSION 1u
#define CONFIG_OFFSET (PICO_FLASH_SIZE_BYTES - FLASH_SECTOR_SIZE)

static uint32_t checksum(const joystick_config_t *cfg) {
    // FNV-1a over everything except the checksum field.
    const uint8_t *p = (const uint8_t *)cfg;
    uint32_t h = 2166136261u;
    for (size_t i = 0; i < offsetof(joystick_config_t, checksum); i++) {
        h ^= p[i];
        h *= 16777619u;
    }
    return h;
}

static void set_defaults(joystick_config_t *cfg) {
    memset(cfg, 0, sizeof(*cfg));
    cfg->magic = CONFIG_MAGIC;
    cfg->version = CONFIG_VERSION;
    cfg->mode = LINK_MODE_USB_SERIAL;
    cfg->udp_port = DEFAULT_UDP_PORT;
}

void config_load(joystick_config_t *cfg) {
    const joystick_config_t *stored = (const joystick_config_t *)(XIP_BASE + CONFIG_OFFSET);
    if (stored->magic == CONFIG_MAGIC && stored->version == CONFIG_VERSION &&
        stored->checksum == checksum(stored) && stored->mode <= LINK_MODE_USB_HID) {
        memcpy(cfg, stored, sizeof(*cfg));
        cfg->ssid[sizeof(cfg->ssid) - 1] = 0;
        cfg->password[sizeof(cfg->password) - 1] = 0;
        if (cfg->udp_port == 0 || cfg->udp_port > 65535) cfg->udp_port = DEFAULT_UDP_PORT;
    } else {
        set_defaults(cfg);
    }
}

void config_save(const joystick_config_t *cfg) {
    static uint8_t page[FLASH_PAGE_SIZE * 2];
    _Static_assert(sizeof(joystick_config_t) <= sizeof(page), "config too large");

    joystick_config_t copy = *cfg;
    copy.magic = CONFIG_MAGIC;
    copy.version = CONFIG_VERSION;
    copy.checksum = checksum(&copy);

    memset(page, 0xff, sizeof(page));
    memcpy(page, &copy, sizeof(copy));

    uint32_t irq = save_and_disable_interrupts();
    flash_range_erase(CONFIG_OFFSET, FLASH_SECTOR_SIZE);
    flash_range_program(CONFIG_OFFSET, page, sizeof(page));
    restore_interrupts(irq);
}
