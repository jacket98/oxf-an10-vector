#!/usr/bin/env bash
# =============================================================================
# prepare_device.sh —— 把设备端 /data/local/tmp 需要的工具推上去（幂等，只需一次）
#
#   bash scripts/prepare_device.sh
#
# 推的东西（都在 /data 分区，重启不丢）：
#   hu        exploit 的 root 命令客户端（提权后用它执行 root 命令）
#   runas     setuid 切换小工具：runas <uid> <cmd>...（sepolicy/模块操作要切到管理器 uid）
#   su_clean  KernelSU su shim（mk2_42.sh 会把它装进 /system/bin/su 的 overlay）
#   ksud      BakaSU/ReSukiSU 的 ksud（来自管理器 apk 的 lib/arm64-v8a/libksud.so）
#             → /data/adb/ksud，并复制一份到 /data/local/tmp/ksud_copy
#   mk2_42.sh / lp42.sh   设备端脚本
#
# 可用环境变量覆盖本地文件位置：
#   HU_BIN  RUNAS_BIN  SU_BIN  KSUD_BIN
# =============================================================================
set -u
export MSYS_NO_PATHCONV=1
export MSYS2_ARG_CONV_EXCL='*'
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
ADB="${ADB:-adb}"

say() { printf '\n==== %s ====\n' "$*"; }
sh_() { timeout 30 "$ADB" shell "$@" 2>&1 | tr -d '\r'; }
pick() { local c; for c in "$@"; do [ -n "$c" ] && [ -f "$c" ] && { printf '%s' "$c"; return 0; }; done; return 1; }
put() { "$ADB" push "$1" "$2" >/dev/null && echo "  [ok] $(basename "$1") -> $2"; }

say "0. 设备"
"$ADB" devices 2>&1 | tr -d '\r'
[ "$(sh_ 'echo ok')" = "ok" ] || { echo "[FAIL] adb 不可用或未授权（先 adb devices 确认）"; exit 1; }
echo "  android=$(sh_ 'getprop ro.build.version.release') sdk=$(sh_ 'getprop ro.build.version.sdk') uptime=$(sh_ 'cut -d. -f1 /proc/uptime')"

say "1. hu（root 命令客户端）"
HU="$(pick "${HU_BIN:-}" "$ROOT/oxf_repro/bin42/hu" "$ROOT/oxf_repro/bin/hu" "$ROOT/tools/hu" "$ROOT/../oxf_repro/bin42/hu")" \
  || { echo "[FAIL] 找不到 hu：设 HU_BIN=/path/to/hu"; exit 1; }
put "$HU" /data/local/tmp/hu

say "2. runas（切 uid 小工具）"
RUNAS="$(pick "${RUNAS_BIN:-}" "$ROOT/tools/runas" "$ROOT/deploy/bin/runas" "$ROOT/runas" "$ROOT/../deploy/bin/runas")" || true
if [ -n "$RUNAS" ]; then put "$RUNAS" /data/local/tmp/runas
else echo "  [WARN] 找不到 runas（用 NDK 编译 src/runas.c 后放 tools/runas）"; fi

say "3. su_clean（KernelSU su shim）"
SU="$(pick "${SU_BIN:-}" "$ROOT/tools/su_oxf" "$ROOT/_ws42/su_oxf" "$ROOT/../_ws42/su_oxf")" || true
if [ -n "$SU" ]; then put "$SU" /data/local/tmp/su_clean
else echo "  [WARN] 找不到 su_oxf（编译 src/su_oxf.c 后放 tools/su_oxf）"; fi

say "4. ksud（来自 BakaSU 管理器 apk 的 lib/arm64-v8a/libksud.so）"
KSUD="$(pick "${KSUD_BIN:-}" "$ROOT/bakasu_apk/tools/libksud.so" "$ROOT/tools/libksud.so" "$ROOT/../bakasu_apk/tools/libksud.so")" || true
if [ -n "$KSUD" ]; then
  put "$KSUD" /data/local/tmp/ksud_tmp
  sh_ 'mkdir -p /data/adb; cp -f /data/local/tmp/ksud_tmp /data/adb/ksud; chmod 755 /data/adb/ksud; cp -f /data/adb/ksud /data/local/tmp/ksud_copy; chmod 755 /data/local/tmp/ksud_copy; rm -f /data/local/tmp/ksud_tmp'
  echo "  [ok] /data/adb/ksud + /data/local/tmp/ksud_copy"
else
  echo "  [WARN] 找不到 libksud.so（从 BakaSU/ReSukiSU 管理器 apk 里解出 lib/arm64-v8a/libksud.so）"
fi

say "5. 设备端脚本"
put "$ROOT/scripts/mk2_42.sh" /data/local/tmp/mk2_42.sh
put "$ROOT/scripts/lp42.sh"  /data/local/tmp/lp42.sh

say "6. 权限与结果"
sh_ 'chmod 755 /data/local/tmp/hu /data/local/tmp/runas /data/local/tmp/su_clean /data/local/tmp/ksud_copy /data/local/tmp/mk2_42.sh /data/local/tmp/lp42.sh 2>/dev/null'
sh_ 'ls -la /data/local/tmp/ | grep -E " hu$| runas$|su_clean|ksud_copy|lp42|mk2_42"'
echo
echo "prepare_device done"
