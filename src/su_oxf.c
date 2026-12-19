/*
 * OXF su shim —— 基于 LIO 的 su.c，改成优先使用「继承来的 [ksu_driver] fd」。
 *
 * 背景：BakaSU 模块在 execve 时给管理器 uid 的进程装了一个不带 CLOEXEC 的
 * anon_inode:[ksu_driver]，子进程（含本 su）会继承它。reboot magic 那条路
 * 我们的模块没有实现，所以必须先用继承的 fd。
 */
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>
#include <errno.h>
#include <dirent.h>
#include <sys/ioctl.h>
#include <sys/syscall.h>

#define KSU_REBOOT_MAGIC1 0xDEADBEEF
#define KSU_REBOOT_MAGIC2 0xCAFEBABE
#define KSU_IOCTL_GRANT_ROOT 0x4B01UL

extern char **environ;

static int find_inherited_fd(void)
{
    DIR *d = opendir("/proc/self/fd");
    if (!d)
        return -1;
    struct dirent *de;
    int found = -1;
    while ((de = readdir(d))) {
        if (de->d_name[0] == '.')
            continue;
        char p[300], t[256];
        snprintf(p, sizeof(p), "/proc/self/fd/%s", de->d_name);
        ssize_t n = readlink(p, t, sizeof(t) - 1);
        if (n <= 0)
            continue;
        t[n] = 0;
        if (strstr(t, "ksu_driver")) {
            found = atoi(de->d_name);
            break;
        }
    }
    closedir(d);
    return found;
}

static int get_driver_fd(void)
{
    int fd = find_inherited_fd();
    if (fd >= 0)
        return fd;
    fd = -1;
    syscall(SYS_reboot, KSU_REBOOT_MAGIC1, KSU_REBOOT_MAGIC2, 0, &fd);
    return fd;
}

int main(int argc, char **argv)
{
    char *sh_argv[16];
    int n = 0, i = 1;

    if (geteuid() != 0) {
        int fd = get_driver_fd();
        if (fd < 0) {
            fprintf(stderr, "su: no ksu driver fd (inherited/reboot magic)\n");
            return 1;
        }
        if (ioctl(fd, KSU_IOCTL_GRANT_ROOT, 0) != 0) {
            fprintf(stderr, "su: GRANT_ROOT failed: %s\n", strerror(errno));
            return 1;
        }
        if (geteuid() != 0) {
            fprintf(stderr, "su: still not root after GRANT_ROOT\n");
            return 1;
        }
    }

    sh_argv[n++] = (char *)"/system/bin/sh";
    if (argc > 1 && (strcmp(argv[1], "0") == 0 || strcmp(argv[1], "root") == 0))
        i = 2;
    for (; i < argc && n < 15; i++)
        sh_argv[n++] = argv[i];
    sh_argv[n] = NULL;

    execve("/system/bin/sh", sh_argv, environ);
    fprintf(stderr, "su: execve sh failed: %s\n", strerror(errno));
    return 1;
}
