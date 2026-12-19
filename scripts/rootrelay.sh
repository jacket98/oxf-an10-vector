#!/system/bin/sh
# Escape adbd's process cgroup so an adbd restart cannot SIGKILL the relay.
# (root can write itself into the root cgroup /sys/fs/cgroup)
echo $$ > /sys/fs/cgroup/cgroup.procs 2>/dev/null
echo alive > /data/local/tmp/rr.alive
while true; do
  if [ -f /data/local/tmp/rr.cmd ]; then
    mv /data/local/tmp/rr.cmd /data/local/tmp/rr.run
    /system/bin/sh /data/local/tmp/rr.run > /data/local/tmp/rr.out 2>&1
    echo DONE > /data/local/tmp/rr.done
  fi
  sleep 0.2
done
