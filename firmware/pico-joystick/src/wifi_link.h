#pragma once

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

typedef void (*wifi_rx_handler_t)(const char *data, size_t len);

// Starts STA mode and keeps reconnecting. Call after cyw43_arch_init().
void wifi_link_start(const char *ssid, const char *password, uint16_t port, wifi_rx_handler_t handler);
// Call from the main loop (after cyw43_arch_poll()).
void wifi_link_task(void);
bool wifi_link_is_up(void);
// "192.168.1.50" or "-" when not connected.
const char *wifi_link_ip(void);
// Sends text to the sender of the last datagram.
void wifi_link_reply(const char *text);
