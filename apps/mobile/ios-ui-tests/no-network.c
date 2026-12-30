// FilePath: apps/mobile/ios-ui-tests/no-network.c
// Loaded into the app under test by voice-models.sh: the simulator has no airplane mode, so this
// refuses the app every internet connection and tells it that it is offline. The script also lists
// the app's internet sockets while it transcribes.

#include <Network/Network.h>
#include <errno.h>
#include <sys/socket.h>

static int is_internet(const struct sockaddr *address) {
    return address != NULL && (address->sa_family == AF_INET || address->sa_family == AF_INET6);
}

static int refuse_connect(int socket, const struct sockaddr *address, socklen_t length) {
    if (is_internet(address)) {
        errno = ENETDOWN;
        return -1;
    }
    return connect(socket, address, length);
}

static int refuse_connectx(int socket, const sa_endpoints_t *endpoints, sae_associd_t association,
                           unsigned int flags, const struct iovec *data, unsigned int data_count,
                           size_t *sent, sae_connid_t *connection) {
    if (endpoints != NULL && is_internet(endpoints->sae_dstaddr)) {
        errno = ENETDOWN;
        return -1;
    }
    return connectx(socket, endpoints, association, flags, data, data_count, sent, connection);
}

static nw_path_status_t offline(nw_path_t path) {
    (void)path;
    return nw_path_status_unsatisfied;
}

#define REPLACE(with, function) {(const void *)with, (const void *)function}

__attribute__((used, section("__DATA,__interpose"))) static const struct {
    const void *replacement;
    const void *original;
} interpose[] = {
    REPLACE(refuse_connect, connect),
    REPLACE(refuse_connectx, connectx),
    REPLACE(offline, nw_path_get_status),
};
