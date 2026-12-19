#!/system/bin/sh
echo 0 > /proc/sys/kernel/kptr_restrict
grep ' _head$' /proc/kallsyms
