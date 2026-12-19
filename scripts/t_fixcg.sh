echo "=== self cgroup ==="
cat /proc/self/cgroup | tail -1
echo $$ > /sys/fs/cgroup/cgroup.procs 2>/dev/null
echo "after self move: $(cat /proc/self/cgroup | tail -1)"
echo "=== move exploit relay + keeper to root cgroup ==="
for d in /proc/[0-9]*; do
  p=${d#/proc/}
  c=$(cat $d/comm 2>/dev/null) || continue
  case "$c" in
    cve-*|cve43499-*)
      before=$(cat $d/cgroup 2>/dev/null | tail -1)
      if echo $p > /sys/fs/cgroup/cgroup.procs 2>/dev/null; then
        echo "moved $p ($c) $before -> $(cat $d/cgroup 2>/dev/null | tail -1)"
      else
        echo "FAILED move $p ($c) rc=$?"
      fi
      ;;
  esac
done
echo "=== verify all protected procs ==="
for d in /proc/[0-9]*; do
  p=${d#/proc/}
  c=$(cat $d/comm 2>/dev/null) || continue
  case "$c" in
    cve-*|cve43499-*|zn-daemon|zn-nsdaemon*|vectord)
      echo "pid=$p comm=$c cg=$(cat $d/cgroup 2>/dev/null | tail -1)"
      ;;
  esac
done
echo "=== adbd ==="
echo "adbd=$(pidof adbd) self=$(cat /proc/self/cgroup | tail -1)"
