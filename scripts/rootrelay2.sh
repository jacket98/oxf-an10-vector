#!/system/bin/sh
# Backup root relay: independent command loop with its own files (rr2.*)
echo $$ > /sys/fs/cgroup/cgroup.procs 2>/dev/null
echo alive > /data/local/tmp/rr2.alive
while true; do
  if [ -f /data/local/tmp/rr2.cmd ]; then
    mv /data/local/tmp/rr2.cmd /data/local/tmp/rr2.run
    /system/bin/sh /data/local/tmp/rr2.run > /data/local/tmp/rr2.out 2>&1
    echo DONE > /data/local/tmp/rr2.done
  fi
  sleep 0.2
done
