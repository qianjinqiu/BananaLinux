// keyin: one button of an evdev device pressed and released, as a test over SSH would by hand.
//   keyin <event device> <type> <code> [<ms held>]
#include <fcntl.h>
#include <linux/input.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

int main(int argc, char** argv) {
    if (argc < 4) { fprintf(stderr, "usage: keyin <device> <type> <code> [<ms>]\n"); return 2; }
    const int fd = open(argv[1], O_WRONLY);
    if (fd < 0) { perror(argv[1]); return 1; }
    struct input_event e;
    memset(&e, 0, sizeof e);
    e.type = atoi(argv[2]);
    e.code = atoi(argv[3]);
    e.value = 1;
    if (write(fd, &e, sizeof e) != sizeof e) { perror("write"); return 1; }
    usleep((argc > 4 ? atoi(argv[4]) : 80) * 1000);
    e.value = 0;
    if (write(fd, &e, sizeof e) != sizeof e) { perror("write"); return 1; }
    close(fd);
    return 0;
}
