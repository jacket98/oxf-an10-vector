setsid /system/bin/sh /data/local/tmp/rootrelay2.sh >/dev/null 2>&1 </dev/null &
sleep 0.5
ls -la /data/local/tmp/rr2.alive
for d in /proc/[0-9]*; do c=$(cat $d/comm 2>/dev/null) || continue; case "$c" in sh) pp=$(awk '{print $4}' $d/stat); if [ "$pp" = "1" ]; then echo "relay sh/${d#/proc/} cg=$(cat $d/cgroup | tail -1)"; fi;; esac; done
