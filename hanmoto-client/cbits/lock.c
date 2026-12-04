#include <errno.h>
#include <sys/file.h>

int hanmoto_try_lock(int fd) {
    if (flock(fd, LOCK_EX | LOCK_NB) == 0) return 1;
    if (errno == EWOULDBLOCK || errno == EINTR) return 0;
    return -1;
}
