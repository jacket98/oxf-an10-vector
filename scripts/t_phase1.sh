set -x
# backup & patch LSPosed scripts (toybox unshare has no --propagation)
for f in /data/adb/modules/zygisk_lsposed/post-fs-data.sh /data/adb/modules/zygisk_lsposed/service.sh; do
  cp -f "$f" "$f.orig42" 2>/dev/null
  sed -i 's/unshare --propagation slave -m/unshare -m/g' "$f"
  echo "--- $f"; grep -n unshare "$f"
done
# apply sepolicy rules with ksu fd
cp -f /system/bin/su /data/local/tmp/su_mgr; chmod 755 /data/local/tmp/su_mgr
/data/local/tmp/runas 10137 /data/local/tmp/su_mgr -c '/data/local/tmp/ksud_copy sepolicy apply /data/adb/modules/zygisksu/sepolicy.rule; echo rc_zn=$?' 2>&1
/data/local/tmp/runas 10137 /data/local/tmp/su_mgr -c '/data/local/tmp/ksud_copy sepolicy apply /data/adb/modules/zygisk_lsposed/sepolicy.rule; echo rc_lsp=$?' 2>&1
dmesg | grep -aiE 'sepol' | tail -10
echo "=== still alive ==="
getenforce; id -u
