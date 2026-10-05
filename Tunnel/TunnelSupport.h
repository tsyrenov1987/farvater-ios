// C helpers for the packet tunnel: the utun descriptor, a liveness check of the switchboard's
// SOCKS5 port, and the process footprint. Bridged into Swift.
#ifndef TUNNEL_SUPPORT_H
#define TUNNEL_SUPPORT_H

#include <stdint.h>

/// The descriptor of this process's utun interface (the one NEPacketTunnelProvider created), or -1.
int fv_tun_fd(void);

/// 1 when a SOCKS5 server on 127.0.0.1:port answers a greeting that offers username/password
/// authentication (method 2) within timeout_ms; 0 otherwise. Sends no credentials and no request.
int fv_socks_alive(int port, int timeout_ms);

/// The process's physical footprint in bytes: the number the system's memory limit is checked against.
uint64_t fv_footprint(void);

#endif
