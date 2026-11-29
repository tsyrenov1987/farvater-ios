// C helper for the packet tunnel: the process footprint. Bridged into Swift.
#ifndef TUNNEL_SUPPORT_H
#define TUNNEL_SUPPORT_H

#include <stdint.h>

/// The process's physical footprint in bytes: the number the system's memory limit is checked against.
uint64_t fv_footprint(void);

#endif
