#!/system/bin/sh
# Install KernelSU su shim into /system/bin for init + zygote mount namespaces via overlay
D=/data/adb/suovl42
umount -l $D/merged 2>/dev/null
rm -rf $D 2>/dev/null
mkdir -p $D/upper $D/work $D/merged || exit 11
mount -t overlay overlay -o lowerdir=/system/bin,upperdir=$D/upper,workdir=$D/work $D/merged || exit 12
cp -f /data/local/tmp/su_clean $D/merged/su || exit 13
chmod 755 $D/merged/su
for P in 1 $(pidof zygote64) $(pidof zygote); do
  nsenter -t $P -m -- mount --bind $D/merged /system/bin || echo "bind $P fail"
done
echo '=== /system/bin/su ==='; ls -la /system/bin/su
echo '=== namespace check ==='; readlink /proc/1/ns/mnt; readlink /proc/self/ns/mnt
echo mount_done
