#include "TunnelSupport.h"

#include <mach/mach.h>

uint64_t fv_footprint(void) {
    task_vm_info_data_t info;
    mach_msg_type_number_t count = TASK_VM_INFO_COUNT;
    if (task_info(mach_task_self(), TASK_VM_INFO, (task_info_t)&info, &count) != KERN_SUCCESS)
        return 0;
    return info.phys_footprint;
}

uint64_t fv_wakeups(void) {
    task_power_info_data_t info;
    mach_msg_type_number_t count = TASK_POWER_INFO_COUNT;
    if (task_info(mach_task_self(), TASK_POWER_INFO, (task_info_t)&info, &count) != KERN_SUCCESS)
        return 0;
    return info.task_interrupt_wakeups + info.task_platform_idle_wakeups;
}
