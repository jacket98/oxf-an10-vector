# 从零开始：提权 → 临时 root → KernelSU → Zygisk Next + Vector

> 适用：HONOR V30 Pro（**OXF-AN10**）· HarmonyOS **4.2.0.120**(C00E100R5P4) · Linux 5.10.43 · aarch64
> 起点：一台**未 root、bootloader 锁定**的手机。终点：内存态 root + Zygisk Next + Vector（LSPosed）注入生效。

## 0. 总览

| 步 | 做什么 | 脚本 | 成功判据 |
|---|---|---|---|
| 0 | 设备端工具落位（hu / runas / su_clean / ksud / 设备脚本） | `scripts/prepare_device.sh` | `/data/local/tmp/hu` 等存在 |
| 1 | 提权：CVE-2026-43499 → uid=0 + 伪造 policydb | `scripts/root42_fast.sh` | `/data/local/tmp/hu -c 'id -u'` 输出 `0` |
| 2 | 保护 root 通道：root 中继 + 迁出 adbd cgroup | `scripts/rootrelay*.sh`、`scripts/t_fixcg.sh` | 中继 `cgroup=0::/` |
| 3 | su overlay（`/system/bin/su`） | `scripts/mk2_42.sh` | `/system/bin/su` 可用 |
| 4 | 加载 KernelSU LKM（BakaSU approot） | `scripts/ksu42_load.sh` | `/proc/modules` 有 `kernelsu` |
| 5 | 应用 sepolicy 规则 | `scripts/t_phase1.sh` | `ksud sepolicy apply` 返回 0 |
| 6 | 重建并部署 Vector 模块 | `scripts/build_vector_module.sh` + `t_vecchain3.sh` | `zygisk_vector/zygisk/arm64-v8a.so` 存在 |
| 7 | 注入链：停 zygote → 起 daemon → 起 zygote | `scripts/t_vecchain3.sh` | `zygote_states>0`、`inject_state:1` |
| 8 | 验证 | `scripts/t_monitor.sh` | `cli status` 正常、模块日志 `Loaded module ... successfully` |

一键入口：`bash scripts/vector_up.sh`（依次完成 0~8；已有 root 时加 `--no-root` 跳过第 1 步）。

---

## 1. 环境与文件准备

### 1.1 设备

- 设置 → 关于手机 → 连点版本号开开发者选项 → 打开 **USB 调试**；
- USB 连接方式选「**传输文件**」（不要选「仅充电」）；
- **不需要**解锁 bootloader、不需要 TWRP、不需要 `adb root`；所有操作走普通 `adb shell`（uid 2000）；
- 建议保持屏幕解锁；提权脚本会自动多次 `adb reboot`，重启后等它自己起来即可。

### 1.2 本地环境

- `adb`（platform-tools），在 PATH 里或通过 `ADB=/path/to/adb` 指定；
- `python3`（`--perf` 路径用符号表反算 KASLR base）；
- `bash`（Windows 上用 Git Bash 或 WSL；脚本里已 `export MSYS2_ARG_CONV_EXCL='*'` 防止路径被转换）。

### 1.3 本地目录布局

脚本默认 `ROOT` 为本仓库根目录。以下文件**不随本仓库分发**，需要自己准备（放在对应位置即可被脚本找到）：

| 路径 | 内容 | 来源 |
|---|---|---|
| `oxf_repro/run_oxf42.sh` | 4.2.0.120 提权 runner | **本仓库已包含** |
| `oxf_repro/bin42/cve-2026-43499` | 4.2.0.120 专用 exploit 二进制（构建 label `oxf_an10_kirin990_v5.10-43_420`） | 用移植层按 4.2 符号表重编（方法同 [oxf-an10-port](https://github.com/jacket98/oxf-an10-port) 的 `apply_port.sh` + `build_oxf.sh`） |
| `oxf_repro/bin42/hu` | root 命令客户端（连 exploit 的 `wlz_hu_v3` socket） | 随 exploit 构建产出 |
| `oxf_repro/bin42/magisk-43499-device.sh`、`oxf_repro/bin42/magisk-payload/` | runner 的 preflight 会检查（**即使 `--no-magisk` 也检查**） | oxf-an10-port 的 `repro/bin`，或从 `Magisk-31.1.apk` 提取 `lib/arm64-v8a/*` 与 `assets/*` |
| `perf_leak` | KASLR 采样工具（`--perf` 必需，无需 tracefs 写权限） | 上游 IonStack-EBG 工具链 |
| `ota420/symbols_42_118fmt.txt` | 4.2.0.120 内核符号表（约 11 MB） | 从 4.2.0.120 固件的 kernel 镜像提取 |
| `bakasu_apk/BakaSU_v4.2.0-rc3_35171-arm64-v8a.apk` | BakaSU/ReSukiSU 管理器（含 `libksud.so`；与 LKM 的 UAPI 4 / 35171 配套） | 管理器 release |
| `loader_out/load_ko` | LKM 加载器 | 内核模块构建产物 |
| `loader_out/ksu_oxf.ko` | approot 版 BakaSU LKM（含 nopin / ashmemfix / allowlist 放行，OXF-AN10 5.10.43 适配） | 由 BakaSU/ReSukiSU 源码按 OXF-AN10 补丁编译 |
| `vector/Vector-v2.2-3120-Release.zip` | 官方 Vector release（sha256 `9853d20e…`） | [JingMatrix/Vector](https://github.com/JingMatrix/Vector) |
| `tools/runas`、`tools/su_oxf`、`tools/libksud.so`（可选） | 见第 2 步 | 用 NDK 编译 `src/runas.c`、`src/su_oxf.c`；`libksud.so` 从管理器 apk 解出 |

> `scripts/prepare_device.sh` 查找顺序：环境变量（`HU_BIN`/`RUNAS_BIN`/`SU_BIN`/`KSUD_BIN`）→ `tools/` → 本地常用路径。

编译两个小工具的参考命令（NDK r27c）：

```bash
CC=$NDK/toolchains/llvm/prebuilt/linux-x86_64/bin/aarch64-linux-android26-clang
$CC -O2 -static -o tools/runas   src/runas.c
$CC -O2 -static -o tools/su_oxf  src/su_oxf.c
python3 tools/fix_tls.py tools/su_oxf    # 可选：修正 TLS（见 oxf-an10-port/tools/fix_tls.py）
```

---

## 2. 第一步：设备端工具落位

```bash
bash scripts/prepare_device.sh
```

推上去的东西（都在 `/data` 分区，重启不丢）：

| 设备端路径 | 作用 |
|---|---|
| `/data/local/tmp/hu` | exploit 的 root 命令客户端：`hu -c '<cmd>'` / `hu -f <脚本>` |
| `/data/local/tmp/runas` | `runas <uid> <cmd>...`：切到指定 uid（第 5 步要切到管理器 uid 才能带上 `ksu_driver` fd） |
| `/data/local/tmp/su_clean` | KernelSU su shim（`src/su_oxf.c`），第 3 步装进 `/system/bin/su` overlay |
| `/data/adb/ksud`、`/data/local/tmp/ksud_copy` | BakaSU 的 ksud（来自管理器 apk 的 `libksud.so`），第 5 步用 |
| `/data/local/tmp/mk2_42.sh`、`/data/local/tmp/lp42.sh` | 设备端脚本 |

同时用普通 adb 安装 BakaSU 管理器（只装一次）：

```bash
adb install -r bakasu_apk/BakaSU_v4.2.0-rc3_35171-arm64-v8a.apk
adb shell 'cmd package list packages -U | grep resukisu'   # 记下 uid，例如 uid:10137
```

---

## 3. 第二步：提权拿到临时 root

```bash
bash scripts/root42_fast.sh
# 轮数默认 12，可调：MAX_ROUNDS=15 bash scripts/root42_fast.sh
```

### 3.1 每一轮做什么

1. 若 `/data/local/tmp/hu -c 'id -u'` 已为 `0`，直接成功返回；
2. `adb reboot` 重启到干净 boot —— **漏洞利用一 boot 只有一击**，落空必须重启；
3. 等 `sys.boot_completed=1` 且 `uptime ≥ 128s`（可利用的时间窗口）；
4. 调 `oxf_repro/run_oxf42.sh 1 --no-magisk --perf`：
   - 推 `perf_leak`，采样 `perf_leak 10 800`（`PERF_ROUNDS=8` 轮），用 `symbols_42_118fmt.txt` 反算 KASLR base：`[perf] base=0xffffffe6b0900000 near=262/395 (66%)`；
   - 推 `bin42/cve-2026-43499` → `/data/local/tmp/cve.so`；
   - 执行（`SLIDE_BASE` 为上面算出的 base）：

     ```
     SLIDE_BASE=<base> LD_PRELOAD=/data/local/tmp/cve.so \
     EXP_LOG=1 ROOTSVC=1 SVC_SID=73 SVC_FINAL_INIT=1 SVC_CTX_NAME=off \
     EXPLOIT_ATTEMPTS=1 SVC_PERM=1 SVC_HVC3=1 SKIP_CGROUP=1 SKIP_HU=1 \
     CFI_SKIP_BOOTID=1 EXP_FOPS_ROUTE=1 /system/bin/true
     ```
   - 成功判据（日志四项同时出现）：`slide=`、`redirect live`、`root=1`、`exploit completed`；
5. 成功后 exploit 会留下两个进程（不要杀）：
   - **root relay**：`cve-exp64-*`，监听抽象 socket `wlz_hu_v3`（`hu` 连它执行 root 命令）；
   - **keeper**：`cve43499-hold`，持有伪造 policydb 所在的内核页；
6. `hu -c 'id -u'` 复核为 `0` → 输出 `ROOT_OK`。

### 3.2 原理（一句话版）

CVE-2026-43499（5.10.43 futex-PI 链）→ `EXP_FOPS_ROUTE=1` 把 `ashmem_misc.fops` 劫持到受控页上的假 fops → 把 configfs 的 read/write 迭代函数重定向成内核读写原语 → 改写 cred 得到 uid=0 和全 capabilities；再经 `SVC_HVC3=1` 用 hvc3 把 SELinux policydb 换成"全放行"的伪造页（`getenforce` 仍打印 `Enforcing` 是设计如此），`SVC_PERM=1` 放行 MAC 检查。

### 3.3 失败判据（看 `logs/root42_r*.out`）

| 日志 | 含义 | 处理 |
|---|---|---|
| `cfi: probe SET_NAME=-1/25` | `ashmem_misc.fops` 已被写成无效指针（假 fops 落错页） | 本 boot 已废，**必须重启** |
| `read=0000000000000000` 且 probe 正常 | `misc.fops` 未被劫持（真实 ashmem EOF） | 内核干净，可**同 boot 重试**（runner 自动最多 3 次） |
| `[perf] base=NONE` / 无 `slide=` | KASLR 采样不足或反算失败 | 本轮失败，重启重试 |

命中率约 **30–50%**（2026-12-18 第 1 轮命中；2026-12-19 第 6 轮命中），一轮约 2.5–3 分钟，脚本自动重启重试即可。

### 3.4 注意

- **不要设 `NO_KEEPER=1`**：keeper 死了，伪造 policydb 的页会被回收，几分钟后 Oops/重启。
- `--no-magisk`：不装 Magisk。本方案用 KernelSU LKM 提供 su（Magisk 的 live setup 会 stop/start zygote，在本机不稳定）。
- 提权成功后**立刻做第 4 步**保护 root 通道——adbd 一旦重启（USB 配置变化），所有从 `adb shell` 起的进程会被 init 连带 SIGKILL。

---

## 4. 第三步：保护 root 通道（cgroup 逃逸）

**原因**：本机 cgroup2 按"启动来源"分组，所有经 `adb shell` 启动的进程都在 adbd 的 `/uid_0/pid_<adbd>` cgroup 里；adbd 被 init 重启时整组被杀（`init: Untracked pid ... received signal 9`）。`echo <pid> > /sys/fs/cgroup/cgroup.procs`（root 可写）能把进程迁到根 cgroup `/`。

`vector_up.sh` 自动完成以下步骤；手动等价命令：

```bash
adb push scripts/rootrelay.sh  /data/local/tmp/rootrelay.sh
adb push scripts/rootrelay2.sh /data/local/tmp/rootrelay2.sh
adb push scripts/start_relay.sh /data/local/tmp/start_relay.sh
adb shell 'chmod 755 /data/local/tmp/rootrelay.sh /data/local/tmp/rootrelay2.sh /data/local/tmp/start_relay.sh'
adb shell '/data/local/tmp/hu -c "sh /data/local/tmp/start_relay.sh"'   # 主中继，脚本开头自迁 cgroup
bash scripts/rr_do.sh scripts/t_fixcg.sh                                 # 把 cve relay/keeper 迁到根 cgroup
bash scripts/rr_do.sh scripts/t_startrelay2.sh                           # 备用中继（rr2.*）
```

之后所有 root 操作都用 **`bash scripts/rr_do.sh <设备端脚本>`**（经中继轮询执行，不依赖 `hu`；`hu` 的 socket 在 adbd 重启后会失效，中继不会）。

---

## 5. 第四步：su overlay

```bash
adb shell '/data/local/tmp/hu -f /data/local/tmp/mk2_42.sh'
```

`mk2_42.sh` 做三件事：overlay mount（`lowerdir=/system/bin`，`upper=/data/adb/suovl42/upper`，merged 里放 `su` = `su_clean`）→ `nsenter` 到 PID 1 和 zygote 的 mount namespace 里 `mount --bind merged /system/bin` → 不改任何系统分区，重启即失效。

`su_oxf`（`src/su_oxf.c`）的逻辑：优先找继承来的 `anon_inode:[ksu_driver]` fd → `ioctl(KSU_IOCTL_GRANT_ROOT)` → 已是 uid 0 后 `execve("/system/bin/sh", ...)`。

---

## 6. 第五步：加载 KernelSU LKM（BakaSU approot）

```bash
APPID=10137 bash scripts/ksu42_load.sh     # APPID 换成你的 BakaSU 管理器 uid
```

脚本流程：`hu` 跑 `lp42.sh` 读 `_head` 符号 → 算 KASLR slide → push `loader_out/load_ko`、`loader_out/ksu_oxf.ko` → 执行：

```
/data/local/tmp/load_ko /data/local/tmp/ksu_oxf.ko <slide> allow_shell=1 \
    ksu_debug_manager_appid=<APPID> oxf_zygote_pid=<zygote64 pid>
```

→ 检查 `/proc/modules` 出现 `kernelsu` 以及 dmesg 中的 `KernelSU: ...` 标记。管理器（`com.resukisu.resukisu`，版本串 `BakaSU-35171-oxf`，UAPI 4）打开后可正常 GUI 授权。

> 这是 late-load 模块（不随开机加载）。`su` 走继承的 `ksu_driver` fd（见 `src/su_oxf.c` 注释）；`ksud` 也必须带这个 fd 才能和内核模块通信，所以第 6 步用 `runas <APPID> su_mgr -c 'ksud_copy ...'`。

---

## 7. 第六步：sepolicy 规则

```bash
bash scripts/rr_do.sh scripts/t_phase1.sh
```

- 把 `/system/bin/su` 复制成 `/data/local/tmp/su_mgr`（带 shim，可从管理器 uid 的进程继承 `ksu_driver` fd）；
- `runas <APPID> su_mgr -c 'ksud_copy sepolicy apply /data/adb/modules/zygisksu/sepolicy.rule'`（以及其它模块的规则）；
- 顺手把旧 LSPosed 的 `unshare --propagation slave -m` 改成 `unshare -m`（toybox 不支持 `--propagation`）。

---

## 8. 第七步：Vector 模块

```bash
bash scripts/build_vector_module.sh vector/Vector-v2.2-3120-Release.zip run/vector_mod
adb push run/vector_mod /data/local/tmp/vector_mod
```

（`vector_up.sh` 会自动做这一步。）为什么官方 zip 不能直接用、要重排成什么布局，见 [`vector-module-install.md`](vector-module-install.md)。

---

## 9. 第八步：注入链

```bash
bash scripts/rr_do_long.sh scripts/t_vecchain3.sh
```

`t_vecchain3.sh` 依次：

1. 自身迁到根 cgroup；
2. `setprop ctl.stop zygote` / `zygote_secondary`，杀残留 `zn-daemon`、`zn-nsdaemon-*`、`vectord`、`lspd`；
3. **`setprop ctl.restart netd`**（此时旧 system_server 已死；不重启 netd 的话新 system_server 的 `wlan0` 没有 IPv4 默认路由 → 连 WiFi 显示"无法上网"，见 `vector-stable-20261219.md` 第 6 节）；
4. 若 `/data/adb/modules/zygisk_vector/zygisk/arm64-v8a.so` 不存在则从 `/data/local/tmp/vector_mod` 部署（含权限、`chcon xposed_file`），并 `touch /data/adb/modules/zygisk_lsposed/disable`；
5. 在根 cgroup 起 `zygisksu` 的 `post-fs-data.sh` → `zn-daemon`；
6. 起 `zygisk_vector/service.sh` → `vectord`（内部 `unshare -m`）；
7. `setprop ctl.start zygote` / `zygote_secondary`，监控新 zygote pid 与新 system_server（zygote 连续崩 2 次自动停掉）；
8. 打印 `zygiskd status`。

> late-load 下系统早已启动、zygote 比 Zygisk Next 先跑，所以模块脚本不会被自动执行，必须手动重排这个顺序。

---

## 10. 第九步：验证

```bash
bash scripts/rr_do.sh scripts/t_monitor.sh
```

期望：

- `zygiskd status`：`zygote_states:2`（或 3）、`inject_state:1`、`modules64:1,zygisk_vector`
- `zygote64`/`zygote` 的 `maps` 含 `zygisk`、`vector`；`system_server` 的 `maps` 含 `vector`
- `cli status`：`Framework Version 2.2` / `Version Code 3120` / `API 102` / `Enabled Modules`
- `/data/adb/lspd/log/modules_*.log`：`Loaded module <包名> successfully.`
- 所有 daemon 与中继 `cgroup=0::/`
- `ip route show table wlan0` 有 `default via <gw> dev wlan0`；`dumpsys connectivity` 有 `IS_VALIDATED`

---

## 11. 重启之后怎么恢复

内存态 root 的固有限制：**重启即丢**。重启后一条命令：

```bash
bash scripts/vector_up.sh
```

（0 工具落位 → 1 提权 → 2 中继/cgroup → 3 su overlay → 4 LKM → 5 sepolicy → 6 Vector 模块 → 7 注入链 → 8 验证。）

---

## 12. 常见问题

| 现象 | 原因 / 处理 |
|---|---|
| 提权时设备掉线、进恢复页 | 恢复页**只选「重启」**，不要清数据；重启后解锁、USB 选「传输文件」，重跑脚本 |
| `hu` 报错 / 连不上 socket | adbd 重启后 `wlz_hu_v3` 消失。用 root 中继（`rr_do.sh`）执行；或重新提权 |
| Vector 管理器显示「异常」 | `zn-daemon`/`vectord` 是否存活、是否在根 cgroup；`cli status` 是权威判据 |
| 连 WiFi 显示「无法上网」 | netd 残留旧网络对象：`setprop ctl.restart netd`（会连带 system_server 重启一次，`zn-daemon` 存活会自动注入新 zygote） |
| Xposed 模块报 `NoSuchMethodException: ...HookEntry.<init>` | 用的是旧 LSPosed 1.9.2，换 Vector 3120 |
| `adb shell ping` 报 `Network is unreachable` | shell 没有 fwmark 不走 `wlan0` 表；看 `dumpsys connectivity` 的 `IS_VALIDATED` 或 root `ping -I wlan0` |
| `adb push` 目录后模块识别不到（`modules64:0`） | 目录布局不对，见 [`vector-module-install.md`](vector-module-install.md) |

---

## 13. 本次实测时间线（2026-12-19）

- 19:00 `root42_fast.sh`（`MAX_ROUNDS=15`）启动；
- 19:21 第 6 轮提权成功（`hu id -u` = 0）；
- 19:22 主/备 root 中继 + `t_fixcg.sh`，`cve-exp64-*`、`cve43499-hold` 全部 `0::/`；
- 19:22 `ksu42_load.sh` 加载 LKM；
- 19:27 注入成功：`zygote_states:2`、`inject_state:1`、`modules64:1,zygisk_vector`，`love.nairain.hook` 在 `com.huawei.health` 加载成功；
- 20:02 force-stop 后重开 `com.huawei.health`，新进程再次 `Loaded module successfully`；
- 20:15 修复重启 zygote 后 WiFi 无 IPv4 路由的问题（`setprop ctl.restart netd`）；
- 注入后持续运行 >35 分钟无崩溃，期间 adbd 重启两次所有受保护进程存活。
