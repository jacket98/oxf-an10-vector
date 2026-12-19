# oxf-an10-vector

> 荣耀 V30 Pro（OXF-AN10）· HarmonyOS 4.2.0.120(C00E100R5P4) · Linux 5.10.43 · aarch64
>
> 在 **CVE-2026-43499 内存态临时 root（late-load，重启丢失）** 下，让
> **Zygisk Next 1.5.3 + Vector 2.2 (3120)（LSPosed 分支）** 稳定注入并常驻的实测方案与脚本。

本仓库只包含**本次（2026-12-19）的结论、恢复/注入脚本和文档**。
不含 exploit 实现、内核模块二进制、固件，也不含机型移植层源码
（移植层见 [jacket98/oxf-an10-port](https://github.com/jacket98/oxf-an10-port)）。

---

## 1. 核心结论（TL;DR）

| # | 问题 | 根因 | 解决 |
|---|---|---|---|
| 1 | late-load 下 Zygisk 不注入 | 系统先起、zygote 比 Zygisk Next 早，`zygote_states:0`，模块脚本不会自动跑 | 手动 **停 zygote → 起 `zn-daemon` → 起 `vectord` → 起 zygote** |
| 2 | 过一会 Vector 管理器显示「异常」、`cli status` 连不上 | 所有经 `adb shell` 启动的进程都在 adbd 的 cgroup（`/uid_0/pid_<adbd>`）；USB 配置变化触发 adbd 重启时，init 把整组 SIGKILL | 启动前 `echo $$ > /sys/fs/cgroup/cgroup.procs` 逃逸到根 cgroup `/`；exploit relay/keeper 拿到 root 后立刻迁出 |
| 3 | 重启 zygote 后连 WiFi 显示「无法上网」 | `netd` 是 boot 时就起来的独立进程，还保留旧 `system_server` 创建的网络对象，`wlan0` 挂错网络 → 没有 IPv4 默认路由 | 停 zygote 后、起新 zygote 前执行 `setprop ctl.restart netd` |
| 4 | LSPosed 1.9.2 起不来 / 模块报 `NoSuchMethodException` | toybox 的 `unshare` 不支持 `--propagation slave`；旧 LSPosed 与新 libxposed 模块（`love.nairain.hook`）不兼容 | 改用 **Vector 3120**（已修复临时 root / late-load 下的 daemon 崩溃与 toybox 兼容） |

完整实测记录见 [`docs/vector-stable-20261219.md`](docs/vector-stable-20261219.md)。

## 2. 仓库结构

```
oxf-an10-vector/
├── docs/
│   ├── vector-stable-20261219.md     # 本次完整实测记录（现象/根因/修复/验证/限制）
│   └── vector-module-install.md      # Vector 模块离线安装结构（customize.sh 等价步骤）
├── scripts/
│   ├── vector_up.sh                  # 重启后一键恢复总入口（0~7 步）
│   ├── root42_fast.sh                # 自动提权重试（每轮重启，在 uptime 窗口内跑 exploit）
│   ├── rootrelay.sh / rootrelay2.sh  # root 中继（主/备，自逃逸到根 cgroup）
│   ├── start_relay.sh                # 拉起主中继
│   ├── rr_do.sh / rr_do_long.sh      # 经中继在设备上以 root 执行本地脚本
│   ├── t_fixcg.sh                    # 把 cve relay / keeper 迁到根 cgroup
│   ├── t_startrelay2.sh              # 拉起备用中继
│   ├── mk2_42.sh                     # 安装 su overlay（/system/bin/su，覆盖 init/zygote 命名空间）
│   ├── ksu42_load.sh / lp42.sh       # 读运行时符号、算 KASLR slide、加载 BakaSU LKM
│   ├── t_phase1.sh                   # 应用 sepolicy.rule（通过带 ksu_driver fd 的 ksud）
│   ├── t_vecchain3.sh                # 注入链：停 zygote → netd → zn-daemon → vectord → 起 zygote
│   ├── build_vector_module.sh        # 官方 release zip → Zygisk Next 可识别的模块目录
│   └── t_monitor.sh                  # 状态巡检（cgroup / 注入 / cli status / 路由 / 崩溃）
└── LICENSE                           # GPL-3.0
```

## 3. 快速开始

### 前置条件

本地（仓库根目录）需要准备：

| 路径 | 内容 | 来源 |
|---|---|---|
| `oxf_repro/` | exploit 运行器（`run_oxf42.sh` 等） | ghostlock 教程 / 上游 [IonStack-EBG](https://github.com/WM-BT/IonStack-EBG) + 机型移植层 |
| `loader_out/load_ko`、`loader_out/ksu_oxf.ko` | LKM 加载器与 BakaSU（approot 版，含 nopin / ashmemfix / allowlist 放行） | 由 BakaSU/KernelSU 源码按 OXF-AN10 补丁编译 |
| `vector/Vector-v2.2-3120-Release.zip` | 官方 Vector release（可选；没有则沿用设备上已有的 `/data/local/tmp/vector_mod`） | [JingMatrix/Vector](https://github.com/JingMatrix/Vector) |

设备 `/data/local/tmp/` 需要已有：`hu`（exploit 的 root 命令客户端）、`runas`、`ksud_copy`（`/data/adb/ksud` 副本，755）、`su_clean`（KernelSU su 二进制）。

`ADB` 默认取 `adb`，可用环境变量覆盖：`ADB=/path/to/adb bash scripts/vector_up.sh`。

### 一键恢复（重启后）

```bash
bash scripts/vector_up.sh
# 已有 root（hu id -u == 0）时跳过提权：
bash scripts/vector_up.sh --no-root
```

流程：检查设备 → 提权（`root42_fast.sh`，最多 `MAX_ROUNDS` 轮）→ 起主/备 root 中继并把 exploit relay/keeper 迁到根 cgroup → su overlay + 加载 KernelSU LKM → 应用 sepolicy → 重建并推送 Vector 模块 → 注入链 → `t_monitor.sh` 验证。

> 提权命中率约 30–50%，落空必须重启，脚本会自动重试。`root42_fast.sh` 会在每轮
> `adb reboot` 后等 `boot_completed=1` 且 uptime 达到 128s 再跑 exploit。

## 4. 验证判据

```sh
# Zygisk Next：zygote_states > 0、inject_state:1、modules64 含 zygisk_vector
adb shell /data/adb/modules/zygisksu/bin/zygiskd status

# Vector：Framework Version 2.2 / Version Code 3120 / API 102 / Enabled Modules
adb shell /data/adb/modules/zygisk_vector/cli status

# 注入痕迹：zygote / system_server 的 maps 含 zygisk、vector
adb shell 'for p in $(pidof zygote64 zygote); do grep -ci vector /proc/$p/maps; done'
adb shell 'grep -ci vector /proc/$(pidof system_server)/maps'

# 模块加载日志
adb shell 'tail -5 /data/adb/lspd/log/modules_*.log'

# 网络（重启 zygote 后）：wlan0 表里应有 IPv4 default，connectivity 为 IS_VALIDATED
adb shell 'ip route show table wlan0; dumpsys connectivity | grep -oE "IS_VALIDATED"'
```

实测结果（本机 2026-12-19）：

- `zygiskd status`：`zygote_states:2`、`inject_state:1`、`modules64:1,zygisk_vector`
- `cli status`：Framework 2.2 / 3120 / API 102 / Enabled Modules: 2
- `love.nairain.hook` 在 `com.huawei.health` 进程中 `Loaded module love.nairain.hook successfully.`
- 强制重启 adbd（pid 4438 → 12141）后 `zn-daemon`、`vectord`、exploit relay/keeper、两个 root 中继、zygote、`system_server` 全部存活，`cli status` 仍正常
- 注入后持续运行 35 分钟以上无 `system_server` 崩溃 / Watchdog / daemon 退出
- 重启 netd 后 `wlan0` 表出现 `default via <gw> dev wlan0`，`IS_VALIDATED`，root `ping -I wlan0` 外网与 DNS 正常

## 5. 已知限制

- **重启后 root 必丢**（内存态 root 的固有限制），需重跑 `bash scripts/vector_up.sh`。
- `hu` 的抽象 socket（`wlz_hu_v3`）在 adbd 重启后会失效，本 boot 内 `hu` 不可再用；
  但 root 中继（`rootrelay` / `rootrelay2`）是独立 uid=0 进程且已迁到根 cgroup，root 能力不受影响。
- `setprop ctl.restart netd` 会连带 `system_server` 重启一次（新 zygote 仍由存活的 `zn-daemon` 自动注入），属预期行为。
- Vector 日志里的 `broadcastIntent failed / NoSuchMethodError broadcastIntentWithFeature`
  是 daemon 在 HarmonyOS 上调用隐藏 API 发状态通知失败，无害。
- `adb shell` 里直接 `ping` 因无 fwmark 不走 `wlan0` 表，会误报 `Network is unreachable`；
  判断外网应看 `dumpsys connectivity` 的 `IS_VALIDATED` 或用 root 的 `ping -I wlan0`。
- 本方案与具体 ROM/内核版本强绑定（4.2.0.120 / 5.10.43 / 特定偏移），其他版本需重新适配。

## 6. 参考与致谢

- [JingMatrix/Vector](https://github.com/JingMatrix/Vector) — Xposed 框架（LSPosed 分支），3120 版修复了临时 root / late-load 下的 daemon 崩溃
- [Zygisk Next](https://github.com/Dr-TSNG/ZygiskNext) 1.5.3
- [CVE-2026-43499](https://github.com/Linuxoid-cn/CVE-2026-43499-Poc-Analysis) / [IonStack-EBG](https://github.com/WM-BT/IonStack-EBG) / ghostlock 教程
- [jacket98/oxf-an10-port](https://github.com/jacket98/oxf-an10-port) — OXF-AN10 移植层

## 7. 许可证

[GPL-3.0](LICENSE)
