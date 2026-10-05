#include "TunnelSupport.h"

#include <mach/mach.h>
#include <netinet/in.h>
#include <string.h>
#include <sys/ioctl.h>
#include <sys/socket.h>
#include <sys/time.h>
#include <unistd.h>

// From <sys/kern_control.h>, which the iOS SDK doesn't ship (the same declarations WireGuard uses).
#define FV_CTLIOCGINFO 0xc0644e03UL
struct fv_ctl_info {
    uint32_t ctl_id;
    char ctl_name[96];
};
struct fv_sockaddr_ctl {
    uint8_t sc_len;
    uint8_t sc_family;
    uint16_t ss_sysaddr;
    uint32_t sc_id;
    uint32_t sc_unit;
    uint32_t sc_reserved[5];
};

#ifndef AF_SYSTEM
#define AF_SYSTEM 32
#endif

int fv_tun_fd(void) {
    struct fv_ctl_info info;
    memset(&info, 0, sizeof info);
    strncpy(info.ctl_name, "com.apple.net.utun_control", sizeof info.ctl_name - 1);
    for (int fd = 0; fd <= 1024; fd++) {
        struct fv_sockaddr_ctl addr;
        socklen_t len = sizeof addr;
        memset(&addr, 0, sizeof addr);
        if (getpeername(fd, (struct sockaddr *)&addr, &len) != 0 || addr.sc_family != AF_SYSTEM)
            continue;
        if (info.ctl_id == 0 && ioctl(fd, FV_CTLIOCGINFO, &info) != 0)
            continue;
        if (addr.sc_id == info.ctl_id)
            return fd;
    }
    return -1;
}

int fv_socks_alive(int port, int timeout_ms) {
    int fd = socket(AF_INET, SOCK_STREAM, 0);
    if (fd < 0)
        return 0;
    struct timeval tv = {timeout_ms / 1000, (timeout_ms % 1000) * 1000};
    int one = 1;
    setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, sizeof tv);
    setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &tv, sizeof tv);
    setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &one, sizeof one);
    struct sockaddr_in a;
    memset(&a, 0, sizeof a);
    a.sin_len = sizeof a;
    a.sin_family = AF_INET;
    a.sin_port = htons((uint16_t)port);
    a.sin_addr.s_addr = htonl(INADDR_LOOPBACK);
    int ok = 0;
    if (connect(fd, (struct sockaddr *)&a, sizeof a) == 0) {
        const unsigned char hello[3] = {5, 1, 2};
        unsigned char reply[2];
        if (write(fd, hello, sizeof hello) == sizeof hello && recv(fd, reply, sizeof reply, MSG_WAITALL) == sizeof reply)
            ok = reply[0] == 5 && reply[1] == 2;
    }
    close(fd);
    return ok;
}

uint64_t fv_footprint(void) {
    task_vm_info_data_t info;
    mach_msg_type_number_t count = TASK_VM_INFO_COUNT;
    if (task_info(mach_task_self(), TASK_VM_INFO, (task_info_t)&info, &count) != KERN_SUCCESS)
        return 0;
    return info.phys_footprint;
}
