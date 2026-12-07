#include "wifi_link.h"

#include <stdio.h>
#include <string.h>

#include "lwip/ip_addr.h"
#include "lwip/netif.h"
#include "lwip/pbuf.h"
#include "lwip/udp.h"
#include "pico/cyw43_arch.h"
#include "pico/stdlib.h"

#define CONNECT_TIMEOUT_MS 20000
// While one host keeps sending, datagrams from other hosts are ignored (like HeadLink's
// own pose receiver): another device on the network cannot take over the stick mid-flight.
#define SENDER_LOCK_MS 3000

#ifndef ip_addr_eq
#define ip_addr_eq ip_addr_cmp
#endif

static const char *wifi_ssid;
static const char *wifi_password;
static uint16_t udp_port;
static wifi_rx_handler_t rx_handler;
static struct udp_pcb *pcb;
static ip_addr_t last_sender;
static uint16_t last_sender_port;
static bool have_sender;
static absolute_time_t last_sender_seen;
static absolute_time_t connect_started;
static char ip_text[16] = "-";

static void udp_rx(void *arg, struct udp_pcb *upcb, struct pbuf *p, const ip_addr_t *addr, u16_t port) {
    (void)arg;
    (void)upcb;
    if (!p) return;
    absolute_time_t now = get_absolute_time();
    if (have_sender && !ip_addr_eq(&last_sender, addr) &&
        absolute_time_diff_us(last_sender_seen, now) < (int64_t)SENDER_LOCK_MS * 1000) {
        pbuf_free(p);
        return;
    }
    last_sender_seen = now;
    char buf[512];
    u16_t len = pbuf_copy_partial(p, buf, sizeof(buf) - 1, 0);
    pbuf_free(p);
    buf[len] = 0;
    ip_addr_copy(last_sender, *addr);
    last_sender_port = port;
    have_sender = true;
    if (rx_handler) rx_handler(buf, len);
}

static void begin_connect(void) {
    uint32_t auth = (wifi_password && wifi_password[0]) ? CYW43_AUTH_WPA2_MIXED_PSK : CYW43_AUTH_OPEN;
    cyw43_arch_wifi_connect_async(wifi_ssid, wifi_password, auth);
    connect_started = get_absolute_time();
}

void wifi_link_start(const char *ssid, const char *password, uint16_t port, wifi_rx_handler_t handler) {
    wifi_ssid = ssid;
    wifi_password = password;
    udp_port = port;
    rx_handler = handler;

    cyw43_arch_enable_sta_mode();
    // Power save adds tens of ms of latency on incoming packets.
    cyw43_wifi_pm(&cyw43_state, CYW43_NONE_PM);
    netif_set_hostname(netif_default, "headlink-joystick");

    pcb = udp_new_ip_type(IPADDR_TYPE_ANY);
    udp_bind(pcb, IP_ANY_TYPE, udp_port);
    udp_recv(pcb, udp_rx, NULL);

    begin_connect();
}

bool wifi_link_is_up(void) {
    return cyw43_tcpip_link_status(&cyw43_state, CYW43_ITF_STA) == CYW43_LINK_UP;
}

void wifi_link_task(void) {
    int status = cyw43_tcpip_link_status(&cyw43_state, CYW43_ITF_STA);
    if (status == CYW43_LINK_UP) {
        const ip4_addr_t *ip = netif_ip4_addr(netif_default);
        ip4addr_ntoa_r(ip, ip_text, sizeof(ip_text));
        connect_started = get_absolute_time();
        return;
    }
    strcpy(ip_text, "-");
    // Retry when the join failed (after a short pause) or is taking too long.
    bool failed = status == CYW43_LINK_FAIL || status == CYW43_LINK_NONET || status == CYW43_LINK_BADAUTH ||
                  status == CYW43_LINK_DOWN;
    int64_t elapsed_ms = absolute_time_diff_us(connect_started, get_absolute_time()) / 1000;
    if (elapsed_ms > CONNECT_TIMEOUT_MS || (failed && elapsed_ms > 3000)) {
        cyw43_wifi_leave(&cyw43_state, CYW43_ITF_STA);
        begin_connect();
    }
}

const char *wifi_link_ip(void) { return ip_text; }

void wifi_link_reply(const char *text) {
    if (!have_sender || !pcb) return;
    size_t len = strlen(text);
    struct pbuf *p = pbuf_alloc(PBUF_TRANSPORT, (u16_t)len, PBUF_RAM);
    if (!p) return;
    memcpy(p->payload, text, len);
    udp_sendto(pcb, p, &last_sender, last_sender_port);
    pbuf_free(p);
}
