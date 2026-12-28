#include "libproc_bridge.h"

#include <arpa/inet.h>
#include <libproc.h>
#include <netinet/in.h>
#include <netinet/tcp_fsm.h>
#include <stdlib.h>
#include <string.h>
#include <sys/proc_info.h>
#include <sys/sysctl.h>

static int is_ipv4_mapped_loopback(const struct in6_addr *addr) {
    static const uint8_t prefix[12] = {
        0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0xff, 0xff
    };
    return memcmp(addr->s6_addr, prefix, 12) == 0 &&
           addr->s6_addr[12] == 127 &&
           addr->s6_addr[13] == 0 &&
           addr->s6_addr[14] == 0 &&
           addr->s6_addr[15] == 1;
}

static int is_loopback_addr(const struct in_sockinfo *info) {
    if ((info->insi_vflag & INI_IPV4) != 0) {
        uint32_t addr = ntohl(info->insi_faddr.ina_46.i46a_addr4.s_addr);
        if (addr == INADDR_LOOPBACK) {
            return 1;
        }
    }
    if ((info->insi_vflag & INI_IPV6) != 0) {
        const struct in6_addr *addr6 = &info->insi_faddr.ina_6;
        if (IN6_IS_ADDR_LOOPBACK(addr6) || is_ipv4_mapped_loopback(addr6)) {
            return 1;
        }
    }
    return 0;
}

int lt_list_pids(pid_t *pids_out, int max_count) {
    if (pids_out == NULL || max_count <= 0) {
        return -1;
    }
    int byte_cap = max_count * (int)sizeof(pid_t);
    int bytes = proc_listallpids(pids_out, byte_cap);
    if (bytes <= 0) {
        return -1;
    }
    return bytes / (int)sizeof(pid_t);
}

int lt_process_info(pid_t pid, uid_t *uid_out, double *start_time_out, char *name_out, size_t name_cap) {
    if (pid <= 0) {
        return -1;
    }
    struct kinfo_proc kp;
    memset(&kp, 0, sizeof(kp));
    int mib[4] = { CTL_KERN, KERN_PROC, KERN_PROC_PID, (int)pid };
    size_t len = sizeof(kp);
    if (sysctl(mib, 4, &kp, &len, NULL, 0) != 0 || len == 0) {
        return -1;
    }
    if (uid_out != NULL) {
        *uid_out = kp.kp_eproc.e_ucred.cr_uid;
    }
    if (start_time_out != NULL) {
        struct timeval tv = kp.kp_proc.p_starttime;
        *start_time_out = (double)tv.tv_sec + ((double)tv.tv_usec / 1000000.0);
    }
    if (name_out != NULL && name_cap > 0) {
        name_out[0] = '\0';
        int written = proc_name(pid, name_out, (uint32_t)name_cap);
        if (written <= 0) {
            strncpy(name_out, kp.kp_proc.p_comm, name_cap - 1);
            name_out[name_cap - 1] = '\0';
        }
    }
    return 0;
}

int lt_socket_owned_by(pid_t pid, uint16_t server_port, uint16_t client_port) {
    if (pid <= 0 || server_port == 0 || client_port == 0) {
        return 0;
    }

    int needed = proc_pidinfo(pid, PROC_PIDLISTFDS, 0, NULL, 0);
    if (needed <= 0) {
        return 0;
    }

    /* Add slack in case the process opens a few FDs between sizing and reading. */
    int cap = needed + (int)(16 * sizeof(struct proc_fdinfo));
    struct proc_fdinfo *fds = (struct proc_fdinfo *)malloc((size_t)cap);
    if (fds == NULL) {
        return 0;
    }

    int bytes = proc_pidinfo(pid, PROC_PIDLISTFDS, 0, fds, cap);
    if (bytes <= 0) {
        free(fds);
        return 0;
    }

    uint16_t server_port_net = htons(server_port);
    uint16_t client_port_net = htons(client_port);
    int count = bytes / (int)sizeof(struct proc_fdinfo);
    int found = 0;

    for (int i = 0; i < count; i++) {
        if (fds[i].proc_fdtype != PROX_FDTYPE_SOCKET) {
            continue;
        }
        struct socket_fdinfo si;
        int sz = proc_pidfdinfo(pid, fds[i].proc_fd, PROC_PIDFDSOCKETINFO, &si, (int)sizeof(si));
        if (sz != (int)sizeof(si)) {
            continue;
        }
        if (si.psi.soi_kind != SOCKINFO_TCP) {
            continue;
        }
        const struct tcp_sockinfo *tcpi = &si.psi.soi_proto.pri_tcp;
        if (tcpi->tcpsi_state != TSI_S_ESTABLISHED) {
            continue;
        }
        const struct in_sockinfo *insi = &tcpi->tcpsi_ini;
        if ((uint16_t)insi->insi_lport == server_port_net &&
            (uint16_t)insi->insi_fport == client_port_net &&
            is_loopback_addr(insi)) {
            found = 1;
            break;
        }
    }

    free(fds);
    return found;
}
