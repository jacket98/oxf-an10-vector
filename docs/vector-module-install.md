# Vector 模块的离线安装结构（late-load 临时 root 专用）

官方 `Vector-vX.Y-NNNN-Release.zip` 是给 Magisk / KernelSU 安装器用的包，
里面自带 `customize.sh`（`SKIPUNZIP=1`），由安装器在刷入时重排目录。
临时 root 方案里没有安装器（LKM 是 late-load，模块不会自动挂载），
所以需要**离线做和 `customize.sh` 完全一样的事**，再把成品目录直接放到
`/data/adb/modules/zygisk_vector/`。

## 1. 官方 zip 布局 vs 部署布局

| 官方 zip 内路径 | 部署后路径 | 说明 |
|---|---|---|
| `lib/arm64-v8a/libzygisk.so` | `zygisk/arm64-v8a.so` | Zygisk Next 只认模块根目录 `zygisk/<abi>.so` |
| `lib/armeabi-v7a/libzygisk.so` | `zygisk/armeabi-v7a.so` | 32 位 zygote 注入用 |
| `bin/arm64-v8a/dex2oat` | `bin/dex2oat64` | |
| `bin/arm64-v8a/liboat_hook.so` | `bin/liboat_hook64.so` | |
| `bin/armeabi-v7a/dex2oat` | `bin/dex2oat32` | |
| `bin/armeabi-v7a/liboat_hook.so` | `bin/liboat_hook32.so` | |
| `module.prop` `action.sh` `service.sh` `uninstall.sh` `sepolicy.rule` `framework/vector.dex` `cli` `daemon.apk` `daemon` `manager.apk` | 原样放根目录 | |

> 直接复制 zip 原始结构（`lib/...`、`bin/arm64-v8a/...`）时，Zygisk Next 的
> `zygiskd status` 会显示 `modules64:0`，即识别不到模块。必须按上表重排。

## 2. 反检测字符串替换

`customize.sh` 会把下面这个固定的 32 位串替换成随机 `[a-z0-9]{32}`：

```
5291374ceda0aef7c5d86cd2a4f6a3ac
```

涉及文件：`daemon.apk`（全局替换）、`bin/dex2oat32`、`bin/dex2oat64`（各替换一次）。

## 3. 一键重建

```bash
bash scripts/build_vector_module.sh \
     vector/Vector-v2.2-3120-Release.zip \
     run/vector_mod
```

（文件名以你下载到的官方 release 为准；本仓库验证使用的是 `Vector-v2.2-3120-Release.zip`，
sha256 `9853d20e2a1c820a5516613933ef0999c9a6547806dc4f4294e3188a18e0601d`，由 [JingMatrix/Vector](https://github.com/JingMatrix/Vector) 发布。）

脚本会按第 1、2 节生成 `run/vector_mod/`，并设置好权限：
`daemon`/`cli` 744，`bin/dex2oat*` 755，其余 644。

## 4. 推到设备并部署（root 中继里执行）

```sh
adb push run/vector_mod /data/local/tmp/vector_mod
```

设备上（root）：

```sh
rm -rf /data/adb/modules/zygisk_vector
mkdir -p /data/adb/modules/zygisk_vector
cp -a /data/local/tmp/vector_mod/. /data/adb/modules/zygisk_vector/
chown -R 0:0 /data/adb/modules/zygisk_vector
find /data/adb/modules/zygisk_vector -type d -exec chmod 755 {} +
find /data/adb/modules/zygisk_vector -type f -exec chmod 644 {} +
chmod 744 /data/adb/modules/zygisk_vector/daemon /data/adb/modules/zygisk_vector/cli
chmod 755 /data/adb/modules/zygisk_vector/bin/dex2oat32 /data/adb/modules/zygisk_vector/bin/dex2oat64
chcon -R u:object_r:xposed_file:s0 /data/adb/modules/zygisk_vector/bin
```

同时禁用旧的 LSPosed 模块（Vector 的 `customize.sh` 也是这么做的）：

```sh
touch /data/adb/modules/zygisk_lsposed/disable
```

> 上面的步骤已经写进 `scripts/t_vecchain3.sh` 的 "ensure module installed" 段，
> 模块不存在时会自动从 `/data/local/tmp/vector_mod` 重新部署。

## 5. 启动顺序（为什么不能只靠 `ksud` 的自动流程）

late-load 场景下系统早已启动，zygote 比 Zygisk Next 先跑，`zygote_states` 为 0，
模块的 `post-fs-data.sh` / `service.sh` 不会被自动执行。必须：

1. `setprop ctl.stop zygote; setprop ctl.stop zygote_secondary`，等旧 zygote 退出；
2. 杀掉残留的 `zn-daemon` / `zn-nsdaemon-*` / `vectord`；
3. `setprop ctl.restart netd`（见 `docs/vector-stable-20261219.md` 第 6 节，否则 WiFi 无 IPv4 默认路由）；
4. 在根 cgroup 中启动 `zygisksu` 的 `post-fs-data.sh`（拉起 `zn-daemon`）；
5. 启动 `zygisk_vector/service.sh`（内部 `unshare -m` 后拉起 `vectord`）；
6. `setprop ctl.start zygote; setprop ctl.start zygote_secondary`，并监控新 zygote pid / system_server。

整个流程即 `scripts/t_vecchain3.sh`，入口是 `scripts/vector_up.sh`。
