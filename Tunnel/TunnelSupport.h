// C helper for the packet tunnel: the process footprint. Bridged into Swift.
#ifndef TUNNEL_SUPPORT_H
#define TUNNEL_SUPPORT_H

#include <stdint.h>

/// The process's physical footprint in bytes: the number the system's memory limit is checked against.
uint64_t fv_footprint(void);

/// How many times the process has woken the CPU since it started (interrupt wakeups; the idle ones are counted among them): the number the
/// system's wakeups limit is checked against. 0 when the system does not say.
uint64_t fv_wakeups(void);

#endif
