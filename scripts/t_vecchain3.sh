# Vector injection chain v3: all daemons live in the root cgroup so that
# an adbd restart (USB config change) cannot SIGKILL them.
echo "=== cgroup self escape ==="
cat /proc/self/cgroup | tail -1
echo $$ > /sys/fs/cgroup/cgroup.procs 2>/dev/null
echo "after: $(cat /proc/self/cgroup | tail -1)"

echo "=== stop zygote ==="
setprop ctl.stop zygote
sleep 0.5
setprop ctl.stop zygote_secondary
sleep 2
for n in zn-daemon zn-nsdaemon-zygote zn-nsdaemon-zygote_secondary vectord lspd; do
  for p in $(pidof $n); do kill -9 $p 2>/dev/null && echo "killed $n $p"; done
done
sleep 1

# Old system_server is dead now; netd still holds the old wlan0 network object.
# Restart netd so the new system_server's ConnectivityService can attach wlan0
# to its new network (otherwise WiFi has no IPv4 default route -> "无互联网").
echo "=== restart netd (avoid stale netd network state) ==="
setprop ctl.restart netd
sleep 3
echo "netd=$(pidof netd)"

echo "=== ensure module installed ==="
if [ ! -f /data/adb/modules/zygisk_vector/zygisk/arm64-v8a.so ]; then
  rm -rf /data/adb/modules/zygisk_vector
  mkdir -p /data/adb/modules/zygisk_vector
  cp -a /data/local/tmp/vector_mod/. /data/adb/modules/zygisk_vector/
  chown -R 0:0 /data/adb/modules/zygisk_vector
  find /data/adb/modules/zygisk_vector -type d -exec chmod 755 {} +
  find /data/adb/modules/zygisk_vector -type f -exec chmod 644 {} +
  chmod 744 /data/adb/modules/zygisk_vector/daemon /data/adb/modules/zygisk_vector/cli
  chmod 755 /data/adb/modules/zygisk_vector/bin/dex2oat32 /data/adb/modules/zygisk_vector/bin/dex2oat64
  chcon -R u:object_r:xposed_file:s0 /data/adb/modules/zygisk_vector/bin 2>&1
  echo "module reinstalled"
else
  echo "module already present"
fi
[ -f /data/adb/modules/zygisk_lsposed/disable ] || touch /data/adb/modules/zygisk_lsposed/disable

echo "=== start zn daemon ==="
( cd /data/adb/modules/zygisksu && ZYGISK_ENABLED=1 sh ./post-fs-data.sh ) > /data/local/tmp/zn_pfd.log 2>&1 &
sleep 2
echo "zn-daemon cgroup: $(cat /proc/$(pidof zn-daemon)/cgroup 2>/dev/null | tail -1)"
/data/adb/modules/zygisksu/bin/zygiskd status 2>&1 | grep -E 'zygote_states|modules64|modules32|modules_with_issue|err' | head -8

echo "=== start vector daemon ==="
( cd / && sh /data/adb/modules/zygisk_vector/service.sh ) > /data/local/tmp/vec_svc.log 2>&1 &
sleep 1
echo "vectord cgroup: $(cat /proc/$(pidof vectord)/cgroup 2>/dev/null | tail -1)"

echo "=== start zygote ==="
old=""
for p in $(pidof zygote64); do old="$old $p"; done
oldss=$(pidof system_server)
echo "old zygote64:$old old system_server=$oldss"
setprop ctl.start zygote
sleep 1
setprop ctl.start zygote_secondary
prev=""; changes=0
for i in $(seq 1 40); do
  newp=""
  for x in $(pidof zygote64); do
    case " $old " in *" $x "*) ;; *) newp="$x" ;; esac
  done
  ss=$(pidof system_server)
  if [ -n "$newp" ] && [ "$newp" != "$prev" ]; then
    if [ -n "$prev" ]; then changes=$((changes+1)); echo "!! zygote pid changed $prev -> $newp at t=${i}s"; fi
    prev=$newp
    echo "t=${i}s zygote=$newp system_server=$ss"
  fi
  if [ -n "$ss" ] && [ "$ss" != "$oldss" ]; then echo "t=${i}s new system_server=$ss"; break; fi
  if [ $changes -ge 2 ]; then echo "ABORT: too many zygote crashes"; setprop ctl.stop zygote; setprop ctl.stop zygote_secondary; break; fi
  sleep 1
done

echo "=== after ==="
ps -A -o USER,PID,PPID,NAME | grep -E 'zygote|system_server|zygisk|zn-|vectord|lspd' | grep -v grep
echo "=== daemon cgroups ==="
for n in zn-daemon vectord rootrelay; do
  for p in $(pidof $n); do echo "$n/$p: $(cat /proc/$p/cgroup 2>/dev/null | tail -1)"; done
done
echo "=== zn status ==="
/data/adb/modules/zygisksu/bin/zygiskd status 2>&1 | head -24
