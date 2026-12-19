#!/usr/bin/env bash
# =============================================================================
# build_vector_module.sh —— 从官方 Vector release zip 重建「可直接部署」的模块目录
#
#   bash scripts/build_vector_module.sh <Vector-vX.Y-NNNN-Release.zip> <out_dir>
#
# 官方 zip 用的是 Magisk 安装包布局（lib/<abi>/libzygisk.so、bin/<abi>/dex2oat），
# 由 customize.sh（SKIPUNZIP=1）在刷入时重排成 Zygisk Next 能识别的模块布局：
#   <out>/zygisk/arm64-v8a.so, armeabi-v7a.so
#   <out>/bin/dex2oat32, dex2oat64, liboat_hook32.so, liboat_hook64.so
# 并替换 daemon.apk / dex2oat 里的 32 位 dev 串（反检测）。
# late-load 临时 root 下无法走 Magisk 安装器，所以在这里离线完成同样的事。
# =============================================================================
set -euo pipefail

ZIP="${1:?usage: build_vector_module.sh <Vector-release.zip> <out_dir>}"
OUT="${2:?usage: build_vector_module.sh <Vector-release.zip> <out_dir>}"

DEV_OLD="5291374ceda0aef7c5d86cd2a4f6a3ac"
# tr 被 head 提前关闭会收到 SIGPIPE，pipefail 下需要 || true 兜底
DEV_NEW="$(LC_ALL=C tr -dc 'a-z0-9' </dev/urandom 2>/dev/null | head -c 32 || true)"
[ "${#DEV_NEW}" -eq 32 ] || DEV_NEW="$(date +%s%N | sha256sum | cut -c1-32)"

rm -rf "$OUT"
mkdir -p "$OUT/zygisk" "$OUT/bin"

# 1. 模块根目录文件（与 customize.sh 的 extract 列表一致）
for f in module.prop action.sh service.sh uninstall.sh sepolicy.rule \
         framework/vector.dex cli daemon.apk daemon manager.apk; do
  unzip -o "$ZIP" "$f" -d "$OUT" >/dev/null
done

# 2. Zygisk 库：lib/<abi>/libzygisk.so -> zygisk/<abi>.so
unzip -oj "$ZIP" lib/armeabi-v7a/libzygisk.so -d "$OUT/zygisk" >/dev/null
mv "$OUT/zygisk/libzygisk.so" "$OUT/zygisk/armeabi-v7a.so"
unzip -oj "$ZIP" lib/arm64-v8a/libzygisk.so -d "$OUT/zygisk" >/dev/null
mv "$OUT/zygisk/libzygisk.so" "$OUT/zygisk/arm64-v8a.so"

# 3. dex2oat 与 oat hook（API >= 29）
unzip -oj "$ZIP" bin/armeabi-v7a/dex2oat -d "$OUT/bin" >/dev/null
mv "$OUT/bin/dex2oat" "$OUT/bin/dex2oat32"
unzip -oj "$ZIP" bin/armeabi-v7a/liboat_hook.so -d "$OUT/bin" >/dev/null
mv "$OUT/bin/liboat_hook.so" "$OUT/bin/liboat_hook32.so"
unzip -oj "$ZIP" bin/arm64-v8a/dex2oat -d "$OUT/bin" >/dev/null
mv "$OUT/bin/dex2oat" "$OUT/bin/dex2oat64"
unzip -oj "$ZIP" bin/arm64-v8a/liboat_hook.so -d "$OUT/bin" >/dev/null
mv "$OUT/bin/liboat_hook.so" "$OUT/bin/liboat_hook64.so"

# 4. 反检测：把固定的 dev 串换成随机 32 位串（与官方脚本同样的 sed 替换）
sed -i "s/${DEV_OLD}/${DEV_NEW}/g" "$OUT/daemon.apk"
sed -i "s/${DEV_OLD}/${DEV_NEW}/"     "$OUT/bin/dex2oat32"
sed -i "s/${DEV_OLD}/${DEV_NEW}/"     "$OUT/bin/dex2oat64"

# 5. 权限（与官方 set_perm 对齐；SELinux 标签 chcon 需在设备上 root 执行）
chmod 644 "$OUT"/module.prop "$OUT"/action.sh "$OUT"/service.sh "$OUT"/uninstall.sh \
          "$OUT"/sepolicy.rule "$OUT"/framework/vector.dex "$OUT"/daemon.apk \
          "$OUT"/manager.apk "$OUT"/zygisk/*.so
chmod 744 "$OUT/daemon" "$OUT/cli"
chmod 755 "$OUT/bin/dex2oat32" "$OUT/bin/dex2oat64"

echo "module built: $OUT"
echo "dev string  : $DEV_NEW"
