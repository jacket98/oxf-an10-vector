#!/usr/bin/env bash
# =============================================================================
# vector_up.sh —— 一键全流程（首次/重启后）：提权临时 root + KernelSU + Zygisk Next + Vector
#                 （所有关键进程迁出 adbd cgroup，adbd 重启不再连带杀死）
#
#   bash scripts/vector_up.sh            # 完整流程（root 不在时自动跑 root42_fast）
#   bash scripts/vector_up.sh --no-root  # 已有 root 时跳过提权
# =============================================================================
set -u
export MSYS_NO_PATHCONV=1
export MSYS2_ARG_CONV_EXCL='*'
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
ADB="${ADB:-adb}"
export REPRO_ADB="$ADB"
cd "$ROOT" || exit 1
mkdir -p "$ROOT/run" "$ROOT/logs"

say() { printf '\n==== %s ====\n' "$*"; }
sh_() { timeout 30 "$ADB" shell "$@" 2>&1 | tr -d '\r'; }
hu() { sh_ "/data/local/tmp/hu -c '$1'"; }
root_uid() { hu 'id -u' | head -1 | tr -d ' '; }

DO_ROOT=1
[ "${1:-}" = "--no-root" ] && DO_ROOT=0

say "0. 检查设备"
timeout 10 "$ADB" devices | tr -d '\r'
sh_ 'cut -d. -f1 /proc/uptime; getprop sys.boot_completed'

say "1. 设备端工具落位（hu / runas / su_clean / ksud / 设备脚本；幂等）"
if bash scripts/prepare_device.sh > run/prepare_device.log 2>&1; then
  grep -E '\[ok\]|\[WARN\]' run/prepare_device.log || true
else
  echo "[WARN] prepare_device 未完全成功，详见 run/prepare_device.log"
  tail -8 run/prepare_device.log
fi

say "2. 临时 root"
if [ "$(root_uid)" = "0" ]; then
  echo "[OK] 已有 root"
elif [ "$DO_ROOT" = "1" ]; then
  MAX_ROUNDS="${MAX_ROUNDS:-15}" bash scripts/root42_fast.sh || { echo "[FAIL] 提权失败"; exit 1; }
  [ "$(root_uid)" = "0" ] || { echo "[FAIL] 提权后 hu id -u != 0"; exit 1; }
else
  echo "[FAIL] 无 root 且指定了 --no-root"; exit 1
fi

say "3. 立刻启动 root 中继（rootrelay 自逃逸到根 cgroup）并保护 exploit relay/keeper"
"$ADB" push scripts/rootrelay.sh /data/local/tmp/rootrelay.sh >/dev/null
"$ADB" push scripts/rootrelay2.sh /data/local/tmp/rootrelay2.sh >/dev/null
"$ADB" push scripts/start_relay.sh /data/local/tmp/start_relay.sh >/dev/null
sh_ 'chmod 755 /data/local/tmp/rootrelay.sh /data/local/tmp/rootrelay2.sh /data/local/tmp/start_relay.sh' >/dev/null
sh_ 'rm -f /data/local/tmp/rr.alive /data/local/tmp/rr.done /data/local/tmp/rr.out; /data/local/tmp/hu -c "sh /data/local/tmp/start_relay.sh"'
for i in $(seq 1 15); do
  [ "$(sh_ 'ls /data/local/tmp/rr.alive 2>/dev/null')" = "/data/local/tmp/rr.alive" ] && break
  sleep 0.3
done
sh_ 'ls -la /data/local/tmp/rr.alive'
# 把 cve relay + keeper 迁到根 cgroup（rootrelay 自己已在根 cgroup）
bash scripts/rr_do.sh scripts/t_fixcg.sh | grep -E 'moved|FAILED|pid=|adbd='
# 备用 root 中继（与主中继互不依赖，同样在根 cgroup）
bash scripts/rr_do.sh scripts/t_startrelay2.sh | head -5

say "4. 安装 su overlay + 加载 KernelSU LKM"
sh_ '/data/local/tmp/hu -f /data/local/tmp/mk2_42.sh' | tail -4
bash scripts/ksu42_load.sh 2>&1 | grep -E 'base-root|runtime|slide|loading|KernelSU: (OXF-POL|OXF-ASHMEM|load_allow_uid)|sys_server' | tail -12

say "5. sepolicy 规则（保持与已验证配置一致）"
bash scripts/rr_do.sh scripts/t_phase1.sh | tail -6

say "6. 准备 Vector 模块目录（官方 release zip -> Zygisk Next 布局）"
if [ -f vector/Vector-v2.2-3120-Release.zip ]; then
  bash scripts/build_vector_module.sh vector/Vector-v2.2-3120-Release.zip run/vector_mod | tail -2
  sh_ 'rm -rf /data/local/tmp/vector_mod' >/dev/null
  "$ADB" push run/vector_mod /data/local/tmp/vector_mod >/dev/null
  sh_ 'ls /data/local/tmp/vector_mod/zygisk/'
else
  echo "[SKIP] 缺少 vector/Vector-v2.2-3120-Release.zip，沿用设备上已有的 /data/local/tmp/vector_mod"
fi

say "7. 注入链：停 zygote -> 起 zn-daemon/vectord -> 起 zygote"
bash scripts/rr_do_long.sh scripts/t_vecchain3.sh | tail -45

say "8. 最终验证"
sleep 3
bash scripts/rr_do.sh scripts/t_monitor.sh
