#!/usr/bin/env bash
# Load freshly compiled BakaSU/KernelSU LKM on live 4.2.0.120 base-root
set -u
export MSYS2_ARG_CONV_EXCL='*'
ADB="${ADB:-adb}"
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
APPID="${APPID:-10137}"
mkdir -p "$ROOT/run" "$ROOT/logs"
LOG="$ROOT/logs/ksu42_load_$(date +%Y%m%d_%H%M%S).log"
say() { printf '%s\n' "$*" | tee -a "$LOG"; }
sh_() { timeout 30 "$ADB" shell "$@" 2>&1 | tr -d '\r'; }
sh_ "cat /proc/sys/kernel/random/boot_id; cut -d. -f1 /proc/uptime" | tee -a "$LOG"
R=$(sh_ "/data/local/tmp/hu -c 'id -u'" | head -1 | tr -d ' ')
say "base-root hu id -u => [$R]"
[ "$R" = "0" ] || { say "NO BASE ROOT"; exit 3; }
say "pushing loader and freshly rebuilt ko..."
"$ADB" push "$ROOT/loader_out/load_ko" /data/local/tmp/load_ko >/dev/null || exit 4
"$ADB" push "$ROOT/loader_out/ksu_oxf.ko" /data/local/tmp/ksu_oxf.ko >/dev/null || exit 4
"$ADB" push "$ROOT/run/lp42.sh" /data/local/tmp/lp42.sh >/dev/null || exit 4
sh_ "chmod 755 /data/local/tmp/load_ko /data/local/tmp/lp42.sh; chmod 644 /data/local/tmp/ksu_oxf.ko" >/dev/null
RT=$(sh_ "/data/local/tmp/hu -f /data/local/tmp/lp42.sh" | awk '/ _head$/{print $1; exit}')
say "runtime _head=$RT"
[ -n "$RT" ] || { say "cannot read _head"; exit 5; }
SLIDE=$(python -c "print(hex((int('$RT',16)-0xffffffc010000000) & ((1<<64)-1)))")
say "slide=$SLIDE"
ZPID=$(sh_ "pidof zygote64" | awk '{print $1}')
say "zygote64 pid=$ZPID manager appid=$APPID"
{ printf '#!/system/bin/sh\n'; printf '/data/local/tmp/load_ko /data/local/tmp/ksu_oxf.ko %s allow_shell=1 ksu_debug_manager_appid=%s oxf_zygote_pid=%s\n' "$SLIDE" "$APPID" "$ZPID"; } > "$ROOT/run/ksu_load_cmd.sh"
"$ADB" push "$ROOT/run/ksu_load_cmd.sh" /data/local/tmp/ksu_load_cmd.sh >/dev/null || exit 6
sh_ "chmod 755 /data/local/tmp/ksu_load_cmd.sh" >/dev/null
say "=== loading ko ==="
sh_ "/data/local/tmp/hu -f /data/local/tmp/ksu_load_cmd.sh" | tail -12 | tee -a "$LOG"
sleep 2
say "=== /proc/modules ==="
sh_ "grep kernelsu /proc/modules" | tee -a "$LOG"
say "=== dmesg init markers ==="
{ printf '#!/system/bin/sh\n'; printf 'dmesg | grep -aE "KernelSU|OXF|oxf:|kernelsu" | tail -35\n'; } > "$ROOT/run/ksu_dmesg.sh"
"$ADB" push "$ROOT/run/ksu_dmesg.sh" /data/local/tmp/ksu_dmesg.sh >/dev/null
sh_ "chmod 755 /data/local/tmp/ksu_dmesg.sh" >/dev/null
sh_ "/data/local/tmp/hu -f /data/local/tmp/ksu_dmesg.sh" | tail -35 | tee -a "$LOG"
say "=== health ==="
sh_ 'echo sys_server=$(pidof system_server) services=$(service list 2>/dev/null | wc -l) uptime=$(cut -d. -f1 /proc/uptime)' | tee -a "$LOG"
say "LOG=$LOG"