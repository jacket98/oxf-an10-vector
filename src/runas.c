#include <stdio.h>
#include <unistd.h>
#include <stdlib.h>

int main(int argc, char **argv)
{
    if (argc < 3) { fprintf(stderr, "usage: runas UID prog args...\n"); return 2; }
    uid_t uid = (uid_t)atoi(argv[1]);
    if (setgid(uid) != 0 || setuid(uid) != 0) { perror("setuid"); return 3; }
    execv(argv[2], &argv[2]);
    perror("execv");
    return 4;
}
