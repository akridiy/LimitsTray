#ifndef LIBPROC_BRIDGE_H
#define LIBPROC_BRIDGE_H

#include <stddef.h>
#include <stdint.h>
#include <sys/types.h>

#ifdef __cplusplus
extern "C" {
#endif

/// Lists active PIDs on the system. Returns the number of PIDs written, or -1 on error.
int lt_list_pids(pid_t *pids_out, int max_count);

/// Queries basic process metadata via sysctl KERN_PROC_PID and proc_name.
/// Returns 0 on success, -1 on failure.
int lt_process_info(pid_t pid, uid_t *uid_out, double *start_time_out, char *name_out, size_t name_cap);

/// Returns 1 if `pid` owns an ESTABLISHED TCP socket whose local port is
/// `server_port` (host order) and whose remote peer is loopback (127.0.0.1 or
/// ::ffff:127.0.0.1) on `client_port` (host order). Returns 0 otherwise.
int lt_socket_owned_by(pid_t pid, uint16_t server_port, uint16_t client_port);

#ifdef __cplusplus
}
#endif

#endif /* LIBPROC_BRIDGE_H */
