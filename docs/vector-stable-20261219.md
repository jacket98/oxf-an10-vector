> **发布说明**：本文是 2026-12-19 的原始实测记录。收录进本仓库时仅把脚本路径 `_ws42/` 改为 `scripts/`，
> 其余内容保持原样。仓库地址：<https://github.com/jacket98/oxf-an10-vector>

# 2026-12-19 让 Zygisk Next + Vector（LSPosed）在临时 root 下稳定运行

设备：荣耀 V30 Pro OXF-AN10，HarmonyOS 4.2.0.120(C00E100R5P4)，内核 5.10.43
方案：CVE-2026-43499 临时 root（内存态，重启丢失）+ BakaSU LKM（approot 版）+ Zygisk Next 1.5.3 + Vector 2.2 (3120)

## 1. 问题现象

Vector 3120 通过「手动停 zygote → 起 zn-daemon → 起 vectord → 起 zygote」能成功注入
（`zygote_states:2`、`inject_state:1`、`system_server` 映射了 `zygisk_vector/zygisk/arm64-v8a.so`、
`love.nairain.hook` 在 com.huawei.health 进程中 `Loaded module successfully`），
但过一段时间后 Vector 管理器显示「Vector 异常」，`cli status` 报 Connection refused。

## 2. 根因

dmesg（18:36 左右，uptime 9113s）：

```
init: Sending signal 9 to service 'adbd' (pid 4536) ...
libprocessgroup: Successfully killed process cgroup uid 0 pid 4536
init: Untracked pid 18172(zn-daemon) received signal 9
init: Untracked pid 18190(vectord) received signal 9
init: Untracked pid 18383/18416(zn-nsdaemon) received signal 9
init: Untracked pid 32159(rootrelay) received signal 9
```

本机 cgroup2 按「启动来源」分组：**所有经 `adb shell` 启动的后台进程都在 adbd 的
`/uid_0/pid_<adbd_pid>` cgroup 里**。一旦 adbd 因 USB 配置变化被 init 重启，init 会
`kill` 整个 adbd cgroup，把所有从 adb shell 拉起的进程（包括 exploit 的 relay/keeper、
root 中继、zn-daemon、vectord）一并 SIGKILL。

`echo <pid> > /sys/fs/cgroup/cgroup.procs`（root 可写）能把进程移到根 cgroup `/`，
之后 adbd 重启不会再连带杀死它们。

## 3. 修复方法

把以下进程全部移出 adbd cgroup 到根 cgroup（`0::/`）：

| 进程 | 作用 | 处理方式 |
|---|---|---|
| `cve-exp64-*` | exploit 的 root relay（hu 的抽象 socket 服务端） | root 拿到后立刻 `echo pid > /sys/fs/cgroup/cgroup.procs` |
| `cve43499-hold` | 持有 fake policydb 内核页的 keeper | 同上 |
| `rootrelay.sh`（主中继） | 提供 root 命令通道（`rr_do.sh`） | 脚本开头 `echo $$ > /sys/fs/cgroup/cgroup.procs` |
| `rootrelay2.sh`（备用中继） | 与主中继互不依赖的冗余通道 | 同上 |
| `zn-daemon` / `zn-nsdaemon-*` | Zygisk Next | 由 root 中继启动（继承根 cgroup） |
| `vectord` | Vector daemon | 由 root 中继执行 `service.sh` 启动（继承根 cgroup） |

脚本已全部固化：

- `scripts/rootrelay.sh`：开头加 `echo $$ > /sys/fs/cgroup/cgroup.procs`
- `scripts/rootrelay2.sh`：备用中继（文件 `rr2.*`）
- `scripts/t_fixcg.sh`：把 `cve-*` / `cve43499-*` 迁到根 cgroup（注意只匹配 `cve-*`，
  不要用 `*keeper*` 以免误伤 `gatekeeperd`）
- `scripts/t_vecchain3.sh`：停 zygote → 起 zn-daemon / vectord → 起 zygote，
  启动后打印 daemon cgroup、zygote 注入 maps、`zygiskd status`
- `scripts/vector_up.sh`：重启后一键恢复入口（提权 → 中继 → cgroup 保护 → su overlay →
  KernelSU LKM → sepolicy → 注入链 → 验证）

## 4. 本次验证（boot_id 01932d8b-6bf8-4665-8c45-3ea7e09d7940）

1. 19:21 第 6 轮 `root42_fast.sh` 提权成功（hu id -u=0）。
2. 启动 rootrelay + rootrelay2，均 `cgroup=0::/`；`cve-exp64-12704`、`cve43499-hold`
   迁至 `0::/`。
3. 19:27 注入成功：
   - `zygiskd status`: `zygote_states:2`、`inject_state:1`、`modules64:1,zygisk_vector`
   - `zygote64 24419` maps: zygisk=6 vector=3；`zygote 24551` maps: zygisk=6 vector=4
   - `system_server 24564` maps 含 `zygisk_vector/zygisk/arm64-v8a.so`
   - `cli status`: Framework Version 2.2 / Version Code 3120 / API 102 / Enabled Modules: 2
   - `/data/adb/lspd/log/modules_*.log`: `love.nairain.hook` 在 com.huawei.health
     多个进程中 `Loaded module love.nairain.hook successfully.`
4. **adbd 重启实测**：adbd pid 由 4438 变为 12141 后，
   `zn-daemon/24374`、`vectord/24398`、`cve-*/18193/18203`、`rootrelay 19126`、
   `rootrelay2 23085`、新 zygote 与 system_server 全部存活；
   `cli status` 仍正常，`zygote_states:2`。
5. **新进程注入实测**：20:02 force-stop 后重启 com.huawei.health（新 pid 1362/1547），
   Vector 日志再次出现 `Loaded module love.nairain.hook successfully.`
6. 注入后持续运行 >35 分钟无 system_server 崩溃 / Watchdog / daemon 退出。

## 5. 注意事项 / 已知限制

- **重启后 root 必丢**：重新执行 `bash scripts/vector_up.sh` 即可（内部自动提权并重建整条链）。
- hu 的抽象 socket（`wlz_hu_v3`）在 adbd 重启后会消失（本 boot 内 `hu` 不可用），
  但 root 中继（rootrelay / rootrelay2）是独立的 uid=0 进程，root 能力不受影响；
  重启恢复时在 hu 可用窗口内先起中继即可。
- Vector 日志里的 `VectorSystem: broadcastIntent failed / NoSuchMethodError
  broadcastIntentWithFeature` 是 daemon 在 HarmonyOS 上调用隐藏 API 发状态通知失败，
  无害，不影响注入与模块加载。
- 旧 `zygisk_lsposed` 模块保留但已 `disable`；实际生效的是 `zygisk_vector`（Vector 3120）。
- 设备有锁屏密码，Vector 管理器 UI 需要用户解锁后查看；`cli status` 是权威判据。
- 旧的 boot zygote（1203）在停/起 zygote 后仍残留但无 socket、不注入；
  新应用由新 zygote（24419/24551）孵化，均已注入。

## 6. 补充：重启 zygote 后 WiFi「无法上网」的原因与修复（2026-12-19 20:15）

**现象**：连上 WiFi（荣耀Magic6 Pro 热点）后系统提示无法上网，`ping` 报
`Network is unreachable`。

**根因**：`dumpsys netd` 显示 `wlan0`（ifindex 40）仍挂在旧 system_server 创建的
netd 网络 `101` 上，而新 system_server 的 `ConnectivityService` 默认网络是新建的
`109`（`Networks: 109 PHYSICAL`，无接口）。重启 zygote 后 system_server 重建了网络，
但 netd 是 boot 时启动的独立进程，仍保留旧网络对象和 wlan0 的归属；
新网络的 IPv4 路由加不进去，`ip route show table wlan0` 为空（只有内核自动加的
IPv6 RA 路由），所以没有 IPv4 默认路由。

**修复**：停掉 zygote（旧 system_server 已死）后、启动新 zygote 前重启 netd：
`setprop ctl.restart netd`。已加入 `scripts/t_vecchain3.sh`。
实测重启 netd 后 system_server 自动重启、WiFi 自动重连：
- `ip route show table wlan0`: `default via 10.220.17.133 dev wlan0` + `10.220.17.0/24 dev wlan0`
- `dumpsys connectivity`: `IS_VALIDATED`，`Active default network: 101`（netd 只有 101 wlan0）
- root 下 `ping -I wlan0 223.5.5.5` 与 `www.baidu.com` 均通
- 新 zygote（24383/24384/24385）由存活的 zn-daemon 自动注入：`zygote_states:3 inject_state:1`、
  `system_server` maps 含 Vector、`cli status` 正常
- 期间 adbd 再次重启（pid → 22946），所有受保护进程依旧存活

**注意**：`adb shell` 里的 `ping` 因无 fwmark 不走 `wlan0` 表，会误报
`Network is unreachable`；判断外网应看 `dumpsys connectivity` 的 `IS_VALIDATED`，
或用 root 的 `ping -I wlan0`。
